import "@contracts/common/nft/manifest"
import "@contracts/common/offer/wallets"

// Each contributor sends the same binding before its assets. The first call creates the
// execution; later calls confirm contributors independently of wallet transaction order.
struct (0x4143434f) StartOfferExecution {
    // "ACCO"
    queryId: uint64
    offerExecutionNumber: uint32
    validUntil: uint32
    allowedContributorWallets: OfferWallets
    takerNftManifest: NftManifestCommitment
    // The first binding fixes the recipient; every contributor confirms it. The recipient need not sign.
    takerSettlementWallet: address
    // The signer's TON principal and side fee are applied atomically with the binding.
    paymentAmount: coins = 0
    sideFeeAmount: coins = 0
}

struct (0x464e444f) DepositOfferPayment {
    // "FNDO"
    queryId: uint64
    offerExecutionNumber: uint32
    paymentAmount: coins
    sideFeeAmount: coins = 0
}

struct (0x4255594f) BuyOffer {
    // "BUYO": binds a separate recipient and accepts the full TON sale payment atomically.
    queryId: uint64
    offerExecutionNumber: uint32
    paymentAmount: coins
    allowedContributorWallets: OfferWallets
    takerSettlementWallet: address
}

struct (0x524c5341) ReleaseOfferExecutionAttempt {
    // "RLSA"
    queryId: uint64
    offerExecutionNumber: uint32
}

struct (0x4558504f) ExpireOffer {
    // "EXPO"
    queryId: uint64
}

struct (0x52534d4f) ResumeSettlement {
    // "RSMO"
    queryId: uint64
}

// External triggers use separate opcodes because the escrow reserve funds them; internal
// sender authority and attached-value rules do not apply.
struct (0x5845584f) TriggerExactOfferExpiry {
    offerId: uint128
    expiresAt: uint32
}

struct (0x58524c4f) TriggerExactExpiredExecutionRelease {
    offerId: uint128
    offerExecutionNumber: uint32
}
