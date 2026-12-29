// E3: Multisig-governed configuration; no extra per-mint message.
import "@stdlib/gas-payments"
import "YekaClassicControllerHelpers"
import "YekaStickerControllerMessages"
import "YekaStickerControllerRegistry"
import "YekaStickerControllerState"

fun configureStickerRuntime(sender: address, value: coins, body: slice) {
    val msg = ConfigureStickerRuntime.fromSlice(body);
    val root = contract.getData();
    var view = decodeStickerStorage(root);
    var upgrade = view.classic.upgrade.load();
    assert (sender == upgrade.authority) throw 890;
    assert (msg.proposalId > upgrade.lastProposalId) throw 891;
    assert (msg.validUntil > blockchain.now()) throw 892;
    assert (msg.expectedVersion == upgrade.codeVersion) throw 893;
    assert (root.hash() == msg.expectedDataHash) throw 896;
    assert (view.extension != null && upgrade.schemaVersion == 2) throw 899;
    val extVersion = view.extension!.beginParse().preloadUint(8);
    assert (extVersion == 3 || extVersion == 4) throw 899;
    var registry = loadStickerRegistry(view.extension!);
    val verifier = loadStickerVerifierPolicy(view.extension!);
    // Pause is independent of verifier availability and pending mint settlement.
    // Preserve the entire v4 mint map, including the funded pending frontier.
    if (!msg.enabled) {
        assert (extVersion == 4 && value > 0) throw 921;
        registry.enabled = false;
        upgrade.lastProposalId = msg.proposalId;
        view.classic.upgrade = upgrade.toCell();
        reserveBalanceBeforeIncoming(value);
        saveStickerMintExtension(
            view,
            StickerControllerMintExtension {
                version: 4,
                sticker: registry.toCell(),
                verifier,
                mint: StickerControllerMintExtension.fromCell(view.extension!).mint,
            },
        );
        refundAllUnreserved(sender, msg.proposalId);
        return;
    }
    assert (verifier.publicKey != 0 && verifier.keyVersion > 0) throw 925;
    val recordResult = registry.collections.get(msg.templateId);
    assert (recordResult.isFound) throw 927;
    val record = recordResult.loadValue();
    assert (record.status == STICKER_COLLECTION_READY) throw 927;
    val terms = msg.terms.load();
    val expected = buildRegisteredStickerCollection(contract.getAddress(), msg.templateId, terms);
    assert (expected.calculateAddress() == record.collection) throw 923;
    assert (terms.minimumStorageReserve == record.minimumStorageReserve) throw 923;
    assert (
        terms.maxItems > 0 && terms.mintExecutionBudget > 0 && terms.itemStorageFunding > 0
    ) throw 920;
    assert (
        msg.minimumMintValue >=
        terms.mintExecutionBudget + terms.itemStorageFunding + msg.collectionContribution
    ) throw 921;
    assert (msg.minimumMintValue > msg.collectionContribution && value > 0) throw 921;
    var mint: map<address, StickerMintRuntime> = [];
    if (extVersion == 4) {
        mint = StickerControllerMintExtension.fromCell(view.extension!).mint;
    }
    val existing = mint.get(record.collection);
    if (existing.isFound) {
        val previous = existing.loadValue();
        assert (previous.pendingRecipient == null) throw 928;
        assert (previous.maxItems == terms.maxItems) throw 923;
        mint.set(
            record.collection,
            {
                nextItemIndex: previous.nextItemIndex,
                lastRequestId: previous.lastRequestId,
                maxItems: previous.maxItems,
                minimumMintValue: msg.minimumMintValue,
                collectionContribution: msg.collectionContribution,
                pendingRecipient: null,
            },
        );
    } else {
        mint.set(
            record.collection,
            {
                nextItemIndex: 0,
                lastRequestId: 0,
                maxItems: terms.maxItems,
                minimumMintValue: msg.minimumMintValue,
                collectionContribution: msg.collectionContribution,
                pendingRecipient: null,
            },
        );
    }
    // Registry remains fail-closed until the authority explicitly enables it.
    registry.enabled = msg.enabled;
    upgrade.lastProposalId = msg.proposalId;
    view.classic.upgrade = upgrade.toCell();
    reserveBalanceBeforeIncoming(value);
    saveStickerMintExtension(
        view,
        StickerControllerMintExtension {
            version: 4,
            sticker: registry.toCell(),
            verifier,
            mint,
        },
    );
    refundAllUnreserved(sender, msg.proposalId);
}
