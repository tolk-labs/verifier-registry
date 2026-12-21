tolk 1.5

// GiftSwap escrow: a trustless swap of NFTs (Telegram gifts), GRAM and one jetton (USDT) between two parties.
//
// Everything is fixed at deploy time: both parties, every NFT each side gives, the GRAM and jetton
// amounts each side gives, and the jetton master. Nothing can be changed later, and the contract
// has no owner or admin functions.
//
// Each party deposits its part. The swap runs only when both parts are complete: A's assets go to B
// and B's go to A in one transaction. Until then each party can take its own deposit back ("cancel").
//
// Every outgoing NFT/jetton transfer is tracked until it is confirmed:
//  - an NFT transfer is confirmed by the excess that the NFT itself sends back;
//  - a bounced transfer is marked as failed and can be re-sent by anyone with "retry";
//  - the contract never self-destructs while a transfer is unconfirmed or failed,
//    so an asset can't be left behind on a deleted contract.
// After the swap the leftover GRAM (gas) is refunded by contribution and the contract self-destructs.

const NFT_GAS = grams("0.05")           // per NFT transfer; change comes back
const JETTON_GAS = grams("0.1")         // per jetton transfer; change comes back
const WALLET_QUERY_GAS = grams("0.02")  // asking the jetton master for our jetton wallet
const FEE_MARGIN = grams("0.003")
const JETTON_SETTLE_TIME = 600          // seconds to wait for a possible jetton bounce before closing

// query ids of jetton transfers: also keys of `jetOut`
const Q_JET_A_TO_B = 1
const Q_JET_B_TO_A = 2
const Q_JET_BACK_A = 3
const Q_JET_BACK_B = 4

const ERR_NOT_PARTY = 101
const ERR_DONE = 102
const ERR_NOT_READY = 103
const ERR_LOW_BALANCE = 104
const ERR_NOT_MASTER = 105
const ERR_DEPOSITS_INSIDE = 106
const ERR_TRANSFERS_IN_FLIGHT = 107
const ERR_LOW_VALUE = 108
const ERR_UNKNOWN_OP = 0xFFFF

// ---------- storage ----------

struct Amounts {
    tonA: coins         // GRAM A gives to B
    tonB: coins         // GRAM B gives to A
    jetA: coins         // jetton units A gives to B
    jetB: coins         // jetton units B gives to A
    nonce: uint32
}

struct Deal {
    partyA: address
    partyB: address
    jettonMaster: address           // e.g. USDT master; the contract asks it for its own jetton wallet
    nftsA: map<address, bool>       // NFTs A gives (value: already received)
    nftsB: map<address, bool>       // NFTs B gives
    amounts: Cell<Amounts>
}

struct Money {
    tonInA: coins
    tonInB: coins
    jetInA: coins
    jetInB: coins
    paidA: coins        // gas paid by A; leftover is refunded by these shares
    paidB: coins
}

struct NftOut {
    to: address
    failed: bool
}

struct JetOut {
    to: address
    amount: coins
    sentAt: uint32
    failed: bool
}

struct Storage {
    deal: Cell<Deal>
    money: Cell<Money>
    jettonWallet: address?
    walletAsked: bool
    done: bool
    nftOut: map<address, NftOut>    // NFT -> where it was sent, until the NFT confirms the transfer
    jetOut: map<uint8, JetOut>      // query id -> jetton transfer sent from our jetton wallet
}

fun Storage.load(): Storage {
    return Storage.fromCell(contract.getData())
}

fun Storage.save(self) {
    contract.setData(self.toCell())
}

// ---------- messages ----------

struct (0x05138d91) OwnershipAssigned {
    queryId: uint64
    prevOwner: address
    forwardPayload: RemainingBitsAndRefs
}

struct (0x5fcc3d14) NftTransfer {
    queryId: uint64
    newOwner: address
    responseDestination: address
    customPayload: cell?
    forwardAmount: coins
    forwardPayloadInRef: bool       // always false: empty inline payload
}

