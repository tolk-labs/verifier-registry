// ============================================================================
//  TONSurge v14 (Tolk, phase 3) — Fund contract (SPEC-v14 §3)
//
//  One code, five instances: Company, Fees, Buyback, Liquidity, Community (the `kind` in the deploy data is the
//  fund index FUND_* of common.tolk, so the five addresses differ). Each is owned by the Treasury multisig.
//    - receives USDT: every transfer notification from its own jetton wallet is counted, tagged with the source
//      kind, member and positions from the FundTag forward payload, added to the per-kind totals and emitted;
//    - a tag is trusted only when the jettons were sent by the TonSurge Vault (`verified`); anybody else's
//      transfer counts as SRC_OTHER, except SRC_REG_FEE (the registration fee users pay here directly);
//    - phase 3c (D-7): the Vault sends batches: FundBatchTag {kind, count, firstSeq, lastSeq} = the Vault's bookings
//      firstSeq..lastSeq for this fund (EvFundBooked); counted per kind like any inflow, emitted as EvFundBatchInflow;
//    - only the owner can withdraw (USDT up to the tracked balance; `untracked` for USDT that arrived without a
//      notification; TON above a small reserve).
//  The jetton wallet and the Vault address are set once by the owner after deployment (they depend on this
//  contract's address).
// ============================================================================
tolk 1.5

import "common"

const FUND_TON_RESERVE = 50000000        // 0.05 TON kept for storage
const WITHDRAW_MIN_VALUE = 100000000     // TON the owner attaches to a USDT withdrawal
const UNTRACKED_FLAG = 9223372036854775808   // 1 << 63 in the withdrawal queryId: not counted in the balance

global fKind: int
global fOwner: slice
global fJettonWallet: slice?
global fVault: slice?
global fBalance: int           // USDT received with a notification minus USDT withdrawn (tracked)
global fTotalIn: int
global fTotalOut: int
global fInflows: int
global fNextWithdrawId: int
global fTotals: map<uint8, coins>    // per source kind

// Layout (initialized): 1 | kind:uint8 balance:coins totalIn:coins totalOut:coins inflows:uint64 nextWithdrawId:uint64
//                           owner:MsgAddress ^(jettonWallet:Maybe MsgAddress vault:Maybe MsgAddress totals:dict)
// Deployment data:        0 | owner:MsgAddress kind:uint8
fun loadFund() {
    var s = contract.getData().beginParse();
    if (!s.loadBool()) {
        fOwner = s.loadAddress() as slice;
        fKind = s.loadUint(8);
        fJettonWallet = null;
        fVault = null;
        fBalance = 0;
        fTotalIn = 0;
        fTotalOut = 0;
        fInflows = 0;
        fNextWithdrawId = 1;
        fTotals = [];
        return;
    }
    fKind = s.loadUint(8);
    fBalance = s.loadCoins();
    fTotalIn = s.loadCoins();
    fTotalOut = s.loadCoins();
    fInflows = s.loadUint(64);
    fNextWithdrawId = s.loadUint(64);
    fOwner = s.loadAddress() as slice;
    var e = s.loadRef().beginParse();
    fJettonWallet = e.loadBool() ? e.loadAddress() as slice : null;
    fVault = e.loadBool() ? e.loadAddress() as slice : null;
    fTotals = createMapFromLowLevelDict(e.loadDict());
}

fun storeOptAddr(b: builder, a: slice?): builder {
    if (a == null) { return b.storeBool(false); }
    return b.storeBool(true).storeSlice(a!);
}

fun saveFund() {
    var e = beginCell();
    e = storeOptAddr(e, fJettonWallet);
    e = storeOptAddr(e, fVault);
    e = e.storeDict(fTotals.toLowLevelDict());
    contract.setData(beginCell()
        .storeBool(true)
        .storeUint(fKind, 8)
        .storeCoins(fBalance)
        .storeCoins(fTotalIn)
        .storeCoins(fTotalOut)
        .storeUint(fInflows, 64)
        .storeUint(fNextWithdrawId, 64)
        .storeSlice(fOwner)
        .storeRef(e.endCell())
        .endCell());
}

fun requireFundOwner() {
    assert (sliceEq(senderAddr(), fOwner)) throw ERR_ACCESS_DENIED;
}

fun totalOf(kind: int): int {
    val r = fTotals.get(kind);
    return r.isFound ? r.loadValue() as int : 0;
}

fun onNotification(msg: JettonTransferNotification) {
    // only our own jetton wallet reports real USDT; anything else is ignored (no state change)
    if (fJettonWallet == null || !sliceEq(senderAddr(), fJettonWallet!)) { return; }
    var kind = SRC_OTHER;
    var memberId = 0;
    var fromLevel = 0;
    var toLevel = 0;
    var p: slice = msg.forwardPayload;
    if (p.remainingBitsCount() >= 1) {
        if (p.loadBool()) {
            p = p.remainingRefsCount() >= 1 ? p.loadRef().beginParse() : beginCell().toSlice();
        }
    }
    val verified = fVault != null && sliceEq(msg.sender as slice, fVault!);
    // v14 phase 3c: a batch of the Vault's bookings (only the Vault's batches count as their kind)
    if (p.remainingBitsCount() >= 136 && p.preloadUint(32) == 0x54550605) {
        val b = FundBatchTag.fromSlice(p, { assertEndAfterReading: false });
        val bkind = verified ? b.kind as int : SRC_OTHER;
        countInflow(bkind, msg.amount);
        emitEv(EvFundBatchInflow {
            fund: fKind, kind: bkind, count: b.count, firstSeq: b.firstSeq, lastSeq: b.lastSeq,
            amount: msg.amount, sender: msg.sender, verified: verified
        });
        return;
    }
    if (p.remainingBitsCount() >= 88 && p.preloadUint(32) == 0x54550600) {
        val t = FundTag.fromSlice(p, { assertEndAfterReading: false });
        kind = t.kind;
        memberId = t.memberId;
        fromLevel = t.fromLevel;
        toLevel = t.toLevel;
    }
    if (!verified && kind != SRC_REG_FEE) { kind = SRC_OTHER; }
    countInflow(kind, msg.amount);
    emitEv(EvFundInflow {
        fund: fKind, kind: kind, memberId: memberId, fromLevel: fromLevel, toLevel: toLevel,
        amount: msg.amount, sender: msg.sender, verified: verified
    });
}

