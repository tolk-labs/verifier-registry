const KEEPER_ACTION_SEAL = 0
const KEEPER_ACTION_FINALIZE = 1
const KEEPER_ACTION_JACKPOT_HIT = 2
const KEEPER_ACTION_REPRICE_RETRY = 3
const KEEPER_ACTION_NOTIFICATION_RETRY = 4
const KEEPER_ACTION_TIMEOUT_FALLBACK = 5
const KEEPER_ACTION_IDLE_REPRICE = 6
const KEEPER_ACTION_SETTLE = 7
const KEEPER_ACTION_CANCEL = 8
const KEEPER_ACTION_OPEN_EMPTY = 9
const KEEPER_ACTION_CHALLENGE = 10
const KEEPER_ACTION_COUNT = 11

/// Immutable fact created by Game after a useful permissionless action. The
/// event id is also its append-only history index.
struct KeeperRewardEvent {
    eventId: uint64
    drawId: uint64
    action: uint4
    recipient: address
}

fun keeperRewardHistoryLeafHash(gameAddress: address, event: KeeperRewardEvent): uint256 {
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f4b45455045525f5245574152445f4556454e54".hexToSlice(),
        )
        .storeUint(2, 8)
        .storeAddress(gameAddress)
        .storeUint(event.eventId, 64)
        .storeUint(event.drawId, 64)
        .storeUint(event.action, 4)
        .storeAddress(event.recipient)
        .endCell()
        .hash();
}

fun keeperRewardClaimedLeafHash(gameAddress: address, event: KeeperRewardEvent): uint256 {
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f4b45455045525f5245574152445f434c41494d4544".hexToSlice(),
        )
        .storeUint(2, 8)
        .storeAddress(gameAddress)
        .storeUint(event.eventId, 64)
        .storeUint(event.drawId, 64)
        .storeUint(event.action, 4)
        .storeAddress(event.recipient)
        .endCell()
        .hash();
}

/// Permissionless claim submitted to Game. Game verifies history inclusion;
/// Keeper Reserve independently proves and records `unclaimed -> claimed`.
struct (0x434B5257) ClaimKeeperReward {
    event: Cell<KeeperRewardEvent>
    historyProof: cell
    claimedProof: cell
    eligibility: cell
}

/// Authenticated Game instruction. The amount is deliberately absent: Keeper
/// Reserve derives it from an immutable gas-unit policy and current chain fees.
struct (0x4B525744) GrantKeeperReward {
    event: Cell<KeeperRewardEvent>
    claimedProof: cell
    refundAddress: address
}

struct (0x4B524143) KeeperRewardAck {
    eventId: uint64
    action: uint4
    recipient: address
    amountRaw: coins
}

/// Anyone may trigger forwarding of the balance above the dynamic keeper
/// target to the immutable treasury. The caller can never select a recipient.
struct (0x4B535750) SweepKeeperSurplus {}
