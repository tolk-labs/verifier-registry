tolk 1.4.2

import "@stdlib/gas-payments"
import "lib/accumulators"
import "lib/game_set"
import "lib/keeper_reward_messages"
import "lib/native_settlement_messages"
import "lib/native_settlement_receipts"
import "lib/protocol_gas"

contract Phase0KeeperReserve {
    author: "TON Lottery contributors"
    version: "0.1.0"
    description: "Phase 0 native-GRAM reserve with fee-indexed exactly-once keeper rewards"
    storage: KeeperReserveStorage
    incomingMessages: AllowedKeeperReserveMessage
}

enum KeeperReserveErrors {
    Unauthorized = 2800
    InvalidAmount = 2801
    InsufficientAttachedValue = 2802
    UnsafeBalance = 2803
    InvalidRewardEvent = 2804
    InvalidRewardAction = 2805
    InvalidRewardPolicy = 2806
    InsufficientRewardAssets = 2807
    NoSurplus = 2808
}

const KEEPER_REWARD_BPS_DENOMINATOR = 10000
const KEEPER_REWARD_MAX_BONUS_BPS = 10000
const KEEPER_REWARD_MAX_GAS_UNITS = 1000000
const KEEPER_REWARD_MAX_MINIMUM_PROFIT_RAW = 1000000000
const KEEPER_REWARD_MAX_MESSAGE_BITS = 65535
const KEEPER_REWARD_MAX_MESSAGE_CELLS = 255
const KEEPER_REWARD_MAX_MESSAGE_HOPS = 8
const KEEPER_REWARD_MAX_COVERAGE_DAYS = 365

/// Gas quantities, not GRAM amounts, are immutable. Network governance can
/// change fee prices without making keeper work loss-making. Every quantity is
/// bounded before it reaches a fee opcode.
struct KeeperRewardPolicy {
    coverageDays: uint16
    bonusBps: uint16
    minimumProfitRaw: coins
    minimumProfitGasUnits: uint32
    walletRoundTripGasUnits: uint32
    reserveProcessingGasUnits: uint32
    messageBitsUpperBound: uint16
    messageCellsUpperBound: uint8
    messageHopsUpperBound: uint8
    sealGasUnits: uint32
    finalizeGasUnits: uint32
    jackpotHitGasUnits: uint32
    repriceRetryGasUnits: uint32
    notificationRetryGasUnits: uint32
    timeoutFallbackGasUnits: uint32
    idleRepriceGasUnits: uint32
    settleGasUnits: uint32
    cancelGasUnits: uint32
    openEmptyGasUnits: uint32
    challengeGasUnits: uint32
}

struct KeeperReserveStorage {
    games: Cell<PrizeGameSet>
    treasuryAddress: address
    minimumGasBudgetRaw: coins
    rewardPolicy: Cell<KeeperRewardPolicy>
    depositCount: uint64
    rewardAccounting: Cell<KeeperRewardAccounting>
    settlementReceipts: Cell<NativeSettlementReceipts>
}

struct KeeperRewardAccounting {
    claimedRewardRoot: uint256
    paidRewardCount: uint64
    totalRewardsPaidRaw: uint128
}

fun KeeperReserveStorage.load(): KeeperReserveStorage {
    return KeeperReserveStorage.fromCell(contract.getData());
}

fun KeeperReserveStorage.save(self) {
    contract.setData(self.toCell());
}

/// The claimed tree is shared by seven Games whose local event counters all
/// start at zero. Prefixing the local event id with the immutable Game slot
/// gives every entitlement a distinct, fixed-depth namespace.
fun keeperRewardClaimKey(games: Cell<PrizeGameSet>, gameAddress: address, eventId: int): int {
    val gameId = prizeGameSetId(games, gameAddress);
    assert (
        gameId >= 0 && eventId >= 0 && eventId < (1 << 64)
    ) throw KeeperReserveErrors.Unauthorized;
    return (gameId << 64) | eventId;
}

