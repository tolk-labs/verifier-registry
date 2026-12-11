tolk 1.4.2

import "lib/accumulators"
import "lib/drand"
import "lib/epoch_messages"
import "lib/fixed_prizes"
import "lib/game_claim_records"
import "lib/game_descriptors"
import "lib/gram_pricing_math"
import "lib/hash_slices"
import "lib/keeper_reward_messages"
import "lib/native_settlement_messages"
import "lib/nova_claim_messages"
import "lib/prize_mint_messages"
import "lib/prize_rules"
import "lib/protocol_gas"

contract Phase0NovaClaimGame {
    author: "TON Lottery contributors"
    version: "0.1.0"
    description: "Phase 0 proof-backed Nova-34 claim issuer for the immutable prize master"
    storage: NovaClaimGameStorage
    incomingMessages: AllowedNovaClaimGameMessage
}

enum NovaClaimErrors {
    Unauthorized = 2700
    NotFrozen = 2701
    AlreadyFrozen = 2702
    InvalidClaim = 2703
    InvalidSummary = 2704
    InvalidTicket = 2705
    InvalidProof = 2706
    NoPrize = 2707
    InsufficientAttachedValue = 2708
    UnsafeBalance = 2709
    SalesClosed = 2710
    DrawNotClosable = 2711
    DrawNotFinalizable = 2712
    InvalidRound = 2713
    InvalidSignature = 2714
    InvalidGenesis = 2715
    InvalidSettlement = 2716
    SettlementNotRetryable = 2717
    InvalidJackpotReport = 2718
    ReportDeadlinePassed = 2719
    ReportDeadlineNotReached = 2720
    InvalidEpoch = 2721
    RepriceNotRetryable = 2722
    DrawNotCancellable = 2723
    InvalidRefund = 2724
    QuarantineActive = 2725
    QuarantineClosed = 2726
    UnsupportedOwnerWorkchain = 2727
    IdleRepriceNotReady = 2728
}

const NOVA_DRAW_OPEN = 0
const NOVA_DRAW_SEALED = 1
const NOVA_DRAW_FINALIZED = 2
const NOVA_DRAW_CANCELLED = 3

const NOVA_GATE_OPEN = 0
const NOVA_GATE_WAITING_REPORT = 1
const NOVA_GATE_WAITING_EPOCH = 2
const NOVA_GATE_REPRICE_RETRYABLE = 3

const NOVA_BUY_GAS_UNITS = 180000
const NOVA_SEAL_GAS_UNITS = 250000
const NOVA_FINALIZE_GAS_UNITS = 900000
const NOVA_CHALLENGE_GAS_UNITS = 850000
const NOVA_CANCEL_GAS_UNITS = 600000
const NOVA_SETTLE_GAS_UNITS = 300000
const NOVA_JACKPOT_REPORT_GAS_UNITS = 500000
const NOVA_OPEN_NEXT_GAS_UNITS = 300000
const NOVA_REPRICE_RETRY_GAS_UNITS = 300000
const NOVA_IDLE_REPRICE_GAS_UNITS = 300000
const NOVA_IDLE_REPRICE_EMPTY_PERIODS = 1
const NOVA_CLAIM_GAS_UNITS = 700000
const NOVA_REFUND_GAS_UNITS = 600000
const NOVA_KEEPER_CLAIM_GAS_UNITS = 500000
// Reserve receiver minimum is 600k/3 hops; delivery also funds its Game ACK.
// Deep five-leg fixtures measured <600k gas in total. Keep at least 25% margin.
const NOVA_SETTLEMENT_DELIVERY_GAS_UNITS = 800000
const NOVA_PRICING_DELIVERY_GAS_UNITS = 500000
const NOVA_MINT_DELIVERY_GAS_UNITS = 800000
const NOVA_KEEPER_GRANT_GAS_UNITS = PROTOCOL_KEEPER_GRANT_GAS_UNITS
const NOVA_DIAGNOSTIC_COUNTER_MAX = (1 << 32) - 1

struct NovaLifecycleConfig {
    minimumPurchaseGasBudgetRaw: coins
    firstCloseTime: uint64
    sealWindowSeconds: uint32
    safetyDelaySeconds: uint32
    finalizeWindowSeconds: uint32
    sealQuarantineLtDelta: uint64
    drandGenesisTime: uint32
    drandPeriodSeconds: uint32
    periodSeconds: uint32
}

struct NovaClaimGameConfig {
    gameId: uint3
    initializerAddress: address?
    prizeMasterAddress: address?
    minimumClaimGasBudgetRaw: coins
    mintMessageValueRaw: coins
    lifecycle: Cell<NovaLifecycleConfig>
    settlement: Cell<NovaSettlementConfig>
    pricing: Cell<NovaPricingConfig>
    keeperRewards: Cell<NovaKeeperRewardState>
}

/// Constant-size commitment state. Events remain offchain; only a Merkle root,
/// a fixed 64-level append frontier and the one pending sealer are retained.
struct NovaKeeperRewardState {
    historyRoot: uint256
    historyCount: uint64
    historyFrontier: cell
}

/// Only seal rewards need this extra proof: a sealed-but-cancelled draw must
/// never become payable merely because its event exists in reward history.
struct KeeperSealEligibility {
    summary: Cell<LotteryDrawSummary>
    historyProof: cell
}

struct NovaPricingConfig {
    priceAdapterAddress: address?
    reportGraceSeconds: uint32
    priceResponseSeconds: uint32
    stablecoinDecimals: uint8
    targetTicketUsdMicros: uint64
    fixedPrizeTargetCount: uint5
    fixedPrizeTargets: cell
    targetMinJackUsdMicros: uint64
    targetMaxJackUsdMicros: uint64
    requestValueRaw: coins
    minimumCallerGasRaw: coins
}

struct NovaMonetaryEpoch {
    epochId: uint64
    fallback: bool
    ticketPriceRaw: coins
    fixedPrizeCount: uint5
    fixedPrizeAmounts: cell
    minJackRaw: uint128
    maxJackRaw: uint128
    appliedQueryId: uint64 = 0
}

struct NovaJackpotGateState {
    state: uint2
    currentQueryId: uint64
    reportDeadline: uint64
    priceDeadline: uint64
    jackpotCarryRaw: uint128
    hasJackpotHit: bool
    jackpotRewardRecipient: address?
    repriceRetryRecipient: address?
    emptyStreakStartDrawId: uint64
    idleRepricePending: bool
}

struct NovaSettlementConfig {
    bankAddress: address?
    reserveAddress: address?
    deliveryGasRaw: coins
    minimumCallerGasRaw: coins
}

struct NovaSettlementState {
    drawId: uint64
    bankAmountRaw: uint128
    reserveAmountRaw: uint128
    bankState: uint2
    reserveState: uint2
    bankRetryRecipient: address?
    reserveRetryRecipient: address?
    reward: Cell<NovaSettlementRewardState>
}

/// Separate cell: three non-null recipient addresses do not fit the settlement cell.
struct NovaSettlementRewardState {
    initialRecipient: address?
    bankAttemptId: uint64 = 0
    reserveAttemptId: uint64 = 0
}

fun NovaSettlementState.newDelivery(mutate self, lane: int, payer: address): Cell<NativeSettlementDelivery> {
    var reward = self.reward.load();
    val previous = lane == NATIVE_SETTLEMENT_LANE_BANK ? reward.bankAttemptId : reward.reserveAttemptId;
    assert (previous < (1 << 64) - 1) throw NovaClaimErrors.InvalidSettlement;
    val attemptId = previous + 1;
    if (lane == NATIVE_SETTLEMENT_LANE_BANK) {
        reward.bankAttemptId = attemptId as uint64;
    } else {
        assert (lane == NATIVE_SETTLEMENT_LANE_RESERVE) throw NovaClaimErrors.InvalidSettlement;
        reward.reserveAttemptId = attemptId as uint64;
    }
    self.reward = reward.toCell();
    return NativeSettlementDelivery { attemptId: attemptId as uint64, refundAddress: payer }.toCell();
}

struct NovaLiveDraw {
    drawId: uint64
    closeTime: uint64
    ticketCount: uint33
    ticketRoot: uint256
    ticketFrontier: cell
    escrowRaw: uint128
    status: uint2
    tonEntropy: uint256
    expectedRound: uint64
    sealBlockLt: uint64
}

struct NovaSealQuarantineState {
    sealBlockLt: uint64
    unlockBlockLt: uint64
    currentBlockLt: uint64
    active: bool
}

struct NovaClaimGameStorage {
    config: Cell<NovaClaimGameConfig>
    historyRoot: uint256
    historyCount: uint64
    historyFrontier: cell
    spentRoot: uint256
    acceptedClaimCount: uint32
    retriedClaimCount: uint32
    mintAckCount: uint32
    mintBounceCount: uint32
    liveDraw: Cell<NovaLiveDraw>
    economics: Cell<NovaEconomicsState>
}

struct NovaEconomicsState {
    settlement: Cell<NovaSettlementState>
    epoch: Cell<NovaMonetaryEpoch>
    jackpotGate: Cell<NovaJackpotGateState>
    lastFinalizedSummary: Cell<LotteryDrawSummary>?
    cancelledRefundLiabilityRaw: uint128
}

/// Telemetry must never block a valid protocol transition after the uint32
/// reporting range is exhausted.
fun incrementNovaDiagnosticCounter(value: uint32): uint32 {
    if (value == NOVA_DIAGNOSTIC_COUNTER_MAX) {
        return value;
    }
    return value + 1;
}

type AllowedNovaClaimGameMessage =
    | FreezeNovaClaimGame
    | BuyNovaTicket
    | SealNovaDraw
    | FinalizeNovaDraw
    | ChallengePrematureNovaBeacon
    | CancelNovaDraw
    | SettleNovaDraw
    | RetryNovaSettlement
    | ReconcileNovaSettlement
    | NativeSettlementAck
    | ReportNovaJackpotHit
    | OpenNextNovaDraw
    | RequestIdleNovaReprice
    | RetryNovaReprice
    | EpochActivated
    | ClaimKeeperReward
    | ClaimNovaPrize
    | RefundNovaTicket
    | PrizeMintAccepted

fun NovaClaimGameStorage.load(): NovaClaimGameStorage {
    return NovaClaimGameStorage.fromCell(contract.getData());
}

fun NovaClaimGameStorage.save(self) {
    contract.setData(self.toCell());
}

fun assertZeroFrontier(frontierCell: cell, depth: int): void {
    val frontier = loadHashSnake(frontierCell, depth);
    var level = 0;
    while (level < depth) {
        assert (frontier.get(level) == 0) throw NovaClaimErrors.InvalidGenesis;
        level += 1;
    }
}

fun NovaClaimGameStorage.appendKeeperReward(
    mutate self,
    action: uint4,
    drawId: uint64,
    recipient: address,
): void {
    var config = self.config.load();
    var rewards = config.keeperRewards.load();
    val event = KeeperRewardEvent {
        eventId: rewards.historyCount,
        drawId,
        action,
        recipient,
    };
    val (newCount, newRoot, newFrontier) = keeperEventHistoryAppend(
        rewards.historyCount,
        keeperRewardHistoryLeafHash(contract.getAddress(), event),
        rewards.historyFrontier,
    );
    rewards.historyCount = newCount;
    rewards.historyRoot = newRoot;
    rewards.historyFrontier = newFrontier;
    config.keeperRewards = rewards.toCell();
    self.config = config.toCell();
}

fun NovaSettlementState.retryRecipientForLane(self, lane: int): address? {
    assert (
        lane == NATIVE_SETTLEMENT_LANE_BANK || lane == NATIVE_SETTLEMENT_LANE_RESERVE
    ) throw NovaClaimErrors.InvalidSettlement;
    return lane == NATIVE_SETTLEMENT_LANE_BANK
        ? self.bankRetryRecipient
        : self.reserveRetryRecipient;
}

