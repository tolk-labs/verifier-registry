/// Game-neutral immutable draw/ticket records. Concrete message opcodes live in
/// the Game ABI, while these cells are shared by all seven immutable instances.
struct LotteryDrawProofData {
    ticketPriceRaw: uint128
    tonEntropy: uint256
    drandRound: uint64
    drandRandomness: uint256
    winningPools: cell
}

struct LotteryDrawSummary {
    historyIndex: uint64
    drawId: uint64
    ticketCount: uint64
    ticketRoot: uint256
    outcome: uint8
    jackpotSnapshotRaw: uint128
    fixedPrizeCount: uint5
    fixedPrizeAmounts: cell
    proofData: Cell<LotteryDrawProofData>
}

struct LotteryTicketRecord {
    ticketIndex: uint32
    owner: address
    nonce: uint256
    selections: cell
}

/// Root has four refs: summary, ticket, accumulator proofs, master mint proof.
struct LotteryClaimEnvelope {
    summary: Cell<LotteryDrawSummary>
    ticket: Cell<LotteryTicketRecord>
    accumulatorProofs: cell
    mintProof: cell
}

/// Refunds need no mint proof: history, ticket and global-spend proofs are sufficient.
struct LotteryRefundEnvelope {
    summary: Cell<LotteryDrawSummary>
    ticket: Cell<LotteryTicketRecord>
    accumulatorProofs: cell
}

/// Exactly three refs: history, ticket and global-spend proof snakes.
struct LotteryAccumulatorProofs {
    historyProof: cell
    ticketProof: cell
    spendProof: cell
}

struct LotteryJackpotReportProofs {
    historyProof: cell
    ticketProof: cell
}

struct LotteryJackpotReport {
    summary: Cell<LotteryDrawSummary>
    ticket: Cell<LotteryTicketRecord>
    proofs: Cell<LotteryJackpotReportProofs>
}

struct LotteryFreezeDestinations {
    prizeBankAddress: address
    keeperReserveAddress: address
    priceAdapterAddress: address
}
