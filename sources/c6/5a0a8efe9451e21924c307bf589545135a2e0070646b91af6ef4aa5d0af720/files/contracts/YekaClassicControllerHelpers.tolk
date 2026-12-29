import "@stdlib/gas-payments"
import "@stdlib/strings"
import "@gen/YekaClassicCollection.code"
import "@gen/YekaNftItem.code"
import "NftMessages"
import "NftTypes"
import "YekaClassicCollectionMessages"
import "YekaClassicControllerPolicy"
import "YekaClassicControllerState"
import "YekaClassicTypes"
import "YekaClassicUpgradeableMessages"
import "YekaConstants"
import "YekaJettonAck"
import "YekaStickerControllerState"
import "messages"

// CM-02/E4-A: original Collection factory extracted without modifying transaction senders.

fun buildCreatorClassicCollection(
    creator: address,
    collectionId: uint64,
    maxItems: uint64,
    royaltyNumerator: uint16,
    royaltyDenominator: uint16,
    collectionMetadataUri: string,
): AutoDeployAddress {
    val collectionStorage = ClassicCollectionStorage {
        adminAddress: contract.getAddress(),
        nextItemIndex: 0,
        collectionId,
        content: CollectionContent {
            collectionMetadata: beginCell()
                .storeUint(1, 8)
                .storeString(collectionMetadataUri)
                .endCell(),
            commonContent: "ipfs://",
        }.toCell(),
        nftItemCode: nftItemCompiledCode(),
        royaltyParams: RoyaltyParams {
            numerator: royaltyNumerator,
            denominator: royaltyDenominator,
            royaltyAddress: creator,
        }.toCell(),
        maxItems,
        preparedEditions: map<uint64, ClassicPreparedEdition> [],
        pendingMintQueryId: 0,
        pendingMintIndex: 0,
    };

    return {
        stateInit: { code: classicCollectionCompiledCode(), data: collectionStorage.toCell() },
    };
}

fun refundAllUnreserved(recipient: address, queryId: uint64) {
    val refund = createMessage({
        bounce: BounceMode.NoBounce,
        dest: recipient,
        value: 0,
        body: ReturnExcessesBack { queryId },
    });
    refund.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
}

fun refundInboundExcess(recipient: address, queryId: uint64) {
    val refund = createMessage({
        bounce: BounceMode.NoBounce,
        dest: recipient,
        value: 0,
        body: ReturnExcessesBack { queryId },
    });
    refund.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_IGNORE_ERRORS);
}

fun sendClassicBidRefund(bid: ClassicBid) {
    val refund = createMessage({
        bounce: BounceMode.NoBounce,
        dest: bid.bidder,
        value: bid.amount + SALE_EXECUTION_RESERVE,
        body: ReturnExcessesBack { queryId: bid.bidId },
    });
    refund.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_IGNORE_ERRORS);
}

fun reserveBalanceBeforeIncoming(inValue: coins, releaseFromPrior: coins = 0) {
    val priorBalance = contract.getOriginalBalance() - inValue;
    assert (priorBalance >= releaseFromPrior) throw 789;
    reserveGramsOnBalance(priorBalance - releaseFromPrior, RESERVE_MODE_EXACT_AMOUNT);
}

fun failUnmintedClassicSale(
    storage: StickerStorageView,
    registry: ClassicSaleRegistry,
    queryId: uint64,
    record: ClassicSaleRecord,
    inValue: coins,
) {
    var updated = record;
    updated.state = SALE_CANCELLED;
    var result = registry;
    result.sales.set(queryId, updated);
    result.activeCollectionSales.delete(record.collection);
    var saved = storage;
    saved.classic.registry = result.toCell();
    var upgrade = saved.classic.upgrade.load();
    assert (upgrade.unresolvedSales > 0) throw 898;
    upgrade.unresolvedSales -= 1;
    saved.classic.upgrade = upgrade.toCell();
    saved.save();

    reserveBalanceBeforeIncoming(inValue, record.price);
    refundAllUnreserved(record.buyer, queryId);
}

fun sendClassicNft(record: ClassicSaleRecord, queryId: uint64) {
    val settlement = record.settlement.load();
    val init = NftItemInitAtDeployment {
        ownerAddress: record.buyer,
        content: settlement.content,
        mintQueryId: queryId,
        ackAddress: record.collection,
    };
    val deploy = DeployClassicNft {
        queryId: classicLegQueryId(queryId, 0),
        itemIndex: record.itemIndex,
        expectedVersion: record.binding.load().version,
        initParams: init.toCell(),
    };
    val message = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        dest: record.collection,
        value: 0,
        body: deploy,
    });
    message.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun sendClassicYeka(
    storage: UpgradeableClassicSaleStorage,
    record: ClassicSaleRecord,
    queryId: uint64,
    leg: uint8,
    excessAddress: address,
) {
    val settlement = record.settlement.load();
    val recipient = leg == LEG_CREATOR
        ? settlement.creator
        : (leg == LEG_OWNER ? record.buyer : storage.ecosystemAddress);
    val amount = leg == LEG_CREATOR
        ? YEKA_CREATOR
        : (leg == LEG_OWNER ? YEKA_OWNER : YEKA_ECOSYSTEM);
    val downstreamQueryId = classicLegQueryId(queryId, leg);
    val ackPayload = YekaMintLegAcknowledgementPayload {
        controllerAddress: contract.getAddress(),
        leg,
    }.toCell();
    val internal = InternalTransferStep {
        queryId: downstreamQueryId,
        jettonAmount: amount,
        transferInitiator: null,
        sendExcessesTo: excessAddress,
        forwardTonAmount: grams("0.05"),
        forwardPayload: beginCell()
            .storeUint(1, 1)
            .storeRef(ackPayload)
            .endCell()
            .beginParse() as RemainingBitsAndRefs,
    };
    val message = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        dest: storage.jettonMaster,
        value: grams("0.315"),
        body: MintNewJettons {
            queryId: downstreamQueryId,
            mintRecipient: recipient,
            tonAmount: grams("0.3"),
            internalTransferMsg: internal.toCell(),
        },
    });
    message.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun sendClassicPayout(recipient: address, amount: coins, queryId: uint64, role: uint8) {
    if (amount == 0) {
        return;
    }
    val payout = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        dest: recipient,
        value: amount,
        body: ClassicPayout { queryId, role },
    });
    payout.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}
