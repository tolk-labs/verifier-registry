// Shared TEP-62 messages for receiving and transferring NFTs.

// Rich bounces retain the complete body; standard bounces retain the first 256 bits.
// The transfer opcode and query ID suffice to correlate delivery failures.
fun bouncedOriginalBody(bouncedBody: slice): slice? {
    if (bouncedBody.remainingBitsCount() < 32) {
        return null;
    }
    val prefix = bouncedBody.preloadUint(32);
    if (prefix == 0xFFFFFFFE) {
        return RichBounceBody.fromSlice(bouncedBody).originalBody.beginParse();
    }
    if (prefix == 0xFFFFFFFF) {
        var original = bouncedBody;
        original.skipBouncedPrefix();
        return original;
    }
    return null;
}

// The NFT contract reports a completed ownership transfer.
struct (0x05138d91) NftOwnershipAssigned {
    queryId: uint64
    previousOwner: address
    forwardPayload: RemainingBitsAndRefs
}

// Transfer the NFT to its recipient or refund it to the sender.
struct (0x5fcc3d14) NftTransfer {
    queryId: uint64
    newOwner: address
    responseDestination: address
    customPayload: cell? = null
    forwardAmount: coins = grams("0")
    forwardPayload: RemainingBitsAndRefs
}

// TEP-62 replies to the requester; this message has no response_destination.
struct (0x2fcb26a2) NftGetStaticData {
    queryId: uint64
}

struct (0x8b771735) NftReportStaticData {
    queryId: uint64
    index: uint256
    collection: address?
}