struct (0x0f8a7ea5) JettonTransfer {
    queryId: uint64
    amount: coins
    destination: address
    responseDestination: address
    customPayload: cell?
    forwardTonAmount: coins
    forwardPayloadInRef: bool       // always false: empty inline payload
}

struct (0x7362d09c) JettonNotification {
    queryId: uint64
    amount: coins
    sender: address
    forwardPayload: RemainingBitsAndRefs
}

struct (0x2c76b973) ProvideWalletAddress {
    queryId: uint64
    ownerAddress: address
    includeAddress: bool
}

struct (0xd1735400) TakeWalletAddress {
    queryId: uint64
    walletAddress: address
    rest: RemainingBitsAndRefs
}

struct (0xd53276db) Excesses {
    queryId: uint64
}

struct (0x6465706f) DepositTon {}    // "depo": attached value counts towards the sender's GRAM part

struct (0x00000000) TextCommand {
    text: RemainingBitsAndRefs
}

type IncomingMessage = OwnershipAssigned | DepositTon | JettonNotification | TakeWalletAddress | Excesses | TextCommand

// ---------- helpers ----------

fun countOf(nfts: map<address, bool>): (int, int) {
    var total = 0;
    var got = 0;
    var e = nfts.findFirst();
    while (e.isFound) {
        total += 1;
        if (e.loadValue()) { got += 1; }
        e = nfts.iterateNext(e);
    }
    return (total, got);
}

fun jettonSides(a: Amounts): int {
    var n = 0;
    if (a.jetA > 0) { n += 1; }
    if (a.jetB > 0) { n += 1; }
    return n;
}

fun complete(d: Deal, a: Amounts, m: Money): bool {
    val (countA, gotA) = countOf(d.nftsA);
    val (countB, gotB) = countOf(d.nftsB);
    return gotA == countA && gotB == countB
        && m.tonInA == a.tonA && m.tonInB == a.tonB
        && m.jetInA == a.jetA && m.jetInB == a.jetB;
}

fun empty(d: Deal, m: Money): bool {
    val (countA, gotA) = countOf(d.nftsA);
    val (countB, gotB) = countOf(d.nftsB);
    return gotA == 0 && gotB == 0 && m.tonInA == 0 && m.tonInB == 0 && m.jetInA == 0 && m.jetInB == 0;
}

fun needed(d: Deal, a: Amounts): int {
    val (countA, gotA) = countOf(d.nftsA);
    val (countB, gotB) = countOf(d.nftsB);
    return a.tonA + a.tonB + (countA + countB) * NFT_GAS + jettonSides(a) * JETTON_GAS + FEE_MARGIN * 3;
}

fun addPaid(d: Deal, mutate m: Money, sender: address, value: coins) {
    if (sender == d.partyA) { m.paidA += value; }
    else if (sender == d.partyB) { m.paidB += value; }
}

fun anyFailed(st: Storage): bool {
    var e = st.nftOut.findFirst();
    while (e.isFound) {
        if (e.loadValue().failed) { return true; }
        e = st.nftOut.iterateNext(e);
    }
    var j = st.jetOut.findFirst();
    while (j.isFound) {
        if (j.loadValue().failed) { return true; }
        j = st.jetOut.iterateNext(j);
    }
    return false;
}

// All transfers are settled: every NFT confirmed, no failed jetton transfer,
// and enough time has passed for a jetton transfer to bounce if it was going to.
fun settled(st: Storage): bool {
    if (!st.nftOut.isEmpty()) { return false; }
    var j = st.jetOut.findFirst();
    while (j.isFound) {
        val out = j.loadValue();
        if (out.failed || blockchain.now() < out.sentAt + JETTON_SETTLE_TIME) { return false; }
        j = st.jetOut.iterateNext(j);
    }
    return true;
}

// comments on GRAM transfers, so that wallets show what the payment is
const NOTE_PAYMENT = "gift swap: payment"
const NOTE_REFUND = "gift swap: refund"
const NOTE_RETURN = "gift swap: deposit returned"

