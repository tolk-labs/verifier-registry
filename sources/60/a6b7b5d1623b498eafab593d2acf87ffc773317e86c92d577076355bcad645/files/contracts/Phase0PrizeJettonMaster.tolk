tolk 1.4.2

import "@stdlib/gas-payments"
import "lib/accumulators"
import "lib/game_set"
import "lib/jetton21_wallet"
import "lib/jetton_messages"
import "lib/prize_mint_messages"
import "lib/protocol_gas"

contract Phase0PrizeJettonMaster {
    author: "TON Lottery contributors"
    version: "2.1.0-phase0"
    description: "Immutable seven-Game przGRAM master with a Jetton 2.1 wallet"
    storage: PrizeJettonMasterStorage
    incomingMessages: AllowedPrizeJettonMasterMessage
}

enum PrizeJettonMasterErrors {
    Unauthorized = 2600
    InvalidRequest = 2601
    InvalidProof = 2602
    InsufficientAttachedValue = 2603
    UnsafeBalance = 2604
    SupplyUnderflow = 2605
    InvalidDeliveryContext = 2606
}

struct PrizeJettonMasterStorage {
    games: Cell<PrizeGameSet>
    walletCode: cell
    retryVoucherCode: cell
    metadata: cell
    mintedRoot: uint256
    totalSupplyRaw: uint128
    minimumGasBudgetRaw: coins
    walletMessageValueRaw: coins
    mintBounceCount: uint32
    mintRetryCount: uint32
}

struct PrizeJettonDataReply {
    totalSupply: int
    mintable: bool
    adminAddress: address?
    jettonContent: cell
    jettonWalletCode: cell
}

type AllowedPrizeJettonMasterMessage =
    | IssuePrizeTokens
    | AuthorizedPrizeMintRetry
    | JettonBurnNotification
    | JettonRequestWalletAddress
    | JettonTopUp

const PRIZE_MASTER_PROCESS_GAS_UNITS = 700000
const PRIZE_WALLET_DELIVERY_GAS_UNITS = 300000

fun prizeWalletDeliveryValue(storage: PrizeJettonMasterStorage): coins {
    val indexed = protocolDynamicBudget(
        storage.walletMessageValueRaw,
        PRIZE_WALLET_DELIVERY_GAS_UNITS,
        3,
    );
    val transferMinimum = jetton21MinimalTransferAmount(
        0,
        calculateForwardFee(
            JETTON21_WORKCHAIN,
            PROTOCOL_MESSAGE_BITS_UPPER_BOUND,
            PROTOCOL_MESSAGE_CELLS_UPPER_BOUND,
        ),
    );
    return (indexed > transferMinimum ? indexed : transferMinimum) as coins;
}

fun PrizeJettonMasterStorage.load(): PrizeJettonMasterStorage {
    return PrizeJettonMasterStorage.fromCell(contract.getData());
}

fun PrizeJettonMasterStorage.save(self) {
    contract.setData(self.toCell());
}

fun prizeMasterGameAddress(gamesCell: Cell<PrizeGameSet>, gameId: int): address {
    return prizeGameAddress(gamesCell, gameId, PrizeJettonMasterErrors.InvalidRequest);
}

fun prizeMintKey(gameId: int, claimId: int): int {
    return (gameId << 96) | claimId;
}

fun prizeMintTransportQueryId(claimId: int): uint64 {
    return (claimId & ((1 << 64) - 1)) as uint64;
}

fun prizeMintedLeafHash(
    gameId: int,
    claimId: int,
    recipient: address,
    amountRaw: int,
): uint256 {
    val (recipientWorkchain, recipientHash) = recipient.getWorkchainAndHash();
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f5052495a455f4d494e545f495353554544".hexToSlice(),
        )
        .storeUint(1, 8)
        .storeUint(gameId, 8)
        .storeUint(claimId, 96)
        .storeInt(recipientWorkchain, 8)
        .storeUint(recipientHash, 256)
        .storeUint(amountRaw, 128)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun prizeMintDeliveryPayload(
    gameId: uint3,
    claimId: uint96,
    recipient: address,
    amountRaw: int,
): slice {
    return beginCell()
        .storeBool(true)
        .storeRef(
            PrizeMintDeliveryContext { gameId, claimId, recipient, amountRaw }.toCell(),
        )
        .endCell()
        .beginParse();
}

