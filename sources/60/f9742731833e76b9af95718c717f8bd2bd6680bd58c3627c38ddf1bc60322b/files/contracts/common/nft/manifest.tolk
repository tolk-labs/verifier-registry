// Each NFT proves its own immutable (item, refund wallet) entry. The signed/bound root
// commits the entire set without forwarding and validating that set on every receipt.
struct NftManifestCommitment {
    root: uint256
    itemCount: uint16
}

struct NftManifestProofStep {
    sibling: uint256
    next: Cell<NftManifestProofStep>?
}

struct NftManifestProof {
    index: uint8
    siblings: Cell<NftManifestProofStep>?
}

fun nftManifestLeaf(index: int, item: address, refundRecipient: address): uint256 {
    return beginCell()
        .storeUint(0x4e46544c, 32)
        .storeUint(index, 8)
        .storeAddress(item)
        .storeAddress(refundRecipient)
        .endCell()
        .hash();
}

fun nftManifestBranch(left: uint256, right: uint256): uint256 {
    return beginCell()
        .storeUint(0x4e465442, 32)
        .storeUint(left, 256)
        .storeUint(right, 256)
        .endCell()
        .hash();
}

fun NftManifestCommitment.proves(
    self,
    item: address,
    refundRecipient: address,
    proofCell: Cell<NftManifestProof>,
): bool {
    if (
        self.itemCount <= 0 || self.itemCount > 100 || self.root == 0 || item.getWorkchain() != 0 ||
        refundRecipient.getWorkchain() != 0
    ) {
        return false;
    }
    try {
        val proof = proofCell.load();
        if (proof.index >= self.itemCount) {
            return false;
        }
        var index = proof.index as int;
        var width = 1;
        var depth = 0;
        while (width < self.itemCount) {
            width *= 2;
            depth += 1;
        }
        var hash = nftManifestLeaf(index, item, refundRecipient);
        var next = proof.siblings;
        repeat (depth) {
            if (next == null) {
                return false;
            }
            val step = next.load();
            hash = (index & 1) == 0
                ? nftManifestBranch(hash, step.sibling)
                : nftManifestBranch(step.sibling, hash);
            index >>= 1;
            next = step.next;
        }
        return next == null && hash == self.root;
    } catch (_, _) {
        return false;
    }
}

fun NftManifestCommitment.isValid(self): bool {
    return self.itemCount <= 100 && (self.itemCount == 0 ? self.root == 0 : self.root != 0);
}

struct (0x4e46504d) NftExecutionProofPayload {
    execution: cell
    proof: Cell<NftManifestProof>
}
