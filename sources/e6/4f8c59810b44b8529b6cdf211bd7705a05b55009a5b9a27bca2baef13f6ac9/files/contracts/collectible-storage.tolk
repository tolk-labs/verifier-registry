import "collectible-messages"

struct CollectibleOrderTerms {
    nftItem: address
    feeWallet: address
    totalPrice: coins
}

struct CollectibleOrderLive {
    privateTaker: address?
    pendingBuyer: address?
    pendingQueryId: uint64
    pendingReserve: coins // order balance before the action; top-ups never become buyer change
    // Set only after a paid sale: a completed sale can never sweep the configured item.
    completedBuyer: address?
}

struct CollectibleOrderStorage {
    status: uint8
    factory: address
    maker: address
    nonce: uint64
    terms: Cell<CollectibleOrderTerms>?
    live: Cell<CollectibleOrderLive>?
}

fun CollectibleOrderStorage.load(): CollectibleOrderStorage {
    return CollectibleOrderStorage.fromCell(contract.getData());
}

fun CollectibleOrderStorage.save(self) {
    contract.setData(self.toCell());
}

struct CollectibleFactoryStorage {
    admin: address
    pendingAdmin: address?
    feeWallet: address
    maxOrderNano: coins
    paused: bool
}

fun CollectibleFactoryStorage.load(): CollectibleFactoryStorage {
    return CollectibleFactoryStorage.fromCell(contract.getData());
}

fun CollectibleFactoryStorage.save(self) {
    contract.setData(self.toCell());
}

fun initialCollectibleOrderStorage(factory: address, maker: address, nonce: uint64): CollectibleOrderStorage {
    return { status: 0, factory, maker, nonce, terms: null, live: null };
}

struct CollectibleOrderDataReply {
    status: uint8
    factory: address
    maker: address
    nonce: uint64
    nftItem: address?
    feeWallet: address?
    totalPrice: coins
    privateTaker: address?
    pendingBuyer: address?
    pendingQueryId: uint64
    pendingReserve: coins
    completedBuyer: address?
}

struct CollectibleFillQuoteReply {
    cost: coins
    takerFee: coins
    makerFee: coins
    takerPays: coins
    makerGets: coins
}
