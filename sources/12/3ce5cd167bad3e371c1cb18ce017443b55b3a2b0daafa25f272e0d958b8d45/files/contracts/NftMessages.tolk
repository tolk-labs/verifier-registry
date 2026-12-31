import "NftTypes"
import "messages"

struct NftItemInitAtDeployment {
    ownerAddress: address
    content: string
    mintQueryId: uint64
    ackAddress: address
}

struct (0x693d3950) RequestRoyaltyParams {
    queryId: uint64
}

struct (0xa8cb00ad) ResponseRoyaltyParams {
    queryId: uint64
    royaltyParams: RoyaltyParams
}

struct (0x00000001) DeployNft {
    queryId: uint64
    itemIndex: uint64
    attachTonAmount: coins
    initParams: Cell<NftItemInitAtDeployment>
}

struct (0x00000002) BatchDeployNfts {
    queryId: uint64
    deployList: map<uint64, BatchDeployDictItem>
}

struct BatchDeployDictItem {
    attachTonAmount: coins
    initParams: Cell<NftItemInitAtDeployment>
}

struct (0x00000003) ChangeCollectionAdmin {
    queryId: uint64
    newAdminAddress: address
}

struct (0x79434d01) SetArtworkMaxItems {
    queryId: uint64
    maxItems: uint64
}

struct (0x79434d02) PrepareArtworkEdition {
    queryId: uint64
    itemIndex: uint64
    content: string
}

struct (0x79434d03) ApproveArtworkEdition {
    queryId: uint64
    itemIndex: uint64
    expectedPrice: coins
    contentHash: uint256
}

struct (0x79434d04) RequestPreparedArtworkEdition {
    queryId: uint64
    itemIndex: uint64
}

struct (0x79434d05) ResponsePreparedArtworkEdition {
    queryId: uint64
    itemIndex: uint64
    primaryPrice: coins
    nextItemIndex: uint64
    maxItems: uint64
    adminAddress: address
    royaltyParams: Cell<RoyaltyParams>
    preparedEdition: Cell<ArtworkPreparedEdition>
}

struct (0x79434d06) SetArtworkPrimaryPrice {
    queryId: uint64
    primaryPrice: coins
}

struct (0x2fcb26a2) RequestStaticData {
    queryId: uint64
}

struct (0x8b771735) ResponseStaticData {
    queryId: uint64
    itemIndex: uint256
    collectionAddress: address
}

struct (0x7a4b9101) MintLegAcknowledgement {
    queryId: uint64
    leg: uint8
    itemIndex: uint64
}

struct (0x05138d91) NotificationForNewOwner {
    queryId: uint64
    oldOwnerAddress: address
    @abi.clientType(PayloadInline | PayloadInRef)
    payload: RemainingBitsAndRefs
}

struct (0x5fcc3d14) AskToChangeOwnership {
    queryId: uint64
    newOwnerAddress: address
    sendExcessesTo: address?
    customPayload: cell?
    forwardTonAmount: coins
    @abi.clientType(PayloadInline | PayloadInRef)
    forwardPayload: RemainingBitsAndRefs
}
