import "@stdlib/gas-payments"
import "@stdlib/strings"
import "NftErrors"
import "NftMessages"
import "NftTypes"
import "YekaStickerCollectionMessages"
import "YekaStickerCollectionState"
import "YekaStickerItemFees"
import "YekaStickerMintMessages"
import "messages"

contract StickerCollection {
    author: "YekaCoin"
    version: "1.0-candidate"
    description: "ST01 standard Sticker collection candidate; no public mint"
    incomingMessages: StickerCollectionMessage
    storage: StickerCollectionStorage
}

fun StickerCollectionStorage.load(): StickerCollectionStorage {
    return StickerCollectionStorage.fromCell(contract.getData());
}

fun StickerCollectionStorage.save(self) {
    contract.setData(self.toCell());
}

type StickerCollectionMessage =
    | StickerCollectionInit
    | RequestRoyaltyParams
    | DeployStickerItem
    | ST01AtomicAck
    | ST01RecoverStatus
    | RequestStickerStatus

fun onInternalMessage(in: InMessage) {
    if (in.body.isEmpty()) {
        return;
    }
    val msg = lazy StickerCollectionMessage.fromSlice(in.body);
    var storage = lazy StickerCollectionStorage.load();
    match (msg) {
        StickerCollectionInit => {
            assert (in.senderAddress == storage.adminAddress) throw Errors.NotFromAdmin;
            assert (msg.collectionId == storage.collectionId) throw Errors.InvalidItemIndex;
            assert (storage.nextItemIndex == 0) throw Errors.InvalidItemIndex;
            assert (storage.maxItems > 0) throw Errors.ArtworkCapacityReached;
            assert (
                storage.mintExecutionBudget > 0 && storage.itemStorageFunding > 0
            ) throw Errors.TooSmallRestAmount;
            val royalty = storage.royaltyParams.load();
            assert (royalty.denominator > royalty.numerator) throw Errors.ArtworkPriceInvalid;
            // Ready must prove a funded collection. Recovery with the same
            // floor replenishes only a shortfall; never adds the full floor again.
            val prior = contract.getOriginalBalance() - in.valueCoins;
            val reserve = prior > msg.minimumStorageReserve ? prior : msg.minimumStorageReserve;
            assert (msg.minimumStorageReserve > 0) throw Errors.TooSmallRestAmount;
            assert (contract.getOriginalBalance() > reserve) throw Errors.TooSmallRestAmount;
            reserveGramsOnBalance(reserve, RESERVE_MODE_EXACT_AMOUNT);
            val reply = createMessage({
                bounce: BounceMode.NoBounce,
                dest: storage.adminAddress,
                value: 0,
                body: StickerCollectionReady {
                    queryId: msg.queryId,
                    collectionId: storage.collectionId,
                },
            });
            reply.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }
        DeployStickerItem => {
            assert (in.senderAddress == storage.adminAddress) throw Errors.NotFromAdmin;
            assert (storage.pendingContribution == null) throw Errors.ArtworkMintPending;
            assert (msg.queryId > storage.lastRequestId) throw Errors.ArtworkInvalidAck;
            assert (msg.itemIndex == storage.nextItemIndex) throw Errors.InvalidItemIndex;
            assert (storage.nextItemIndex < storage.maxItems) throw Errors.ArtworkCapacityReached;
            assert (msg.collectionReserveTarget > 0) throw Errors.TooSmallRestAmount;
            // Balance after storage charges, excluding the current mint attachment.
            // Do not release any pre-existing surplus or charge a full reserve again.
            val prior = contract.getOriginalBalance() - in.valueCoins;
            assert (prior >= 0) throw Errors.TooSmallRestAmount;
            var contribution = msg.collectionContribution;
            if (prior >= msg.collectionReserveTarget) {
                contribution = 0;
            } else if (msg.collectionReserveTarget - prior < contribution) {
                contribution = msg.collectionReserveTarget - prior;
            }
            val currentRent = stickerItemStorageReserve();
            val rent = storage.itemStorageFunding > currentRent
                ? storage.itemStorageFunding
                : currentRent;
            assert (
                in.valueCoins >= contribution + rent + storage.mintExecutionBudget
            ) throw Errors.TooSmallRestAmount;
            val init = msg.initParams.load();
            assert (init.mintQueryId == msg.queryId) throw Errors.ArtworkInvalidAck;
            assert (init.ackAddress == contract.getAddress()) throw Errors.ArtworkInvalidAck;
            assert (init.ownerAddress.getWorkchain() == BASECHAIN) throw Errors.InvalidWorkchain;
            storage.lastRequestId = msg.queryId;
            storage.lastConfirmed = false;
            // Zero is a valid pending value; only null means no pending mint.
            storage.pendingContribution = contribution;
            storage.save();

            // Hold only the pending contribution; Item atomically reserves rent.
            reserveGramsOnBalance(
                prior + contribution,
                RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL,
            );
            val deploy = createMessage({
                bounce: BounceMode.RichBounceOnlyRootCell,
                dest: calcDeployedNftItem(
                    msg.itemIndex,
                    contract.getAddress(),
                    storage.nftItemCode,
                ),
                value: 0,
                body: ST01AtomicInit {
                    ownerAddress: init.ownerAddress,
                    content: init.content,
                    mintQueryId: init.mintQueryId,
                    rent,
                    statusBudget: storage.mintExecutionBudget,
                },
            });
            deploy.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }
        ST01AtomicAck => {
            val expected = calcDeployedNftItem(
                msg.itemIndex,
                contract.getAddress(),
                storage.nftItemCode,
            ).calculateAddress();
            assert (in.senderAddress == expected) throw Errors.NotFromCollection;
            assert (
                msg.leg == 0 && msg.recipient.getWorkchain() == BASECHAIN
            ) throw Errors.ArtworkInvalidAck;
            assert (storage.pendingContribution != null) throw Errors.ArtworkInvalidAck;
            assert (msg.queryId == storage.lastRequestId) throw Errors.ArtworkInvalidAck;
            assert (msg.itemIndex == storage.nextItemIndex) throw Errors.ArtworkInvalidAck;
            completeStickerItem(storage, in.valueCoins, msg.recipient);
        }
        ST01RecoverStatus => {
            assert (in.senderAddress == storage.adminAddress) throw Errors.NotFromAdmin;
            assert (
                msg.queryId == storage.lastRequestId && msg.recipient.getWorkchain() == BASECHAIN
            ) throw Errors.ArtworkInvalidAck;
            assert (in.valueCoins >= storage.mintExecutionBudget) throw Errors.TooSmallRestAmount;
            reserveGramsOnBalance(
                contract.getOriginalBalance() - in.valueCoins,
                RESERVE_MODE_EXACT_AMOUNT,
            );
            if (storage.pendingContribution != null) {
                assert (msg.itemIndex == storage.nextItemIndex) throw Errors.InvalidItemIndex;
                val probe = createMessage({
                    bounce: BounceMode.RichBounceOnlyRootCell,
                    dest: calcDeployedNftItem(
                        msg.itemIndex,
                        contract.getAddress(),
                        storage.nftItemCode,
                    ).calculateAddress(),
                    value: 0,
                    body: msg,
                });
                probe.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            } else {
                // Redeliver only a definitive result of the same accepted request.
                // No prior balance release: original failure/confirmation funds
                // have their own bounce route and may still be in flight.
                if (storage.lastConfirmed) {
                    assert (
                        msg.itemIndex + 1 == storage.nextItemIndex
                    ) throw Errors.ArtworkInvalidAck;
                    sendAtomicConfirmed(storage, msg.recipient);
                } else {
                    assert (msg.itemIndex == storage.nextItemIndex) throw Errors.ArtworkInvalidAck;
                    sendAtomicFailed(storage, msg.recipient);
                }
            }
        }
        RequestStickerStatus => {
            // Retired experimental value-slot retry. Use owner recovery via Controller.
            assert (
                msg.queryId != 0 && msg.queryId == storage.lastRequestId
            ) throw Errors.ArtworkInvalidAck;
            throw Errors.ArtworkMintPending;
        }
        RequestRoyaltyParams => {
            reserveGramsOnBalance(
                contract.getOriginalBalance() - in.valueCoins,
                RESERVE_MODE_EXACT_AMOUNT,
            );
            val reply = createMessage({
                bounce: BounceMode.NoBounce,
                dest: in.senderAddress,
                value: 0,
                body: ResponseRoyaltyParams {
                    queryId: msg.queryId,
                    royaltyParams: storage.royaltyParams.load(),
                },
            });
            reply.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }
    }
}