fun parsePrizeMintDeliveryContext(payload: slice): PrizeMintDeliveryContext {
    var tail = payload;
    assert (
        tail.remainingBitsCount() == 1 && tail.remainingRefsCount() == 1
    ) throw PrizeJettonMasterErrors.InvalidDeliveryContext;
    assert (tail.loadBool()) throw PrizeJettonMasterErrors.InvalidDeliveryContext;
    val context = PrizeMintDeliveryContext.fromCell(tail.loadRef());
    tail.assertEnd();
    return context;
}

fun mintRetryVoucherState(
    storage: PrizeJettonMasterStorage,
    gameId: uint3,
    claimId: uint96,
    recipient: address,
    amountRaw: int,
): ContractState {
    return ContractState {
        code: storage.retryVoucherCode,
        data: PrizeMintRetryVoucherStorage {
            masterAddress: contract.getAddress(),
            gameId,
            claimId,
            recipient,
            amountRaw: amountRaw as uint128,
            active: false,
        }.toCell(),
    };
}

fun mintRetryVoucherAddress(
    storage: PrizeJettonMasterStorage,
    gameId: uint3,
    claimId: uint96,
    recipient: address,
    amountRaw: int,
): address {
    return AutoDeployAddress {
        workchain: contract.getAddress().getWorkchain(),
        stateInit: mintRetryVoucherState(storage, gameId, claimId, recipient, amountRaw),
    }.calculateAddress();
}

fun activateMintRetryVoucher(
    storage: PrizeJettonMasterStorage,
    gameId: uint3,
    claimId: uint96,
    recipient: address,
    amountRaw: int,
): void {
    val activation = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        value: 0,
        dest: AutoDeployAddress {
            workchain: contract.getAddress().getWorkchain(),
            stateInit: mintRetryVoucherState(storage, gameId, claimId, recipient, amountRaw),
        },
        body: ActivatePrizeMintRetry { queryId: prizeMintTransportQueryId(claimId) },
    });
    activation.send(SEND_MODE_CARRY_ALL_BALANCE);
}

fun sendPrizeMintDelivery(
    storage: PrizeJettonMasterStorage,
    gameId: uint3,
    claimId: uint96,
    recipient: address,
    amountRaw: int,
): void {
    val delivery = createMessage({
        bounce: BounceMode.RichBounce,
        value: prizeWalletDeliveryValue(storage),
        dest: jetton21WalletDeployment(recipient, contract.getAddress(), storage.walletCode),
        body: JettonInternalTransfer {
            queryId: prizeMintTransportQueryId(claimId),
            amountRaw,
            sender: null,
            responseDestination: recipient,
            forwardTonAmountRaw: 0,
            forwardPayload: prizeMintDeliveryPayload(
                gameId,
                claimId,
                recipient,
                amountRaw,
            ),
        },
    });
    delivery.send(SEND_MODE_PAY_FEES_SEPARATELY);
}

fun sendPrizeMintAck(
    destination: address,
    gameId: uint3,
    claimId: uint96,
    recipient: address,
    amountRaw: int,
    duplicate: bool,
): void {
    val ack = createMessage({
        bounce: BounceMode.NoBounce,
        value: 0,
        dest: destination,
        body: PrizeMintAccepted { claimId, gameId, recipient, amountRaw, duplicate },
    });
    ack.send(SEND_MODE_CARRY_ALL_BALANCE);
}

fun assertMintedProof(
    storage: PrizeJettonMasterStorage,
    gameId: int,
    claimId: int,
    recipient: address,
    amountRaw: int,
    proof: cell,
): void {
    assert (
        accumulatorRootFromProof(
            TREE_PRIZE_MINT,
            PRIZE_MINT_DEPTH,
            prizeMintedLeafHash(gameId, claimId, recipient, amountRaw),
            prizeMintKey(gameId, claimId),
            proof,
        ) ==
        storage.mintedRoot
    ) throw PrizeJettonMasterErrors.InvalidProof;
}