type AllowedKeeperReserveMessage =
    | ReserveDeposit
    | RetryNativeSettlementAck
    | GrantKeeperReward
    | SweepKeeperSurplus

fun KeeperRewardPolicy.actionGasUnits(self, action: int): int {
    if (action == KEEPER_ACTION_SEAL) {
        return self.sealGasUnits;
    }
    if (action == KEEPER_ACTION_FINALIZE) {
        return self.finalizeGasUnits;
    }
    if (action == KEEPER_ACTION_JACKPOT_HIT) {
        return self.jackpotHitGasUnits;
    }
    if (action == KEEPER_ACTION_REPRICE_RETRY) {
        return self.repriceRetryGasUnits;
    }
    if (action == KEEPER_ACTION_NOTIFICATION_RETRY) {
        return self.notificationRetryGasUnits;
    }
    if (action == KEEPER_ACTION_TIMEOUT_FALLBACK) {
        return self.timeoutFallbackGasUnits;
    }
    if (action == KEEPER_ACTION_IDLE_REPRICE) { return self.idleRepriceGasUnits; }
    if (action == KEEPER_ACTION_SETTLE) { return self.settleGasUnits; }
    if (action == KEEPER_ACTION_CANCEL) { return self.cancelGasUnits; }
    if (action == KEEPER_ACTION_OPEN_EMPTY) { return self.openEmptyGasUnits; }
    assert (action == KEEPER_ACTION_CHALLENGE) throw KeeperReserveErrors.InvalidRewardAction;
    return self.challengeGasUnits;
}

fun keeperOperationalReserve(storage: KeeperReserveStorage): coins {
    return protocolDynamicBudget(storage.minimumGasBudgetRaw,
        PROTOCOL_KEEPER_GRANT_GAS_UNITS, PROTOCOL_KEEPER_GRANT_MESSAGE_HOPS);
}

fun KeeperRewardPolicy.validate(self): void {
    assert (
        self.coverageDays > 0 && self.coverageDays <= KEEPER_REWARD_MAX_COVERAGE_DAYS &&
        self.bonusBps > 0 &&
        self.bonusBps <= KEEPER_REWARD_MAX_BONUS_BPS &&
        self.minimumProfitRaw > 0 &&
        self.minimumProfitRaw <= KEEPER_REWARD_MAX_MINIMUM_PROFIT_RAW &&
        self.minimumProfitGasUnits > 0 &&
        self.minimumProfitGasUnits <= KEEPER_REWARD_MAX_GAS_UNITS &&
        self.walletRoundTripGasUnits > 0 &&
        self.walletRoundTripGasUnits <= KEEPER_REWARD_MAX_GAS_UNITS &&
        self.reserveProcessingGasUnits > 0 &&
        self.reserveProcessingGasUnits <= KEEPER_REWARD_MAX_GAS_UNITS &&
        self.messageBitsUpperBound > 0 &&
        self.messageBitsUpperBound <= KEEPER_REWARD_MAX_MESSAGE_BITS &&
        self.messageCellsUpperBound > 0 &&
        self.messageCellsUpperBound <= KEEPER_REWARD_MAX_MESSAGE_CELLS &&
        self.messageHopsUpperBound > 0 &&
        self.messageHopsUpperBound <= KEEPER_REWARD_MAX_MESSAGE_HOPS
    ) throw KeeperReserveErrors.InvalidRewardPolicy;
    var action = 0;
    while (action < KEEPER_ACTION_COUNT) {
        val actionGasUnits = self.actionGasUnits(action);
        assert (
            actionGasUnits > 0 && actionGasUnits <= KEEPER_REWARD_MAX_GAS_UNITS
        ) throw KeeperReserveErrors.InvalidRewardPolicy;
        action += 1;
    }
}

