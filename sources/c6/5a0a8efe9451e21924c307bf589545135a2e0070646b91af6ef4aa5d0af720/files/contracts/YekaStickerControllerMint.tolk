// ST01 D3b-2a: actual Controller admission and ordinary settlement.
// No public activation or policy funding configuration yet. No reward or
// automatic timer. One outstanding request per Collection.
import "@stdlib/gas-payments"
import "NftMessages"
import "NftTypes"
import "YekaClassicControllerHelpers"
import "YekaStickerCollectionMessages"
import "YekaStickerControllerState"
import "YekaStickerMintGrant"
import "YekaStickerMintMessages"
import "messages"

fun admitStickerMint(sender: address, value: coins, body: slice) {
    val view = StickerStorageView.load();
    assert (view.extension != null && view.extension!.beginParse().preloadUint(8) == 4) throw 925;
    var ext = StickerControllerMintExtension.fromCell(view.extension!);
    val registry = ext.sticker.load();
    assert (registry.enabled && ext.verifier.publicKey != 0) throw 925;
    val msg = parseCompactStickerMint(body);
    assert (msg != null) throw 926;
    val registration = registry.collections.get(msg!.templateId);
    assert (registration.isFound) throw 927;
    val record = registration.loadValue();
    assert (record.status == STICKER_COLLECTION_READY) throw 927;
    val found = ext.mint.get(record.collection);
    assert (found.isFound) throw 927;
    var runtime = found.loadValue();
    assert (runtime.pendingRecipient == null) throw 928;
    assert (runtime.nextItemIndex < runtime.maxItems) throw 929;
    assert (
        record.minimumStorageReserve > 0 &&
        runtime.minimumMintValue > runtime.collectionContribution &&
        value >= runtime.minimumMintValue
    ) throw 921;
    val context = StickerGrantContext {
        publicKey: ext.verifier.publicKey,
        keyVersion: ext.verifier.keyVersion,
        controller: contract.getAddress(),
        collection: record.collection,
        sender,
        templateId: msg!.templateId,
        nextItemIndex: runtime.nextItemIndex,
        lastRequestId: runtime.lastRequestId,
        now: blockchain.now() as uint64,
    };
    assert (verifyCompactStickerMint(msg!, context)) throw 926;
    // Consume this exact request before dispatch. Definite failure does not
    // roll it back; index advances only on authenticated success.
    runtime.lastRequestId = msg!.requestId;
    runtime.pendingRecipient = sender;
    ext.mint.set(record.collection, runtime);
    reserveGramsOnBalance(
        contract.getOriginalBalance() - value,
        RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL,
    );
    saveStickerMintExtension(view, ext);
    val deployment = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        dest: record.collection,
        value: 0,
        body: DeployStickerItem {
            queryId: runtime.lastRequestId,
            itemIndex: runtime.nextItemIndex,
            collectionContribution: runtime.collectionContribution,
            collectionReserveTarget: record.minimumStorageReserve,
            initParams: NftItemInitAtDeployment {
                ownerAddress: sender,
                content: OffchainMetadataReply
                    .fromCell(beginCell().storeUint(1, 8).storeRef(msg!.content).endCell())
                    .string,
                mintQueryId: runtime.lastRequestId,
                ackAddress: record.collection,
            }.toCell(),
        },
    });
    deployment.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun settleStickerMint(
    sender: address,
    value: coins,
    queryId: uint64,
    itemIndex: uint64,
    confirmed: bool,
    expectedRecipient: address? = null,
): bool {
    val view = StickerStorageView.load();
    if (view.extension == null || view.extension!.beginParse().preloadUint(8) != 4) {
        return false;
    }
    var ext = StickerControllerMintExtension.fromCell(view.extension!);
    val found = ext.mint.get(sender);
    if (!found.isFound) {
        return false;
    }
    var runtime = found.loadValue();
    val recipient = runtime.pendingRecipient;
    if (
        recipient == null || queryId != runtime.lastRequestId || itemIndex != runtime.nextItemIndex
    ) {
        // A terminal receipt is not a general deposit. Reject mismatches
        // so bounceable receipts cannot silently become Controller balance.
        return false;
    }
    if (
        (confirmed && expectedRecipient == null) ||
        (expectedRecipient != null && recipient! != expectedRecipient!)
    ) {
        return false;
    }
    runtime.pendingRecipient = null;
    if (confirmed) {
        runtime.nextItemIndex += 1;
    }
    ext.mint.set(sender, runtime);
    reserveGramsOnBalance(
        contract.getOriginalBalance() - value,
        RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL,
    );
    saveStickerMintExtension(view, ext);
    val refund = createMessage({
        bounce: BounceMode.NoBounce,
        dest: recipient!,
        value: 0,
        body: ReturnExcessesBack { queryId },
    });
    refund.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
    return true;
}

