tolk 1.4.2

import "@stdlib/gas-payments"
import "lib/game_set"
import "lib/jetton21_wallet"
import "lib/jetton_messages"
import "lib/jetton_retry_messages"
import "lib/native_settlement_messages"
import "lib/native_settlement_receipts"
import "lib/protocol_gas"

contract Phase0PrizeBank {
    author: "TON Lottery contributors"
    version: "0.3.0"
    description: "Phase 0 total native-GRAM redemption over the standard TEP-74 wallet ABI"
    storage: PrizeBankStorage
    incomingMessages: AllowedPrizeBankMessage
}

enum PrizeBankErrors {
    Unauthorized = 2200
    InvalidAmount = 2201
    InsufficientAttachedValue = 2202
    InvalidProof = 2203
    InvalidRequest = 2204
    UnsafeBalance = 2205
    InvalidForwardPayload = 2206
}

struct PrizeBankConfig {
    games: Cell<PrizeGameSet>
    prizeJetton: Cell<PrizeJettonConfig>
    minimumGasBudgetRaw: coins
    walletMessageValueRaw: coins
}

struct PrizeJettonConfig {
    prizeMasterAddress: address
    prizeWalletCode: cell
    retryVoucherCode: cell
}

struct PrizeBankStorage {
    config: Cell<PrizeBankConfig>
    nextRedemptionId: uint64
    accountedAssetsRaw: uint128
    totalPaidRaw: uint128
    paidRedemptionCount: uint64
    returnedRedemptionCount: uint64
    burnBounceCount: uint32
    returnBounceCount: uint32
    burnRetryCount: uint32
    returnRetryCount: uint32
    settlementReceipts: Cell<NativeSettlementReceipts>
}

fun PrizeBankStorage.load(): PrizeBankStorage {
    return PrizeBankStorage.fromCell(contract.getData());
}

fun PrizeBankStorage.save(self) {
    contract.setData(self.toCell());
}

struct (0x50414944) NativePayout {
    redemptionId: uint64
    clientRequestId: uint64
    owner: address
    amountRaw: coins
}

type AllowedPrizeBankMessage =
    | BankDeposit
    | JettonTransferNotification
    | JettonExcesses
    | JettonWalletOperationFailed
    | JettonRejectedNotificationReturnFailed
    | AuthorizedJettonRetry
    | RetryNativeSettlementAck

const PRIZE_BANK_PROCESS_GAS_UNITS = 350000
const PRIZE_BANK_WALLET_GAS_UNITS = 300000

fun prizeBankOperationalReserve(config: PrizeBankConfig): coins {
    return protocolDynamicBudget(config.minimumGasBudgetRaw, PRIZE_BANK_PROCESS_GAS_UNITS, 2);
}

fun prizeBankWalletMessageValue(config: PrizeBankConfig): coins {
    val indexed = protocolDynamicBudget(
        config.walletMessageValueRaw,
        PRIZE_BANK_WALLET_GAS_UNITS,
        3,
    );
    val forwardFee = calculateForwardFee(
        JETTON21_WORKCHAIN,
        PROTOCOL_MESSAGE_BITS_UPPER_BOUND,
        PROTOCOL_MESSAGE_CELLS_UPPER_BOUND,
    );
    val transferMinimum = jetton21MinimalTransferAmount(0, forwardFee);
    val burnMinimum = jetton21MinimalBurnAmount();
    return max(indexed, max(transferMinimum, burnMinimum)) as coins;
}

/// Jetton 2.1 deploys the wallet in the owner's 8-bit shard prefix and uses
/// storage `(balance, owner, minter)` without the legacy status nibble.
fun derivedPrizeWalletAddress(config: PrizeBankConfig): address {
    val prizeJetton = config.prizeJetton.load();
    return jetton21WalletAddress(
        contract.getAddress(),
        prizeJetton.prizeMasterAddress,
        prizeJetton.prizeWalletCode,
    );
}