fun sendTon(to: address, amount: coins, note: string, mode: int) {
    createMessage({
        bounce: BounceMode.NoBounce,
        value: amount,
        dest: to,
        body: TextCommand { text: note.beginParse() },
    }).send(mode);
}

fun sendNft(mutate st: Storage, nft: address, to: address, queryId: int) {
    createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        value: NFT_GAS,
        dest: nft,
        body: NftTransfer {
            queryId: queryId,
            newOwner: to,
            responseDestination: contract.getAddress(),
            customPayload: null,
            forwardAmount: 1,
            forwardPayloadInRef: false,
        },
    }).send(SEND_MODE_PAY_FEES_SEPARATELY);
    st.nftOut.set(nft, { to: to, failed: false });
}

fun sendJetton(mutate st: Storage, queryId: int, amount: coins, to: address) {
    createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        value: JETTON_GAS,
        dest: st.jettonWallet!,
        body: JettonTransfer {
            queryId: queryId,
            amount: amount,
            destination: to,
            responseDestination: contract.getAddress(),
            customPayload: null,
            forwardTonAmount: 1,
            forwardPayloadInRef: false,
        },
    }).send(SEND_MODE_PAY_FEES_SEPARATELY);
    st.jetOut.set(queryId, { to: to, amount: amount, sentAt: blockchain.now(), failed: false });
}

fun askWallet(mutate st: Storage, d: Deal, a: Amounts) {
    if (st.jettonWallet == null && !st.walletAsked && (a.jetA > 0 || a.jetB > 0)) {
        st.walletAsked = true;
        createMessage({
            bounce: BounceMode.Only256BitsOfBody,
            value: WALLET_QUERY_GAS,
            dest: d.jettonMaster,
            body: ProvideWalletAddress { queryId: 0, ownerAddress: contract.getAddress(), includeAddress: false },
        }).send(SEND_MODE_PAY_FEES_SEPARATELY);
    }
}

// Sends everything crosswise. Each transfer is tracked in nftOut / jetOut until it is confirmed.
fun doSwap(mutate st: Storage, d: Deal, a: Amounts) {
    st.done = true;
    var q = 100;
    var e = d.nftsA.findFirst();
    while (e.isFound) { sendNft(mutate st, e.getKey(), d.partyB, q); q += 1; e = d.nftsA.iterateNext(e); }
    e = d.nftsB.findFirst();
    while (e.isFound) { sendNft(mutate st, e.getKey(), d.partyA, q); q += 1; e = d.nftsB.iterateNext(e); }
    if (a.tonA > 0) { sendTon(d.partyB, a.tonA, NOTE_PAYMENT, SEND_MODE_PAY_FEES_SEPARATELY); }
    if (a.tonB > 0) { sendTon(d.partyA, a.tonB, NOTE_PAYMENT, SEND_MODE_PAY_FEES_SEPARATELY); }
    if (a.jetA > 0) { sendJetton(mutate st, Q_JET_A_TO_B, a.jetA, d.partyB); }
    if (a.jetB > 0) { sendJetton(mutate st, Q_JET_B_TO_A, a.jetB, d.partyA); }
}

fun tryComplete(mutate st: Storage, d: Deal, a: Amounts, m: Money) {
    // not enough gas for all transfers: just wait, "finish" completes the swap
    if (!st.done && complete(d, a, m) && contract.getOriginalBalance() >= needed(d, a)) {
        swapAndMaybeClose(mutate st, d, a, m);
    }
}

// With nothing to confirm (GRAM only), the leftover is refunded right away.
fun swapAndMaybeClose(mutate st: Storage, d: Deal, a: Amounts, m: Money) {
    doSwap(mutate st, d, a);
    if (settled(st)) { distribute(d, m); }
}

