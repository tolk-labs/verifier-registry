import "@contracts/common/nft/manifest"

// Retry a specific NFT delivery. The escrow derives the recipient from the deposit
// and settlement outcome; the caller cannot supply one.
struct (0x524e4654) RetryNftDelivery {
    queryId: uint64
    nft: address
}

struct (0x584e4652) TriggerNftDeliveryRetry {
    // "XNFR"
    offerId: uint128
    nft: address
    deliveryQueryId: uint64
}

// The recipient can acknowledge an already received refund after its NFT receipt was lost.
// An unanswered transfer must first complete or bounce; acknowledgement cannot race a transfer.
struct (0x434e4652) ConfirmNftDelivery {
    nft: address
}

// Recovery for an unknown NFT held by a closed escrow without a TEP-62 notification.
// After the timelock, the configured threshold authority selects its recipient.
// This command constructs only an NFT transfer and cannot access recorded assets.
struct (0x52554e58) RecoverUnexpectedNft {
    // "RUNX"
    recoveryId: uint64
    nft: address
    recipient: address
}

// A lost ownership_assigned hides the refund wallet. Proof against the accepted manifest
// authorizes a closed-escrow refund without admitting a deposit.
struct (0x50524e46) ProveNftRefund {
    nft: address
    recipient: address
    proof: Cell<NftManifestProof>
}

// Readmission requires an existing execution binding and proof of its refund owner.
// The request alone proves no custody; only the NFT's new callback credits the deposit.
struct (0x524e4641) RecoverNftAdmission {
    queryId: uint64
    offerExecutionNumber: uint32
    nft: address
    recipient: address
    proof: Cell<NftManifestProof>
}