fun NovaSettlementState.setRetryRecipientForLane(
    mutate self,
    lane: int,
    recipient: address?,
): void {
    assert (
        lane == NATIVE_SETTLEMENT_LANE_BANK || lane == NATIVE_SETTLEMENT_LANE_RESERVE
    ) throw NovaClaimErrors.InvalidSettlement;
    if (lane == NATIVE_SETTLEMENT_LANE_BANK) {
        self.bankRetryRecipient = recipient;
    } else {
        self.reserveRetryRecipient = recipient;
    }
}

fun rawAddressSlice(value: address): slice {
    val (workchain, accountId) = value.getWorkchainAndHash();
    return beginCell().storeInt(workchain, 8).storeUint(accountId, 256).endCell().beginParse();
}

fun canonicalGamePools(gameId: int, numbersCell: cell): slice {
    return canonicalLotteryPools(
        gameId,
        numbersCell,
        false,
        NovaClaimErrors.InvalidTicket,
    );
}

fun canonicalNovaPool(numbersCell: cell): slice {
    return canonicalGamePools(NOVA_GAME_ID, numbersCell);
}

fun lotterySummaryHash(
    gameAddress: address,
    gameId: int,
    summary: LotteryDrawSummary,
): uint256 {
    val proofData = summary.proofData.load();
    val prefix = beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f5048415345305f4e4f56415f445241575f53554d4d415259".hexToSlice(),
        )
        .storeUint(1, 8)
        .storeSlice(rawAddressSlice(gameAddress))
        .storeUint(gameId, 32)
        .storeUint(summary.drawId, 64)
        .storeUint(summary.ticketCount, 64)
        .storeUint(summary.ticketRoot, 256)
        .endCell()
        .beginParse();
    val money = beginCell()
        .storeUint(summary.outcome, 8)
        .storeUint(proofData.ticketPriceRaw, 128)
        .storeUint(summary.jackpotSnapshotRaw, 128)
        .storeUint(summary.fixedPrizeCount, 8)
        .storeUint(
            fixedPrizeTableHash(
                summary.fixedPrizeAmounts,
                summary.fixedPrizeCount,
                NovaClaimErrors.InvalidSummary,
            ),
            256,
        )
        .endCell()
        .beginParse();
    var proofBuilder = beginCell()
        .storeUint(proofData.tonEntropy, 256)
        .storeUint(proofData.drandRound, 64)
        .storeUint(proofData.drandRandomness, 256);
    if (summary.outcome == NOVA_CANCELLED_OUTCOME) {
        proofBuilder.storeSlice(
            canonicalLotteryPools(
                gameId,
                proofData.winningPools,
                true,
                NovaClaimErrors.InvalidSummary,
            ),
        );
    } else {
        proofBuilder.storeSlice(canonicalGamePools(gameId, proofData.winningPools));
    }
    val proof = proofBuilder.endCell().beginParse();
    return sha256ThreeSlices(prefix, money, proof);
}

fun novaSummaryHash(gameAddress: address, summary: LotteryDrawSummary): uint256 {
    return lotterySummaryHash(gameAddress, NOVA_GAME_ID, summary);
}

fun novaHistoryLeafHash(historyIndex: int, summaryHash: uint256): uint256 {
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f445241575f484953544f52595f4c454146".hexToSlice(),
        )
        .storeUint(1, 8)
        .storeUint(historyIndex, 64)
        .storeUint(summaryHash, 256)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun lotteryTicketSecret(
    gameAddress: address,
    gameId: int,
    summary: LotteryDrawSummary,
    ticket: LotteryTicketRecord,
): uint256 {
    val prefix = beginCell()
        .storeSlice("544f4e5f4c4f54544552595f5449434b4554".hexToSlice())
        .storeUint(1, 8)
        .storeSlice(rawAddressSlice(gameAddress))
        .storeUint(gameId, 32)
        .storeUint(summary.drawId, 64)
        .endCell()
        .beginParse();
    val suffix = beginCell()
        .storeSlice(rawAddressSlice(ticket.owner))
        .storeSlice(canonicalGamePools(gameId, ticket.selections))
        .storeUint(ticket.nonce, 256)
        .endCell()
        .beginParse();
    return sha256ThreeSlices(prefix, suffix, createEmptyCell().beginParse());
}

fun novaTicketSecret(
    gameAddress: address,
    summary: LotteryDrawSummary,
    ticket: LotteryTicketRecord,
): uint256 {
    return lotteryTicketSecret(gameAddress, NOVA_GAME_ID, summary, ticket);
}

fun lotteryTonEntropy(
    gameAddress: address,
    gameId: int,
    drawId: int,
    randseed: uint256,
): uint256 {
    val prefix = beginCell()
        .storeSlice("544f4e5f4c4f54544552595f544f4e5f454e54524f5059".hexToSlice())
        .storeUint(1, 8)
        .storeSlice(rawAddressSlice(gameAddress))
        .storeUint(gameId, 32)
        .storeUint(drawId, 64)
        .endCell()
        .beginParse();
    return sha256ThreeSlices(
        prefix,
        beginCell().storeUint(randseed, 256).endCell().beginParse(),
        createEmptyCell().beginParse(),
    );
}

fun novaTonEntropy(gameAddress: address, drawId: int, randseed: uint256): uint256 {
    return lotteryTonEntropy(gameAddress, NOVA_GAME_ID, drawId, randseed);
}

fun lotteryFinalSeed(
    gameAddress: address,
    gameId: int,
    drawId: int,
    tonEntropy: uint256,
    drandRandomness: uint256,
): uint256 {
    val prefix = beginCell()
        .storeSlice("544f4e5f4c4f54544552595f46494e414c5f53454544".hexToSlice())
        .storeUint(1, 8)
        .storeSlice(rawAddressSlice(gameAddress))
        .storeUint(gameId, 32)
        .storeUint(drawId, 64)
        .endCell()
        .beginParse();
    val suffix = beginCell()
        .storeUint(tonEntropy, 256)
        .storeUint(drandRandomness, 256)
        .endCell()
        .beginParse();
    return sha256ThreeSlices(prefix, suffix, createEmptyCell().beginParse());
}

fun novaFinalSeed(
    gameAddress: address,
    drawId: int,
    tonEntropy: uint256,
    drandRandomness: uint256,
): uint256 {
    return lotteryFinalSeed(
        gameAddress,
        NOVA_GAME_ID,
        drawId,
        tonEntropy,
        drandRandomness,
    );
}

fun lotteryWinningNumbers(gameId: int, finalSeed: uint256): cell {
    return lotteryWinningPools(gameId, finalSeed, NovaClaimErrors.InvalidTicket);
}

fun novaWinningNumbers(finalSeed: uint256): cell {
    return lotteryWinningNumbers(NOVA_GAME_ID, finalSeed);
}

fun expectedQuicknetRound(config: NovaLifecycleConfig, closeTime: int): int {
    val targetTime = closeTime + config.sealWindowSeconds + config.safetyDelaySeconds;
    assert (
        config.drandPeriodSeconds > 0 && targetTime >= config.drandGenesisTime
    ) throw NovaClaimErrors.InvalidRound;
    val delta = targetTime - config.drandGenesisTime;
    return 1 + ((delta + config.drandPeriodSeconds - 1) / config.drandPeriodSeconds);
}

fun settlementLaneAddress(config: NovaSettlementConfig, lane: int): address {
    if (lane == NATIVE_SETTLEMENT_LANE_BANK) {
        assert (config.bankAddress != null) throw NovaClaimErrors.InvalidSettlement;
        return config.bankAddress;
    }
    assert (
        lane == NATIVE_SETTLEMENT_LANE_RESERVE && config.reserveAddress != null
    ) throw NovaClaimErrors.InvalidSettlement;
    return config.reserveAddress;
}

fun novaSettlementDeliveryValue(config: NovaSettlementConfig): coins {
    return protocolDynamicBudget(
        config.deliveryGasRaw,
        NOVA_SETTLEMENT_DELIVERY_GAS_UNITS,
        PROTOCOL_KEEPER_GRANT_MESSAGE_HOPS,
    );
}

fun novaPricingRequestValue(config: NovaPricingConfig): coins {
    return protocolPricingRequestValue(config.requestValueRaw);
}

fun novaMintMessageValue(config: NovaClaimGameConfig): coins {
    val indexed = protocolCallerBudget(0, 700000) + protocolDynamicBudget(0, 300000, 3);
    return (indexed > config.mintMessageValueRaw ? indexed : config.mintMessageValueRaw) as coins;
}

fun NovaSettlementState.amountForLane(self, lane: int): int {
    if (lane == NATIVE_SETTLEMENT_LANE_BANK) {
        return self.bankAmountRaw;
    }
    assert (lane == NATIVE_SETTLEMENT_LANE_RESERVE) throw NovaClaimErrors.InvalidSettlement;
    return self.reserveAmountRaw;
}

fun NovaSettlementState.stateForLane(self, lane: int): int {
    if (lane == NATIVE_SETTLEMENT_LANE_BANK) {
        return self.bankState;
    }
    assert (lane == NATIVE_SETTLEMENT_LANE_RESERVE) throw NovaClaimErrors.InvalidSettlement;
    return self.reserveState;
}

fun NovaSettlementState.setStateForLane(mutate self, lane: int, state: int): void {
    if (lane == NATIVE_SETTLEMENT_LANE_BANK) {
        self.bankState = state as uint2;
        return;
    }
    assert (lane == NATIVE_SETTLEMENT_LANE_RESERVE) throw NovaClaimErrors.InvalidSettlement;
    self.reserveState = state as uint2;
}

fun sendNovaSettlementLane(
    config: NovaSettlementConfig,
    settlement: NovaSettlementState,
    drawId: uint64,
    lane: int,
    delivery: Cell<NativeSettlementDelivery>,
): void {
    val amountRaw = settlement.amountForLane(lane);
    val deliveryValue = novaSettlementDeliveryValue(config);
    if (lane == NATIVE_SETTLEMENT_LANE_BANK) {
        val deposit = createMessage({
            bounce: BounceMode.RichBounce,
            value: amountRaw + deliveryValue,
            dest: settlementLaneAddress(config, lane),
            body: BankDeposit {
                queryId: drawId,
                amountRaw,
                delivery,
            },
        });
        deposit.send(SEND_MODE_PAY_FEES_SEPARATELY);
        return;
    }
    val deposit = createMessage({
        bounce: BounceMode.RichBounce,
        value: amountRaw + deliveryValue,
        dest: settlementLaneAddress(config, lane),
        body: ReserveDeposit {
            settlementId: drawId,
            amountRaw,
            delivery,
        },
    });
    deposit.send(SEND_MODE_PAY_FEES_SEPARATELY);
}

fun sendNovaSettlementAckReconciliation(
    config: NovaSettlementConfig,
    settlementId: uint64,
    lane: int,
    delivery: Cell<NativeSettlementDelivery>,
): void {
    val request = createMessage({
        bounce: BounceMode.RichBounce,
        value: novaSettlementDeliveryValue(config),
        dest: settlementLaneAddress(config, lane),
        body: RetryNativeSettlementAck { settlementId, lane, delivery },
    });
    request.send(SEND_MODE_PAY_FEES_SEPARATELY);
}

fun emptyNovaFrontier(depth: int): cell {
    var values: array<uint256> = [];
    repeat (depth) {
        values.push(0);
    }
    return storeHashSnake(values);
}

fun novaJackpotSnapshot(epoch: NovaMonetaryEpoch, carryRaw: int, ticketCount: int): int {
    assert (
        epoch.ticketPriceRaw % 5 == 0 && epoch.minJackRaw > 0 &&
        epoch.maxJackRaw >= epoch.minJackRaw &&
        carryRaw >= epoch.minJackRaw &&
        carryRaw <= epoch.maxJackRaw
    ) throw NovaClaimErrors.InvalidEpoch;
    val increment = epoch.ticketPriceRaw / 5;
    val headroom = epoch.maxJackRaw - carryRaw;
    if (ticketCount > headroom / increment) {
        return epoch.maxJackRaw;
    }
    return carryRaw + (ticketCount * epoch.ticketPriceRaw) / 5;
}

