import "@stdlib/gas-payments"
import "messages"
import "otc-math"
import "collectible-constants"
import "collectible-errors"
import "collectible-messages"
import "collectible-storage"
import "collectible-v2-messages"

contract OtcCollectibleOrderV2 {
    author: "GroypFi"
    version: "2.0.0"
    description: "GroypFi Telegram collectible OTC: one isolated TEP-62 item escrow, fixed GRAM price, receipt-settled"
    storage: CollectibleOrderStorage
    incomingMessages: AllowedMessageToCollectibleOrder
}

type AllowedMessageToCollectibleOrder =
    | InitCollectibleOrder
    | NftOwnershipAssigned
    | NftExcesses
    | FillCollectibleOrder
    | CancelCollectibleOrder
    | SweepCollectible
    | ProbeCollectibleV2

fun emptyNftForwardPayload(): RemainingBitsAndRefs {
    return beginCell().storeUint(0, 1).endCell().beginParse();
}

fun requireEmptyNftPayload(payload: RemainingBitsAndRefs) {
    var p = payload;
    // Either Cell ^Cell is the same one-bit Maybe-ref layout here: inline and empty only.
    assert (p.loadMaybeRef() == null) throw OtcCollectibleErrors.BadDeposit;
    p.assertEnd();
}

// The order currently owns the item. A matching excesses message from that item is the receipt.
fun sendNft(nftItem: address, to: address, queryId: int) {
    val msg = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        dest: nftItem,
        value: COLLECTIBLE_NFT_TRANSFER_VALUE,
        body: NftTransfer {
            queryId,
            newOwner: to,
            responseDestination: contract.getAddress(),
            customPayload: null,
            forwardTonAmount: 0,
            forwardPayload: emptyNftForwardPayload(),
        },
    });
    msg.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun payCollectibleGrams(to: address, amount: int) {
    if (amount <= 0) { return; }
    val msg = createMessage({ bounce: BounceMode.NoBounce, dest: to, value: amount });
    msg.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun reserveCollectibleBeforeMessage(inValue: coins) {
    val before = contract.getOriginalBalance() - inValue + contract.getStorageDuePayment();
    reserveGramsOnBalance(max(before, COLLECTIBLE_ORDER_STORAGE_RESERVE), RESERVE_MODE_AT_MOST);
}

fun reserveCollectibleAndRefundRest(inValue: coins, to: address) {
    reserveCollectibleBeforeMessage(inValue);
    val msg = createMessage({ bounce: BounceMode.NoBounce, dest: to, value: 0 });
    msg.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
}

fun sendAllCollectible(to: address) {
    val msg = createMessage({ bounce: BounceMode.NoBounce, dest: to, value: 0 });
    msg.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
}

fun reserveCollectibleRentAndSendAll(to: address) {
    reserveGramsOnBalance(COLLECTIBLE_ORDER_STORAGE_RESERVE, RESERVE_MODE_AT_MOST);
    sendAllCollectible(to);
}

fun onBouncedMessage(in: InMessageBounced) {
    in.bouncedBody.skipBouncedPrefix();
    val msg = lazy NftTransfer.fromSlice(in.bouncedBody);
    var storage = lazy CollectibleOrderStorage.load();
    if (storage.terms == null || storage.live == null) { return; }
    val terms = storage.terms!.load();
    assert (in.senderAddress == terms.nftItem) throw OtcCollectibleErrors.NotItem;
    var live = storage.live!.load();
    if (live.pendingQueryId != msg.queryId) { return; }

    if (storage.status == COLLECTIBLE_STATUS_FILL_PENDING && live.pendingBuyer != null) {
        val buyer = live.pendingBuyer!;
        val keep = live.pendingReserve;
        storage.status = COLLECTIBLE_STATUS_ACTIVE;
        live.pendingBuyer = null;
        live.pendingQueryId = 0;
        live.pendingReserve = 0;
        storage.live = live.toCell();
        storage.save();
        // The item stayed in escrow: the buyer gets back price, fee and unused gas.
        reserveGramsOnBalance(keep, RESERVE_MODE_AT_MOST);
        sendAllCollectible(buyer);
        return;
    }
    if (storage.status == COLLECTIBLE_STATUS_CANCEL_PENDING) {
        val keep = live.pendingReserve;
        storage.status = COLLECTIBLE_STATUS_ACTIVE;
        live.pendingBuyer = null;
        live.pendingQueryId = 0;
        live.pendingReserve = 0;
        storage.live = live.toCell();
        storage.save();
        reserveGramsOnBalance(keep, RESERVE_MODE_AT_MOST);
        sendAllCollectible(storage.maker);
    }
}

fun onInternalMessage(in: InMessage) {
    val msg = lazy AllowedMessageToCollectibleOrder.fromSlice(in.body);
    match (msg) {
        InitCollectibleOrder => {
            var storage = lazy CollectibleOrderStorage.load();
            assert (in.senderAddress == storage.factory) throw OtcCollectibleErrors.NotFactory;
            if (storage.status != COLLECTIBLE_STATUS_UNINIT) {
                reserveCollectibleAndRefundRest(in.valueCoins, storage.maker);
                return;
            }
            val req = msg.request.load();
            storage.status = COLLECTIBLE_STATUS_AWAITING_DEPOSIT;
            storage.terms = CollectibleOrderTerms {
                nftItem: req.nftItem,
                feeWallet: msg.feeWallet,
                totalPrice: req.totalPrice,
            }.toCell();
            storage.live = CollectibleOrderLive {
                privateTaker: req.privateTaker,
                pendingBuyer: null,
                pendingQueryId: 0,
                pendingReserve: 0,
                completedBuyer: null,
            }.toCell();
            storage.save();
            reserveCollectibleAndRefundRest(in.valueCoins, storage.maker);
        }

        NftOwnershipAssigned => {
            var storage = lazy CollectibleOrderStorage.load();
            assert (storage.terms != null && storage.live != null) throw OtcCollectibleErrors.WrongStatus;
            val terms = storage.terms!.load();
            var live = storage.live!.load();

            // A foreign item must never become the maker's property. Return it to the owner who
            // just sent it; below the return floor the notification bounces instead of using escrow.
            if (in.senderAddress != terms.nftItem) {
                assert (msg.previousOwner != null && in.valueCoins >= COLLECTIBLE_DEPOSIT_RETURN_VALUE) throw OtcCollectibleErrors.NotItem;
                reserveCollectibleBeforeMessage(in.valueCoins);
                sendNft(in.senderAddress, msg.previousOwner!, makeQueryId(QK_NFT_RETURN, msg.queryId));
                sendAllCollectible(msg.previousOwner!);
                return;
            }

            // If the original delivery receipt was lost, the buyer can return the exact item with
            // this distinct query. The item itself proves the previous owner; a return receipt can
            // never be mistaken for the original sale receipt and release the seller payout.
            val returning = storage.status == COLLECTIBLE_STATUS_FILL_PENDING && live.pendingBuyer != null &&
                msg.previousOwner != null && msg.previousOwner! == live.pendingBuyer! &&
                msg.queryId == makeQueryId(QK_NFT_RETURN, live.pendingQueryId);
            if (returning) {
                requireEmptyNftPayload(msg.forwardPayload);
                val buyer = live.pendingBuyer!;
                val keep = live.pendingReserve;
                storage.status = COLLECTIBLE_STATUS_ACTIVE;
                live.pendingBuyer = null;
                live.pendingQueryId = 0;
                live.pendingReserve = 0;
                storage.live = live.toCell();
                storage.save();
                reserveGramsOnBalance(keep, RESERVE_MODE_AT_MOST);
                sendAllCollectible(buyer);
                return;
            }

            val exact = storage.status == COLLECTIBLE_STATUS_AWAITING_DEPOSIT &&
                msg.previousOwner != null && msg.previousOwner! == storage.maker && msg.queryId == storage.nonce;
            if (exact) {
                requireEmptyNftPayload(msg.forwardPayload);
                storage.status = COLLECTIBLE_STATUS_ACTIVE;
                storage.save();
                reserveCollectibleRentAndSendAll(storage.maker);
                return;
            }
            // A configured item arriving from anyone else is not a valid listing deposit.
            if (msg.previousOwner != null && in.valueCoins >= COLLECTIBLE_DEPOSIT_RETURN_VALUE) {
                reserveCollectibleBeforeMessage(in.valueCoins);
                sendNft(terms.nftItem, msg.previousOwner!, makeQueryId(QK_NFT_RETURN, msg.queryId));
                sendAllCollectible(msg.previousOwner!);
            }
        }

        NftExcesses => {
            var storage = lazy CollectibleOrderStorage.load();
            assert (storage.terms != null && storage.live != null) throw OtcCollectibleErrors.WrongStatus;
            val terms = storage.terms!.load();
            assert (in.senderAddress == terms.nftItem) throw OtcCollectibleErrors.NotItem;
            var live = storage.live!.load();

            // Ownership proof for a stuck fill or cancel: the order still holds the item, so the
            // pending transfer never happened. Refund the buyer / reopen for the maker.
            val pendingAny = storage.status == COLLECTIBLE_STATUS_FILL_PENDING || storage.status == COLLECTIBLE_STATUS_CANCEL_PENDING;
            if (pendingAny && live.pendingQueryId != 0 && msg.queryId == makeQueryId(QK_NFT_PROBE, live.pendingQueryId)) {
                val keep = live.pendingReserve;
                val wasFill = storage.status == COLLECTIBLE_STATUS_FILL_PENDING && live.pendingBuyer != null;
                val payee = wasFill ? live.pendingBuyer! : storage.maker;
                storage.status = COLLECTIBLE_STATUS_ACTIVE;
                live.pendingBuyer = null;
                live.pendingQueryId = 0;
                live.pendingReserve = 0;
                storage.live = live.toCell();
                storage.save();
                reserveGramsOnBalance(keep, RESERVE_MODE_AT_MOST);
                sendAllCollectible(payee);
                return;
            }
            assert (live.pendingQueryId == msg.queryId) throw OtcCollectibleErrors.BadReceipt;

            if (storage.status == COLLECTIBLE_STATUS_FILL_PENDING && live.pendingBuyer != null) {
                val buyer = live.pendingBuyer!;
                val keep = live.pendingReserve;
                val cost = terms.totalPrice;
                val takerFee = takerFeeOf(cost);
                val makerFee = makerFeeOf(cost);
                storage.status = COLLECTIBLE_STATUS_CLOSED;
                live.completedBuyer = buyer;
                live.pendingBuyer = null;
                live.pendingQueryId = 0;
                live.pendingReserve = 0;
                storage.live = live.toCell();
                storage.save();
                // The item now belongs to the buyer. Only now release the buyer's escrowed GRAM.
                reserveGramsOnBalance(keep, RESERVE_MODE_AT_MOST);
                payCollectibleGrams(storage.maker, cost - makerFee);
                payCollectibleGrams(terms.feeWallet, takerFee + makerFee);
                sendAllCollectible(buyer);
                return;
            }
            if (storage.status == COLLECTIBLE_STATUS_CANCEL_PENDING) {
                storage.status = COLLECTIBLE_STATUS_CLOSED;
                live.pendingBuyer = null;
                live.pendingQueryId = 0;
                live.pendingReserve = 0;
                storage.live = live.toCell();
                storage.save();
                reserveCollectibleRentAndSendAll(storage.maker);
                return;
            }
            throw OtcCollectibleErrors.BadReceipt;
        }

        FillCollectibleOrder => {
            var storage = lazy CollectibleOrderStorage.load();
            assert (storage.status == COLLECTIBLE_STATUS_ACTIVE) throw OtcCollectibleErrors.WrongStatus;
            assert (storage.terms != null && storage.live != null) throw OtcCollectibleErrors.WrongStatus;
            val terms = storage.terms!.load();
            var live = storage.live!.load();
            if (live.privateTaker != null) {
                assert (in.senderAddress == live.privateTaker!) throw OtcCollectibleErrors.NotPrivateTaker;
            }
            assert (in.senderAddress.getWorkchain() == BASECHAIN) throw OtcCollectibleErrors.WrongWorkchain;
            val cost = terms.totalPrice;
            val takerFee = takerFeeOf(cost);
            assert (in.valueCoins >= cost + takerFee + COLLECTIBLE_FILL_GAS) throw OtcCollectibleErrors.NotEnoughValue;

            val pendingQueryId = makeQueryId(QK_NFT_FILL, msg.queryId);
            val before = contract.getOriginalBalance() - in.valueCoins + contract.getStorageDuePayment();
            storage.status = COLLECTIBLE_STATUS_FILL_PENDING;
            live.pendingBuyer = in.senderAddress;
            live.pendingQueryId = pendingQueryId;
            live.pendingReserve = max(before, COLLECTIBLE_ORDER_STORAGE_RESERVE);
            storage.live = live.toCell();
            storage.save();
            // Price and fee stay in the order until the item's matching excesses receipt arrives.
            reserveGramsOnBalance(live.pendingReserve, RESERVE_MODE_AT_MOST);
            sendNft(terms.nftItem, in.senderAddress, pendingQueryId);
        }

        CancelCollectibleOrder => {
            var storage = lazy CollectibleOrderStorage.load();
            assert (in.senderAddress == storage.maker) throw OtcCollectibleErrors.NotMaker;
            assert (storage.status != COLLECTIBLE_STATUS_UNINIT && storage.status != COLLECTIBLE_STATUS_CLOSED) throw OtcCollectibleErrors.WrongStatus;
            if (storage.status == COLLECTIBLE_STATUS_AWAITING_DEPOSIT) {
                storage.status = COLLECTIBLE_STATUS_CLOSED;
                storage.save();
                reserveCollectibleRentAndSendAll(storage.maker);
                return;
            }
            assert (storage.status == COLLECTIBLE_STATUS_ACTIVE) throw OtcCollectibleErrors.WrongStatus;
            assert (in.valueCoins >= COLLECTIBLE_CANCEL_GAS) throw OtcCollectibleErrors.NotEnoughValue;
            val terms = storage.terms!.load();
            var live = storage.live!.load();
            val pendingQueryId = makeQueryId(QK_NFT_CANCEL, msg.queryId);
            val before = contract.getOriginalBalance() - in.valueCoins + contract.getStorageDuePayment();
            storage.status = COLLECTIBLE_STATUS_CANCEL_PENDING;
            live.pendingBuyer = null;
            live.pendingQueryId = pendingQueryId;
            live.pendingReserve = max(before, COLLECTIBLE_ORDER_STORAGE_RESERVE);
            storage.live = live.toCell();
            storage.save();
            sendNft(terms.nftItem, storage.maker, pendingQueryId);
            reserveCollectibleAndRefundRest(in.valueCoins, storage.maker);
        }

        SweepCollectible => {
            var storage = lazy CollectibleOrderStorage.load();
            assert (in.senderAddress == storage.maker) throw OtcCollectibleErrors.NotMaker;
            assert (storage.terms != null && storage.live != null) throw OtcCollectibleErrors.WrongStatus;
            val live = storage.live!.load();
            // Only a closed order that was never sold can sweep. Sweeping while awaiting the deposit let a
            // late ownership notification activate an order that no longer held the item (audit 2026-12-02 #1).
            // A closed order never reopens, so a deposit without notification is recovered by cancel, then sweep.
            assert (storage.status == COLLECTIBLE_STATUS_CLOSED && live.completedBuyer == null) throw OtcCollectibleErrors.WrongStatus;
            assert (in.valueCoins >= COLLECTIBLE_CANCEL_GAS) throw OtcCollectibleErrors.NotEnoughValue;
            val terms = storage.terms!.load();
            assert (msg.nftItem.getWorkchain() == BASECHAIN) throw OtcCollectibleErrors.WrongWorkchain;
            // Only the configured item may be reclaimed after a pre-deposit cancellation.
            // Foreign items are returned to their previous owner, never swept to the maker.
            assert (msg.nftItem == terms.nftItem) throw OtcCollectibleErrors.NotItem;
            sendNft(msg.nftItem, storage.maker, makeQueryId(QK_NFT_SWEEP, msg.queryId));
            reserveCollectibleAndRefundRest(in.valueCoins, storage.maker);
        }

        ProbeCollectibleV2 => {
            var storage = lazy CollectibleOrderStorage.load();
            assert (storage.terms != null && storage.live != null) throw OtcCollectibleErrors.WrongStatus;
            val live = storage.live!.load();
            val isFill = storage.status == COLLECTIBLE_STATUS_FILL_PENDING && live.pendingBuyer != null;
            val isCancel = storage.status == COLLECTIBLE_STATUS_CANCEL_PENDING;
            assert (isFill || isCancel) throw OtcCollectibleErrors.WrongStatus;
            val allowed = in.senderAddress == storage.maker || (isFill && in.senderAddress == live.pendingBuyer!);
            assert (allowed) throw OtcCollectibleErrors.NotMaker;
            assert (in.valueCoins >= COLLECTIBLE_CANCEL_GAS) throw OtcCollectibleErrors.NotEnoughValue;
            val terms = storage.terms!.load();
            // Escrow stays reserved; the probe is paid from this message and the rest goes back.
            reserveCollectibleBeforeMessage(in.valueCoins);
            sendNft(terms.nftItem, contract.getAddress(), makeQueryId(QK_NFT_PROBE, live.pendingQueryId));
            sendAllCollectible(in.senderAddress);
        }

        else => {
            assert (in.body.isEmpty()) throw OtcCollectibleErrors.UnknownOp;
            // Do not let a third party change who receives the remainder while a transfer is pending.
            val storage = lazy CollectibleOrderStorage.load();
            assert (storage.status != COLLECTIBLE_STATUS_FILL_PENDING && storage.status != COLLECTIBLE_STATUS_CANCEL_PENDING) throw OtcCollectibleErrors.WrongStatus;
        }
    }
}

get fun get_collectible_order_data(): CollectibleOrderDataReply {
    val storage = lazy CollectibleOrderStorage.load();
    if (storage.terms == null || storage.live == null) {
        return {
            status: storage.status, factory: storage.factory, maker: storage.maker, nonce: storage.nonce,
            nftItem: null, feeWallet: null, totalPrice: 0, privateTaker: null, pendingBuyer: null, pendingQueryId: 0, pendingReserve: 0,
            completedBuyer: null,
        };
    }
    val terms = storage.terms!.load();
    val live = storage.live!.load();
    return {
        status: storage.status, factory: storage.factory, maker: storage.maker, nonce: storage.nonce,
        nftItem: terms.nftItem, feeWallet: terms.feeWallet, totalPrice: terms.totalPrice,
        privateTaker: live.privateTaker, pendingBuyer: live.pendingBuyer, pendingQueryId: live.pendingQueryId,
        pendingReserve: live.pendingReserve, completedBuyer: live.completedBuyer,
    };
}

get fun get_collectible_fill_quote(): CollectibleFillQuoteReply {
    val storage = lazy CollectibleOrderStorage.load();
    assert (storage.terms != null) throw OtcCollectibleErrors.WrongStatus;
    val cost = storage.terms!.load().totalPrice;
    val takerFee = takerFeeOf(cost);
    val makerFee = makerFeeOf(cost);
    return { cost, takerFee, makerFee, takerPays: cost + takerFee, makerGets: cost - makerFee };
}
