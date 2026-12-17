import "@contracts/common/comments/constants"
import "@contracts/common/comments/messages"
import "@contracts/common/comments/refund_reason"
import "@contracts/common/gas/constants"
import "@contracts/common/gas/costs"
import "@contracts/common/gas/types"
import "@contracts/common/ton/transfers"
import "constants"
import "deliveries"
import "deposits"
import "messages"

fun NftDeliveries.deliverDepositedTo(mutate self, items: ItemDeposits, newOwner: address) {
    val payload = nftForwardPayload(null);
    val queryId = blockchain.logicalTime() as uint64;
    // The batch shares one recipient and query ID. Serializing once keeps 100 NFTs within
    // the gas limit while preserving the inline NftDelivery layout.
    val encoded = NftDelivery {
        recipient: newOwner,
        queryId,

        automaticReserve: requiredNftRetryValue(),
    }
    .toCell()
    .beginParse();
    var deliveries = self as unknown as map<address, RemainingBitsAndRefs>;
    var entry = items.findFirst();
    while (entry.isFound) {
        if (entry.loadValue().isDeposited()) {
            val nft = entry.getKey();
            deliveries.set(nft, encoded);
            sendNftWithPayload(nft, newOwner, contract.getAddress(), payload, queryId);
        }
        entry = items.iterateNext(entry);
    }
    self = deliveries as unknown as NftDeliveries;
}

// Automatically return only authenticated deposits, avoiding failures and reserve spending
// for NFTs never held by the escrow. Lost notifications use caller-funded recovery
// to the committed refund recipient.
fun NftDeliveries.returnEachToItsDepositor(
    mutate self,
    items: ItemDeposits,
    reason: RefundReason,
    preserveAdmissionProbes: bool = false,
): int {
    val comment = TextComment { text: reason.comment() }.toCell();
    val payload = nftForwardPayload(comment);
    val queryId = blockchain.logicalTime() as uint64;
    // The typed template fixes comment/query/status once. Only the recipient varies; the
    // map still stores the exact inline NftDelivery schema used by retry/receipt readers.
    var suffix = NftDelivery {
        recipient: contract.getAddress(),
        comment,
        queryId,

        automaticReserve: requiredNftRetryValue(),
    }
    .toCell()
    .beginParse();
    suffix.loadAddress();
    var deliveries = self as unknown as map<address, RemainingBitsAndRefs>;
    var deliveryCount = 0;
    var entry = items.findFirst();
    while (entry.isFound) {
        val deposit = entry.loadValue();
        val recipient = deposit.depositor;
        var admissionProbe = false;
        if (preserveAdmissionProbes) {
            val previous = self.get(entry.getKey());
            admissionProbe = previous.isFound &&
                previous.loadValue().recipient == contract.getAddress() &&
                previous.loadValue().automaticReserve == 0;
        }
        if (recipient != null && !admissionProbe) {
            val nft = entry.getKey();
            val encoded = beginCell().storeAddress(recipient).storeSlice(suffix).toSlice();
            deliveries.set(nft, encoded);
            sendNftWithPayload(nft, recipient, contract.getAddress(), payload, queryId);
            deliveryCount += 1;
        }
        entry = items.iterateNext(entry);
    }
    self = deliveries as unknown as NftDeliveries;
    return deliveryCount;
}

@inline
fun NftDeliveries.deliverWithPayload(
    mutate self,
    nft: address,
    recipient: address,
    comment: Cell<TextComment>?,
    payload: slice,
    queryId: uint64,
    sponsor: address? = null,
    automaticReserve: coins = 0,
) {
    self.set(
        nft,
        {
            recipient,
            queryId,
            sponsor,
            comment,
            automaticReserve,
        },
    );
    sendNftWithPayload(nft, recipient, contract.getAddress(), payload, queryId);
}