fun quoteKeeperRewardParts(
    policy: KeeperRewardPolicy,
    action: int,
): (coins, coins, coins) {
    policy.validate();
    val totalGasUnits = policy.actionGasUnits(action) + policy.walletRoundTripGasUnits +
        policy.reserveProcessingGasUnits;
    assert (
        totalGasUnits > 0 && totalGasUnits <= 3 * KEEPER_REWARD_MAX_GAS_UNITS
    ) throw KeeperReserveErrors.InvalidRewardPolicy;
    val gasCost = calculateGasFee(0, totalGasUnits);
    val forwardingCost = calculateForwardFee(
        0,
        policy.messageBitsUpperBound,
        policy.messageCellsUpperBound,
    ) *
        policy.messageHopsUpperBound;
    val reimbursableCost = gasCost + forwardingCost;
    val percentageBonus = ((reimbursableCost * policy.bonusBps + KEEPER_REWARD_BPS_DENOMINATOR -
        1) /
        KEEPER_REWARD_BPS_DENOMINATOR) as coins;
    val minimumGasBonus = calculateGasFee(0, policy.minimumProfitGasUnits);
    val indexedBonus = percentageBonus >= minimumGasBonus ? percentageBonus : minimumGasBonus;
    val bonus = indexedBonus >= policy.minimumProfitRaw ? indexedBonus : policy.minimumProfitRaw;
    val reward = reimbursableCost + bonus;
    assert (
        reward > reimbursableCost && reward < (1 << 128)
    ) throw KeeperReserveErrors.InvalidRewardPolicy;
    return (reimbursableCost, bonus, reward);
}

fun quoteKeeperReward(policy: KeeperRewardPolicy, action: int): int {
    val (_, _, reward) = quoteKeeperRewardParts(policy, action);
    return reward;
}

fun quoteKeeperTarget(policy: KeeperRewardPolicy): int {
    policy.validate();
    var action = 0;
    var oneDay = 0;
    while (action < KEEPER_ACTION_COUNT) {
        oneDay += quoteKeeperReward(policy, action);
        action += 1;
    }
    val target = oneDay * policy.coverageDays;
    assert (target > 0 && target < (1 << 128)) throw KeeperReserveErrors.InvalidRewardPolicy;
    return target;
}

