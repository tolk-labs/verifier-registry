import "YekaClassicControllerHelpers"
import "YekaStickerControllerMessages"
import "YekaStickerControllerState"

// Key authority is deliberately distinct from individual collection creation.
// Reuse the existing pinned Multisig, nonce, expiry and snapshot binding.
// No mint entry point or enabled flag mutation in this step.
fun configureStickerVerifier(sender: address, value: coins, body: slice) {
    val msg = ConfigureStickerVerifier.fromSlice(body);
    val root = contract.getData();
    var view = decodeStickerStorage(root);
    var upgrade = view.classic.upgrade.load();
    assert (sender == upgrade.authority) throw 890;
    assert (msg.proposalId > upgrade.lastProposalId) throw 891;
    assert (msg.validUntil > blockchain.now()) throw 892;
    assert (msg.expectedVersion == upgrade.codeVersion) throw 893;
    assert (view.extension != null && upgrade.schemaVersion == 2) throw 899;
    assert (root.hash() == msg.expectedDataHash) throw 896;
    val prior = loadStickerVerifierPolicy(view.extension!);
    assert (prior.keyVersion < 0xffffffff && msg.keyVersion == prior.keyVersion + 1) throw 924;
    assert (value > 0) throw 921;
    var registry = loadStickerRegistry(view.extension!);
    if (msg.publicKey == 0) {
        registry.enabled = false;
    }
    upgrade.lastProposalId = msg.proposalId;
    view.classic.upgrade = upgrade.toCell();
    reserveBalanceBeforeIncoming(value);
    contract.setData(
        encodeStickerStorage({
            classic: view.classic,
            extension: encodeStickerRegistryWithPolicy(
                view.extension!,
                registry,
                { keyVersion: msg.keyVersion, publicKey: msg.publicKey },
            ),
        }),
    );
    refundAllUnreserved(sender, msg.proposalId);
}