// Leftover GRAM goes back by contribution, then the contract self-destructs.
fun distribute(d: Deal, m: Money) {
    var a = m.paidA;
    var b = m.paidB;
    if (a + b == 0) { a = 1; b = 1; }
    var big = d.partyA;
    if (b == 0) {
        big = d.partyA;
    } else if (a == 0) {
        big = d.partyB;
    } else {
        // the smaller payer gets an exact share, the bigger payer gets the rest (incl. the gas reserve)
        var small = d.partyA;
        var smallPaid = a;
        big = d.partyB;
        if (a > b) { small = d.partyB; big = d.partyA; smallPaid = b; }
        val share = mulDivFloor(contract.getOriginalBalance() - FEE_MARGIN, smallPaid, a + b);
        if (share > 0) { sendTon(small, share, NOTE_REFUND, SEND_MODE_PAY_FEES_SEPARATELY); }
    }
    sendTon(big, 0, NOTE_REFUND, SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_DESTROY);
}

// Send back an NFT that isn't part of the deal (or came too late), paid by the value attached to it.
fun returnNft(nft: address, to: address) {
    createMessage({
        bounce: BounceMode.NoBounce,
        value: 0,
        dest: nft,
        body: NftTransfer {
            queryId: 0,
            newOwner: to,
            responseDestination: to,
            customPayload: null,
            forwardAmount: 0,
            forwardPayloadInRef: false,
        },
    }).send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
}

// Send jettons back through the wallet that notified us, paid by the GRAM attached to the notification.
fun returnJetton(wallet: address, to: address, amount: coins) {
    createMessage({
        bounce: BounceMode.NoBounce,
        value: 0,
        dest: wallet,
        body: JettonTransfer {
            queryId: 0,
            amount: amount,
            destination: to,
            responseDestination: to,
            customPayload: null,
            forwardTonAmount: 0,
            forwardPayloadInRef: false,
        },
    }).send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
}

// A party takes its whole deposit back while the swap hasn't happened.
fun cancelSide(mutate st: Storage, mutate d: Deal, a: Amounts, mutate m: Money, isA: bool) {
    val who = isA ? d.partyA : d.partyB;
    var nfts = isA ? d.nftsA : d.nftsB;
    var q = isA ? 200 : 300;
    var e = nfts.findFirst();
    while (e.isFound) {
        val nft = e.getKey();
        if (e.loadValue()) {
            sendNft(mutate st, nft, who, q);
            q += 1;
            nfts.set(nft, false);
        }
        e = nfts.iterateNext(e);
    }
    if (isA) {
        d.nftsA = nfts;
        if (m.tonInA > 0) { sendTon(who, m.tonInA, NOTE_RETURN, SEND_MODE_PAY_FEES_SEPARATELY); m.tonInA = 0; }
        if (m.jetInA > 0) { sendJetton(mutate st, Q_JET_BACK_A, m.jetInA, who); m.jetInA = 0; }
    } else {
        d.nftsB = nfts;
        if (m.tonInB > 0) { sendTon(who, m.tonInB, NOTE_RETURN, SEND_MODE_PAY_FEES_SEPARATELY); m.tonInB = 0; }
        if (m.jetInB > 0) { sendJetton(mutate st, Q_JET_BACK_B, m.jetInB, who); m.jetInB = 0; }
    }
}

// Re-send every failed transfer. The receiver checks ownership/balance, so a transfer that
// in fact went through can't be paid twice: its re-send just bounces again.
fun retryFailed(mutate st: Storage): int {
    var n = 0;
    var e = st.nftOut.findFirst();
    while (e.isFound) {
        val out = e.loadValue();
        if (out.failed) { sendNft(mutate st, e.getKey(), out.to, 400 + n); n += 1; }
        e = st.nftOut.iterateNext(e);
    }
    var j = st.jetOut.findFirst();
    while (j.isFound) {
        val out = j.loadValue();
        if (out.failed) { sendJetton(mutate st, j.getKey(), out.amount, out.to); n += 1; }
        j = st.jetOut.iterateNext(j);
    }
    return n;
}

// text commands are compared by the hash of their bytes
const CMD_WALLET = "wallet"
const CMD_FINISH = "finish"
const CMD_CANCEL = "cancel"
const CMD_CLOSE = "close"
const CMD_RETRY = "retry"