fun sendAtomicFailed(storage: StickerCollectionStorage, recipient: address) {
    val reply = createMessage({
        bounce: BounceMode.RichBounceOnlyRootCell,
        dest: storage.adminAddress,
        value: 0,
        body: ST01AtomicFailed {
            queryId: storage.lastRequestId,
            itemIndex: storage.nextItemIndex,
            recipient,
        },
    });
    reply.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun sendAtomicConfirmed(storage: StickerCollectionStorage, recipient: address) {
    val reply = createMessage({
        bounce: BounceMode.RichBounceOnlyRootCell,
        dest: storage.adminAddress,
        value: 0,
        body: ST01AtomicConfirmed {
            queryId: storage.lastRequestId,
            itemIndex: storage.nextItemIndex - 1,
            recipient,
        },
    });
    reply.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun completeStickerItem(storage: StickerCollectionStorage, inValue: coins, recipient: address) {
    storage.nextItemIndex += 1;
    storage.pendingContribution = null;
    storage.lastConfirmed = true;
    // Atomic Item already reserved its own rent and dispatched principal.
    // Only the separately budgeted status value is received here.
    val floor = contract.getOriginalBalance() - inValue;
    storage.save();
    reserveGramsOnBalance(floor, RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL);
    sendAtomicConfirmed(storage, recipient);
}

fun onBouncedMessage(in: InMessageBounced) {
    if (in.bouncedBody.remainingBitsCount() < 32 || in.bouncedBody.preloadUint(32) != 0xfffffffe) {
        return;
    }
    var storage = lazy StickerCollectionStorage.load();
    val rich = RichBounceBody.fromSlice(in.bouncedBody);
    var root = rich.originalBody.beginParse();
    val op = root.loadUint(32);
    if (op == 0x7953540A) {
        // Original authenticated init only. Rich root retains owner+query,
        // even though metadata references are stripped. No negative inference
        // from a missing response, uninitialized getter or status-probe bounce.
        val recipient = root.loadAddress();
        val q = root.loadUint(64);
        val held = storage.pendingContribution;
        assert (
            held != null && q != 0 && q == storage.lastRequestId &&
            recipient.getWorkchain() == BASECHAIN
        ) throw Errors.ArtworkInvalidAck;
        assert (
            in.senderAddress ==
            calcDeployedNftItem(
                storage.nextItemIndex,
                contract.getAddress(),
                storage.nftItemCode,
            ).calculateAddress()
        ) throw Errors.NotFromCollection;
        val prior = contract.getOriginalBalance() - in.valueCoins;
        assert (prior >= held!) throw Errors.TooSmallRestAmount;
        storage.pendingContribution = null;
        storage.lastConfirmed = false;
        storage.save();
        reserveGramsOnBalance(prior - held!, RESERVE_MODE_EXACT_AMOUNT);
        sendAtomicFailed(storage, recipient);
        return;
    }
    var recipient = storage.adminAddress;
    var q: uint64 = 0;
    if (op == 0xF9535404 && in.senderAddress == storage.adminAddress) {
        val reply = ST01AtomicConfirmed.fromCell(rich.originalBody);
        recipient = reply.recipient;
        q = reply.queryId;
    } else if (op == 0xF9535405 && in.senderAddress == storage.adminAddress) {
        val reply = ST01AtomicFailed.fromCell(rich.originalBody);
        recipient = reply.recipient;
        q = reply.queryId;
    } else if (op == 0x79535409) {
        val probe = ST01RecoverStatus.fromCell(rich.originalBody);
        assert (
            in.senderAddress ==
            calcDeployedNftItem(
                probe.itemIndex,
                contract.getAddress(),
                storage.nftItemCode,
            ).calculateAddress()
        ) throw Errors.NotFromCollection;
        recipient = probe.recipient;
        q = probe.queryId;
    } else {
        return;
    }
    assert (recipient.getWorkchain() == BASECHAIN && q != 0) throw Errors.ArtworkInvalidAck;
    reserveGramsOnBalance(contract.getOriginalBalance() - in.valueCoins, RESERVE_MODE_EXACT_AMOUNT);
    val refund = createMessage({ bounce: BounceMode.NoBounce, dest: recipient, value: 0, body: ReturnExcessesBack {
            queryId: q,
        } });
    refund.send(SEND_MODE_CARRY_ALL_BALANCE);
}

get fun get_collection_data(): CollectionDataReply {
    val storage = lazy StickerCollectionStorage.load();
    val content = lazy storage.content.load();
    return {
        nextItemIndex: storage.nextItemIndex,
        collectionMetadata: content.collectionMetadata,
        adminAddress: storage.adminAddress,
    };
}

get fun get_nft_address_by_index(itemIndex: int): address {
    val storage = lazy StickerCollectionStorage.load();
    return calcDeployedNftItem(
        itemIndex,
        contract.getAddress(),
        storage.nftItemCode,
    ).calculateAddress();
}

get fun get_nft_content(
    _itemIndex: int,
    individualNftContent: string,
): Cell<OffchainMetadataReply> {
    val storage = lazy StickerCollectionStorage.load();
    val content = lazy storage.content.load();
    var b = StringBuilder.create();
    b.append(content.commonContent);
    b.append(individualNftContent);
    return OffchainMetadataReply { string: b.build() }.toCell();
}

get fun royalty_params(): RoyaltyParams {
    val storage = lazy StickerCollectionStorage.load();
    return storage.royaltyParams.load();
}

get fun max_items(): uint64 {
    return StickerCollectionStorage.load().maxItems;
}

get fun collection_id(): uint64 {
    return StickerCollectionStorage.load().collectionId;
}

// Read-only recovery discovery: no message or fund movement.
get fun sticker_receipt_status(): (uint64, bool, bool, coins?) {
    val s = StickerCollectionStorage.load();
    return (
        s.lastRequestId,
        s.pendingContribution != null,
        s.lastConfirmed,
        null, // reserved getter position; no retained receipt-value slot
    );
}