fun sendTreasurySurplus(treasuryAddress: address, surplusRaw: coins): void {
    val profit = createMessage({
        bounce: BounceMode.NoBounce,
        value: surplusRaw,
        dest: treasuryAddress,
    });
    profit.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun sendReserveSettlementAck(
    destination: address,
    settlementId: uint64,
    amountRaw: int,
    delivery: Cell<NativeSettlementDelivery>?,
): void {
    val ack = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        value: 0,
        dest: destination,
        body: NativeSettlementAck {
            settlementId,
            lane: NATIVE_SETTLEMENT_LANE_RESERVE,
            amountRaw,
            delivery,
        },
    });
    // SAFETY: callers reserve all protected pre-message assets; mode 128
    // returns only the authenticated settlement delivery/retry budget.
    ack.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun onInternalMessage(in: InMessage) {
    val msg = lazy AllowedKeeperReserveMessage.fromSlice(in.body);
    match (msg) {
        ReserveDeposit => {
            var storage = KeeperReserveStorage.load();
            val gameId = prizeGameSetId(storage.games, in.senderAddress);
            assert (gameId >= 0) throw KeeperReserveErrors.Unauthorized;
            assert (msg.amountRaw > 0) throw KeeperReserveErrors.InvalidAmount;
            assert (
                in.valueCoins >= msg.amountRaw + keeperOperationalReserve(storage)
            ) throw KeeperReserveErrors.InsufficientAttachedValue;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw KeeperReserveErrors.UnsafeBalance;
            var receipts = storage.settlementReceipts.load();
            val previous = receipts.get(gameId);
            if (previous.valid) {
                assert (
                    msg.settlementId >= previous.settlementId
                ) throw KeeperReserveErrors.InvalidAmount;
                if (msg.settlementId == previous.settlementId) {
                    assert (
                        msg.amountRaw == previous.amountRaw
                    ) throw KeeperReserveErrors.InvalidAmount;
                    reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
                    sendReserveSettlementAck(
                        in.senderAddress,
                        msg.settlementId,
                        msg.amountRaw,
                        msg.delivery,
                    );
                    return;
                }
            }
            val policy = storage.rewardPolicy.load();
            val postDepositBalance = preMessageBalance + msg.amountRaw;
            val targetBalance = keeperOperationalReserve(storage) + quoteKeeperTarget(policy);
            val surplusRaw = postDepositBalance > targetBalance
                ? postDepositBalance - targetBalance
                : 0 as coins;
            reserveGramsOnBalance(
                postDepositBalance - surplusRaw,
                RESERVE_MODE_EXACT_AMOUNT,
            );
            assert (storage.depositCount < (1 << 64) - 1) throw KeeperReserveErrors.InvalidAmount;
            storage.depositCount += 1;
            receipts.set(gameId, msg.settlementId, msg.amountRaw as uint128);
            storage.settlementReceipts = receipts.toCell();
            storage.save();
            if (surplusRaw > 0) {
                sendTreasurySurplus(storage.treasuryAddress, surplusRaw);
            }
            sendReserveSettlementAck(in.senderAddress, msg.settlementId, msg.amountRaw, msg.delivery);
        }
        RetryNativeSettlementAck => {
            val storage = KeeperReserveStorage.load();
            val gameId = prizeGameSetId(storage.games, in.senderAddress);
            assert (gameId >= 0) throw KeeperReserveErrors.Unauthorized;
            assert (
                msg.lane == NATIVE_SETTLEMENT_LANE_RESERVE &&
                in.valueCoins >= keeperOperationalReserve(storage)
            ) throw KeeperReserveErrors.InsufficientAttachedValue;
            val receipt = storage.settlementReceipts.load().get(gameId);
            assert (
                receipt.valid && receipt.settlementId == msg.settlementId
            ) throw KeeperReserveErrors.InvalidAmount;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw KeeperReserveErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            sendReserveSettlementAck(
                in.senderAddress,
                receipt.settlementId,
                receipt.amountRaw,
                msg.delivery,
            );
        }
        GrantKeeperReward => {
            var storage = KeeperReserveStorage.load();
            var accounting = storage.rewardAccounting.load();
            val claimedKey = keeperRewardClaimKey(
                storage.games,
                in.senderAddress,
                msg.event.load().eventId,
            );
            assert (
                in.valueCoins >= keeperOperationalReserve(storage)
            ) throw KeeperReserveErrors.InsufficientAttachedValue;
            val event = msg.event.load();
            assert (
                event.action < KEEPER_ACTION_COUNT
            ) throw KeeperReserveErrors.InvalidRewardAction;

            val rewardRaw = quoteKeeperReward(storage.rewardPolicy.load(), event.action);
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (
                preMessageBalance >= keeperOperationalReserve(storage) + rewardRaw
            ) throw KeeperReserveErrors.InsufficientRewardAssets;

            val claimedLeaf = keeperRewardClaimedLeafHash(in.senderAddress, event);
            val (verifiedClaimedRoot, updatedClaimedRoot) = accumulatorUpdateRootsFromProof(
                TREE_KEEPER_REWARD,
                68,
                keeperRewardEmptyLeafHash(),
                claimedLeaf,
                claimedKey,
                msg.claimedProof,
            );
            assert (
                verifiedClaimedRoot == accounting.claimedRewardRoot
            ) throw KeeperReserveErrors.InvalidRewardEvent;

            // Effects precede interactions. The sparse transition consumes this
            // exact authenticated event once, without imposing global FIFO.
            assert (
                accounting.paidRewardCount < (1 << 64) - 1 &&
                accounting.totalRewardsPaidRaw + rewardRaw <
                (1 << 128)
            ) throw KeeperReserveErrors.InvalidRewardEvent;
            accounting.claimedRewardRoot = updatedClaimedRoot;
            accounting.paidRewardCount += 1;
            accounting.totalRewardsPaidRaw += rewardRaw;
            storage.rewardAccounting = accounting.toCell();
            storage.save();
            reserveGramsOnBalance(
                preMessageBalance - rewardRaw,
                RESERVE_MODE_EXACT_AMOUNT,
            );

            val payout = createMessage({
                bounce: BounceMode.NoBounce,
                value: rewardRaw,
                dest: event.recipient,
            });
            payout.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            val ack = createMessage({
                bounce: BounceMode.NoBounce,
                value: 0,
                dest: msg.refundAddress,
                body: KeeperRewardAck {
                    eventId: event.eventId,
                    action: event.action,
                    recipient: event.recipient,
                    amountRaw: rewardRaw,
                },
            });
            // Only unused delivery budget returns to Game. The pre-message
            // balance funds the reward; the current message cannot self-fund it.
            ack.send(SEND_MODE_CARRY_ALL_BALANCE);
        }
        SweepKeeperSurplus => {
            val storage = KeeperReserveStorage.load();
            assert (
                in.valueCoins >= keeperOperationalReserve(storage)
            ) throw KeeperReserveErrors.InsufficientAttachedValue;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            val targetBalance = keeperOperationalReserve(storage) +
                quoteKeeperTarget(storage.rewardPolicy.load());
            assert (preMessageBalance > targetBalance) throw KeeperReserveErrors.NoSurplus;
            reserveGramsOnBalance(targetBalance, RESERVE_MODE_EXACT_AMOUNT);
            // Carrying the remaining balance makes the caller fund execution;
            // the immutable treasury receives all pre-existing surplus.
            val profit = createMessage({
                bounce: BounceMode.NoBounce,
                value: 0,
                dest: storage.treasuryAddress,
            });
            profit.send(SEND_MODE_CARRY_ALL_BALANCE);
        }
        else => {
            assert (in.body.isEmpty()) throw 0xFFFF;
        }
    }
}