fun sendJettonBurn(
    config: PrizeBankConfig,
    queryId: uint64,
    amountRaw: int,
    responseDestination: address,
): void {
    val burn = createMessage({
        bounce: BounceMode.RichBounce,
        value: prizeBankWalletMessageValue(config),
        dest: derivedPrizeWalletAddress(config),
        body: JettonBurn {
            queryId,
            amountRaw,
            responseDestination,
            customPayload: null,
        },
    });
    burn.send(SEND_MODE_PAY_FEES_SEPARATELY);
}

fun sendJettonReturn(
    config: PrizeBankConfig,
    queryId: uint64,
    owner: address,
    amountRaw: int,
): void {
    val transfer = createMessage({
        bounce: BounceMode.RichBounce,
        value: prizeBankWalletMessageValue(config),
        dest: derivedPrizeWalletAddress(config),
        body: JettonTransfer {
            queryId,
            amountRaw,
            destination: owner,
            responseDestination: owner,
            customPayload: null,
            forwardTonAmountRaw: 0,
            forwardPayload: beginCell()
                .storeBool(true)
                .storeRef(JettonReturnContext { owner }.toCell())
                .endCell()
                .beginParse(),
        },
    });
    transfer.send(SEND_MODE_PAY_FEES_SEPARATELY);
}

fun refundUnreservedValue(destination: address): void {
    val refund = createMessage({
        bounce: BounceMode.NoBounce,
        value: 0,
        dest: destination,
    });
    // Every retained asset and the pre-message gas/storage balance is reserved
    // before this call; mode 128 returns only unreserved inbound value.
    refund.send(SEND_MODE_CARRY_ALL_BALANCE);
}

fun refundUnreservedValueToJettonWallet(destination: address): void {
    val refund = createMessage({
        bounce: BounceMode.NoBounce,
        value: 0,
        dest: destination,
        body: JettonTopUp {},
    });
    refund.send(SEND_MODE_CARRY_ALL_BALANCE);
}

fun sendBankSettlementAck(destination: address, settlementId: uint64, amountRaw: int,
    delivery: Cell<NativeSettlementDelivery>?): void {
    val ack = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        value: 0,
        dest: destination,
        body: NativeSettlementAck {
            settlementId,
            lane: NATIVE_SETTLEMENT_LANE_BANK,
            amountRaw,
            delivery,
        },
    });
    // SAFETY: callers reserve the entire protected pre-message balance; mode
    // 128 returns only the authenticated settlement delivery/retry budget.
    ack.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun retryVoucherState(
    config: PrizeBankConfig,
    kind: uint1,
    requestId: uint64,
    owner: address,
    amountRaw: int,
): ContractState {
    val prizeJetton = config.prizeJetton.load();
    return ContractState {
        code: prizeJetton.retryVoucherCode,
        data: JettonRetryVoucherStorage {
            bankAddress: contract.getAddress(),
            kind,
            requestId,
            owner,
            amountRaw: amountRaw as uint128,
            active: false,
        }.toCell(),
    };
}

fun retryVoucherAddress(
    config: PrizeBankConfig,
    kind: uint1,
    requestId: uint64,
    owner: address,
    amountRaw: int,
): address {
    return AutoDeployAddress {
        workchain: contract.getAddress().getWorkchain(),
        stateInit: retryVoucherState(config, kind, requestId, owner, amountRaw),
    }.calculateAddress();
}

fun activateRetryVoucher(
    config: PrizeBankConfig,
    kind: uint1,
    requestId: uint64,
    owner: address,
    amountRaw: int,
): void {
    val activate = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        value: 0,
        dest: AutoDeployAddress {
            workchain: contract.getAddress().getWorkchain(),
            stateInit: retryVoucherState(config, kind, requestId, owner, amountRaw),
        },
        body: ActivateJettonRetry { queryId: requestId },
    });
    activate.send(SEND_MODE_CARRY_ALL_BALANCE);
}

