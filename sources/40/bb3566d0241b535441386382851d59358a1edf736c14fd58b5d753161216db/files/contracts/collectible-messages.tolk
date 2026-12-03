import "messages"

struct CollectibleOrderRequest {
    nftItem: address
    totalPrice: coins
    privateTaker: address?
}

struct (0x4f544e31) CreateCollectibleOrder {
    queryId: uint64
    nonce: uint64
    request: Cell<CollectibleOrderRequest>
}

struct (0x4f544e32) InitCollectibleOrder {
    queryId: uint64
    feeWallet: address
    request: Cell<CollectibleOrderRequest>
}

struct (0x4f544e33) FillCollectibleOrder {
    queryId: uint64
}

struct (0x4f544e34) CancelCollectibleOrder {
    queryId: uint64
}

// Recover a stray NFT, or the configured item after a pre-activation cancel. Never available live/pending.
struct (0x4f544e35) SweepCollectible {
    queryId: uint64
    nftItem: address
}

struct (0x4f544e41) CollectibleSetPaused {
    queryId: uint64
    paused: bool
}

struct (0x4f544e42) CollectibleRaiseCap {
    queryId: uint64
    newMaxOrderNano: coins
}

struct (0x4f544e43) CollectibleProposeAdmin {
    queryId: uint64
    newAdmin: address
}

struct (0x4f544e44) CollectibleClaimAdmin {
    queryId: uint64
}

// TEP-62 item messages. Telegram gifts, usernames and anonymous numbers implement these.
struct (0x5fcc3d14) NftTransfer {
    queryId: uint64
    newOwner: address
    responseDestination: address?
    customPayload: cell?
    forwardTonAmount: coins
    @abi.clientType(PayloadInline | PayloadInRef)
    forwardPayload: ForwardPayloadRemainder
}

struct (0x05138d91) NftOwnershipAssigned {
    queryId: uint64
    previousOwner: address?
    @abi.clientType(PayloadInline | PayloadInRef)
    forwardPayload: ForwardPayloadRemainder
}

struct (0xd53276db) NftExcesses {
    queryId: uint64
}