/// Empty scheduled windows are deliberately not materialized in history.
/// Count them in O(1), including windows skipped by an earlier open-next call.
fun closedEmptyPeriods(
    draw: NovaLiveDraw,
    gate: NovaJackpotGateState,
    periodSeconds: int,
): int {
    assert (
        periodSeconds > 0 && draw.drawId >= gate.emptyStreakStartDrawId &&
        draw.status == NOVA_DRAW_OPEN &&
        draw.ticketCount == 0 &&
        draw.escrowRaw == 0
    ) throw NovaClaimErrors.IdleRepriceNotReady;
    val prior = draw.drawId - gate.emptyStreakStartDrawId;
    if (blockchain.now() < draw.closeTime) {
        return prior;
    }
    return prior + 1 + (blockchain.now() - draw.closeTime) / periodSeconds;
}

fun sendNovaRepriceRequest(
    pricing: NovaPricingConfig,
    gate: NovaJackpotGateState,
    refundAddress: address,
): void {
    assert (pricing.priceAdapterAddress != null) throw NovaClaimErrors.NotFrozen;
    val request = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        value: novaPricingRequestValue(pricing),
        dest: pricing.priceAdapterAddress,
        body: RequestReprice {
            queryId: gate.currentQueryId,
            responseDeadline: gate.priceDeadline,
            refundAddress,
        },
    });
    request.send(SEND_MODE_PAY_FEES_SEPARATELY);
}

fun NovaClaimGameStorage.openNextDraw(mutate self): void {
    val config = self.config.load();
    val lifecycle = config.lifecycle.load();
    val previous = self.liveDraw.load();
    assert (
        (previous.status == NOVA_DRAW_FINALIZED || previous.status == NOVA_DRAW_CANCELLED ||
            (previous.status == NOVA_DRAW_OPEN && previous.ticketCount == 0 &&
                previous.escrowRaw == 0 &&
                blockchain.now() >= previous.closeTime)) &&
        lifecycle.periodSeconds > 0
    ) throw NovaClaimErrors.InvalidJackpotReport;
    val elapsed = blockchain.now() - previous.closeTime;
    val deltaToNextClose = elapsed >= 0
        ? elapsed + lifecycle.periodSeconds - (elapsed % lifecycle.periodSeconds)
        : lifecycle.periodSeconds as int;
    val periods = deltaToNextClose / lifecycle.periodSeconds;
    assert (
        previous.drawId + periods < (1 << 64) && previous.closeTime + deltaToNextClose < (1 << 64)
    ) throw NovaClaimErrors.InvalidJackpotReport;
    self.liveDraw = NovaLiveDraw {
        drawId: (previous.drawId + periods) as uint64,
        closeTime: (previous.closeTime + deltaToNextClose) as uint64,
        ticketCount: 0,
        ticketRoot: ticketEmptyRoot(),
        ticketFrontier: emptyNovaFrontier(32),
        escrowRaw: 0,
        status: NOVA_DRAW_OPEN,
        tonEntropy: 0,
        expectedRound: 0,
        sealBlockLt: 0,
    }.toCell();
}

fun quicknetRoundTime(config: NovaLifecycleConfig, round: int): int {
    assert (round > 0) throw NovaClaimErrors.InvalidRound;
    return config.drandGenesisTime + (round - 1) * config.drandPeriodSeconds;
}

fun lotteryDraftSummary(gameId: int, draw: NovaLiveDraw): LotteryDrawSummary {
    return LotteryDrawSummary {
        historyIndex: 0,
        drawId: draw.drawId,
        ticketCount: draw.ticketCount as uint64,
        ticketRoot: draw.ticketRoot,
        outcome: 0,
        jackpotSnapshotRaw: 0,
        fixedPrizeCount: 0,
        fixedPrizeAmounts: createEmptyCell(),
        proofData: LotteryDrawProofData {
            ticketPriceRaw: 0,
            tonEntropy: 0,
            drandRound: 0,
            drandRandomness: 0,
            winningPools: lotteryZeroPools(gameId, NovaClaimErrors.InvalidTicket),
        }.toCell(),
    };
}

/// Converts the live draw escrow into permissionless per-ticket refund
/// liability and commits the cancelled draw to immutable history. Callers must
/// validate the cancellation reason before entering this shared state path.
fun NovaClaimGameStorage.cancelCurrentDraw(
    mutate self,
    config: NovaClaimGameConfig,
    epoch: NovaMonetaryEpoch,
): LotteryDrawSummary {
    var economics = self.economics.load();
    var draw = self.liveDraw.load();
    val summary = LotteryDrawSummary {
        historyIndex: self.historyCount,
        drawId: draw.drawId,
        ticketCount: draw.ticketCount as uint64,
        ticketRoot: draw.ticketRoot,
        outcome: NOVA_CANCELLED_OUTCOME,
        jackpotSnapshotRaw: 0,
        fixedPrizeCount: 0,
        fixedPrizeAmounts: createEmptyCell(),
        proofData: LotteryDrawProofData {
            ticketPriceRaw: epoch.ticketPriceRaw as uint128,
            tonEntropy: 0,
            drandRound: 0,
            drandRandomness: 0,
            winningPools: lotteryZeroPools(
                config.gameId,
                NovaClaimErrors.InvalidSummary,
            ),
        }.toCell(),
    };
    val leaf = novaHistoryLeafHash(
        self.historyCount,
        lotterySummaryHash(contract.getAddress(), config.gameId, summary),
    );
    val (newCount, newRoot, newFrontier) = historyAccumulatorAppend(
        self.historyCount,
        leaf,
        self.historyFrontier,
    );
    assert (
        economics.cancelledRefundLiabilityRaw + draw.escrowRaw < (1 << 128)
    ) throw NovaClaimErrors.UnsafeBalance;
    self.historyCount = newCount;
    self.historyRoot = newRoot;
    self.historyFrontier = newFrontier;
    economics.cancelledRefundLiabilityRaw += draw.escrowRaw;
    draw.escrowRaw = 0;
    draw.status = NOVA_DRAW_CANCELLED;
    self.liveDraw = draw.toCell();
    self.economics = economics.toCell();
    self.openNextDraw();
    return summary;
}

fun novaDraftSummary(draw: NovaLiveDraw): LotteryDrawSummary {
    return lotteryDraftSummary(NOVA_GAME_ID, draw);
}

fun lotteryTicketLeafHash(
    gameAddress: address,
    gameId: int,
    summary: LotteryDrawSummary,
    ticket: LotteryTicketRecord,
): uint256 {
    val prefix = beginCell()
        .storeSlice("544f4e5f4c4f54544552595f4c454146".hexToSlice())
        .storeUint(1, 8)
        .storeSlice(rawAddressSlice(gameAddress))
        .storeUint(gameId, 32)
        .storeUint(summary.drawId, 64)
        .storeUint(ticket.ticketIndex, 32)
        .endCell()
        .beginParse();
    val suffix = beginCell()
        .storeSlice(rawAddressSlice(ticket.owner))
        .storeUint(lotteryTicketSecret(gameAddress, gameId, summary, ticket), 256)
        .endCell()
        .beginParse();
    return sha256ThreeSlices(prefix, suffix, createEmptyCell().beginParse());
}

fun novaTicketLeafHash(
    gameAddress: address,
    summary: LotteryDrawSummary,
    ticket: LotteryTicketRecord,
): uint256 {
    return lotteryTicketLeafHash(gameAddress, NOVA_GAME_ID, summary, ticket);
}

fun novaSpentLeafHash(gameAddress: address, drawId: int, ticketIndex: int): uint256 {
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f5350454e545f4c454146".hexToSlice(),
        )
        .storeUint(1, 8)
        .storeSlice(rawAddressSlice(gameAddress))
        .storeUint(drawId, 64)
        .storeUint(ticketIndex, 32)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun lotteryTicketTier(
    gameId: int,
    summary: LotteryDrawSummary,
    ticket: LotteryTicketRecord,
): int {
    val (mainMatches, bonusMatches) = lotteryMatchCounts(
        gameId,
        summary.proofData.load().winningPools,
        ticket.selections,
        NovaClaimErrors.InvalidTicket,
    );
    val tier = lotteryPrizeTier(gameId, mainMatches, bonusMatches);
    assert (tier >= 0) throw NovaClaimErrors.InvalidTicket;
    return tier;
}

fun novaTicketTier(summary: LotteryDrawSummary, ticket: LotteryTicketRecord): int {
    return lotteryTicketTier(NOVA_GAME_ID, summary, ticket);
}

fun novaPrizeAmountForTier(summary: LotteryDrawSummary, tier: int): int {
    if (tier == 1) {
        return summary.jackpotSnapshotRaw;
    }
    if (tier >= 2 && tier - 2 < summary.fixedPrizeCount) {
        return fixedPrizeAmountAt(
            summary.fixedPrizeAmounts,
            summary.fixedPrizeCount,
            tier - 2,
            NovaClaimErrors.InvalidSummary,
        );
    }
    return 0;
}

fun NovaMonetaryEpoch.fixedPrizeAmount(self, tier: int): int {
    assert (tier >= 2) throw NovaClaimErrors.InvalidEpoch;
    return fixedPrizeAmountAt(
        self.fixedPrizeAmounts,
        self.fixedPrizeCount,
        tier - 2,
        NovaClaimErrors.InvalidEpoch,
    );
}

fun refundUnreservedClaimValue(destination: address): void {
    val refund = createMessage({
        bounce: BounceMode.NoBounce,
        value: 0,
        dest: destination,
    });
    // SAFETY: every caller reserves the entire pre-message balance first, so mode 128
    // can return only unreserved inbound execution value and cannot touch escrow.
    refund.send(SEND_MODE_CARRY_ALL_BALANCE);
}

fun sendPrizeMintRequest(
    config: NovaClaimGameConfig,
    messageValue: coins,
    claimId: uint96,
    owner: address,
    amountRaw: int,
    mintProof: cell,
): void {
    val request = createMessage({
        bounce: BounceMode.RichBounce,
        value: messageValue,
        dest: config.prizeMasterAddress!,
        body: IssuePrizeTokens {
            claimId,
            gameId: config.gameId,
            recipient: owner,
            amountRaw,
            mintProof,
        },
    });
    request.send(SEND_MODE_PAY_FEES_SEPARATELY);
}