fun onInternalMessage(in: InMessage) {
    val msg = lazy AllowedPrizeBankMessage.fromSlice(in.body);
    match (msg) {
        BankDeposit => {
            var storage = PrizeBankStorage.load();
            val config = storage.config.load();
            val gameId = prizeGameSetId(config.games, in.senderAddress);
            assert (gameId >= 0) throw PrizeBankErrors.Unauthorized;
            assert (msg.amountRaw > 0) throw PrizeBankErrors.InvalidAmount;
            assert (
                in.valueCoins >= msg.amountRaw + prizeBankOperationalReserve(config)
            ) throw PrizeBankErrors.InsufficientAttachedValue;

            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw PrizeBankErrors.UnsafeBalance;
            var receipts = storage.settlementReceipts.load();
            val previous = receipts.get(gameId);
            if (previous.valid) {
                assert (msg.queryId >= previous.settlementId) throw PrizeBankErrors.InvalidRequest;
                if (msg.queryId == previous.settlementId) {
                    assert (
                        msg.amountRaw == previous.amountRaw
                    ) throw PrizeBankErrors.InvalidRequest;
                    // Idempotent duplicate: principal was already accounted.
                    // Reserve the pre-message balance so duplicate principal is
                    // carried back with the repeated ACK.
                    reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
                    sendBankSettlementAck(in.senderAddress, msg.queryId, msg.amountRaw, msg.delivery);
                    return;
                }
            }
            assert (
                storage.accountedAssetsRaw + msg.amountRaw < (1 << 128)
            ) throw PrizeBankErrors.InvalidAmount;
            reserveGramsOnBalance(
                preMessageBalance + msg.amountRaw,
                RESERVE_MODE_EXACT_AMOUNT,
            );
            storage.accountedAssetsRaw += msg.amountRaw;
            receipts.set(gameId, msg.queryId, msg.amountRaw as uint128);
            storage.settlementReceipts = receipts.toCell();
            storage.save();
            sendBankSettlementAck(in.senderAddress, msg.queryId, msg.amountRaw, msg.delivery);
        }
        RetryNativeSettlementAck => {
            val storage = PrizeBankStorage.load();
            val config = storage.config.load();
            val gameId = prizeGameSetId(config.games, in.senderAddress);
            assert (gameId >= 0) throw PrizeBankErrors.Unauthorized;
            assert (
                msg.lane == NATIVE_SETTLEMENT_LANE_BANK &&
                in.valueCoins >= prizeBankOperationalReserve(config)
            ) throw PrizeBankErrors.InsufficientAttachedValue;
            val receipt = storage.settlementReceipts.load().get(gameId);
            assert (
                receipt.valid && receipt.settlementId == msg.settlementId
            ) throw PrizeBankErrors.InvalidRequest;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw PrizeBankErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            sendBankSettlementAck(in.senderAddress, receipt.settlementId, receipt.amountRaw, msg.delivery);
        }
        JettonTransferNotification => {
            var storage = PrizeBankStorage.load();
            val config = storage.config.load();
            val prizeWallet = derivedPrizeWalletAddress(config);
            assert (in.senderAddress == prizeWallet) throw PrizeBankErrors.Unauthorized;
            assert (msg.sender != null) throw PrizeBankErrors.InvalidRequest;
            val owner = msg.sender!;
            assert (
                msg.amountRaw > 0 && storage.nextRedemptionId < (1 << 64) - 1
            ) throw PrizeBankErrors.InvalidRequest;
            assert (
                in.valueCoins >=
                prizeBankOperationalReserve(config) + prizeBankWalletMessageValue(config)
            ) throw PrizeBankErrors.InsufficientAttachedValue;

            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw PrizeBankErrors.UnsafeBalance;
            storage.nextRedemptionId += 1;
            val redemptionId = storage.nextRedemptionId;
            val operationalReserve = prizeBankOperationalReserve(config);
            val freeLiquidity = preMessageBalance > operationalReserve
                ? preMessageBalance - operationalReserve
                : 0 as coins;

            if (freeLiquidity < msg.amountRaw) {
                reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
                storage.returnedRedemptionCount += 1;
                storage.save();
                sendJettonReturn(config, redemptionId, owner, msg.amountRaw);
                // Return only this caller's unreserved inbound change. The
                // entire pre-message Bank balance was reserved above.
                refundUnreservedValue(owner);
                return;
            }

            reserveGramsOnBalance(
                preMessageBalance - msg.amountRaw,
                RESERVE_MODE_EXACT_AMOUNT,
            );

            storage.accountedAssetsRaw = storage.accountedAssetsRaw >= msg.amountRaw
                ? storage.accountedAssetsRaw - msg.amountRaw
                : 0;
            storage.totalPaidRaw += msg.amountRaw;
            storage.paidRedemptionCount += 1;
            storage.save();

            val payout = createMessage({
                bounce: BounceMode.NoBounce,
                value: msg.amountRaw,
                dest: owner,
                body: NativePayout {
                    redemptionId,
                    clientRequestId: msg.queryId,
                    owner,
                    amountRaw: msg.amountRaw,
                },
            });
            payout.send(SEND_MODE_PAY_FEES_SEPARATELY);
            // Burn failure identity still comes from the Bank-owned wallet;
            // its response destination only controls successful burn excesses.
            sendJettonBurn(config, redemptionId, msg.amountRaw, owner);
            refundUnreservedValue(owner);
        }
        JettonExcesses => {
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw PrizeBankErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            // Burn excesses comes from the master; return excesses comes from the
            // recipient wallet. Since TEP-74 carries only query_id, this message is
            // deliberately a state-free gas refund and is safe from any sender.
            refundUnreservedValueToJettonWallet(in.senderAddress);
        }
        JettonRejectedNotificationReturnFailed => {
            var storage = PrizeBankStorage.load();
            val config = storage.config.load();
            assert (
                in.senderAddress == derivedPrizeWalletAddress(config)
            ) throw PrizeBankErrors.Unauthorized;
            assert (
                msg.amountRaw > 0 && storage.nextRedemptionId < (1 << 64) - 1
            ) throw PrizeBankErrors.InvalidRequest;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw PrizeBankErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            // This credit was rejected before acceptance. Its client query ID
            // can be zero, reused, or equal to a paid/returned Bank ID.
            storage.nextRedemptionId += 1;
            storage.returnedRedemptionCount += 1;
            storage.returnBounceCount += 1;
            storage.save();
            activateRetryVoucher(
                config,
                JETTON_RETRY_RETURN,
                storage.nextRedemptionId,
                msg.owner,
                msg.amountRaw,
            );
        }
        JettonWalletOperationFailed => {
            var storage = PrizeBankStorage.load();
            val config = storage.config.load();
            assert (
                in.senderAddress == derivedPrizeWalletAddress(config)
            ) throw PrizeBankErrors.Unauthorized;
            assert (
                (msg.kind == JETTON_RETRY_BURN || msg.kind == JETTON_RETRY_RETURN) &&
                msg.queryId > 0 &&
                msg.amountRaw > 0 &&
                (msg.kind == JETTON_RETRY_RETURN || msg.owner == contract.getAddress())
            ) throw PrizeBankErrors.InvalidRequest;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw PrizeBankErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            if (msg.kind == JETTON_RETRY_BURN) {
                storage.burnBounceCount += 1;
            } else {
                storage.returnBounceCount += 1;
            }
            storage.save();
            activateRetryVoucher(
                config,
                msg.kind,
                msg.queryId,
                msg.owner,
                msg.amountRaw,
            );
        }
        AuthorizedJettonRetry => {
            var storage = PrizeBankStorage.load();
            val config = storage.config.load();
            assert (msg.requestId > 0 && msg.amountRaw > 0) throw PrizeBankErrors.InvalidRequest;
            assert (
                msg.kind == JETTON_RETRY_BURN || msg.kind == JETTON_RETRY_RETURN
            ) throw PrizeBankErrors.InvalidRequest;
            val expectedVoucher = retryVoucherAddress(
                config,
                msg.kind,
                msg.requestId,
                msg.owner,
                msg.amountRaw,
            );
            assert (in.senderAddress == expectedVoucher) throw PrizeBankErrors.Unauthorized;
            assert (
                in.valueCoins >=
                prizeBankOperationalReserve(config) + prizeBankWalletMessageValue(config)
            ) throw PrizeBankErrors.InsufficientAttachedValue;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw PrizeBankErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            if (msg.kind == JETTON_RETRY_BURN) {
                assert (msg.owner == contract.getAddress()) throw PrizeBankErrors.InvalidRequest;
                storage.burnRetryCount += 1;
                storage.save();
                // Existing burn capability has Bank as owner and carries no
                // authenticated user/payer refund address. Preserve its route.
                sendJettonBurn(config, msg.requestId, msg.amountRaw, contract.getAddress());
            } else {
                storage.returnRetryCount += 1;
                storage.save();
                sendJettonReturn(config, msg.requestId, msg.owner, msg.amountRaw);
            }
            refundUnreservedValue(in.senderAddress);
        }
        else => {
            assert (in.body.isEmpty()) throw 0xFFFF;
        }
    }
}