// ---------- entry points ----------

fun onInternalMessage(in: InMessage) {
    var st = Storage.load();
    var d = st.deal.load();
    val a = d.amounts.load();
    var m = st.money.load();
    val sender = in.senderAddress;

    // deploy / gas top-up; also asks the jetton master for our jetton wallet if jettons are involved
    if (in.body.remainingBitsCount() < 32) {
        addPaid(d, mutate m, sender, in.valueCoins);
        askWallet(mutate st, d, a);
        st.money = m.toCell();
        st.save();
        return;
    }

    val msg = lazy IncomingMessage.fromSlice(in.body);
    match (msg) {
        OwnershipAssigned => {
            // only the NFT contract itself can send this from its own address
            val nft = sender;
            val inA = d.nftsA.get(nft);
            val inB = d.nftsB.get(nft);
            if (!st.done && inA.isFound && !inA.loadValue() && msg.prevOwner == d.partyA) {
                d.nftsA.set(nft, true);
                m.paidA += in.valueCoins;
            } else if (!st.done && inB.isFound && !inB.loadValue() && msg.prevOwner == d.partyB) {
                d.nftsB.set(nft, true);
                m.paidB += in.valueCoins;
            } else {
                // not part of the deal, wrong sender, or the swap is already done: send it back
                returnNft(nft, msg.prevOwner);
                return;
            }
            tryComplete(mutate st, d, a, m);
        }

        DepositTon => {
            // up to the agreed amount counts as escrow; anything above counts as gas
            assert (!st.done) throw ERR_DONE;
            if (sender == d.partyA) {
                val credit = min(in.valueCoins, a.tonA - m.tonInA);
                m.tonInA += credit;
                m.paidA += in.valueCoins - credit;
            } else if (sender == d.partyB) {
                val credit = min(in.valueCoins, a.tonB - m.tonInB);
                m.tonInB += credit;
                m.paidB += in.valueCoins - credit;
            } else {
                throw ERR_NOT_PARTY;
            }
            tryComplete(mutate st, d, a, m);
        }

        JettonNotification => {
            // accepted only from our own jetton wallet (learned from the master), only from a party,
            // and only up to the agreed amount; anything else goes back
            val ok = !st.done && st.jettonWallet != null && sender == st.jettonWallet!;
            if (ok && msg.sender == d.partyA && msg.amount <= a.jetA - m.jetInA) {
                m.jetInA += msg.amount;
                m.paidA += in.valueCoins;
            } else if (ok && msg.sender == d.partyB && msg.amount <= a.jetB - m.jetInB) {
                m.jetInB += msg.amount;
                m.paidB += in.valueCoins;
            } else {
                returnJetton(sender, msg.sender, msg.amount);
                return;
            }
            tryComplete(mutate st, d, a, m);
        }

        TakeWalletAddress => {
            // TEP-89 answer, accepted only from the jetton master fixed at deploy time
            assert (sender == d.jettonMaster) throw ERR_NOT_MASTER;
            if (st.jettonWallet == null) { st.jettonWallet = msg.walletAddress; }
        }

        Excesses => {
            // only the NFTs we sent count as confirmations; anything else is ignored
            val out = st.nftOut.get(sender);
            if (out.isFound && !out.loadValue().failed) {
                st.nftOut.delete(sender);
                if (st.done && settled(st)) {
                    distribute(d, m);
                    return;
                }
            }
        }

        TextCommand => {
            val cmd = msg.text.bitsHash();
            addPaid(d, mutate m, sender, in.valueCoins);
            if (cmd == CMD_WALLET.sha256()) {
                // retry the jetton wallet query (in case the first answer was lost)
                st.walletAsked = false;
                askWallet(mutate st, d, a);
            } else if (cmd == CMD_FINISH.sha256()) {
                // complete the swap if everything is in but gas was short; anyone may call it
                assert (!st.done && complete(d, a, m)) throw ERR_NOT_READY;
                assert (contract.getOriginalBalance() >= needed(d, a)) throw ERR_LOW_BALANCE;
                swapAndMaybeClose(mutate st, d, a, m);
            } else if (cmd == CMD_CANCEL.sha256()) {
                assert (!st.done) throw ERR_DONE;
                if (sender == d.partyA) { cancelSide(mutate st, mutate d, a, mutate m, true); }
                else if (sender == d.partyB) { cancelSide(mutate st, mutate d, a, mutate m, false); }
                else { throw ERR_NOT_PARTY; }
            } else if (cmd == CMD_CLOSE.sha256()) {
                // close after the swap, or when nothing is deposited; only once all transfers are settled
                assert (sender == d.partyA || sender == d.partyB) throw ERR_NOT_PARTY;
                assert (st.done || empty(d, m)) throw ERR_DEPOSITS_INSIDE;
                assert (settled(st)) throw ERR_TRANSFERS_IN_FLIGHT;
                distribute(d, m);
                return;
            } else if (cmd == CMD_RETRY.sha256()) {
                // re-send failed transfers; anyone may call it with enough gas attached
                val n = retryFailed(mutate st);
                assert (in.valueCoins >= n * JETTON_GAS) throw ERR_LOW_VALUE;
            } else {
                throw ERR_UNKNOWN_OP;
            }
        }

        else => {
            throw ERR_UNKNOWN_OP;
        }
    }

    st.deal = d.toCell();
    st.money = m.toCell();
    st.save();
}