fun countInflow(kind: int, amount: int) {
    fBalance += amount;
    fTotalIn += amount;
    fInflows += 1;
    fTotals.set(kind, totalOf(kind) + amount);
}

fun onFundWithdraw(msg: FundWithdraw, value: int) {
    requireFundOwner();
    assert (fJettonWallet != null) throw ERR_FUND_NO_WALLET;
    assert (value >= WITHDRAW_MIN_VALUE) throw ERR_ATTACH_01;
    assert (msg.amount > 0) throw ERR_FUND_BALANCE;
    val id = fNextWithdrawId;
    fNextWithdrawId = id + 1;
    if (!msg.untracked) {
        assert (msg.amount <= fBalance) throw ERR_FUND_BALANCE;
        fBalance -= msg.amount;
        fTotalOut += msg.amount;
    }
    emitEv(EvFundWithdraw { fund: fKind, withdrawId: id, amount: msg.amount, to: msg.to, untracked: msg.untracked });
    sendTact(fJettonWallet!, 0, SendRemainingValue, true, bodyOf(JettonTransfer {
        queryId: msg.untracked ? id | UNTRACKED_FLAG : id, amount: msg.amount,
        destination: msg.to as any_address, responseDestination: fOwner as any_address,
        customPayload: null, forwardTonAmount: 1,
        forwardPayload: beginCell().storeBool(false).toSlice()
    }));
}

fun onInternalMessage(in: InMessage) {
    loadFund();
    val body = in.body;
    val len = body.remainingBitsCount();
    var op = 0;
    if (len >= 32) { op = body.preloadUint(32); }
    val opts: UnpackOptions = { assertEndAfterReading: false };
    if (op == 0x7362d09c) { onNotification(JettonTransferNotification.fromSlice(body, opts)); }
    else if (op == 0x54550601) { onFundWithdraw(FundWithdraw.fromSlice(body, opts), in.valueCoins); }
    else if (op == 0x54550602) {
        val msg = FundSetJettonWallet.fromSlice(body, opts);
        requireFundOwner();
        assert (fJettonWallet == null) throw ERR_ALREADY_SET;
        fJettonWallet = msg.wallet as slice;
    }
    else if (op == 0x54550603) {
        val msg = FundSetVault.fromSlice(body, opts);
        requireFundOwner();
        assert (fVault == null) throw ERR_ALREADY_SET;
        fVault = msg.vault as slice;
    }
    else if (op == 0x54550604) {
        val msg = FundWithdrawTon.fromSlice(body, opts);
        requireFundOwner();
        assert (contract.getOriginalBalance() - in.valueCoins >= msg.amount + FUND_TON_RESERVE) throw ERR_FUND_TON;
        sendTact(msg.to as slice, msg.amount, SendPayFwdFeesSeparately, false, null);
    }
    else if (op == 0xd53276db) { }       // jetton excesses: TON only
    else {
        // TON top-up (empty body or a text comment); any other opcode is rejected
        assert (op == 0 || len == 0) throw ERR_INVALID_MSG;
    }
    saveFund();
}

// a withdrawal transfer bounced: the tracked amount comes back
fun onBouncedMessage(in: InMessageBounced) {
    loadFund();
    var body = in.bouncedBody;
    body.skipBouncedPrefix();
    if (body.remainingBitsCount() < 32 || body.loadUint(32) != OP_JETTON_TRANSFER) { return; }
    if (fJettonWallet == null || !sliceEq(senderAddr(), fJettonWallet!)) { return; }
    val queryId = body.loadUint(64);
    val amount = body.loadCoins() as int;
    if ((queryId & UNTRACKED_FLAG) == 0) {
        fBalance += amount;
        fTotalOut -= amount;
    }
    emitEv(EvFundWithdrawFailed { fund: fKind, withdrawId: queryId & (UNTRACKED_FLAG - 1), amount: amount });
    saveFund();
}

// ---------------------------------------------------------------- getters

struct FundData {
    kind: int
    owner: slice
    jettonWallet: slice?
    vault: slice?
    balance: int
    totalIn: int
    totalOut: int
    inflows: int
    nextWithdrawId: int
}

get fun fundData(): FundData {
    loadFund();
    return {
        kind: fKind, owner: fOwner, jettonWallet: fJettonWallet, vault: fVault, balance: fBalance,
        totalIn: fTotalIn, totalOut: fTotalOut, inflows: fInflows, nextWithdrawId: fNextWithdrawId
    };
}

get fun balance(): int {
    loadFund();
    return fBalance;
}

// total received with this source kind (SRC_*)
get fun totalByKind(kind: int): int {
    loadFund();
    return totalOf(kind);
}