fun onBouncedMessage(in: InMessageBounced) {
    var storage = PrizeBankStorage.load();
    val config = storage.config.load();
    if (in.senderAddress != derivedPrizeWalletAddress(config)) {
        return;
    }
    val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
    if (preMessageBalance < 0) {
        return;
    }
    reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
    val rich = RichBounceBody.fromSlice(in.bouncedBody);
    val opcode = rich.originalBody.beginParse().preloadUint(32);
    if (opcode == 0x595F07BC) {
        val burn = JettonBurn.fromCell(rich.originalBody);
        storage.burnBounceCount += 1;
        storage.save();
        activateRetryVoucher(
            config,
            JETTON_RETRY_BURN,
            burn.queryId,
            contract.getAddress(),
            burn.amountRaw,
        );
    } else if (opcode == 0x0F8A7EA5) {
        val transfer = JettonTransfer.fromCell(rich.originalBody);
        storage.returnBounceCount += 1;
        storage.save();
        activateRetryVoucher(
            config,
            JETTON_RETRY_RETURN,
            transfer.queryId,
            transfer.destination,
            transfer.amountRaw,
        );
    }
}

get fun accountedAssetsRaw(): int {
    return PrizeBankStorage.load().accountedAssetsRaw;
}

get fun totalPaidRaw(): int {
    return PrizeBankStorage.load().totalPaidRaw;
}

