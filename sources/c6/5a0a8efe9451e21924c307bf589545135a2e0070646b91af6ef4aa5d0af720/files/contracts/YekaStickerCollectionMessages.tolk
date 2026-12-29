import "NftMessages"

// ST01-C planned distinct collection initialization and confirmation.
struct (0x79535406) StickerCollectionInit {
    queryId: uint64
    collectionId: uint64
    minimumStorageReserve: coins
}

struct (0xF9535401) StickerCollectionReady {
    queryId: uint64
    collectionId: uint64
}

struct (0x79535405) DeployStickerItem {
    queryId: uint64
    itemIndex: uint64
    collectionContribution: coins // Maximum, not a fixed fee.
    collectionReserveTarget: coins
    initParams: Cell<NftItemInitAtDeployment>
}

struct (0xF9535402) StickerNftConfirmed {
    queryId: uint64
    itemIndex: uint64
}

struct (0xF9535403) StickerNftFailed {
    queryId: uint64
    itemIndex: uint64
}

// Retry only a positively bounced terminal receipt; attached funding is
// for the original pending mint, not a new NFT or a refund to the caller.
struct (0x79535407) RequestStickerStatus {
    queryId: uint64
}