fun onInternalMessage(in: InMessage) {
    val msg = lazy AllowedNovaClaimGameMessage.fromSlice(in.body);
    match (msg) {
        BuyNovaTicket => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val lifecycle = config.lifecycle.load();
            var economics = storage.economics.load();
            val epoch = economics.epoch.load();
            var gate = economics.jackpotGate.load();
            var draw = storage.liveDraw.load();
            assert (config.prizeMasterAddress != null) throw NovaClaimErrors.NotFrozen;
            assert (
                in.senderAddress.getWorkchain() == BASECHAIN
            ) throw NovaClaimErrors.UnsupportedOwnerWorkchain;
            assert (
                gate.state == NOVA_GATE_OPEN && draw.status == NOVA_DRAW_OPEN && blockchain.now() <
                draw.closeTime &&
                draw.ticketCount <
                (1 << 32)
            ) throw NovaClaimErrors.SalesClosed;
            assert (
                in.valueCoins >=
                epoch.ticketPriceRaw +
                protocolCallerBudget(
                    lifecycle.minimumPurchaseGasBudgetRaw,
                    NOVA_BUY_GAS_UNITS,
                )
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            canonicalGamePools(config.gameId, msg.selections);
            val ticketIndex = draw.ticketCount as uint32;
            val ticket = LotteryTicketRecord {
                ticketIndex,
                owner: in.senderAddress,
                nonce: msg.nonce,
                selections: msg.selections,
            };
            val ticketSecret = lotteryTicketSecret(
                contract.getAddress(),
                config.gameId,
                lotteryDraftSummary(config.gameId, draw),
                ticket,
            );
            val (newCount, newRoot, newFrontier) = ticketAccumulatorAppend(
                draw.ticketCount,
                lotteryTicketLeafHash(
                    contract.getAddress(),
                    config.gameId,
                    lotteryDraftSummary(config.gameId, draw),
                    ticket,
                ),
                draw.ticketFrontier,
            );
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(
                preMessageBalance + epoch.ticketPriceRaw,
                RESERVE_MODE_EXACT_AMOUNT,
            );
            draw.ticketCount = newCount as uint33;
            draw.ticketRoot = newRoot;
            draw.ticketFrontier = newFrontier;
            draw.escrowRaw += epoch.ticketPriceRaw;
            if (ticketIndex == 0) {
                assert (draw.drawId < (1 << 64) - 1) throw NovaClaimErrors.InvalidEpoch;
                gate.emptyStreakStartDrawId = draw.drawId + 1;
                economics.jackpotGate = gate.toCell();
                storage.economics = economics.toCell();
            }
            storage.liveDraw = draw.toCell();
            storage.save();
            val accepted = createMessage({
                bounce: BounceMode.NoBounce,
                value: 0,
                dest: in.senderAddress,
                body: NovaTicketAccepted {
                    queryId: msg.queryId,
                    drawId: draw.drawId,
                    ticketIndex,
                    ticketSecret,
                },
            });
            // SAFETY: pre-message balance plus exact ticket price is reserved above;
            // only purchase gas/excess can be carried into the immutable receipt.
            accepted.send(SEND_MODE_CARRY_ALL_BALANCE);
        }
        SealNovaDraw => {
            var storage = NovaClaimGameStorage.load();
            var config = storage.config.load();
            val lifecycle = config.lifecycle.load();
            val gate = storage.economics.load().jackpotGate.load();
            var draw = storage.liveDraw.load();
            assert (config.prizeMasterAddress != null) throw NovaClaimErrors.NotFrozen;
            assert (
                gate.state == NOVA_GATE_OPEN && msg.drawId == draw.drawId &&
                draw.status == NOVA_DRAW_OPEN &&
                draw.ticketCount > 0 &&
                blockchain.now() >= draw.closeTime &&
                blockchain.now() <
                draw.closeTime + lifecycle.sealWindowSeconds
            ) throw NovaClaimErrors.DrawNotClosable;
            assert (
                in.valueCoins >= protocolCallerBudget(0, NOVA_SEAL_GAS_UNITS)
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            draw.tonEntropy = lotteryTonEntropy(
                contract.getAddress(),
                config.gameId,
                draw.drawId,
                random.getSeed(),
            );
            draw.expectedRound = expectedQuicknetRound(lifecycle, draw.closeTime) as uint64;
            val sealBlockLt = blockchain.currentBlockLogicalTime();
            assert (
                sealBlockLt >= 0 && sealBlockLt + lifecycle.sealQuarantineLtDelta < (1 << 64)
            ) throw NovaClaimErrors.UnsafeBalance;
            draw.sealBlockLt = sealBlockLt as uint64;
            draw.status = NOVA_DRAW_SEALED;
            storage.liveDraw = draw.toCell();
            storage.appendKeeperReward(KEEPER_ACTION_SEAL, draw.drawId, in.senderAddress);
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            storage.save();
            val receipt = createMessage({
                bounce: BounceMode.NoBounce,
                value: 0,
                dest: in.senderAddress,
                body: NovaDrawSealed {
                    drawId: draw.drawId,
                    ticketCount: draw.ticketCount as uint64,
                    ticketRoot: draw.ticketRoot,
                    tonEntropy: draw.tonEntropy,
                    expectedRound: draw.expectedRound,
                    sealBlockLt: draw.sealBlockLt,
                },
            });
            receipt.send(SEND_MODE_CARRY_ALL_BALANCE);
        }
        FinalizeNovaDraw => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val lifecycle = config.lifecycle.load();
            val pricing = config.pricing.load();
            var economics = storage.economics.load();
            val epoch = economics.epoch.load();
            var gate = economics.jackpotGate.load();
            var settlement = economics.settlement.load();
            var draw = storage.liveDraw.load();
            val roundTime = quicknetRoundTime(lifecycle, msg.round);
            assert (
                msg.drawId == draw.drawId && draw.status == NOVA_DRAW_SEALED &&
                msg.round == draw.expectedRound
            ) throw NovaClaimErrors.InvalidRound;
            assert (
                blockchain.now() >= roundTime && blockchain.now() <
                roundTime + lifecycle.finalizeWindowSeconds
            ) throw NovaClaimErrors.DrawNotFinalizable;
            assert (
                draw.sealBlockLt > 0 &&
                blockchain.currentBlockLogicalTime() >=
                draw.sealBlockLt + lifecycle.sealQuarantineLtDelta
            ) throw NovaClaimErrors.QuarantineActive;
            // Charge the caller before the expensive BLS pairing. Otherwise a
            // dust message could make the immutable Game subsidize verification.
            assert (
                in.valueCoins >= protocolCallerBudget(0, NOVA_FINALIZE_GAS_UNITS)
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            assert (
                quicknetVerify(msg.round, msg.signature.beginParse())
            ) throw NovaClaimErrors.InvalidSignature;
            assert (
                blockchain.now() + pricing.reportGraceSeconds < (1 << 64)
            ) throw NovaClaimErrors.InvalidEpoch;
            assert (
                draw.escrowRaw > 0 && draw.escrowRaw % 10 == 0 &&
                ((settlement.bankAmountRaw == 0 && settlement.reserveAmountRaw == 0) ||
                    (settlement.bankState == NATIVE_SETTLEMENT_ACKED &&
                        settlement.reserveState == NATIVE_SETTLEMENT_ACKED))
            ) throw NovaClaimErrors.InvalidSettlement;
            val randomness = quicknetRandomness(msg.signature.beginParse());
            val summary = LotteryDrawSummary {
                historyIndex: storage.historyCount,
                drawId: draw.drawId,
                ticketCount: draw.ticketCount as uint64,
                ticketRoot: draw.ticketRoot,
                outcome: NOVA_FINALIZED_OUTCOME,
                jackpotSnapshotRaw: novaJackpotSnapshot(
                    epoch,
                    gate.jackpotCarryRaw,
                    draw.ticketCount,
                ) as uint128,
                fixedPrizeCount: epoch.fixedPrizeCount,
                fixedPrizeAmounts: epoch.fixedPrizeAmounts,
                proofData: LotteryDrawProofData {
                    ticketPriceRaw: epoch.ticketPriceRaw as uint128,
                    tonEntropy: draw.tonEntropy,
                    drandRound: msg.round,
                    drandRandomness: randomness,
                    winningPools: lotteryWinningNumbers(
                        config.gameId,
                        lotteryFinalSeed(
                            contract.getAddress(),
                            config.gameId,
                            draw.drawId,
                            draw.tonEntropy,
                            randomness,
                        ),
                    ),
                }.toCell(),
            };
            val leaf = novaHistoryLeafHash(
                storage.historyCount,
                lotterySummaryHash(contract.getAddress(), config.gameId, summary),
            );
            val (newCount, newRoot, newFrontier) = historyAccumulatorAppend(
                storage.historyCount,
                leaf,
                storage.historyFrontier,
            );
            storage.historyCount = newCount;
            storage.historyRoot = newRoot;
            storage.historyFrontier = newFrontier;
            storage.appendKeeperReward(KEEPER_ACTION_FINALIZE, draw.drawId, in.senderAddress);
            economics.lastFinalizedSummary = summary.toCell();
            settlement.drawId = draw.drawId;
            settlement.bankAmountRaw = (draw.escrowRaw * 9 / 10) as uint128;
            settlement.reserveAmountRaw = (draw.escrowRaw - settlement.bankAmountRaw) as uint128;
            settlement.bankState = NATIVE_SETTLEMENT_UNSENT;
            settlement.reserveState = NATIVE_SETTLEMENT_UNSENT;
            settlement.bankRetryRecipient = null;
            settlement.reserveRetryRecipient = null;
            settlement.reward = NovaSettlementRewardState { initialRecipient: null }.toCell();
            economics.settlement = settlement.toCell();
            draw.escrowRaw = 0;
            draw.status = NOVA_DRAW_FINALIZED;
            storage.liveDraw = draw.toCell();
            gate.state = NOVA_GATE_WAITING_REPORT;
            gate.reportDeadline = (blockchain.now() + pricing.reportGraceSeconds) as uint64;
            gate.hasJackpotHit = false;
            economics.jackpotGate = gate.toCell();
            storage.economics = economics.toCell();
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            storage.save();
            val receipt = createMessage({
                bounce: BounceMode.NoBounce,
                value: 0,
                dest: in.senderAddress,
                body: NovaDrawResolved { summary: summary.toCell() },
            });
            receipt.send(SEND_MODE_CARRY_ALL_BALANCE);
        }
        ChallengePrematureNovaBeacon => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val lifecycle = config.lifecycle.load();
            val epoch = storage.economics.load().epoch.load();
            val draw = storage.liveDraw.load();
            assert (
                config.prizeMasterAddress != null && msg.drawId == draw.drawId &&
                draw.status == NOVA_DRAW_SEALED &&
                draw.ticketCount > 0 &&
                draw.escrowRaw > 0 &&
                msg.round == draw.expectedRound
            ) throw NovaClaimErrors.InvalidRound;
            assert (
                draw.sealBlockLt > 0 && blockchain.currentBlockLogicalTime() <
                draw.sealBlockLt + lifecycle.sealQuarantineLtDelta
            ) throw NovaClaimErrors.QuarantineClosed;
            assert (
                in.valueCoins >= protocolCallerBudget(0, NOVA_CHALLENGE_GAS_UNITS)
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            assert (
                quicknetVerify(msg.round, msg.signature.beginParse())
            ) throw NovaClaimErrors.InvalidSignature;
            val summary = storage.cancelCurrentDraw(config, epoch);
            storage.appendKeeperReward(KEEPER_ACTION_CHALLENGE, draw.drawId, in.senderAddress);
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            storage.save();
            val receipt = createMessage({
                bounce: BounceMode.NoBounce,
                value: 0,
                dest: in.senderAddress,
                body: NovaDrawResolved { summary: summary.toCell() },
            });
            receipt.send(SEND_MODE_CARRY_ALL_BALANCE);
        }
        CancelNovaDraw => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val lifecycle = config.lifecycle.load();
            val epoch = storage.economics.load().epoch.load();
            val draw = storage.liveDraw.load();
            assert (
                config.prizeMasterAddress != null && msg.drawId == draw.drawId &&
                draw.ticketCount > 0 &&
                draw.escrowRaw > 0
            ) throw NovaClaimErrors.DrawNotCancellable;
            val missedSeal = draw.status == NOVA_DRAW_OPEN &&
                blockchain.now() >= draw.closeTime + lifecycle.sealWindowSeconds;
            val missedFinalize = draw.status == NOVA_DRAW_SEALED &&
                blockchain.now() >=
                    quicknetRoundTime(lifecycle, draw.expectedRound) +
                        lifecycle.finalizeWindowSeconds;
            assert (missedSeal || missedFinalize) throw NovaClaimErrors.DrawNotCancellable;
            assert (
                in.valueCoins >= protocolCallerBudget(0, NOVA_CANCEL_GAS_UNITS)
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            val summary = storage.cancelCurrentDraw(config, epoch);
            storage.appendKeeperReward(KEEPER_ACTION_CANCEL, draw.drawId, in.senderAddress);
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            storage.save();
            val receipt = createMessage({
                bounce: BounceMode.NoBounce,
                value: 0,
                dest: in.senderAddress,
                body: NovaDrawResolved { summary: summary.toCell() },
            });
            receipt.send(SEND_MODE_CARRY_ALL_BALANCE);
        }
        SettleNovaDraw => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val settlementConfig = config.settlement.load();
            var economics = storage.economics.load();
            var settlement = economics.settlement.load();
            assert (
                config.prizeMasterAddress != null && settlementConfig.bankAddress != null &&
                settlementConfig.reserveAddress != null
            ) throw NovaClaimErrors.NotFrozen;
            assert (
                msg.drawId == settlement.drawId && settlement.bankAmountRaw > 0 &&
                settlement.reserveAmountRaw > 0 &&
                settlement.bankState == NATIVE_SETTLEMENT_UNSENT &&
                settlement.reserveState == NATIVE_SETTLEMENT_UNSENT &&
                settlement.bankAmountRaw % 9 == 0 &&
                settlement.bankAmountRaw / 9 == settlement.reserveAmountRaw
            ) throw NovaClaimErrors.InvalidSettlement;
            val settlementDeliveryValue = novaSettlementDeliveryValue(settlementConfig);
            assert (
                in.valueCoins >=
                protocolCallerBudget(
                    settlementConfig.minimumCallerGasRaw,
                    NOVA_SETTLE_GAS_UNITS,
                ) +
                settlementDeliveryValue * 2
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            val principal = settlement.bankAmountRaw + settlement.reserveAmountRaw;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= principal) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(
                preMessageBalance - principal,
                RESERVE_MODE_EXACT_AMOUNT,
            );
            settlement.bankState = NATIVE_SETTLEMENT_PENDING;
            settlement.reserveState = NATIVE_SETTLEMENT_PENDING;
            settlement.reward = NovaSettlementRewardState { initialRecipient: in.senderAddress }.toCell();
            val bankDelivery = settlement.newDelivery(NATIVE_SETTLEMENT_LANE_BANK, in.senderAddress);
            val reserveDelivery = settlement.newDelivery(NATIVE_SETTLEMENT_LANE_RESERVE, in.senderAddress);
            economics.settlement = settlement.toCell();
            storage.economics = economics.toCell();
            storage.save();
            sendNovaSettlementLane(
                settlementConfig,
                settlement,
                settlement.drawId,
                NATIVE_SETTLEMENT_LANE_BANK,
                bankDelivery,
            );
            sendNovaSettlementLane(
                settlementConfig,
                settlement,
                settlement.drawId,
                NATIVE_SETTLEMENT_LANE_RESERVE,
                reserveDelivery,
            );
            refundUnreservedClaimValue(in.senderAddress);
        }
        RetryNovaSettlement => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val settlementConfig = config.settlement.load();
            var economics = storage.economics.load();
            var settlement = economics.settlement.load();
            assert (
                msg.drawId == settlement.drawId &&
                settlement.stateForLane(msg.lane) == NATIVE_SETTLEMENT_RETRYABLE
            ) throw NovaClaimErrors.SettlementNotRetryable;
            assert (
                in.valueCoins >=
                protocolCallerBudget(
                    settlementConfig.minimumCallerGasRaw,
                    NOVA_SETTLE_GAS_UNITS,
                ) +
                novaSettlementDeliveryValue(settlementConfig)
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            val amountRaw = settlement.amountForLane(msg.lane);
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= amountRaw) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance - amountRaw, RESERVE_MODE_EXACT_AMOUNT);
            settlement.setStateForLane(msg.lane, NATIVE_SETTLEMENT_PENDING);
            settlement.setRetryRecipientForLane(msg.lane, in.senderAddress);
            val delivery = settlement.newDelivery(msg.lane, in.senderAddress);
            economics.settlement = settlement.toCell();
            storage.economics = economics.toCell();
            storage.save();
            sendNovaSettlementLane(
                settlementConfig,
                settlement,
                settlement.drawId,
                msg.lane,
                delivery,
            );
            refundUnreservedClaimValue(in.senderAddress);
        }
        ReconcileNovaSettlement => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val settlementConfig = config.settlement.load();
            var economics = storage.economics.load();
            var settlement = economics.settlement.load();
            assert (
                msg.drawId == settlement.drawId &&
                settlement.stateForLane(msg.lane) == NATIVE_SETTLEMENT_PENDING
            ) throw NovaClaimErrors.SettlementNotRetryable;
            assert (
                in.valueCoins >=
                protocolCallerBudget(
                    settlementConfig.minimumCallerGasRaw,
                    NOVA_SETTLE_GAS_UNITS,
                ) +
                novaSettlementDeliveryValue(settlementConfig)
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            settlement.setRetryRecipientForLane(msg.lane, in.senderAddress);
            val delivery = settlement.newDelivery(msg.lane, in.senderAddress);
            economics.settlement = settlement.toCell();
            storage.economics = economics.toCell();
            storage.save();
            sendNovaSettlementAckReconciliation(
                settlementConfig,
                settlement.drawId,
                msg.lane,
                delivery,
            );
            refundUnreservedClaimValue(in.senderAddress);
        }
        NativeSettlementAck => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val settlementConfig = config.settlement.load();
            var economics = storage.economics.load();
            var settlement = economics.settlement.load();
            assert (
                in.senderAddress == settlementLaneAddress(settlementConfig, msg.lane) &&
                msg.delivery != null
            ) throw NovaClaimErrors.InvalidSettlement;
            val delivery = msg.delivery!.load();
            assert (delivery.attemptId > 0) throw NovaClaimErrors.InvalidSettlement;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            if (msg.settlementId < settlement.drawId) {
                // A late receipt cannot affect the next settlement, but its
                // unspent delivery budget still belongs to its original payer.
                refundUnreservedClaimValue(delivery.refundAddress);
                return;
            }
            val reward = settlement.reward.load();
            val latestAttempt = msg.lane == NATIVE_SETTLEMENT_LANE_BANK
                ? reward.bankAttemptId : reward.reserveAttemptId;
            assert (msg.settlementId == settlement.drawId &&
                msg.amountRaw == settlement.amountForLane(msg.lane) &&
                delivery.attemptId <= latestAttempt) throw NovaClaimErrors.InvalidSettlement;
            if (settlement.stateForLane(msg.lane) == NATIVE_SETTLEMENT_ACKED) {
                // Idempotent duplicate ACK from a receipt-backed reconciliation.
                refundUnreservedClaimValue(delivery.refundAddress);
                return;
            }
            assert (
                settlement.stateForLane(msg.lane) == NATIVE_SETTLEMENT_PENDING
            ) throw NovaClaimErrors.InvalidSettlement;
            // Only the attempt whose own receipt first completes this lane
            // earns a retry reward. A delayed initial ACK never rewards a
            // concurrently queued reconciliation.
            if (delivery.attemptId > 1) {
                storage.appendKeeperReward(
                    KEEPER_ACTION_NOTIFICATION_RETRY,
                    settlement.drawId,
                    delivery.refundAddress,
                );
            }
            settlement.setRetryRecipientForLane(msg.lane, null);
            settlement.setStateForLane(msg.lane, NATIVE_SETTLEMENT_ACKED);
            var initialReward = settlement.reward.load();
            if (settlement.bankState == NATIVE_SETTLEMENT_ACKED &&
                settlement.reserveState == NATIVE_SETTLEMENT_ACKED && initialReward.initialRecipient != null) {
                storage.appendKeeperReward(KEEPER_ACTION_SETTLE, settlement.drawId, initialReward.initialRecipient!);
                initialReward.initialRecipient = null;
                settlement.reward = initialReward.toCell();
            }
            economics.settlement = settlement.toCell();
            storage.economics = economics.toCell();
            storage.save();
            refundUnreservedClaimValue(delivery.refundAddress);
        }
        ReportNovaJackpotHit => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val pricing = config.pricing.load();
            var economics = storage.economics.load();
            var gate = economics.jackpotGate.load();
            val draw = storage.liveDraw.load();
            assert (
                pricing.priceAdapterAddress != null && gate.state == NOVA_GATE_WAITING_REPORT &&
                !gate.hasJackpotHit
            ) throw NovaClaimErrors.InvalidJackpotReport;
            assert (
                blockchain.now() < gate.reportDeadline
            ) throw NovaClaimErrors.ReportDeadlinePassed;
            assert (
                in.valueCoins >=
                novaPricingRequestValue(pricing) +
                protocolCallerBudget(
                    pricing.minimumCallerGasRaw,
                    NOVA_JACKPOT_REPORT_GAS_UNITS,
                )
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            val report = msg.report.load();
            val summary = report.summary.load();
            val ticket = report.ticket.load();
            val proofs = report.proofs.load();
            assert (
                summary.drawId == draw.drawId && summary.outcome == NOVA_FINALIZED_OUTCOME &&
                ticket.ticketIndex <
                summary.ticketCount &&
                lotteryTicketTier(config.gameId, summary, ticket) == 1
            ) throw NovaClaimErrors.InvalidJackpotReport;
            assert (
                accumulatorRootFromProof(
                    TREE_HISTORY,
                    64,
                    novaHistoryLeafHash(
                        summary.historyIndex,
                        lotterySummaryHash(contract.getAddress(), config.gameId, summary),
                    ),
                    summary.historyIndex,
                    proofs.historyProof,
                ) ==
                storage.historyRoot
            ) throw NovaClaimErrors.InvalidProof;
            assert (
                accumulatorRootFromProof(
                    TREE_TICKET,
                    32,
                    lotteryTicketLeafHash(
                        contract.getAddress(),
                        config.gameId,
                        summary,
                        ticket,
                    ),
                    ticket.ticketIndex,
                    proofs.ticketProof,
                ) ==
                summary.ticketRoot
            ) throw NovaClaimErrors.InvalidProof;
            assert (gate.currentQueryId < (1 << 64) - 1) throw NovaClaimErrors.InvalidEpoch;
            assert (
                blockchain.now() + pricing.priceResponseSeconds < (1 << 64)
            ) throw NovaClaimErrors.InvalidEpoch;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            gate.state = NOVA_GATE_WAITING_EPOCH;
            gate.currentQueryId += 1;
            gate.priceDeadline = (blockchain.now() + pricing.priceResponseSeconds) as uint64;
            gate.hasJackpotHit = true;
            gate.idleRepricePending = false;
            gate.jackpotRewardRecipient = in.senderAddress;
            gate.repriceRetryRecipient = null;
            economics.jackpotGate = gate.toCell();
            storage.economics = economics.toCell();
            storage.save();
            sendNovaRepriceRequest(pricing, gate, in.senderAddress);
            refundUnreservedClaimValue(in.senderAddress);
        }
        OpenNextNovaDraw => {
            var storage = NovaClaimGameStorage.load();
            var economics = storage.economics.load();
            var gate = economics.jackpotGate.load();
            val draw = storage.liveDraw.load();
            val advancesEmptyDraw = msg.drawId == draw.drawId && gate.state == NOVA_GATE_OPEN &&
                draw.status == NOVA_DRAW_OPEN &&
                draw.ticketCount == 0 &&
                draw.escrowRaw == 0 &&
                blockchain.now() >= draw.closeTime;
            if (advancesEmptyDraw) {
                assert (
                    in.valueCoins >= protocolCallerBudget(0, NOVA_OPEN_NEXT_GAS_UNITS)
                ) throw NovaClaimErrors.InsufficientAttachedValue;
                val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
                assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
                reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
                storage.openNextDraw();
                storage.appendKeeperReward(KEEPER_ACTION_OPEN_EMPTY, draw.drawId, in.senderAddress);
                storage.save();
                refundUnreservedClaimValue(in.senderAddress);
                return;
            }
            val summary = economics.lastFinalizedSummary!.load();
            assert (
                msg.drawId == draw.drawId && gate.state == NOVA_GATE_WAITING_REPORT &&
                !gate.hasJackpotHit
            ) throw NovaClaimErrors.InvalidJackpotReport;
            assert (
                blockchain.now() >= gate.reportDeadline
            ) throw NovaClaimErrors.ReportDeadlineNotReached;
            assert (
                in.valueCoins >= protocolCallerBudget(0, NOVA_OPEN_NEXT_GAS_UNITS)
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            gate.state = NOVA_GATE_OPEN;
            gate.reportDeadline = 0;
            gate.jackpotCarryRaw = summary.jackpotSnapshotRaw;
            economics.jackpotGate = gate.toCell();
            storage.economics = economics.toCell();
            storage.appendKeeperReward(
                KEEPER_ACTION_TIMEOUT_FALLBACK,
                draw.drawId,
                in.senderAddress,
            );
            storage.openNextDraw();
            storage.save();
            refundUnreservedClaimValue(in.senderAddress);
        }
        RequestIdleNovaReprice => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val pricing = config.pricing.load();
            val lifecycle = config.lifecycle.load();
            var economics = storage.economics.load();
            var gate = economics.jackpotGate.load();
            val draw = storage.liveDraw.load();
            assert (
                config.prizeMasterAddress != null && pricing.priceAdapterAddress != null &&
                msg.drawId == draw.drawId &&
                gate.state == NOVA_GATE_OPEN &&
                !gate.hasJackpotHit &&
                !gate.idleRepricePending &&
                closedEmptyPeriods(draw, gate, lifecycle.periodSeconds) >=
                NOVA_IDLE_REPRICE_EMPTY_PERIODS
            ) throw NovaClaimErrors.IdleRepriceNotReady;
            assert (
                in.valueCoins >=
                novaPricingRequestValue(pricing) +
                protocolCallerBudget(
                    pricing.minimumCallerGasRaw,
                    NOVA_IDLE_REPRICE_GAS_UNITS,
                )
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            assert (
                gate.currentQueryId < (1 << 64) - 1 &&
                blockchain.now() + pricing.priceResponseSeconds <
                (1 << 64)
            ) throw NovaClaimErrors.InvalidEpoch;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            gate.state = NOVA_GATE_WAITING_EPOCH;
            gate.currentQueryId += 1;
            gate.priceDeadline = (blockchain.now() + pricing.priceResponseSeconds) as uint64;
            gate.idleRepricePending = true;
            gate.jackpotRewardRecipient = in.senderAddress;
            gate.repriceRetryRecipient = null;
            economics.jackpotGate = gate.toCell();
            storage.economics = economics.toCell();
            storage.save();
            sendNovaRepriceRequest(pricing, gate, in.senderAddress);
            refundUnreservedClaimValue(in.senderAddress);
        }
        RetryNovaReprice => {
            var storage = NovaClaimGameStorage.load();
            val pricing = storage.config.load().pricing.load();
            var economics = storage.economics.load();
            var gate = economics.jackpotGate.load();
            assert (
                gate.state == NOVA_GATE_REPRICE_RETRYABLE && msg.queryId == gate.currentQueryId
            ) throw NovaClaimErrors.RepriceNotRetryable;
            assert (
                in.valueCoins >=
                novaPricingRequestValue(pricing) +
                protocolCallerBudget(
                    pricing.minimumCallerGasRaw,
                    NOVA_REPRICE_RETRY_GAS_UNITS,
                )
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            assert (
                blockchain.now() + pricing.priceResponseSeconds < (1 << 64)
            ) throw NovaClaimErrors.InvalidEpoch;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            gate.state = NOVA_GATE_WAITING_EPOCH;
            gate.priceDeadline = (blockchain.now() + pricing.priceResponseSeconds) as uint64;
            gate.repriceRetryRecipient = in.senderAddress;
            economics.jackpotGate = gate.toCell();
            storage.economics = economics.toCell();
            storage.save();
            sendNovaRepriceRequest(pricing, gate, in.senderAddress);
            refundUnreservedClaimValue(in.senderAddress);
        }
        EpochActivated => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val pricing = config.pricing.load();
            var economics = storage.economics.load();
            var epoch = economics.epoch.load();
            var gate = economics.jackpotGate.load();
            assert (
                pricing.priceAdapterAddress != null &&
                in.senderAddress == pricing.priceAdapterAddress
            ) throw NovaClaimErrors.Unauthorized;
            if (
                msg.queryId == epoch.appliedQueryId &&
                msg.epochId == epoch.epochId
            ) {
                // The epoch was already committed, but its terminal ACK may have
                // been lost. Re-acknowledge without reopening a draw or rewarding
                // the delivery twice; the authenticated Adapter can then clear
                // its notificationPending latch.
                val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
                assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
                reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
                val duplicateAck = createMessage({
                    bounce: BounceMode.NoBounce,
                    value: 0,
                    dest: pricing.priceAdapterAddress,
                    body: EpochAppliedAck {
                        queryId: msg.queryId,
                        epochId: msg.epochId,
                        delivery: msg.delivery,
                        appliedFallback: epoch.fallback,
                    },
                });
                // SAFETY: pre-message Game balance is reserved exactly above;
                // only the authenticated Adapter's retry budget is returned.
                duplicateAck.send(SEND_MODE_CARRY_ALL_BALANCE);
                return;
            }
            assert (
                gate.state == NOVA_GATE_WAITING_EPOCH && msg.queryId == gate.currentQueryId &&
                msg.epochId == epoch.epochId + 1
            ) throw NovaClaimErrors.InvalidEpoch;
            val wasIdleReprice = gate.idleRepricePending;
            if (wasIdleReprice) {
                val idleDraw = storage.liveDraw.load();
                assert (
                    idleDraw.status == NOVA_DRAW_OPEN && idleDraw.ticketCount == 0 &&
                    idleDraw.escrowRaw == 0 &&
                    !gate.hasJackpotHit
                ) throw NovaClaimErrors.InvalidEpoch;
            }
            assert (
                (msg.deliveryKeeper == null && msg.deliveryAction == 0) ||
                (msg.deliveryKeeper != null &&
                    (msg.deliveryAction == KEEPER_ACTION_NOTIFICATION_RETRY ||
                        msg.deliveryAction == KEEPER_ACTION_TIMEOUT_FALLBACK))
            ) throw NovaClaimErrors.InvalidEpoch;
            if (msg.fallback) {
                assert (
                    msg.gramReserveRaw == 0 && msg.stableReserveRaw == 0
                ) throw NovaClaimErrors.InvalidEpoch;
                epoch.fallback = true;
            } else {
                assert (
                    msg.gramReserveRaw > 0 && msg.stableReserveRaw > 0
                ) throw NovaClaimErrors.InvalidEpoch;
                val ticketPriceRaw = targetTicketGram(
                    pricing.targetTicketUsdMicros,
                    msg.gramReserveRaw,
                    msg.stableReserveRaw,
                    pricing.stablecoinDecimals,
                    NovaClaimErrors.InvalidEpoch,
                );
                validateFullTicketCapacity(ticketPriceRaw, NovaClaimErrors.InvalidEpoch);
                val fixedPrizeAmounts = deriveFixedPrizeAmounts(
                    pricing.fixedPrizeTargets,
                    pricing.fixedPrizeTargetCount,
                    msg.gramReserveRaw,
                    msg.stableReserveRaw,
                    pricing.stablecoinDecimals,
                    NovaClaimErrors.InvalidEpoch,
                );
                val minJackRaw = targetGramFloor(
                    pricing.targetMinJackUsdMicros,
                    msg.gramReserveRaw,
                    msg.stableReserveRaw,
                    pricing.stablecoinDecimals,
                    NovaClaimErrors.InvalidEpoch,
                );
                val maxJackRaw = targetGramFloor(
                    pricing.targetMaxJackUsdMicros,
                    msg.gramReserveRaw,
                    msg.stableReserveRaw,
                    pricing.stablecoinDecimals,
                    NovaClaimErrors.InvalidEpoch,
                );
                assert (
                    pricing.fixedPrizeTargetCount == lotteryFixedPrizeSlotCount(config.gameId) &&
                    minJackRaw > 0 &&
                    maxJackRaw >= minJackRaw &&
                    maxJackRaw <
                    (1 << 128)
                ) throw NovaClaimErrors.InvalidEpoch;
                epoch.fallback = false;
                epoch.ticketPriceRaw = ticketPriceRaw;
                epoch.fixedPrizeCount = pricing.fixedPrizeTargetCount;
                epoch.fixedPrizeAmounts = fixedPrizeAmounts;
                epoch.minJackRaw = minJackRaw as uint128;
                epoch.maxJackRaw = maxJackRaw as uint128;
            }
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            epoch.epochId = msg.epochId;
            epoch.appliedQueryId = msg.queryId;
            economics.epoch = epoch.toCell();
            gate.state = NOVA_GATE_OPEN;
            gate.reportDeadline = 0;
            gate.priceDeadline = 0;
            // An idle timeout did not discover a new price. Preserve the old
            // advertised carry; a verified fresh quote alone can reset it.
            if (!wasIdleReprice || !msg.fallback) {
                gate.jackpotCarryRaw = epoch.minJackRaw;
            }
            if (gate.jackpotRewardRecipient != null) {
                storage.appendKeeperReward(
                    wasIdleReprice ? KEEPER_ACTION_IDLE_REPRICE : KEEPER_ACTION_JACKPOT_HIT,
                    storage.liveDraw.load().drawId,
                    gate.jackpotRewardRecipient!,
                );
            }
            if (gate.repriceRetryRecipient != null) {
                storage.appendKeeperReward(
                    KEEPER_ACTION_REPRICE_RETRY,
                    storage.liveDraw.load().drawId,
                    gate.repriceRetryRecipient!,
                );
            }
            if (msg.deliveryKeeper != null) {
                storage.appendKeeperReward(
                    msg.deliveryAction as uint4,
                    storage.liveDraw.load().drawId,
                    msg.deliveryKeeper!,
                );
            }
            gate.jackpotRewardRecipient = null;
            gate.repriceRetryRecipient = null;
            gate.hasJackpotHit = false;
            gate.idleRepricePending = false;
            if (!wasIdleReprice || blockchain.now() >= storage.liveDraw.load().closeTime) {
                storage.openNextDraw();
            }
            if (wasIdleReprice) {
                gate.emptyStreakStartDrawId = storage.liveDraw.load().drawId;
            }
            economics.jackpotGate = gate.toCell();
            storage.economics = economics.toCell();
            storage.save();
            val ack = createMessage({
                bounce: BounceMode.NoBounce,
                value: 0,
                dest: pricing.priceAdapterAddress,
                body: EpochAppliedAck {
                    queryId: msg.queryId,
                    epochId: msg.epochId,
                    delivery: msg.delivery,
                    appliedFallback: epoch.fallback,
                },
            });
            // SAFETY: the complete pre-callback Game balance was reserved; mode 128
            // returns only the authenticated Adapter callback budget with its ACK.
            ack.send(SEND_MODE_CARRY_ALL_BALANCE);
        }
        FreezeNovaClaimGame => {
            var storage = NovaClaimGameStorage.load();
            var config = storage.config.load();
            val lifecycle = config.lifecycle.load();
            var settlementConfig = config.settlement.load();
            var pricing = config.pricing.load();
            val draw = storage.liveDraw.load();
            val economics = storage.economics.load();
            val settlement = economics.settlement.load();
            val epoch = economics.epoch.load();
            val gate = economics.jackpotGate.load();
            val rewards = config.keeperRewards.load();
            val firstTargetTime = lifecycle.firstCloseTime + lifecycle.sealWindowSeconds +
                lifecycle.safetyDelaySeconds;
            assert (
                config.initializerAddress != null && in.senderAddress == config.initializerAddress
            ) throw NovaClaimErrors.Unauthorized;
            assert (config.prizeMasterAddress == null) throw NovaClaimErrors.AlreadyFrozen;
            lotteryGameDescriptor(config.gameId, NovaClaimErrors.InvalidGenesis);
            loadFixedPrizeTargets(
                pricing.fixedPrizeTargets,
                pricing.fixedPrizeTargetCount,
                NovaClaimErrors.InvalidGenesis,
            );
            loadFixedPrizeAmounts(
                epoch.fixedPrizeAmounts,
                epoch.fixedPrizeCount,
                NovaClaimErrors.InvalidGenesis,
            );
            assert (
                storage.historyCount == 0 && storage.historyRoot == historyEmptyRoot() &&
                storage.spentRoot == spendEmptyRoot() &&
                rewards.historyCount == 0 &&
                rewards.historyRoot == keeperEventHistoryEmptyRoot() &&
                economics.lastFinalizedSummary == null &&
                draw.drawId == 0 &&
                draw.closeTime == lifecycle.firstCloseTime &&
                draw.ticketCount == 0 &&
                draw.ticketRoot == ticketEmptyRoot() &&
                draw.escrowRaw == 0 &&
                draw.status == NOVA_DRAW_OPEN &&
                draw.tonEntropy == 0 &&
                draw.expectedRound == 0 &&
                draw.sealBlockLt == 0 &&
                settlement.drawId == 0 &&
                settlement.bankAmountRaw == 0 &&
                settlement.reserveAmountRaw == 0 &&
                settlement.bankState == NATIVE_SETTLEMENT_UNSENT &&
                settlement.reserveState == NATIVE_SETTLEMENT_UNSENT &&
                epoch.epochId == 0 &&
                !epoch.fallback &&
                epoch.ticketPriceRaw > 0 &&
                epoch.fixedPrizeCount == lotteryFixedPrizeSlotCount(config.gameId) &&
                epoch.minJackRaw > 0 &&
                epoch.maxJackRaw >= epoch.minJackRaw &&
                gate.state == NOVA_GATE_OPEN &&
                gate.currentQueryId == 0 &&
                gate.reportDeadline == 0 &&
                gate.priceDeadline == 0 &&
                gate.jackpotCarryRaw == epoch.minJackRaw &&
                !gate.hasJackpotHit &&
                gate.emptyStreakStartDrawId == draw.drawId &&
                !gate.idleRepricePending &&
                pricing.priceAdapterAddress == null &&
                lifecycle.firstCloseTime >= lifecycle.periodSeconds &&
                blockchain.now() <= lifecycle.firstCloseTime - lifecycle.periodSeconds &&
                lifecycle.sealWindowSeconds == 600 &&
                lifecycle.safetyDelaySeconds == 3600 &&
                lifecycle.finalizeWindowSeconds == 86400 &&
                lifecycle.sealQuarantineLtDelta == 1000000000 &&
                lifecycle.drandGenesisTime > 0 &&
                lifecycle.drandPeriodSeconds == 3 &&
                lifecycle.finalizeWindowSeconds <
                lifecycle.periodSeconds &&
                firstTargetTime <
                (1 << 64) &&
                firstTargetTime >= lifecycle.drandGenesisTime &&
                pricing.reportGraceSeconds > 0 &&
                pricing.priceResponseSeconds > 0 &&
                pricing.stablecoinDecimals <= 18 &&
                pricing.targetTicketUsdMicros > 0 &&
                pricing.fixedPrizeTargetCount == lotteryFixedPrizeSlotCount(config.gameId) &&
                pricing.targetMinJackUsdMicros > 0 &&
                pricing.targetMaxJackUsdMicros >= pricing.targetMinJackUsdMicros &&
                pricing.requestValueRaw > 0 &&
                pricing.minimumCallerGasRaw > 0
            ) throw NovaClaimErrors.InvalidGenesis;
            val firstExpectedRound = expectedQuicknetRound(
                lifecycle,
                lifecycle.firstCloseTime,
            );
            val firstRoundTime = quicknetRoundTime(lifecycle, firstExpectedRound);
            assert (
                firstRoundTime >= firstTargetTime &&
                firstRoundTime + lifecycle.finalizeWindowSeconds <
                (1 << 64)
            ) throw NovaClaimErrors.InvalidGenesis;
            assertZeroFrontier(storage.historyFrontier, 64);
            assertZeroFrontier(rewards.historyFrontier, KEEPER_EVENT_HISTORY_DEPTH);
            assertZeroFrontier(draw.ticketFrontier, 32);
            validateFullTicketCapacity(epoch.ticketPriceRaw, NovaClaimErrors.InvalidGenesis);
            val destinations = msg.destinations.load();
            config.prizeMasterAddress = msg.prizeMasterAddress;
            settlementConfig.bankAddress = destinations.prizeBankAddress;
            settlementConfig.reserveAddress = destinations.keeperReserveAddress;
            pricing.priceAdapterAddress = destinations.priceAdapterAddress;
            config.settlement = settlementConfig.toCell();
            config.pricing = pricing.toCell();
            config.initializerAddress = null;
            storage.config = config.toCell();
            storage.save();
        }
        ClaimKeeperReward => {
            val storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val settlement = config.settlement.load();
            val rewards = config.keeperRewards.load();
            assert (
                settlement.reserveAddress != null &&
                in.valueCoins >=
                protocolDynamicBudget(
                    settlement.deliveryGasRaw,
                    NOVA_KEEPER_GRANT_GAS_UNITS,
                    PROTOCOL_KEEPER_GRANT_MESSAGE_HOPS,
                ) +
                protocolCallerBudget(
                    settlement.minimumCallerGasRaw,
                    NOVA_KEEPER_CLAIM_GAS_UNITS,
                )
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            val event = msg.event.load();
            assert (
                event.eventId < rewards.historyCount && event.action < KEEPER_ACTION_COUNT &&
                accumulatorRootFromProof(
                    TREE_HISTORY,
                    KEEPER_EVENT_HISTORY_DEPTH,
                    keeperRewardHistoryLeafHash(contract.getAddress(), event),
                    event.eventId,
                    msg.historyProof,
                ) ==
                rewards.historyRoot
            ) throw NovaClaimErrors.InvalidProof;
            if (event.action == KEEPER_ACTION_SEAL) {
                val eligibility = KeeperSealEligibility.fromCell(msg.eligibility);
                val summary = eligibility.summary.load();
                assert (
                    summary.drawId == event.drawId && summary.outcome == NOVA_FINALIZED_OUTCOME &&
                    accumulatorRootFromProof(
                        TREE_HISTORY,
                        64,
                        novaHistoryLeafHash(
                            summary.historyIndex,
                            lotterySummaryHash(contract.getAddress(), config.gameId, summary),
                        ),
                        summary.historyIndex,
                        eligibility.historyProof,
                    ) ==
                    storage.historyRoot
                ) throw NovaClaimErrors.InvalidProof;
            } else {
                assert (msg.eligibility.beginParse().isEmpty()) throw NovaClaimErrors.InvalidProof;
            }
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            val grant = createMessage({
                bounce: BounceMode.RichBounce,
                value: protocolDynamicBudget(
                    settlement.deliveryGasRaw,
                    NOVA_KEEPER_GRANT_GAS_UNITS,
                    PROTOCOL_KEEPER_GRANT_MESSAGE_HOPS,
                ),
                dest: settlement.reserveAddress,
                body: GrantKeeperReward {
                    event: msg.event,
                    claimedProof: msg.claimedProof,
                    refundAddress: in.senderAddress,
                },
            });
            grant.send(SEND_MODE_PAY_FEES_SEPARATELY);
            refundUnreservedClaimValue(in.senderAddress);
        }
        ClaimNovaPrize => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            val pricing = config.pricing.load();
            var economics = storage.economics.load();
            var gate = economics.jackpotGate.load();
            val draw = storage.liveDraw.load();
            assert (config.prizeMasterAddress != null) throw NovaClaimErrors.NotFrozen;
            val mintMessageValue = novaMintMessageValue(config);
            assert (
                in.valueCoins >=
                protocolCallerBudget(config.minimumClaimGasBudgetRaw, NOVA_CLAIM_GAS_UNITS) +
                mintMessageValue
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            val envelope = msg.claim.load();
            val summary = envelope.summary.load();
            val ticket = envelope.ticket.load();
            val proofs = LotteryAccumulatorProofs.fromCell(envelope.accumulatorProofs);
            assert (
                summary.outcome == NOVA_FINALIZED_OUTCOME && summary.ticketCount > 0 &&
                ticket.ticketIndex <
                summary.ticketCount
            ) throw NovaClaimErrors.InvalidSummary;
            assert (ticket.owner == in.senderAddress) throw NovaClaimErrors.Unauthorized;
            assert (
                accumulatorRootFromProof(
                    TREE_HISTORY,
                    64,
                    novaHistoryLeafHash(
                        summary.historyIndex,
                        lotterySummaryHash(contract.getAddress(), config.gameId, summary),
                    ),
                    summary.historyIndex,
                    proofs.historyProof,
                ) ==
                storage.historyRoot
            ) throw NovaClaimErrors.InvalidProof;
            assert (
                accumulatorRootFromProof(
                    TREE_TICKET,
                    32,
                    lotteryTicketLeafHash(
                        contract.getAddress(),
                        config.gameId,
                        summary,
                        ticket,
                    ),
                    ticket.ticketIndex,
                    proofs.ticketProof,
                ) ==
                summary.ticketRoot
            ) throw NovaClaimErrors.InvalidProof;
            val tier = lotteryTicketTier(config.gameId, summary, ticket);
            val amountRaw = novaPrizeAmountForTier(summary, tier);
            assert (amountRaw > 0) throw NovaClaimErrors.NoPrize;

            // A claim for the current draw's jackpot is itself a permissionless
            // proof of the hit. During the report grace period it atomically starts
            // the same one-shot reprice path as ReportNovaJackpotHit. Old jackpot
            // claims, fixed tiers and idempotent retries never affect later draws.
            val startsReprice = tier == 1 && gate.state == NOVA_GATE_WAITING_REPORT &&
                !gate.hasJackpotHit &&
                summary.drawId == draw.drawId &&
                blockchain.now() <
                gate.reportDeadline;
            if (startsReprice) {
                assert (
                    in.valueCoins >=
                    protocolCallerBudget(
                        config.minimumClaimGasBudgetRaw,
                        NOVA_CLAIM_GAS_UNITS,
                    ) +
                    mintMessageValue +
                    novaPricingRequestValue(pricing)
                ) throw NovaClaimErrors.InsufficientAttachedValue;
                assert (
                    gate.currentQueryId < (1 << 64) - 1 &&
                    blockchain.now() + pricing.priceResponseSeconds <
                    (1 << 64)
                ) throw NovaClaimErrors.InvalidEpoch;
                gate.state = NOVA_GATE_WAITING_EPOCH;
                gate.currentQueryId += 1;
                gate.priceDeadline = (blockchain.now() + pricing.priceResponseSeconds) as uint64;
                gate.hasJackpotHit = true;
                gate.idleRepricePending = false;
                gate.jackpotRewardRecipient = in.senderAddress;
                gate.repriceRetryRecipient = null;
                economics.jackpotGate = gate.toCell();
                storage.economics = economics.toCell();
            }

            val claimId = ((summary.drawId << 32) | ticket.ticketIndex) as uint96;
            val spentLeaf = novaSpentLeafHash(
                contract.getAddress(),
                summary.drawId,
                ticket.ticketIndex,
            );
            val (emptyRoot, updatedRoot) = accumulatorUpdateRootsFromProof(
                TREE_SPEND,
                96,
                spendEmptyLeafHash(),
                spentLeaf,
                claimId,
                proofs.spendProof,
            );
            if (emptyRoot == storage.spentRoot) {
                storage.spentRoot = updatedRoot;
                storage.acceptedClaimCount = incrementNovaDiagnosticCounter(
                    storage.acceptedClaimCount,
                );
            } else {
                assert (
                    accumulatorRootFromProof(
                        TREE_SPEND,
                        96,
                        spentLeaf,
                        claimId,
                        proofs.spendProof,
                    ) ==
                    storage.spentRoot
                ) throw NovaClaimErrors.InvalidProof;
                storage.retriedClaimCount = incrementNovaDiagnosticCounter(
                    storage.retriedClaimCount,
                );
            }
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            storage.save();
            if (startsReprice) {
                sendNovaRepriceRequest(pricing, gate, in.senderAddress);
            }
            sendPrizeMintRequest(
                config,
                mintMessageValue,
                claimId,
                ticket.owner,
                amountRaw,
                envelope.mintProof,
            );
            refundUnreservedClaimValue(ticket.owner);
        }
        RefundNovaTicket => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            assert (
                config.prizeMasterAddress != null &&
                in.valueCoins >=
                protocolCallerBudget(config.minimumClaimGasBudgetRaw, NOVA_REFUND_GAS_UNITS)
            ) throw NovaClaimErrors.InsufficientAttachedValue;
            val envelope = msg.refund.load();
            val summary = envelope.summary.load();
            val ticket = envelope.ticket.load();
            val proofs = LotteryAccumulatorProofs.fromCell(envelope.accumulatorProofs);
            val proofData = summary.proofData.load();
            canonicalLotteryPools(
                config.gameId,
                proofData.winningPools,
                true,
                NovaClaimErrors.InvalidRefund,
            );
            assert (
                summary.outcome == NOVA_CANCELLED_OUTCOME && summary.ticketCount > 0 &&
                summary.ticketCount <= (1 << 32) &&
                proofData.ticketPriceRaw > 0 &&
                summary.jackpotSnapshotRaw == 0 &&
                summary.fixedPrizeCount == 0 &&
                summary.fixedPrizeAmounts == createEmptyCell() &&
                proofData.tonEntropy == 0 &&
                proofData.drandRound == 0 &&
                proofData.drandRandomness == 0 &&
                ticket.ticketIndex <
                summary.ticketCount &&
                ticket.owner == in.senderAddress
            ) throw NovaClaimErrors.InvalidRefund;
            assert (
                accumulatorRootFromProof(
                    TREE_HISTORY,
                    64,
                    novaHistoryLeafHash(
                        summary.historyIndex,
                        lotterySummaryHash(contract.getAddress(), config.gameId, summary),
                    ),
                    summary.historyIndex,
                    proofs.historyProof,
                ) ==
                storage.historyRoot
            ) throw NovaClaimErrors.InvalidProof;
            assert (
                accumulatorRootFromProof(
                    TREE_TICKET,
                    32,
                    lotteryTicketLeafHash(
                        contract.getAddress(),
                        config.gameId,
                        summary,
                        ticket,
                    ),
                    ticket.ticketIndex,
                    proofs.ticketProof,
                ) ==
                summary.ticketRoot
            ) throw NovaClaimErrors.InvalidProof;
            val refundId = ((summary.drawId << 32) | ticket.ticketIndex) as uint96;
            val spentLeaf = novaSpentLeafHash(
                contract.getAddress(),
                summary.drawId,
                ticket.ticketIndex,
            );
            val (emptyRoot, updatedRoot) = accumulatorUpdateRootsFromProof(
                TREE_SPEND,
                96,
                spendEmptyLeafHash(),
                spentLeaf,
                refundId,
                proofs.spendProof,
            );
            assert (emptyRoot == storage.spentRoot) throw NovaClaimErrors.InvalidProof;
            var economics = storage.economics.load();
            assert (
                economics.cancelledRefundLiabilityRaw >= proofData.ticketPriceRaw
            ) throw NovaClaimErrors.UnsafeBalance;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (
                preMessageBalance >= proofData.ticketPriceRaw
            ) throw NovaClaimErrors.UnsafeBalance;
            storage.spentRoot = updatedRoot;
            economics.cancelledRefundLiabilityRaw -= proofData.ticketPriceRaw;
            storage.economics = economics.toCell();
            reserveGramsOnBalance(
                preMessageBalance - proofData.ticketPriceRaw,
                RESERVE_MODE_EXACT_AMOUNT,
            );
            storage.save();
            // The ticket owner is the authenticated sender. A non-bounceable native
            // transfer is terminal on TON: even a recipient contract compute failure
            // cannot return the already-spent leaf for a second withdrawal.
            val refund = createMessage({
                bounce: BounceMode.NoBounce,
                value: proofData.ticketPriceRaw as coins,
                dest: ticket.owner,
            });
            refund.send(SEND_MODE_PAY_FEES_SEPARATELY);
            refundUnreservedClaimValue(ticket.owner);
        }
        PrizeMintAccepted => {
            var storage = NovaClaimGameStorage.load();
            val config = storage.config.load();
            assert (
                config.prizeMasterAddress != null &&
                in.senderAddress == config.prizeMasterAddress &&
                msg.gameId == config.gameId
            ) throw NovaClaimErrors.Unauthorized;
            val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            storage.mintAckCount = incrementNovaDiagnosticCounter(storage.mintAckCount);
            storage.save();
            refundUnreservedClaimValue(msg.recipient);
        }
        else => {
            assert (in.body.isEmpty()) throw 0xFFFF;
        }
    }
}

