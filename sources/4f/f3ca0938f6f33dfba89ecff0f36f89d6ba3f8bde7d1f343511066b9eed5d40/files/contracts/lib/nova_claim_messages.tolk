import "game_claim_records"

const NOVA_GAME_ID = 6
const NOVA_FINALIZED_OUTCOME = 1
const NOVA_CANCELLED_OUTCOME = 2
const NOVA_PICK_COUNT = 5
const NOVA_RANGE_MAX = 34

struct (0x46524E56) FreezeNovaClaimGame {
    prizeMasterAddress: address
    destinations: Cell<LotteryFreezeDestinations>
}

struct (0x434C4E56) ClaimNovaPrize {
    claim: Cell<LotteryClaimEnvelope>
}

struct (0x43414E56) CancelNovaDraw {
    drawId: uint64
}

struct (0x52464E56) RefundNovaTicket {
    refund: Cell<LotteryRefundEnvelope>
}

struct (0x42554E56) BuyNovaTicket {
    queryId: uint64
    nonce: uint256
    selections: cell
}

struct (0x41434E56) NovaTicketAccepted {
    queryId: uint64
    drawId: uint64
    ticketIndex: uint32
    ticketSecret: uint256
}

/// Public receipt emitted by every successful seal. `tonEntropy` is derived
/// from the transaction RANDSEED and cannot be reconstructed later from input
/// messages alone, so committing it here makes archive-only indexer replay
/// independent from transient contract state snapshots.
struct (0x53524E56) NovaDrawSealed {
    drawId: uint64
    ticketCount: uint64
    ticketRoot: uint256
    tonEntropy: uint256
    expectedRound: uint64
    sealBlockLt: uint64
}

/// Public receipt emitted after either finalization or cancellation. The exact
/// summary cell is also hashed into the append-only draw history accumulator.
struct (0x52564E56) NovaDrawResolved {
    summary: Cell<LotteryDrawSummary>
}

struct (0x53454E56) SealNovaDraw {
    drawId: uint64
}

struct (0x464E4E56) FinalizeNovaDraw {
    drawId: uint64
    round: uint64
    signature: cell
}

/// Permissionless proof that the selected Quicknet beacon was already available
/// before the draw's post-seal chain-progress quarantine ended.
struct (0x45504E56) ChallengePrematureNovaBeacon {
    drawId: uint64
    round: uint64
    signature: cell
}

struct (0x53544E56) SettleNovaDraw {
    drawId: uint64
}

struct (0x52534E56) RetryNovaSettlement {
    drawId: uint64
    lane: uint8
}

struct (0x52414E56) ReconcileNovaSettlement {
    drawId: uint64
    lane: uint8
}

struct (0x4A524E56) ReportNovaJackpotHit {
    report: Cell<LotteryJackpotReport>
}

struct (0x4F504E56) OpenNextNovaDraw {
    drawId: uint64
}

/// A per-Game, permissionless recovery after four complete weekly windows
/// without a ticket. The Game verifies the streak from its own immutable
/// schedule; the caller does not supply a count or a price.
struct (0x49524E56) RequestIdleNovaReprice {
    drawId: uint64
}

struct (0x52504E56) RetryNovaReprice {
    queryId: uint64
}
