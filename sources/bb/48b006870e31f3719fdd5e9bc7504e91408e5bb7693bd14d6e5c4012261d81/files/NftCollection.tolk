// Pocket Goat. TEP-62 and item logic derived from TON Core
// nft-v1.1 under TON-Core-LICENSE.txt. All order keys are opaque public nonces.
import "@stdlib/strings"
import "errors"
import "fees-management"
import "messages"
import "types"

contract NftCollection {
    version: "5.1"
    description: "Pocket Goat. Sponsored issuance, no public coin sale"
    incomingMessages: CollectionMessage
    storage: NftCollectionStorage
}
type CollectionMessage = SponsorMint | ResolveStar | CancelStar | MintReceipt
                       | NotDelivered | RequestRoyaltyParams

const PENDING = 1
const RETRYABLE = 2
const ISSUED = 3
const CANCELED = 4
const ERR_CONFLICT = 717
const ERR_NOT_SPONSOR = 718
const ERR_BAD_KEY = 719

fun keepOldBalance(value: coins) {
    reserveGramsOnBalance(max(MIN_TONS_FOR_STORAGE, contract.getOriginalBalance() - value),
                          RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun returnBudget(dest: address, q: uint64) {
    val refund = createMessage({
        bounce: BounceMode.NoBounce, dest, value: 0, body: ReturnExcessesBack { queryId: q }
    });
    refund.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun StarOrders.bits(self, index: int): int {
    val word = self.done.get(index >> 7);
    return word.isFound ? word.loadValue() : 0;
}
fun StarOrders.issuedAlready(self, index: int): bool {
    return (self.bits(index) & (1 << (index & 127))) != 0;
}

fun validIndex(index: int) {
    assert (index >= 1 && index <= MAX_ITEMS) throw Errors.InvalidItemIndex;
}

// Requests have NO proof of Telegram payment on TON. The sponsor must check
// payment, verified wallet, media readiness and the immutable order first.
fun sponsorMint(sender: address, value: coins, msg: SponsorMint) {
    var st = NftCollectionStorage.load();
    assert (sender == st.sponsor) throw ERR_NOT_SPONSOR;
    assert (value == SALE_BUDGET) throw Errors.TooSmallRestAmount;
    val i: int = msg.index;
    validIndex(i);
    // Only the collection owner may receive #1–100 at creation. They use the
    // same sponsor, receipts and permanent issued bitmap as the public items.
    assert (i > PROJECT_ITEMS || msg.recipient == st.adminAddress) throw Errors.InvalidItemIndex;
    val key = msg.orderKey;
    assert (key != 0) throw ERR_BAD_KEY;
    val child = calcDeployedNftItem(i, contract.getAddress(), st.nftItemCode);
    assert (msg.recipient.getWorkchain() == BASECHAIN &&
            msg.recipient != address.fromWorkchainAndHash(0,0) &&
            msg.recipient != contract.getAddress() &&
            msg.recipient != child.calculateAddress() &&
            msg.recipient != st.sponsor) throw Errors.InvalidTarget;
    var sale = st.sale.load();
    assert (!sale.issuedAlready(i)) throw ERR_CONFLICT;
    val prior = sale.orders.get(key);
    if (prior.isFound) {
        val old = prior.loadValue();
        assert (old.status == RETRYABLE && old.index == i &&
                old.generation == msg.generation && old.recipient != null && old.recipient == msg.recipient &&
                sale.active.mustGet(i) == key) throw ERR_CONFLICT;
    } else {
        assert (msg.generation == 0 && !sale.active.exists(i)) throw ERR_CONFLICT;
    }
    // Use a fresh serial even for reallocated indices. Delayed messages for
    // an earlier attempt must never settle an unrelated new attempt.
    assert (sale.serial < 0xffffffff) throw ERR_CONFLICT;
    sale.serial += 1;
    val generation: int = sale.serial;
    val expiresAt = blockchain.now() + DELIVERY_TTL;
    sale.active.set(i, key);
    sale.orders.set(key, Order {
        status: PENDING, index: i, generation, expiresAt, recipient: msg.recipient
    });
    sale.pending += 1;
    st.sale = sale.toCell();
    st.save();
    keepOldBalance(value);
    val delivery = createMessage({
        bounce: BounceMode.Only256BitsOfBody, dest: child, value: ITEM_FUND + RECEIPT_FUND,
        body: SetupPaid {
            index: i, generation, queryId: generation, expiresAt, ownerAddress: msg.recipient
        }
    });
    delivery.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
    returnBudget(st.sponsor, generation);
}

enum ResultKind { Delivered Bounced Unissued }

fun settle(sender: address, value: coins, idx: int, generation: int, kind: ResultKind) {
    validIndex(idx);
    var st = NftCollectionStorage.load();
    val child = calcDeployedNftItem(idx, contract.getAddress(), st.nftItemCode);
    assert (sender == child.calculateAddress()) throw Errors.BadReceipt;
    var sale = st.sale.load();
    val pos = sale.active.get(idx);
    if (!pos.isFound) { return; }
    val key = pos.loadValue();
    var order = sale.orders.mustGet(key);
    if (order.status != PENDING || order.generation != generation) { return; }
    if (kind == ResultKind.Unissued) {
        assert (blockchain.now() >= order.expiresAt) throw Errors.SaleNotReady;
    }
    sale.pending -= 1;
    if (kind == ResultKind.Delivered) {
        order.status = ISSUED;
        sale.active.delete(idx);
        sale.done.set(idx >> 7, sale.bits(idx) | (1 << (idx & 127)));
        sale.issued += 1;
    } else {
        // Keep index bound to this order until an explicit cancellation.
        order.status = RETRYABLE;
    }
    order.expiresAt = 0;
    sale.orders.set(key, order);
    st.sale = sale.toCell();
    st.save();
    keepOldBalance(value);
    returnBudget(st.sponsor, generation);
}

// Fence an order against late transmission before attempting an off-chain
// refund. Pending or confirmed items cannot be canceled. An absent order may
// be fenced too, even when its first message never arrived at this contract.
fun cancelOrder(sender: address, value: coins, msg: CancelStar) {
    var st = NftCollectionStorage.load();
    assert (sender == st.sponsor) throw ERR_NOT_SPONSOR;
    assert (value >= SALE_CONTROL_MIN) throw Errors.TooSmallRestAmount;
    validIndex(msg.index);
    assert (msg.orderKey != 0) throw ERR_BAD_KEY;
    var sale = st.sale.load();
    val prev = sale.orders.get(msg.orderKey);
    if (prev.isFound) {
        var old = prev.loadValue();
        assert (old.status == RETRYABLE && old.index == msg.index &&
                sale.active.mustGet(msg.index) == msg.orderKey) throw ERR_CONFLICT;
        sale.active.delete(msg.index);
        old.status = CANCELED;
        sale.orders.set(msg.orderKey, old);
    } else {
        sale.orders.set(msg.orderKey, Order {
            status: CANCELED, index: msg.index, generation: 0, expiresAt: 0, recipient: null
        });
    }
    st.sale = sale.toCell();
    st.save();
    keepOldBalance(value);
    returnBudget(st.sponsor, 0);
}

fun resolveOrder(sender: address, value: coins, msg: ResolveStar) {
    val st = NftCollectionStorage.load();
    assert (sender == st.sponsor) throw ERR_NOT_SPONSOR;
    assert (value == SALE_BUDGET) throw Errors.TooSmallRestAmount;
    val sale = st.sale.load();
    val order = sale.orders.mustGet(msg.orderKey, ERR_BAD_KEY);
    assert (order.status == PENDING && order.generation == msg.generation &&
            blockchain.now() >= order.expiresAt) throw Errors.SaleNotReady;
    keepOldBalance(value);
    val check = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        dest: calcDeployedNftItem(order.index as uint64, contract.getAddress(), st.nftItemCode),
        value: 0, body: CheckDelivery {
            index: order.index as uint64, generation: order.generation, expiresAt: order.expiresAt
        }
    });
    check.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun onInternalMessage(in: InMessage) {
    if (in.body.isEmpty()) { return; }
    val msg = lazy CollectionMessage.fromSlice(in.body);
    match (msg) {
        SponsorMint => { sponsorMint(in.senderAddress, in.valueCoins, SponsorMint.fromSlice(in.body)); }
        ResolveStar => { resolveOrder(in.senderAddress, in.valueCoins, ResolveStar.fromSlice(in.body)); }
        CancelStar => { cancelOrder(in.senderAddress, in.valueCoins, CancelStar.fromSlice(in.body)); }
        MintReceipt => {
            val r = MintReceipt.fromSlice(in.body);
            settle(in.senderAddress, in.valueCoins, r.index, r.generation, ResultKind.Delivered);
        }
        NotDelivered => {
            val r = NotDelivered.fromSlice(in.body);
            settle(in.senderAddress, in.valueCoins, r.index, r.generation, ResultKind.Unissued);
        }
        RequestRoyaltyParams => {
            val st = lazy NftCollectionStorage.load();
            val reply = createMessage({
                bounce: BounceMode.NoBounce, dest: in.senderAddress, value: 0,
                body: ResponseRoyaltyParams { queryId: msg.queryId, royaltyParams: st.royaltyParams.load() }
            });
            reply.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }
        else => { throw 0xffff; }
    }
}

fun onBouncedMessage(in: InMessageBounced) {
    var body = in.bouncedBody;
    if (body.remainingBitsCount() < 224 || body.loadUint(32) != 0xffffffff ||
        body.loadUint(32) != 0x5047494e) { return; }
    val index = body.loadUint(64);
    val generation = body.loadUint(32);
    if (body.loadUint(64) != generation) { return; }
    settle(in.senderAddress, in.valueCoins, index, generation, ResultKind.Bounced);
}

get fun get_order(orderKey: int): (int,int,int,int,address?) {
    val st = lazy NftCollectionStorage.load();
    val sale = st.sale.load();
    val result = sale.orders.get(orderKey);
    if (!result.isFound) { return (0,-1,0,0,null); }
    val o = result.loadValue();
    return (o.status,o.index,o.generation,o.expiresAt,o.recipient);
}

get fun get_sponsor_data(): (address,int,int,int,int,int) {
    val st = NftCollectionStorage.load();
    val sale = st.sale.load();
    return (st.sponsor, PROJECT_ITEMS, MAX_ITEMS, sale.issued, sale.pending, SALE_BUDGET);
}
get fun get_collection_data(): CollectionDataReply {
    val st = lazy NftCollectionStorage.load();
    val content = lazy st.content.load();
    return { nextItemIndex: -1, collectionMetadata: content.collectionMetadata, adminAddress: st.adminAddress };
}

get fun get_nft_address_by_index(index: int): address {
    validIndex(index);
    val st = lazy NftCollectionStorage.load();
    return calcDeployedNftItem(index, contract.getAddress(), st.nftItemCode).calculateAddress();
}

get fun royalty_params(): RoyaltyParams {
    val st = lazy NftCollectionStorage.load();
    return st.royaltyParams.load();
}

get fun get_nft_content(_index: int, individual: string): Cell<OffchainMetadataReply> {
    val st = lazy NftCollectionStorage.load();
    val base = lazy st.content.load();
    val url = StringBuilder.create().append(base.commonContent).append(individual).build();
    return OffchainMetadataReply { string: url }.toCell();
}

get fun get_limits(): (int,int) { return (MAX_ITEMS,1); }