fun onBouncedMessage(in: InMessageBounced) {
    var storage = NovaClaimGameStorage.load();
    val config = storage.config.load();
    val settlementConfig = config.settlement.load();
    val pricing = config.pricing.load();
    var economics = storage.economics.load();
    var settlement = economics.settlement.load();
    val isSettlementSender = (settlementConfig.bankAddress != null &&
        in.senderAddress == settlementConfig.bankAddress) ||
        (settlementConfig.reserveAddress != null &&
            in.senderAddress == settlementConfig.reserveAddress);
    if (isSettlementSender && in.bouncedBody.preloadUint(32) == 0xFFFFFFFE) {
        val rich = RichBounceBody.fromSlice(in.bouncedBody);
        val opcode = rich.originalBody.beginParse().preloadUint(32);
        var settlementId = 0;
        var lane = 0;
        var amountRaw = 0;
        var delivery: Cell<NativeSettlementDelivery>? = null;
        val receiptOnly = opcode == 0x5253414B;
        if (receiptOnly) {
            val request = RetryNativeSettlementAck.fromCell(rich.originalBody);
            settlementId = request.settlementId;
            lane = request.lane;
            delivery = request.delivery;
        } else if (opcode == 0x42444550) {
            val request = BankDeposit.fromCell(rich.originalBody);
            settlementId = request.queryId;
            lane = NATIVE_SETTLEMENT_LANE_BANK;
            amountRaw = request.amountRaw;
            delivery = request.delivery;
        } else if (opcode == 0x52444550) {
            val request = ReserveDeposit.fromCell(rich.originalBody);
            settlementId = request.settlementId;
            lane = NATIVE_SETTLEMENT_LANE_RESERVE;
            amountRaw = request.amountRaw;
            delivery = request.delivery;
        } else {
            return;
        }
        assert (in.senderAddress == settlementLaneAddress(settlementConfig, lane) &&
            delivery != null) throw NovaClaimErrors.InvalidSettlement;
        val context = delivery!.load();
        val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
        assert (preMessageBalance >= 0) throw NovaClaimErrors.UnsafeBalance;
        if (receiptOnly) {
            // A bounce always returns the remainder to its own payer, even if
            // a newer retry or terminal ACK has already changed the lane.
            if (settlementId == settlement.drawId &&
                settlement.stateForLane(lane) == NATIVE_SETTLEMENT_PENDING) {
                val reward = settlement.reward.load();
                val latestAttempt = lane == NATIVE_SETTLEMENT_LANE_BANK
                    ? reward.bankAttemptId : reward.reserveAttemptId;
                if (context.attemptId == latestAttempt) {
                    settlement.setRetryRecipientForLane(lane, null);
                    economics.settlement = settlement.toCell();
                    storage.economics = economics.toCell();
                    storage.save();
                }
            }
            reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
            refundUnreservedClaimValue(context.refundAddress);
            return;
        }
        if (settlementId == settlement.drawId &&
            amountRaw == settlement.amountForLane(lane) &&
            settlement.stateForLane(lane) == NATIVE_SETTLEMENT_PENDING &&
            in.valueCoins >= amountRaw) {
            settlement.setStateForLane(lane, NATIVE_SETTLEMENT_RETRYABLE);
            settlement.setRetryRecipientForLane(lane, null);
            economics.settlement = settlement.toCell();
            storage.economics = economics.toCell();
            storage.save();
            // Returned ticket principal is reserved, never refunded as gas.
            reserveGramsOnBalance(preMessageBalance + amountRaw, RESERVE_MODE_EXACT_AMOUNT);
            refundUnreservedClaimValue(context.refundAddress);
        }
        return;
    }
    if (
        pricing.priceAdapterAddress != null && in.senderAddress == pricing.priceAdapterAddress &&
        in.bouncedBody.preloadUint(32) == 0xFFFFFFFF
    ) {
        in.bouncedBody.skipBouncedPrefix();
        val opcode = in.bouncedBody.loadUint(32);
        val queryId = in.bouncedBody.loadUint(64);
        var gate = economics.jackpotGate.load();
        if (
            opcode == 0x52505251 && gate.state == NOVA_GATE_WAITING_EPOCH &&
            queryId == gate.currentQueryId
        ) {
            gate.state = NOVA_GATE_REPRICE_RETRYABLE;
            gate.repriceRetryRecipient = null;
            economics.jackpotGate = gate.toCell();
            storage.economics = economics.toCell();
            storage.save();
        }
        return;
    }
    if (
        config.prizeMasterAddress == null || in.senderAddress != config.prizeMasterAddress ||
        in.bouncedBody.preloadUint(32) != 0xFFFFFFFE
    ) {
        return;
    }
    val rich = RichBounceBody.fromSlice(in.bouncedBody);
    val request = IssuePrizeTokens.fromCell(rich.originalBody);
    if (request.gameId != config.gameId) {
        return;
    }
    val preMessageBalance = contract.getOriginalBalance() - in.valueCoins;
    if (preMessageBalance < 0) {
        return;
    }
    reserveGramsOnBalance(preMessageBalance, RESERVE_MODE_EXACT_AMOUNT);
    storage.mintBounceCount = incrementNovaDiagnosticCounter(storage.mintBounceCount);
    storage.save();
    refundUnreservedClaimValue(request.recipient);
}