fun onInternalMessage(in: InMessage) {
    val msg = lazy AllowedPrizeJettonMasterMessage.fromSlice(in.body);
    match (msg) {
        IssuePrizeTokens => {
            var storage = PrizeJettonMasterStorage.load();
            assert (msg.gameId < 7) throw PrizeJettonMasterErrors.InvalidRequest;
            assert (
                in.senderAddress == prizeMasterGameAddress(storage.games, msg.gameId)
            ) throw PrizeJettonMasterErrors.Unauthorized;
            assert (
                msg.amountRaw > 0 && msg.recipient.getWorkchain() == JETTON21_WORKCHAIN
            ) throw PrizeJettonMasterErrors.InvalidRequest;
            assert (
                in.valueCoins >=
                protocolCallerBudget(
                    storage.minimumGasBudgetRaw,
                    PRIZE_MASTER_PROCESS_GAS_UNITS,
                ) +
                prizeWalletDeliveryValue(storage)
            ) throw PrizeJettonMasterErrors.InsufficientAttachedValue;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw PrizeJettonMasterErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);

            val key = prizeMintKey(msg.gameId, msg.claimId);
            val mintedLeaf = prizeMintedLeafHash(
                msg.gameId,
                msg.claimId,
                msg.recipient,
                msg.amountRaw,
            );
            if (
                accumulatorRootFromProof(
                    TREE_PRIZE_MINT,
                    PRIZE_MINT_DEPTH,
                    mintedLeaf,
                    key,
                    msg.mintProof,
                ) ==
                storage.mintedRoot
            ) {
                sendPrizeMintAck(
                    in.senderAddress,
                    msg.gameId,
                    msg.claimId,
                    msg.recipient,
                    msg.amountRaw,
                    true,
                );
                return;
            }

            val (oldRoot, newRoot) = accumulatorUpdateRootsFromProof(
                TREE_PRIZE_MINT,
                PRIZE_MINT_DEPTH,
                prizeMintEmptyLeafHash(),
                mintedLeaf,
                key,
                msg.mintProof,
            );
            assert (oldRoot == storage.mintedRoot) throw PrizeJettonMasterErrors.InvalidProof;
            storage.mintedRoot = newRoot;
            storage.totalSupplyRaw += msg.amountRaw;
            storage.save();
            sendPrizeMintDelivery(
                storage,
                msg.gameId,
                msg.claimId,
                msg.recipient,
                msg.amountRaw,
            );
            sendPrizeMintAck(
                in.senderAddress,
                msg.gameId,
                msg.claimId,
                msg.recipient,
                msg.amountRaw,
                false,
            );
        }
        AuthorizedPrizeMintRetry => {
            var storage = PrizeJettonMasterStorage.load();
            assert (msg.gameId < 7) throw PrizeJettonMasterErrors.InvalidRequest;
            assert (
                in.senderAddress ==
                mintRetryVoucherAddress(
                    storage,
                    msg.gameId,
                    msg.claimId,
                    msg.recipient,
                    msg.amountRaw,
                )
            ) throw PrizeJettonMasterErrors.Unauthorized;
            assert (
                in.valueCoins >=
                protocolCallerBudget(
                    storage.minimumGasBudgetRaw,
                    PRIZE_MASTER_PROCESS_GAS_UNITS,
                ) +
                prizeWalletDeliveryValue(storage)
            ) throw PrizeJettonMasterErrors.InsufficientAttachedValue;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw PrizeJettonMasterErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            assertMintedProof(
                storage,
                msg.gameId,
                msg.claimId,
                msg.recipient,
                msg.amountRaw,
                msg.mintProof,
            );
            storage.totalSupplyRaw += msg.amountRaw;
            storage.mintRetryCount += 1;
            storage.save();
            sendPrizeMintDelivery(
                storage,
                msg.gameId,
                msg.claimId,
                msg.recipient,
                msg.amountRaw,
            );
        }
        JettonBurnNotification => {
            var storage = PrizeJettonMasterStorage.load();
            assert (
                in.senderAddress ==
                jetton21WalletAddress(
                    msg.sender,
                    contract.getAddress(),
                    storage.walletCode,
                )
            ) throw PrizeJettonMasterErrors.Unauthorized;
            assert (
                storage.totalSupplyRaw >= msg.amountRaw
            ) throw PrizeJettonMasterErrors.SupplyUnderflow;
            storage.totalSupplyRaw -= msg.amountRaw;
            storage.save();
            if (msg.responseDestination != null) {
                val excesses = createMessage({
                    bounce: BounceMode.NoBounce,
                    value: 0,
                    dest: msg.responseDestination!,
                    body: JettonExcesses { queryId: msg.queryId },
                });
                excesses.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
            }
        }
        JettonRequestWalletAddress => {
            val storage = PrizeJettonMasterStorage.load();
            val wallet = msg.owner.getWorkchain() == JETTON21_WORKCHAIN
                ? jetton21WalletAddress(msg.owner, contract.getAddress(), storage.walletCode)
                : null;
            val owner = msg.includeOwner ? msg.owner.toCell() : null;
            val response = createMessage({
                bounce: BounceMode.NoBounce,
                value: 0,
                dest: in.senderAddress,
                body: JettonWalletAddressResponse {
                    queryId: msg.queryId,
                    wallet,
                    owner,
                },
            });
            response.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }
        JettonTopUp => {
            // Permissionless GRAM top-up; no withdrawal path exists.
        }
        else => {
            assert (in.body.isEmpty()) throw 0xFFFF;
        }
    }
}

