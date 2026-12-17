import "@contracts/common/nft/manifest"

// TEP-62 Either must reference one canonical proof envelope. Malformed input never binds.
fun readNftExecutionProof(payload: slice): NftExecutionProofPayload? {
    try {
        var envelope = payload;
        if (
            envelope.remainingBitsCount() != 1 || envelope.remainingRefsCount() != 1 ||
            envelope.loadUint(1) == 0
        ) {
            return null;
        }
        return NftExecutionProofPayload.fromCell(envelope.loadRef());
    } catch (_, _) {
        return null;
    }
}