get fun nextRedemptionId(): int {
    return PrizeBankStorage.load().nextRedemptionId;
}

get fun freeLiquidityRaw(): int {
    val storage = PrizeBankStorage.load();
    val balance = contract.getOriginalBalance();
    val reserve = prizeBankOperationalReserve(storage.config.load());
    return balance > reserve ? balance - reserve : 0;
}

get fun paidRedemptionCount(): int {
    return PrizeBankStorage.load().paidRedemptionCount;
}

get fun returnedRedemptionCount(): int {
    return PrizeBankStorage.load().returnedRedemptionCount;
}

get fun burnRetryCount(): int {
    return PrizeBankStorage.load().burnRetryCount;
}

get fun returnRetryCount(): int {
    return PrizeBankStorage.load().returnRetryCount;
}

get fun burnBounceCount(): int {
    return PrizeBankStorage.load().burnBounceCount;
}

get fun returnBounceCount(): int {
    return PrizeBankStorage.load().returnBounceCount;
}

get fun prizeWalletAddress(): address {
    val config = PrizeBankStorage.load().config.load();
    return derivedPrizeWalletAddress(config);
}

get fun retryVoucherAddressFor(
    kind: uint1,
    requestId: uint64,
    owner: address,
    amountRaw: uint128,
): address {
    val config = PrizeBankStorage.load().config.load();
    return retryVoucherAddress(config, kind, requestId, owner, amountRaw);
}
