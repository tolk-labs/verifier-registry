import "NftTypes"

// The project sets these parameters in StateInit. No royalty setter,
// creator approval, prepared edition, price, sale or bid state.
struct (0x59435401) StickerCollectionStorage {
    adminAddress: address
    nextItemIndex: uint64
    collectionId: uint64
    maxItems: uint64
    content: Cell<CollectionContent>
    nftItemCode: cell
    royaltyParams: Cell<RoyaltyParams>
    lastRequestId: uint64 = 0
    pendingContribution: coins? = null
    lastConfirmed: bool = false
    // Explicit project-configured funding, not a price or a fee retained here.
    mintExecutionBudget: coins
    itemStorageFunding: coins
}
