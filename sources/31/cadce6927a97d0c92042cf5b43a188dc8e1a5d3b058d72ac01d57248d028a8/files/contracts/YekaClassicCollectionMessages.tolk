import "NftMessages"
import "NftTypes"
import "YekaClassicTypes"

struct (0x79444d01) SetClassicMaxItems {
    queryId: uint64
    maxItems: uint64
}

struct (0x79444d02) PrepareClassicEdition {
    queryId: uint64
    itemIndex: uint64
    expectedVersion: uint64
    price: coins
    content: string
}

struct (0x79444d03) ApproveClassicEdition {
    queryId: uint64
    itemIndex: uint64
    expectedPrice: coins
    expectedVersion: uint64
    contentHash: uint256
}

struct (0x79444d04) RequestPreparedClassicEdition {
    queryId: uint64
    itemIndex: uint64
}

struct (0x79444d05) ResponsePreparedClassicEdition {
    queryId: uint64
    itemIndex: uint64
    nextItemIndex: uint64
    maxItems: uint64
    adminAddress: address
    royaltyParams: Cell<RoyaltyParams>
    preparedEdition: Cell<ClassicPreparedEdition>
}

struct (0x79444d06) SetClassicEditionPrice {
    queryId: uint64
    itemIndex: uint64
    expectedVersion: uint64
    price: coins
}

// NFT Item init/ack remains unchanged; only Controller -> Collection is versioned.
struct (0x79444d07) DeployClassicNft {
    queryId: uint64
    itemIndex: uint64
    expectedVersion: uint64
    initParams: Cell<NftItemInitAtDeployment>
}
