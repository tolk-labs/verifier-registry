import "@stdlib/gas-payments"
import "@stdlib/strings"
import "@gen/YekaStickerCollection.code"
import "@gen/YekaStickerNftItem.code"
import "NftTypes"
import "YekaClassicControllerHelpers"
import "YekaClassicControllerPolicy"
import "YekaStickerCollectionMessages"
import "YekaStickerCollectionState"
import "YekaStickerControllerMessages"
import "YekaStickerControllerState"

// Source-only factory in the existing Controller; no separate contract.
fun buildRegisteredStickerCollection(
    admin: address,
    templateId: uint32,
    terms: StickerCollectionTerms,
): AutoDeployAddress {
    val data = StickerCollectionStorage {
        adminAddress: admin,
        nextItemIndex: 0,
        collectionId: templateId as uint64,
        maxItems: terms.maxItems,
        content: CollectionContent {
            collectionMetadata: OffchainMetadataReply { string: terms.metadataUri }.toCell(),
            commonContent: "ipfs://",
        }.toCell(),
        nftItemCode: stickerNftItemCompiledCode(),
        royaltyParams: terms.royalty,
        mintExecutionBudget: terms.mintExecutionBudget,
        itemStorageFunding: terms.itemStorageFunding,
    }.toCell();
    return { stateInit: { code: stickerCollectionCompiledCode(), data } };
}

fun createRegisteredStickerCollection(sender: address, value: coins, body: slice) {
    val msg = CreateStickerCollection.fromSlice(body);
    val view = StickerStorageView.load();
    assert (view.extension != null) throw 899;
    assert (classicAdminBit(view.classic.governance.load(), sender) != 0) throw 890;
    assert (msg.queryId > 0 && msg.templateId > 0) throw 920;
    val terms = msg.terms.load();
    val royalty = terms.royalty.load();
    assert (terms.maxItems > 0 && royalty.denominator > royalty.numerator) throw 920;
    assert (
        terms.minimumStorageReserve > 0 && terms.mintExecutionBudget > 0 &&
        terms.itemStorageFunding > 0 &&
        value > 0
    ) throw 921;
    val length = terms.metadataUri.calculateLength();
    assert (length > 0 && length <= 256) throw 920;
    var registry = loadStickerRegistry(view.extension!);
    val deployment = buildRegisteredStickerCollection(contract.getAddress(), msg.templateId, terms);
    val target = deployment.calculateAddress();
    val existing = registry.collections.get(msg.templateId);
    if (existing.isFound) {
        val record = existing.loadValue();
        assert (record.status != STICKER_COLLECTION_READY) throw 922;
        // Same address/floor and original funding admin: no second collection,
        // no payment-history dictionary, no ambiguous refund recipient.
        assert (
            record.collection == target &&
            record.minimumStorageReserve == terms.minimumStorageReserve &&
            record.payer == sender &&
            msg.queryId > record.queryId
        ) throw 923;
    } else {
        assertStickerRegistrationCapacity(registry);
        assert (value > terms.minimumStorageReserve) throw 921;
    }
    registry
        .collections
        .set(
            msg.templateId,
            {
                collection: target,
                payer: sender,
                queryId: msg.queryId,
                minimumStorageReserve: terms.minimumStorageReserve,
                status: STICKER_COLLECTION_PENDING,
            },
        );
    reserveBalanceBeforeIncoming(value);
    saveStickerRegistry(view, registry);
    val deploy = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        dest: { stateInit: deployment.stateInit },
        value: 0,
        body: StickerCollectionInit {
            queryId: msg.queryId,
            collectionId: msg.templateId as uint64,
            minimumStorageReserve: terms.minimumStorageReserve,
        },
    });
    deploy.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun settleRegisteredStickerCollection(
    sender: address,
    value: coins,
    queryId: uint64,
    collectionId: uint64,
    ready: bool,
) {
    val view = StickerStorageView.load();
    if (view.extension == null || collectionId == 0 || collectionId > 0xffffffff) {
        return;
    }
    var registry = loadStickerRegistry(view.extension!);
    val key = collectionId as uint32;
    val existing = registry.collections.get(key);
    if (!existing.isFound) {
        return;
    }
    var record = existing.loadValue();
    if (sender != record.collection || queryId == 0 || queryId > record.queryId) {
        return;
    }
    if (queryId == record.queryId && record.status == STICKER_COLLECTION_PENDING) {
        record.status = ready ? STICKER_COLLECTION_READY : STICKER_COLLECTION_RETRYABLE;
        registry.collections.set(key, record);
        saveStickerRegistry(view, registry);
    }
    // Project admin deployment only; no release from prior Controller balance.
    reserveBalanceBeforeIncoming(value);
    refundAllUnreserved(record.payer, queryId);
}

fun acceptStickerCollectionReady(sender: address, value: coins, body: slice) {
    val msg = StickerCollectionReady.fromSlice(body);
    settleRegisteredStickerCollection(sender, value, msg.queryId, msg.collectionId, true);
}