// A transfer we sent bounced: the asset is still ours. Mark it as failed so that it is never
// left behind, and so that "retry" can send it again.
fun onBouncedMessage(in: InMessageBounced) {
    var st = Storage.load();
    in.bouncedBody.skipBouncedPrefix();
    val op = in.bouncedBody.loadUint(32);
    val queryId = in.bouncedBody.loadUint(64);
    val sender = in.senderAddress;
    if (op == 0x5fcc3d14) {
        val out = st.nftOut.get(sender);
        if (out.isFound) {
            val o = out.loadValue();
            st.nftOut.set(sender, { to: o.to, failed: true });
        }
    } else if (op == 0x0f8a7ea5 && st.jettonWallet != null && sender == st.jettonWallet!) {
        val out = st.jetOut.get(queryId);
        if (out.isFound) {
            val o = out.loadValue();
            st.jetOut.set(queryId, { to: o.to, amount: o.amount, sentAt: o.sentAt, failed: true });
        }
    } else {
        return;
    }
    st.save();
}

// ---------- getters ----------

struct Progress {
    countA: int
    gotA: int
    countB: int
    gotB: int
    tonA: int
    tonInA: int
    tonB: int
    tonInB: int
    jetA: int
    jetInA: int
    jetB: int
    jetInB: int
    walletKnown: bool
    done: bool
    paidA: int
    paidB: int
    inFlight: int       // transfers sent but not confirmed yet
    failed: bool        // some transfer bounced: call "retry"
}

get fun progress(): Progress {
    val st = Storage.load();
    val d = st.deal.load();
    val a = d.amounts.load();
    val m = st.money.load();
    val (countA, gotA) = countOf(d.nftsA);
    val (countB, gotB) = countOf(d.nftsB);
    var inFlight = 0;
    var e = st.nftOut.findFirst();
    while (e.isFound) { inFlight += 1; e = st.nftOut.iterateNext(e); }
    var j = st.jetOut.findFirst();
    while (j.isFound) { inFlight += 1; j = st.jetOut.iterateNext(j); }
    return {
        countA, gotA, countB, gotB,
        tonA: a.tonA, tonInA: m.tonInA, tonB: a.tonB, tonInB: m.tonInB,
        jetA: a.jetA, jetInA: m.jetInA, jetB: a.jetB, jetInB: m.jetInB,
        walletKnown: st.jettonWallet != null, done: st.done,
        paidA: m.paidA, paidB: m.paidB,
        inFlight, failed: anyFailed(st),
    };
}

get fun jettonWalletAddress(): address? {
    return Storage.load().jettonWallet;
}
