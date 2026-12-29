import "NftMessages"
import "YekaClassicCollectionMessages"
import "YekaJettonAck"

struct (0x79445302) ProposeClassicCapacity {
    proposalId: uint64
    validUntil: uint64
    collectionAddress: address
    maxItems: uint64
}

struct (0x79445303) ApproveClassicProposal {
    proposalId: uint64
}

struct (0x79445304) PurchaseClassicEdition {
    queryId: uint64
    collectionAddress: address
    itemIndex: uint64
    expectedPrice: coins
    expectedVersion: uint64
    contentHash: uint256
    validUntil: uint32
}

struct (0x79445305) ClassicItemDeploymentFailed {
    queryId: uint64
    itemIndex: uint64
}

struct (0x79445306) ClaimClassicPayout {
    queryId: uint64
    role: uint8
}

struct (0x79445307) ClaimClassicJettonAdmin {
    queryId: uint64
}

struct (0x7944530a) RetryFailedClassicYeka {
    queryId: uint64
    leg: uint8
}

struct (0x79445308) CancelClassicQuote {
    queryId: uint64
}

struct (0x7944530b) ProposeClassicCreator {
    proposalId: uint64
    validUntil: uint64
    creatorAddress: address
    allowed: bool
}

struct (0x7944530c) CreateClassicCollection {
    queryId: uint64
    maxItems: uint64
    royaltyNumerator: uint16
    royaltyDenominator: uint16
    collectionMetadataUri: string
}

struct (0x7944530d) InitializeClassicCollection {
    collectionId: uint64
}

struct (0x7944530e) UpdateClassicEditionPrice {
    queryId: uint64
    collectionAddress: address
    itemIndex: uint64
    expectedVersion: uint64
    price: coins
}

struct (0x7944530f) PlaceClassicBid {
    bidId: uint64
    collectionAddress: address
    itemIndex: uint64
    bidAmount: coins
    expectedVersion: uint64
    contentHash: uint256
    validUntil: uint64
}

struct (0x79445310) CancelClassicBid {
    collectionAddress: address
}

struct (0x79445311) AcceptClassicBid {
    queryId: uint64
    collectionAddress: address
    expectedBidId: uint64
    expectedAmount: coins
}

struct (0x79445312) ClassicPayout {
    queryId: uint64
    role: uint8
}

// This module is exclusive to the isolated upgradeable controller candidate.
// Never edit YekaClassicSaleMessages.tolk: the live Classic ABI is frozen.
struct (0x79445313) ControllerCodeUpgrade {
    proposalId: uint64
    expectedVersion: uint32
    nextVersion: uint32
    validUntil: uint64
    expectedRegistryHash: uint256
    expectedGovernanceHash: uint256
    newCodeHash: uint256
    newCode: cell
}

type UpgradeableClassicSaleMessage =
    | ProposeClassicCapacity
    | ApproveClassicProposal
    | PurchaseClassicEdition
    | ResponsePreparedClassicEdition
    | ClassicItemDeploymentFailed
    | MintLegAcknowledgement
    | YekaJettonMintAcknowledgement
    | ClaimClassicPayout
    | ClaimClassicJettonAdmin
    | CancelClassicQuote
    | RetryFailedClassicYeka
    | ProposeClassicCreator
    | CreateClassicCollection
    | UpdateClassicEditionPrice
    | PlaceClassicBid
    | CancelClassicBid
    | AcceptClassicBid
    | ControllerCodeUpgrade