fun onBouncedMessage(_in: InMessageBounced) {}

get fun depositCount(): int {
    return KeeperReserveStorage.load().depositCount;
}

get fun rewardTargetRaw(): int {
    return quoteKeeperTarget(KeeperReserveStorage.load().rewardPolicy.load());
}

get fun rewardBalanceRaw(): int {
    val storage = KeeperReserveStorage.load();
    val balance = contract.getOriginalBalance();
    val reserve = keeperOperationalReserve(storage);
    return balance > reserve ? balance - reserve : 0;
}

get fun rewardSurplusRaw(): int {
    val storage = KeeperReserveStorage.load();
    val balance = contract.getOriginalBalance();
    val targetBalance = keeperOperationalReserve(storage) +
        quoteKeeperTarget(storage.rewardPolicy.load());
    return balance > targetBalance ? balance - targetBalance : 0;
}

get fun treasuryAddress(): address {
    return KeeperReserveStorage.load().treasuryAddress;
}

get fun quoteRewardRaw(action: int): int {
    return quoteKeeperReward(KeeperReserveStorage.load().rewardPolicy.load(), action);
}

get fun quoteReimbursableCostRaw(action: int): int {
    val (cost, _, _) = quoteKeeperRewardParts(
        KeeperReserveStorage.load().rewardPolicy.load(),
        action,
    );
    return cost;
}

get fun quoteBonusRaw(action: int): int {
    val (_, bonus, _) = quoteKeeperRewardParts(
        KeeperReserveStorage.load().rewardPolicy.load(),
        action,
    );
    return bonus;
}

get fun claimedRewardRoot(): int {
    return KeeperReserveStorage.load().rewardAccounting.load().claimedRewardRoot;
}

get fun paidRewardCount(): int {
    return KeeperReserveStorage.load().rewardAccounting.load().paidRewardCount;
}

get fun totalRewardsPaidRaw(): int {
    return KeeperReserveStorage.load().rewardAccounting.load().totalRewardsPaidRaw;
}