get fun currentHistoryRoot(): int {
    return NovaClaimGameStorage.load().historyRoot;
}

get fun currentGameId(): int {
    return NovaClaimGameStorage.load().config.load().gameId;
}

get fun currentSpentRoot(): int {
    return NovaClaimGameStorage.load().spentRoot;
}

get fun acceptedClaimCount(): int {
    return NovaClaimGameStorage.load().acceptedClaimCount;
}

get fun retriedClaimCount(): int {
    return NovaClaimGameStorage.load().retriedClaimCount;
}

get fun mintAckCount(): int {
    return NovaClaimGameStorage.load().mintAckCount;
}

get fun mintBounceCount(): int {
    return NovaClaimGameStorage.load().mintBounceCount;
}

get fun currentLiveDraw(): NovaLiveDraw {
    return NovaClaimGameStorage.load().liveDraw.load();
}

get fun currentSealQuarantine(): NovaSealQuarantineState {
    val storage = NovaClaimGameStorage.load();
    val lifecycle = storage.config.load().lifecycle.load();
    val draw = storage.liveDraw.load();
    val currentBlockLt = blockchain.currentBlockLogicalTime();
    val unlockBlockLt = draw.sealBlockLt + lifecycle.sealQuarantineLtDelta;
    return NovaSealQuarantineState {
        sealBlockLt: draw.sealBlockLt,
        unlockBlockLt: unlockBlockLt as uint64,
        currentBlockLt: currentBlockLt as uint64,
        active: draw.status == NOVA_DRAW_SEALED && currentBlockLt < unlockBlockLt,
    };
}

get fun currentSettlement(): NovaSettlementState {
    return NovaClaimGameStorage.load().economics.load().settlement.load();
}

get fun currentEpoch(): NovaMonetaryEpoch {
    return NovaClaimGameStorage.load().economics.load().epoch.load();
}

get fun currentJackpotGate(): NovaJackpotGateState {
    return NovaClaimGameStorage.load().economics.load().jackpotGate.load();
}

get fun currentKeeperRewards(): NovaKeeperRewardState {
    return NovaClaimGameStorage.load().config.load().keeperRewards.load();
}

get fun cancelledRefundLiabilityRaw(): int {
    return NovaClaimGameStorage.load().economics.load().cancelledRefundLiabilityRaw;
}

get fun finalizedSummary(): LotteryDrawSummary {
    return NovaClaimGameStorage.load().economics.load().lastFinalizedSummary!.load();
}
