import "types"

struct (0x5047534d) SponsorMint {
    orderKey: uint256
    index: uint16
    generation: uint32
    recipient: address
}
struct (0x50475352) ResolveStar {
    orderKey: uint256
    generation: uint32
}
struct (0x50475343) CancelStar {
    orderKey: uint256
    index: uint16
}
// Keep all order coordinates within the first 256 bits for a standard bounce.
struct (0x5047494e) SetupPaid {
    index: uint64
    generation: uint32
    queryId: uint64
    expiresAt: uint32
    ownerAddress: address
}
struct (0x5047434b) CheckDelivery {
    index: uint64
    generation: uint32
    expiresAt: uint32
}
struct (0x50474e4f) NotDelivered {
    index: uint64
    generation: uint32
}
struct (0x50474143) MintReceipt {
    index: uint64
    generation: uint32
}
struct (0x50475251) RequestReceipt {
    queryId: uint64
}
struct (0x50474450) DepositGram {
    queryId: uint64
    amount: coins
    expectedOwner: address
}
struct (0x50475744) WithdrawGram {
    queryId: uint64
    amount: coins
    upTo: bool
}
struct (0x48474e46) WithdrawNFT {
    queryId: uint64
    nftAddress: address
}
struct (0x48474a54) WithdrawJetton {
    queryId: uint64
    walletAddress: address
    amount: coins
}
struct (0x48474c4b) LockVault {
    queryId: uint64
    until: uint32
}

// TEP-74, standard empty custom and inline forwarding payloads.
struct (0x0f8a7ea5) JettonTransfer {
    queryId: uint64
    amount: coins
    destination: address
    responseDestination: address
    noCustomPayload: uint1 = 0
    forwardTonAmount: coins = 1
    emptyForwardPayload: uint1 = 0
}
struct (0x7362d09c) JettonNotice {
    queryId: uint64
    amount: coins
    sender: address
    payload: RemainingBitsAndRefs
}

struct (0x693d3950) RequestRoyaltyParams {
    queryId: uint64
}

struct (0xa8cb00ad) ResponseRoyaltyParams {
    queryId: uint64
    royaltyParams: RoyaltyParams
}

struct (0x2fcb26a2) RequestStaticData {
    queryId: uint64
}

struct (0x8b771735) ResponseStaticData {
    queryId: uint64
    itemIndex: uint256
    collectionAddress: address
}

struct (0b0) PayloadInline {
    value: RemainingBitsAndRefs
}

struct (0b1) PayloadInRef {
    value: Cell<RemainingBitsAndRefs>
}

struct (0x05138d91) NotificationForNewOwner {
    queryId: uint64
    oldOwnerAddress: address
    @abi.clientType(PayloadInline | PayloadInRef)
    payload: RemainingBitsAndRefs
}

struct (0xd53276db) ReturnExcessesBack {
    queryId: uint64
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