fun readStickerMintRuntime(templateId: uint32): cell? {
    val view = StickerStorageView.load();
    if (view.extension == null || view.extension!.beginParse().preloadUint(8) != 4) {
        return null;
    }
    val ext = StickerControllerMintExtension.fromCell(view.extension!);
    val registration = ext.sticker.load().collections.get(templateId);
    if (!registration.isFound) {
        return null;
    }
    val found = ext.mint.get(registration.loadValue().collection);
    if (!found.isFound) {
        return null;
    }
    return found.loadValue().toCell();
}

fun recoverAtomicStickerMint(sender: address, value: coins, body: slice) {
    val msg = ST01RecoverMint.fromSlice(body);
    val view = StickerStorageView.load();
    assert (view.extension != null && view.extension!.beginParse().preloadUint(8) == 4) throw 925;
    val ext = StickerControllerMintExtension.fromCell(view.extension!);
    val record = ext.sticker.load().collections.get(msg.templateId);
    assert (record.isFound) throw 927;
    val collection = record.loadValue().collection;
    val found = ext.mint.get(collection);
    assert (found.isFound) throw 927;
    val runtime = found.loadValue();
    assert (
        runtime.pendingRecipient != null && runtime.pendingRecipient! == sender &&
        runtime.lastRequestId == msg.queryId
    ) throw 926;
    // Synthetic test-only recovery floor; not approved final economics.
    assert (value >= grams("0.02")) throw 921;
    reserveGramsOnBalance(
        contract.getOriginalBalance() - value,
        RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL,
    );
    val retry = createMessage({
        bounce: BounceMode.RichBounceOnlyRootCell,
        dest: collection,
        value: 0,
        body: ST01RecoverStatus {
            queryId: msg.queryId,
            itemIndex: runtime.nextItemIndex,
            recipient: sender,
        },
    });
    retry.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun acceptAtomicStickerReceipt(sender: address, value: coins, body: slice, confirmed: bool) {
    if (confirmed) {
        val msg = ST01AtomicConfirmed.fromSlice(body);
        assert (
            settleStickerMint(
                sender,
                value,
                msg.queryId,
                msg.itemIndex,
                true,
                msg.recipient,
            )
        ) throw 926;
    } else {
        val msg = ST01AtomicFailed.fromSlice(body);
        assert (
            settleStickerMint(
                sender,
                value,
                msg.queryId,
                msg.itemIndex,
                false,
                msg.recipient,
            )
        ) throw 926;
    }
}

// Only the actual registered Collection can bounce our outgoing status request.
// Do not compare with current pending recipient: a late bounce is its own value.
fun refundAtomicRecoveryBounce(sender: address, value: coins, originalBody: cell) {
    val view = StickerStorageView.load();
    assert (view.extension != null && view.extension!.beginParse().preloadUint(8) == 4) throw 925;
    val ext = StickerControllerMintExtension.fromCell(view.extension!);
    assert (ext.mint.get(sender).isFound) throw 927;
    val msg = ST01RecoverStatus.fromCell(originalBody);
    assert (msg.queryId != 0 && msg.recipient.getWorkchain() == BASECHAIN) throw 926;
    reserveBalanceBeforeIncoming(value);
    val refund = createMessage({ bounce: BounceMode.NoBounce, dest: msg.recipient, value: 0, body: ReturnExcessesBack {
            queryId: msg.queryId,
        } });
    // A bounce cannot itself be bounced again. No ignore-errors flag.
    refund.send(SEND_MODE_CARRY_ALL_BALANCE);
}