fun NftDeliveries.returnDeposits(mutate self, items: ItemDeposits, reason: RefundReason) {
    val comment = TextComment { text: reason.comment() }.toCell();
    val payload = nftForwardPayload(comment);
    val queryId = blockchain.logicalTime() as uint64;
    var entry = items.findFirst();
    while (entry.isFound) {
        val deposit = entry.loadValue();
        val recipient = deposit.depositor != null ? deposit.depositor : deposit.refundRecipient;
        if (recipient != null) {
            self.deliverWithPayload(
                entry.getKey(),
                recipient,
                comment,
                payload,
                queryId,
                recipient,
            );
        }
        entry = items.iterateNext(entry);
    }
}

@noinline
fun sendNft(nft: address, newOwner: address, responseTo: address, comment: Cell<TextComment>?) {
    sendNftWithPayload(
        nft,
        newOwner,
        responseTo,
        nftForwardPayload(comment),
        blockchain.logicalTime() as uint64,
    );
}

// Reference long refund comments: some NFTs inline ownership_assigned bodies and would
// overflow with inline text. The short settlement comment still fits.
@inline
fun nftForwardPayload(comment: Cell<TextComment>?): slice {
    if (comment != null) {
        return comment.forwardPayload();
    }
    return beginCell()
        .storeBool(false)
        .storeUint(0, 32)
        .storeSlice(SETTLEMENT_PAYMENT_COMMENT)
        .toSlice();
}

@noinline
fun sendNftWithPayload(
    nft: address,
    newOwner: address,
    responseTo: address,
    payload: slice,
    queryId: uint64,
    forwardAmount: coins = grams("0.000000001"),
    transferValue: coins = NFT_TRANSFER_VALUE,
) {
    val body = NftTransfer {
        queryId,
        newOwner,
        responseDestination: responseTo,
        customPayload: null,
        forwardAmount,
        forwardPayload: payload,
    };
    val nftTransferMessage = createMessage({
        // A standard bounce contains enough data to correlate failure. Retaining the full body
        // would increase forwarding fees; the immutable terms already fix the destination.
        bounce: BounceMode.Only256BitsOfBody,
        dest: nft,
        value: transferValue,
        body,
    });
    nftTransferMessage.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

@noinline
fun requiredNftRetryValue(): coins {
    return NFT_TRANSFER_VALUE +
        executionCost(
            GAS_ESCROW_SETTLEMENT.add(GAS_PER_ESCROW_ITEM.multiplyBy(2)),
            2,
        );
}

fun automaticNftDeliveryRetryReserve(itemCount: int): coins {
    return itemCount <= 0 ? (grams("0") as coins) : (requiredNftRetryValue() * itemCount) as coins;
}

fun sendFundedNftRetry(
    nft: address,
    recipient: address,
    sponsor: address,
    msgValue: coins,
    responseTo: address,
    comment: Cell<TextComment>?,
) {
    reserveCallerOriginalBalance(msgValue);
    sendNft(nft, recipient, responseTo, comment);
    returnCallerChange(sponsor);
}

// Ownership changes before notification. Return an unsuitable NFT instead of throwing
// and stranding it; the incoming message funds the return.
fun returnStrayNft(strayNft: address, recipient: address, reason: RefundReason) {
    returnStrayNftWithComment(strayNft, recipient, TextComment { text: reason.comment() }.toCell());
}

fun returnStrayNftWithComment(strayNft: address, recipient: address, comment: Cell<TextComment>?) {
    val body = NftTransfer {
        queryId: 0,
        newOwner: recipient,
        responseDestination: recipient,
        customPayload: null,
        forwardAmount: grams("0.000000001"),
        forwardPayload: nftForwardPayload(comment),
    };
    val strayReturnMessage = createMessage({
        bounce: BounceMode.NoBounce,
        dest: strayNft,
        value: grams("0"),
        body,
    });
    strayReturnMessage.send(
        SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_IGNORE_ERRORS,
    );
}

// Send this request after transfers from escrow to NFT. Per-pair message ordering makes
// the reply a processing fence. Excesses are insufficient because the NFT owner can
// choose an unrelated response_destination and query_id.
fun requestNftDeliveryFence(nft: address, queryId: uint64) {
    val fenceRequest = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        dest: nft,
        value: grams("0"),
        body: NftGetStaticData { queryId },
    });
    fenceRequest.send(
        SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_BOUNCE_ON_ACTION_FAIL,
    );
}
