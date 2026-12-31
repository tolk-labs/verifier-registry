import "@stdlib/gas-payments"
import "YekaStickerControllerMessages"
import "YekaStickerControllerState"
import "messages"

// Only the pinned Multisig can install a reviewed schema2-compatible code.
// Reuse the legacy version/nonce and the full exact root snapshot.
fun upgradeStickerController(sender: address, value: coins, body: slice) {
    val msg = ControllerSchema2Upgrade.fromSlice(body);
    val root = contract.getData();
    var view = decodeStickerStorage(root);
    var upgrade = view.classic.upgrade.load();
    assert (sender == upgrade.authority) throw 890;
    assert (msg.proposalId > upgrade.lastProposalId) throw 891;
    assert (msg.validUntil > blockchain.now()) throw 892;
    assert (view.extension != null && upgrade.schemaVersion == 2) throw 899;
    assert (msg.expectedVersion == upgrade.codeVersion) throw 893;
    assert (msg.nextVersion == upgrade.codeVersion + 1) throw 894;
    assert (msg.newCode.hash() == msg.newCodeHash) throw 895;
    // Explicitly refuse the known deployed schema1-only V2 image. Other
    // future code still requires independent schema2 review by the signers.
    assert (
        msg.newCodeHash != 0xb601190f1193bcf01e7a7c463fcdf0572d5d70e2ce13d3f074d8c40de2eed237
    ) throw 899;
    assert (root.hash() == msg.expectedDataHash) throw 896;
    val registry = view.classic.registry.load();
    assert (upgrade.unresolvedSales == 0) throw 898;
    assert (registry.activeCollectionSales.isEmpty()) throw 898;
    assert (registry.market.load().bestBids.isEmpty()) throw 898;
    assertStickerUpgradeDrained(view.extension!);
    // Historical Classic owed payouts and late messages must additionally
    // be reconciled in the existing operational Maintenance gate.
    assert (value > 0) throw 921;
    val prior = contract.getOriginalBalance() - value;
    assert (prior >= 0) throw 789;
    reserveGramsOnBalance(
        prior,
        RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL,
    );
    upgrade.codeVersion = msg.nextVersion;
    upgrade.lastProposalId = msg.proposalId;
    view.classic.upgrade = upgrade.toCell();
    view.save();
    contract.setCodePostponed(msg.newCode);
    val refund = createMessage({
        bounce: BounceMode.NoBounce,
        dest: sender,
        value: 0,
        body: ReturnExcessesBack { queryId: msg.proposalId },
    });
    refund.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}