fun onBouncedMessage(in: InMessageBounced) {
    if (in.bouncedBody.preloadUint(32) != 0xFFFFFFFE) {
        return;
    }
    val rich = RichBounceBody.fromSlice(in.bouncedBody);
    val transfer = JettonInternalTransfer.fromCell(rich.originalBody);
    val context = parsePrizeMintDeliveryContext(transfer.forwardPayload);
    var storage = PrizeJettonMasterStorage.load();
    if (
        in.senderAddress !=
        jetton21WalletAddress(
            context.recipient,
            contract.getAddress(),
            storage.walletCode,
        ) ||
        transfer.queryId != prizeMintTransportQueryId(context.claimId) ||
        transfer.amountRaw != context.amountRaw
    ) {
        return;
    }
    val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
    if (preMessageBalance < 0) {
        return;
    }
    reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
    if (storage.totalSupplyRaw < context.amountRaw) {
        return;
    }
    storage.totalSupplyRaw -= context.amountRaw;
    storage.mintBounceCount += 1;
    storage.save();
    activateMintRetryVoucher(
        storage,
        context.gameId,
        context.claimId,
        context.recipient,
        context.amountRaw,
    );
}

get fun get_jetton_data(): PrizeJettonDataReply {
    val storage = PrizeJettonMasterStorage.load();
    return PrizeJettonDataReply {
        totalSupply: storage.totalSupplyRaw,
        mintable: true,
        adminAddress: null,
        jettonContent: storage.metadata,
        jettonWalletCode: storage.walletCode,
    };
}

get fun get_wallet_address(owner: address): address {
    val storage = PrizeJettonMasterStorage.load();
    return jetton21WalletAddress(owner, contract.getAddress(), storage.walletCode);
}

get fun mintedRoot(): int {
    return PrizeJettonMasterStorage.load().mintedRoot;
}

get fun mintBounceCount(): int {
    return PrizeJettonMasterStorage.load().mintBounceCount;
}

get fun mintRetryCount(): int {
    return PrizeJettonMasterStorage.load().mintRetryCount;
}

get fun mintRetryVoucherAddressFor(
    gameId: uint3,
    claimId: uint96,
    recipient: address,
    amountRaw: uint128,
): address {
    return mintRetryVoucherAddress(
        PrizeJettonMasterStorage.load(),
        gameId,
        claimId,
        recipient,
        amountRaw,
    );
}
