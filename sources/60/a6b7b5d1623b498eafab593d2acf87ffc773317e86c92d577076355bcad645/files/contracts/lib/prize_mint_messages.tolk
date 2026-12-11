const PRIZE_MINT_DEPTH = 99

struct (0x4953505A) IssuePrizeTokens {
    claimId: uint96
    gameId: uint3
    recipient: address
    amountRaw: coins
    mintProof: cell
}

struct (0x4D494E41) PrizeMintAccepted {
    claimId: uint96
    gameId: uint3
    recipient: address
    amountRaw: coins
    duplicate: bool
}

struct PrizeMintDeliveryContext {
    gameId: uint3
    claimId: uint96
    recipient: address
    amountRaw: coins
}

struct PrizeMintRetryVoucherStorage {
    masterAddress: address
    gameId: uint3
    claimId: uint96
    recipient: address
    amountRaw: uint128
    active: bool
}

struct (0x414D5259) ActivatePrizeMintRetry {
    queryId: uint64
}

struct (0x454D5259) ExecutePrizeMintRetry {
    mintProof: cell
}

struct (0x41554D52) AuthorizedPrizeMintRetry {
    gameId: uint3
    claimId: uint96
    recipient: address
    amountRaw: uint128
    mintProof: cell
}
