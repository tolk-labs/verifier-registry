struct (0x00000000) PaymentComment {
    text: RemainingBitsAndRefs
}

struct (0b0) InlineNftPayload {
    value: RemainingBitsAndRefs
}

struct (0b1) RefNftPayload {
    value: cell
}

type NftPayload = InlineNftPayload | RefNftPayload

struct (0x5fcc3d14) NftTransfer {
    queryId: uint64
    newOwner: address
    responseDestination: address?
    customPayload: cell?
    forwardAmount: coins
    forwardPayload: NftPayload
}

struct (0x05138d91) NftOwnershipAssigned {
    queryId: uint64
    previousOwner: address
    forwardPayload: NftPayload
}

struct (0xd53276db) NftExcesses {
    queryId: uint64
}
