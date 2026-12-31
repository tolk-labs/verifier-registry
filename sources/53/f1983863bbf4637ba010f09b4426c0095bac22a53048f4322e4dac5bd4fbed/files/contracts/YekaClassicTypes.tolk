import "NftTypes"

const CLASSIC_PROTOCOL_VERSION = 2
const CLASSIC_VERSION_CHANGED = 790

// Independent StateInit layout. No legacy storage reinterpretation.
struct (0x59434302) ClassicCollectionStorage {
    adminAddress: address
    nextItemIndex: uint64
    collectionId: uint64
    content: Cell<CollectionContent>
    nftItemCode: cell
    royaltyParams: Cell<RoyaltyParams>
    maxItems: uint64
    preparedEditions: map<uint64, ClassicPreparedEdition>
    pendingMintQueryId: uint64
    pendingMintIndex: uint64
}

struct ClassicPreparedEdition {
    content: string
    price: coins
    version: uint64
    creatorApproved: bool
}

struct ClassicEditionBinding {
    version: uint64
    contentHash: uint256
}

fun ClassicCollectionStorage.load(): ClassicCollectionStorage {
    return ClassicCollectionStorage.fromCell(contract.getData());
}

fun ClassicCollectionStorage.save(self) {
    contract.setData(self.toCell());
}
