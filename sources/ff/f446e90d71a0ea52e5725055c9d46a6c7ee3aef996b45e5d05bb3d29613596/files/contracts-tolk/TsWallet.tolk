tolk 1.5

import "TsCore"
import "@stdlib/gas-payments"

global gId: int
global gVault: slice
global gSetup: bool
global gWallet: any_address?
global gSponsor: int
global gMaxLevel: int
global gLinked: bool
global gChildIndex: int
global gChildCount: int
global gChildren: map<uint32, uint32>
global gLevels: map<uint8, LevelState>
global gPayoutDue: int
global gPayoutInFlight: int
global gNextPayoutId: int
global gBuyback: int
global gEcosystemOwed: int
global gCold: MemberCold
global gCC: ColdCell
global gLH: LayerHolds
global gPendings: map<uint32, Pending>
global gPendHead: map<uint8, uint32>
global gPendTail: map<uint8, uint32>
global gNextPid: int
global gPendingTotal: int
global gOutbox: map<uint32, OutMsg>
global gOutHead: int
global gOutTail: int

global gPayoutAcc: int
global gBudget: int
global gBudgetOpen: bool

struct MemberCold {
    kind: int
    feeExempt: bool
    promoCount: int
    addrCodeHash: int
    addrCodeDepth: int
    codeVersion: int
    pendingSponsor: int
    sponsorChangedAt: int
    gasHeld: int
    flushGas: int
}

struct ColdCell {
    raw: cell
    open: bool
    promoWait: map<uint8, uint32>
    freeAvail: map<uint8, uint8>
    recGen: int
    recCur: map<uint40, bool>
    recPrev: map<uint40, bool>
    oldParents: map<uint32, uint32>
    seqs: map<uint32, SeqPiece>
    seqNext: int
    walkSeq: int
    walkTaken: int
}

const REC_BUCKET = 2592000
const PASS_LIMIT = 1209600

const HOLD_UP = 1
const HOLD_DOWN = 2
const HOLD_CROSS = 3

struct LayerHold {
    level: uint8
    activator: uint32
    share: coins
    k: uint8
    deadline: uint32
    next: uint32
    mode: uint8
    walkRoot: uint32
    want: uint8
    refIdx: uint32
    side: uint8
    off: uint32
    ringUp: uint8
    gas: coins
}

struct LhQueue { head: uint32; tail: uint32 }

struct LayerHolds {
    holds: map<uint32, LayerHold>
    queue: map<uint8, LhQueue>
    nextId: int
}

fun loadStorage() {
    var s = contract.getData().beginParse();
    gPayoutAcc = 0;
    gBudget = 0;
    gBudgetOpen = false;
    if (!s.loadBool()) {
        gId = s.loadInt(257);
        gVault = s.loadAddressAny() as slice;
        s.assertEnd();
        gSetup = false;
        gWallet = null;
        gSponsor = 0;
        gMaxLevel = 0;
        gLinked = false;
        gChildIndex = 0;
        gChildCount = 0;
        gChildren = [];
        gLevels = [];
        gPayoutDue = 0;
        gPayoutInFlight = 0;
        gNextPayoutId = 1;
        gBuyback = 0;
        gEcosystemOwed = 0;
        val code = contract.getCode();
        gCold = {
            kind: 0, feeExempt: false, promoCount: 0,
            addrCodeHash: code.hash(), addrCodeDepth: code.depth(), codeVersion: 0, pendingSponsor: 0, sponsorChangedAt: 0,
            gasHeld: 0, flushGas: 0
        };
        gCC = { raw: beginCell().endCell(), open: true, promoWait: [], freeAvail: [], recGen: 0, recCur: [], recPrev: [], oldParents: [], seqs: [], seqNext: 1, walkSeq: 0, walkTaken: 0 };
        gLH = { holds: [], queue: [], nextId: 1 };
        gPendings = [];
        gPendHead = [];
        gPendTail = [];
        gNextPid = 1;
        gPendingTotal = 0;
        gOutbox = [];
        gOutHead = 0;
        gOutTail = 0;
        return;
    }
    gId = s.loadUint(32);
    gSetup = s.loadBool();
    gSponsor = s.loadUint(32);
    val kind = s.loadUint(8);
    gMaxLevel = s.loadUint(8);
    gLinked = s.loadBool();
    gChildIndex = s.loadUint(32);
    gChildCount = s.loadUint(32);
    gPayoutDue = s.loadCoins();
    gPayoutInFlight = s.loadCoins();
    gNextPayoutId = s.loadUint(32);
    gBuyback = s.loadCoins();
    gEcosystemOwed = s.loadCoins();
    gOutHead = s.loadUint(32);
    gOutTail = s.loadUint(32);
    gLevels = createMapFromLowLevelDict(s.loadDict());
    gChildren = createMapFromLowLevelDict(s.loadDict());
    gOutbox = createMapFromLowLevelDict(s.loadDict());
    var e = s.loadRef().beginParse();
    gVault = e.loadAddressAny() as slice;
    gWallet = e.loadTactAddrOpt();
    val feeExempt = e.loadBool();
    val promoCount = e.loadUint(8);
    gNextPid = e.loadUint(32);
    gPendingTotal = e.loadCoins();
    gPendings = createMapFromLowLevelDict(e.loadDict());
    gPendHead = createMapFromLowLevelDict(e.loadDict());
    gPendTail = createMapFromLowLevelDict(e.loadDict());
    var e2 = e.loadRef().beginParse();
    gLH = {
        holds: createMapFromLowLevelDict(e2.loadDict()), queue: createMapFromLowLevelDict(e2.loadDict()),
        nextId: e2.loadUint(32)
    };
    val codeHash = e2.loadUint(256);
    val codeDepth = e2.loadUint(16);
    val codeVersion = e2.loadUint(16);
    val pendingSponsor = e2.loadUint(32);
    val sponsorChangedAt = e2.loadUint(32);
    val gasHeld = e2.loadCoins();
    val flushGas = e2.loadCoins();
    gCold = {
        kind: kind, feeExempt: feeExempt, promoCount: promoCount,
        addrCodeHash: codeHash, addrCodeDepth: codeDepth, codeVersion: codeVersion,
        pendingSponsor: pendingSponsor, sponsorChangedAt: sponsorChangedAt, gasHeld: gasHeld, flushGas: flushGas
    };
    gCC = { raw: e2.loadRef(), open: false, promoWait: [], freeAvail: [], recGen: 0, recCur: [], recPrev: [], oldParents: [], seqs: [], seqNext: 1, walkSeq: 0, walkTaken: 0 };
}

fun coldOpen() {
    if (gCC.open) { return; }
    var c = gCC.raw.beginParse();
    gCC.promoWait = createMapFromLowLevelDict(c.loadDict());
    gCC.freeAvail = createMapFromLowLevelDict(c.loadDict());
    gCC.recGen = c.loadUint(32);
    gCC.recCur = createMapFromLowLevelDict(c.loadDict());
    gCC.recPrev = createMapFromLowLevelDict(c.loadDict());
    gCC.oldParents = createMapFromLowLevelDict(c.loadDict());
    if (c.remainingBitsCount() >= 33) {
        gCC.seqs = createMapFromLowLevelDict(c.loadDict());
        gCC.seqNext = c.loadUint(32);
    }
    gCC.open = true;
}

fun coldCell(): cell {
    if (!gCC.open) { return gCC.raw; }
    return beginCell()
        .storeDict(gCC.promoWait.toLowLevelDict())
        .storeDict(gCC.freeAvail.toLowLevelDict())
        .storeUint(gCC.recGen, 32)
        .storeDict(gCC.recCur.toLowLevelDict())
        .storeDict(gCC.recPrev.toLowLevelDict())
        .storeDict(gCC.oldParents.toLowLevelDict())
        .storeDict(gCC.seqs.toLowLevelDict())
        .storeUint(gCC.seqNext, 32)
        .endCell();
}

fun saveStorage() {
    val e2 = beginCell()
        .storeDict(gLH.holds.toLowLevelDict())
        .storeDict(gLH.queue.toLowLevelDict())
        .storeUint(gLH.nextId, 32)
        .storeUint(gCold.addrCodeHash, 256)
        .storeUint(gCold.addrCodeDepth, 16)
        .storeUint(gCold.codeVersion, 16)
        .storeUint(gCold.pendingSponsor, 32)
        .storeUint(gCold.sponsorChangedAt, 32)
        .storeCoins(gCold.gasHeld)
        .storeCoins(gCold.flushGas)
        .storeRef(coldCell())
        .endCell();
    val e = beginCell()
        .storeSlice(gVault)
        .storeTactAddrOpt(gWallet)
        .storeBool(gCold.feeExempt)
        .storeUint(gCold.promoCount, 8)
        .storeUint(gNextPid, 32)
        .storeCoins(gPendingTotal)
        .storeDict(gPendings.toLowLevelDict())
        .storeDict(gPendHead.toLowLevelDict())
        .storeDict(gPendTail.toLowLevelDict())
        .storeRef(e2)
        .endCell();
    val root = beginCell()
        .storeBool(true)
        .storeUint(gId, 32)
        .storeBool(gSetup)
        .storeUint(gSponsor, 32)
        .storeUint(gCold.kind, 8)
        .storeUint(gMaxLevel, 8)
        .storeBool(gLinked)
        .storeUint(gChildIndex, 32)
        .storeUint(gChildCount, 32)
        .storeCoins(gPayoutDue)
        .storeCoins(gPayoutInFlight)
        .storeUint(gNextPayoutId, 32)
        .storeCoins(gBuyback)
        .storeCoins(gEcosystemOwed)
        .storeUint(gOutHead, 32)
        .storeUint(gOutTail, 32)
        .storeDict(gLevels.toLowLevelDict())
        .storeDict(gChildren.toLowLevelDict())
        .storeDict(gOutbox.toLowLevelDict())
        .storeRef(e)
        .endCell();
    contract.setData(root);
}

fun levelType(level: int): int {
    if (level == 1 || level == 4 || level == 7 || level == 10 || level == 13) { return STRIKE; }
    return STORM;
}

fun layerBps(layer: int): int { return 100 + 25 * layer; }

fun layerShare(total: int, k: int): int {
    if (k < 8) { return total * layerBps(k) / 1700; }
    return layerRest(total, 8);
}

fun layerRest(total: int, k: int): int {
    var paid = 0;
    var j = 1;
    while (j < k) { paid += total * layerBps(j) / 1700; j += 1; }
    return total - paid;
}

fun bit(spot: int): int { return 1 << (spot - 1); }
fun isFilled(mask: int, spot: int): bool { return (mask & bit(spot)) != 0; }

fun stormZone(spot: int): int {
    if (spot == 3 || spot == 8 || spot == 9 || spot == 10) { return DIR_DOWN; }
    if (spot == 4 || spot == 11 || spot == 12 || spot == 13) { return DIR_CROSS; }
    return DIR_UP;
}

fun emptyLevelState(): LevelState {
    return {
        active: false, frozen: false, freeKind: FREE_NONE, spots: 0, cycles: 0,
        heldRecycle: 0, heldRecycleStart: 0, l2Held: 0, l2Start: 0
    };
}

fun spillable(amount: int, depth: int): bool { return amount >= DUST && depth < MAX_DEPTH; }

fun depthStep(depth: int): int { return depth < 255 ? depth + 1 : 255; }

fun matrixOf(level: int): int {
    val v = levelPriceUsd(level);
    return v - v * 5 / 100 - v * 2 / 100 - v * 3 / 100 - v * 17 / 100 - v * 3 / 100;
}

fun hold60(level: int): int {
    val p = matrixOf(level);
    return p - 2 * (p * 20 / 100);
}

fun memberAddr(id: int): slice {
    val h = stateInitHashOf(gCold.addrCodeHash, gCold.addrCodeDepth, memberInitData(id, gVault));
    return address.fromWorkchainAndHash(0, h) as slice;
}

fun isEligible(level: int): bool {
    val s = gLevels.get(level);
    if (!s.isFound) { return false; }
    val st = s.loadValue();
    return st.active && !st.frozen;
}

fun stateOf(level: int): LevelState {
    val s = gLevels.get(level);
    return s.isFound ? s.loadValue() : emptyLevelState();
}

fun childAt(idx: int): int {
    return gChildren.mustGet(idx, ERR_NULL);
}

fun openBudget() {
    setGasLimitToMaximum();
    openBudgetPublic();
}

fun openBudgetPublic() {
    val b = contract.getOriginalBalance() - RESERVE - SELF_GAS - gCold.gasHeld;
    gBudget = b > 0 ? b : 0;
    gBudgetOpen = true;
}

fun room(): int {
    val own: int = calculateGasFee(BASECHAIN, getGasConsumedAtTheMoment() + MEM_TAIL_GAS) as int;
    val extra = own > SELF_GAS ? own - SELF_GAS : 0;
    return gBudget > extra ? gBudget - extra : 0;
}

fun ev<T>(e: T) {
    if (gBudgetOpen) { gBudget = gBudget > EV_FEE ? gBudget - EV_FEE : 0; }
    emitEv(e);
}

fun earmark(want: int): int {
    if (!gBudgetOpen || want <= 0) { return 0; }
    val g = min(want, gBudget);
    gBudget -= g;
    gCold.gasHeld += g;
    return g;
}

fun unmark(g: int) {
    if (g <= 0) { return; }
    val x = min(g, gCold.gasHeld);
    gCold.gasHeld -= x;
    if (gBudgetOpen) { gBudget += x; }
}

fun returnSurplus() {
    if (!gBudgetOpen) { return; }
    if (gOutHead < gOutTail) { drain(MAX_DRAIN); }
    if (gOutHead < gOutTail) { return; }
    if (gPayoutDue > 0 && gWallet != null && room() >= PAYOUT_ATTACH + FWD) { flushPayoutDue(); }
    val surplus = room() - BANK_CAP;
    if (surplus < BANK_RETURN_MIN) { return; }
    gBudget -= surplus;
    sendTact(gVault, surplus - FWD, SendPayFwdFeesSeparately, false, bodyOf(VGasReturn { userId: gId }));
}

fun drain(limit: int) {
    var i = 0;
    while (i < limit && gOutHead < gOutTail) {
        val m = gOutbox.mustGet(gOutHead, ERR_NULL);
        if (room() < m.value + FWD) { return; }
        gBudget -= m.value + FWD;
        sendTact(memberAddr(m.to), m.value, SendPayFwdFeesSeparately, false, m.body);
        gOutbox.delete(gOutHead);
        gOutHead += 1;
        i += 1;
    }
}

fun out(id: int, body: cell, value: int) {
    if (gOutHead < gOutTail) { drain(MAX_DRAIN); }
    if (gOutHead == gOutTail && room() >= value + FWD) {
        gBudget -= value + FWD;
        sendTact(memberAddr(id), value, SendPayFwdFeesSeparately, false, body);
        return;
    }
    gOutbox.set(gOutTail, { to: id, value: value, body: body });
    gOutTail += 1;
    ev(EvDeferred { userId: gId, queued: gOutTail - gOutHead });
}

fun sealAutoPayout() {
    if (gPayoutAcc == 0) { return; }
    gPayoutDue += gPayoutAcc;
    gPayoutAcc = 0;
}

fun flushAutoPayout() {
    sealAutoPayout();
    flushPayoutDue();
}

fun flushPayoutDue() {
    if (gPayoutDue == 0) { return; }
    if (gWallet == null) {
        ev(EvPayoutQueued { userId: gId, payoutId: gNextPayoutId, amount: gPayoutDue, reason: PAY_Q_NOWALLET });
        return;
    }
    if (gOutHead < gOutTail) {
        ev(EvPayoutQueued { userId: gId, payoutId: gNextPayoutId, amount: gPayoutDue, reason: PAY_Q_GAS });
        return;
    }
    if (room() < PAYOUT_ATTACH + FWD) {
        ev(EvPayoutQueued { userId: gId, payoutId: gNextPayoutId, amount: gPayoutDue, reason: PAY_Q_GAS });
        return;
    }
    val wallet = gWallet!;
    val amount = gPayoutDue;
    val pid = gNextPayoutId;
    gNextPayoutId = pid + 1;
    gPayoutDue = 0;
    gPayoutInFlight += amount;
    ev(EvPayoutSent { userId: gId, payoutId: pid, amount: amount, to: wallet });
    val body = bodyOf(VPayOut { userId: gId, payoutId: pid, amount: amount, to: wallet });
    gBudget -= PAYOUT_ATTACH + FWD;
    sendTact(gVault, PAYOUT_ATTACH, SendPayFwdFeesSeparately, true, body);
}

fun isAutoPay(reason: int): bool {
    return reason == R_MATRIX || reason == R_LAYER || reason == R_L2;
}

fun creditSelf(amount: int, reason: int, level: int, fromUser: int, tag: int) {
    if (amount == 0) { return; }
    ev(EvCredit { userId: gId, amount: amount, reason: reason, level: level, fromUser: fromUser, tag: tag });
    if (isAutoPay(reason)) {
        gPayoutAcc += amount;
        return;
    }
    if (reason == R_RESTORE) {
        gPayoutDue += amount;
        ev(EvPayoutQueued { userId: gId, payoutId: gNextPayoutId, amount: amount, reason: PAY_Q_GAS });
        return;
    }
    if (reason == R_ECOSYSTEM) {
        gEcosystemOwed += amount;
        markFlush();
    }
}

fun toEcosystem(amount: int, kind: int, level: int, fromUser: int) {
    if (amount == 0) { return; }
    ev(EvEcosystem { userId: gId, amount: amount, kind: kind, level: level, fromUser: fromUser });
    gEcosystemOwed += amount;
    markFlush();
}

fun markFlush() {
    if (gCold.flushGas == 0) { gCold.flushGas = earmark(FLUSH_ECOSYSTEM_VALUE + FWD); }
}

fun grantFree(upToLevel: int, kind: int) {
    coldOpen();
    var lvl = gMaxLevel + 1;
    while (lvl <= upToLevel) {
        if (!gCC.freeAvail.exists(lvl)) {
            gCC.freeAvail.set(lvl, kind);
            ev(EvFreeGranted { userId: gId, level: lvl, kind: kind });
        }
        lvl += 1;
    }
}

fun activateLevel(level: int, value: int, freeKind: int) {
    assert (level == gMaxLevel + 1) throw ERR_OUT_OF_ORDER;
    var st = stateOf(level);
    st.active = true;
    st.freeKind = freeKind;
    gLevels.set(level, st);
    gMaxLevel = level;

    if (level > 1) {
        var prev = stateOf(level - 1);
        if (prev.frozen) {
            prev.frozen = false;
            gLevels.set(level - 1, prev);
        }
    }
    ev(EvActivated { userId: gId, level: level, amount: value, freeKind: freeKind });

    if (level > 1) { flushPending(level - 1); }
    flushPending(level);
    if (level > 1) { flushLayerHolds(level - 1, false); }
    flushLayerHolds(level, false);

    if (value == 0) {
        if (gSponsor != 0) {
            out(gSponsor, bodyOf(MPlace {
                fromId: gId, level: level, activator: gId,
                matrixAmount: 0, layerAmount: 0, l2Amount: 0, bbSponsor: 0,
                allowHold: true, recycle: false
            }), HEAVY);
        }
        sealAutoPayout();
        return;
    }

    val buyback = value * 5 / 100;
    val layer = value * 17 / 100;
    val l2 = value * 3 / 100;
    val matrix = value - buyback - value * 2 / 100 - value * 3 / 100 - layer - l2;
    val own = buyback * 40 / 100;
    gBuyback += own;
    ev(EvBuyback { userId: gId, amount: own, level: level, fromUser: gId });
    out(gSponsor, bodyOf(MPlace {
        fromId: gId, level: level, activator: gId,
        matrixAmount: matrix, layerAmount: layer, l2Amount: l2, bbSponsor: buyback - own,
        allowHold: true, recycle: false
    }), PLACE_VALUE);
    sealAutoPayout();
}

fun place(level: int, activator: int, matrix: int, layer: int, l2: int, allowHold: bool, recycle: bool) {
    val spot = directSpot(level);
    if (spot > 0) {
        settle(level, spot, activator, matrix, layer, l2, recycle);
        return;
    }
    if (allowHold && gSetup) {
        addPending(level, activator, matrix, layer, l2, recycle);
        return;
    }
    climb(level, activator, matrix, layer, l2, recycle);
}

fun climb(level: int, activator: int, matrix: int, layer: int, l2: int, recycle: bool) {
    if (gSponsor == 0) {
        toEcosystem(matrix + layer + l2, C_PLACE, level, activator);
        return;
    }
    out(gSponsor, bodyOf(MPlace {
        fromId: gId, level: level, activator: activator,
        matrixAmount: matrix, layerAmount: layer, l2Amount: l2, bbSponsor: 0,
        allowHold: false, recycle: recycle
    }), PLACE_VALUE);
}

fun settle(level: int, spot: int, activator: int, matrix: int, layer: int, l2: int, recycle: bool) {
    if (l2 > 0) {
        var st = stateOf(level);
        st.l2Held += l2;
        if (st.l2Start == 0) { st.l2Start = blockchain.now(); }
        gLevels.set(level, st);
    }
    if (layer > 0) {
        val dir = levelType(level) == STRIKE ? DIR_UP : stormZone(spot);
        out(activator, bodyOf(MStartLayers { fromId: gId, activator: activator, level: level, amount: layer, dir: dir }),
            dir == DIR_CROSS ? HEAVY : MID);
    }
    fill(level, spot, matrix, 0, activator, recycle ? VIA_RECYCLE : VIA_DIRECT);
}

fun directSpot(level: int): int {
    val s = gLevels.get(level);
    if (!s.isFound) { return 0; }
    val st = s.loadValue();
    if (!st.active || st.frozen) { return 0; }
    val n = levelType(level) == STRIKE ? 4 : 13;
    var spot = 1;
    while (spot <= n) {
        if (!isFilled(st.spots, spot)) { return spot; }
        spot += 1;
    }
    return 0;
}

fun fill(level: int, spot: int, amount: int, depth: int, fromUser: int, via: int): void {
    var st = stateOf(level);
    assert (!isFilled(st.spots, spot)) throw ERR_SPOT_FILLED;
    st.spots = st.spots | bit(spot);
    gLevels.set(level, st);
    ev(EvPlaced { owner: gId, level: level, spot: spot, fromUser: fromUser, amount: amount, via: via });

    if (levelType(level) == STRIKE) {
        if (spot < 4) {
            creditSelf(amount, R_MATRIX, level, fromUser, spot);
        } else {
            recycle(level, amount);
        }
        return;
    }

    val holdSpot = spot == 5 || spot == 13;
    if (via != VIA_DIRECT) {
        var spillOn = 0;
        if (holdSpot) {
            val keep = via == VIA_RECYCLE ? min(amount, hold60(level)) : amount;
            spillOn = amount - keep;
            st.heldRecycle += keep;
            if (st.heldRecycleStart == 0) { st.heldRecycleStart = blockchain.now(); }
            gLevels.set(level, st);
        } else {
            creditSelf(amount, R_MATRIX, level, fromUser, spot);
        }
        recycleIfFull(level);
        spill(level, stormZone(spot), G_LINE3, spillOn, depth, 0);
        return;
    }
    val dir = stormZone(spot);
    if (spot <= 4) {
        val own = amount * 20 / 100;
        creditSelf(own, R_MATRIX, level, fromUser, spot);
        recycleIfFull(level);
        val p20 = amount * 20 / 100;
        val p60 = amount - own - p20;
        spillPair(level, dir, G_LINE2, p20, G_LINE3, p60, depth, fromUser);
        return;
    }
    val s = amount * 20 / 100;
    val rest = amount - 2 * s;
    if (holdSpot) {
        st.heldRecycle += rest;
        if (st.heldRecycleStart == 0) { st.heldRecycleStart = blockchain.now(); }
        gLevels.set(level, st);
    } else {
        creditSelf(rest, R_MATRIX, level, fromUser, spot);
    }
    recycleIfFull(level);
    spillPair(level, dir, G_LINE2, s, G_LINE2, s, depth, fromUser);
}

fun recycleIfFull(level: int) {
    val st = stateOf(level);
    if (st.spots == STORM_FULL) {
        recycle(level, st.heldRecycle);
    }
}

fun recycle(level: int, amount: int) {
    var st = stateOf(level);
    val l2 = st.l2Held;
    st.spots = 0;
    st.cycles += 1;
    st.heldRecycle = 0;
    st.heldRecycleStart = 0;
    st.l2Held = 0;
    st.l2Start = 0;
    if (gId != ROOT_ID && level == gMaxLevel && level < MAX_LEVEL) {
        st.frozen = true;
    }
    gLevels.set(level, st);
    ev(EvRecycle { userId: gId, level: level, cycle: st.cycles, frozen: st.frozen });
    payL2(level, l2);
    reenter(level, amount);
}

fun payL2(level: int, amount: int) {
    if (amount == 0) { return; }
    if (gSponsor == 0) { toEcosystem(amount, C_L2, level, gId); return; }
    out(gSponsor, bodyOf(MCredit { fromId: gId, amount: amount, reason: R_L2, level: level, tag: 0, srcUser: gId }), LIGHT);
}

fun reenter(level: int, amount: int) {
    if (amount == 0) { return; }
    if (gSponsor == 0) { toEcosystem(amount, C_PLACE, level, gId); return; }
    out(gSponsor, bodyOf(MPlace {
        fromId: gId, level: level, activator: gId, matrixAmount: amount, layerAmount: 0, l2Amount: 0,
        bbSponsor: 0, allowHold: false, recycle: true
    }), PLACE_VALUE);
}

fun spill(level: int, dir: int, group: int, amount: int, depth: int, skip: int): void {
    if (amount == 0) { return; }
    if (amount < DUST || (dir != DIR_UP && depth >= MAX_DEPTH)) { spillToEcosystem(amount, level, gId); return; }
    if (dir == DIR_UP) {
        if (gSponsor == 0) { spillToEcosystem(amount, level, gId); return; }
        out(gSponsor, bodyOfSpill(MTryUp { fromId: gId, origin: gId, level: level, group: group, amount: amount, depth: depthStep(depth) }), SPILL_VALUE);
    } else if (dir == DIR_DOWN) {
        if (gChildCount == 0) { spillToEcosystem(amount, level, gId); return; }
        out(childAt(0), bodyOfSpill(MDeepTry {
            fromId: gId, origin: gId, level: level, group: group, amount: amount, depth: depth + 1,
            want: 1, at: 1, found: false, skip: skip
        }), SPILL_VALUE);
    } else {
        if (gSponsor == 0 || !gLinked) { spillToEcosystem(amount, level, gId); return; }
        out(gSponsor, bodyOfSpill(MCrossNext {
            fromId: gId, origin: gId, originIdx: gChildIndex, checked: 0,
            level: level, group: group, amount: amount, depth: depth + 1, ringUp: 0
        }), SPILL_VALUE);
    }
}

fun crossCandIdx(originIdx: int, n: int, checked: int): int {
    val d = checked / 2 + 1;
    val off = d;
    if (checked % 2 == 0) {
        return (originIdx + off) % n;
    }
    var x = originIdx - off;
    if (x < 0) { x = x + n; }
    return x;
}

fun tryFill(level: int, dir: int, group: int, amount: int, depth: int, origin: int): bool {
    if (gCC.walkTaken != 0 && gCC.walkTaken == gId) { return false; }
    val spot = spillSpot(level, dir, group);
    if (spot == 0) { return false; }
    val seq = gCC.walkSeq;
    gCC.walkSeq = 0;
    gCC.walkTaken = 0;
    fill(level, spot, amount, depth, origin, VIA_SPILL);
    gCC.walkSeq = seq;
    spillDone(origin, gId);
    return true;
}

fun bodyOfSpill<T>(msg: T): cell {
    return beginCell().storeAny<T>(msg).storeUint(gCC.walkSeq, 32).storeUint(gCC.walkTaken, 32).endCell();
}

fun spillTail(s: slice) {
    var t = s;
    if (t.remainingBitsCount() >= 64) {
        gCC.walkSeq = t.loadUint(32);
        gCC.walkTaken = t.loadUint(32);
    }
}

fun spillToEcosystem(amount: int, level: int, origin: int): void {
    toEcosystem(amount, C_SPILL, level, origin);
    spillDone(origin, 0);
}

fun spillDone(origin: int, landed: int): void {
    val seq = gCC.walkSeq;
    if (seq == 0) { return; }
    gCC.walkSeq = 0;
    if (origin == gId) { releaseSeq(seq, landed, false); return; }
    out(origin, bodyOf(MSpillDone { fromId: gId, seq: seq, taken: landed }), LIGHT);
}

fun releaseSeq(seq: int, taken: int, late: bool): void {
    coldOpen();
    val r = gCC.seqs.get(seq);
    if (!r.isFound) { return; }
    val p = r.loadValue();
    gCC.seqs.delete(seq);
    unmark(p.gas);
    ev(EvSpillReleased { userId: gId, seq: seq, taken: taken, late: late });
    gCC.walkSeq = 0;
    gCC.walkTaken = taken;
    spill(p.level, p.dir, p.group, p.amount, p.depth, p.skip);
    gCC.walkTaken = 0;
}

fun spillPair(level: int, dir: int, gA: int, aA: int, gB: int, aB: int, depth: int, skip: int) {
    if (aA == 0 || aB == 0) {
        spill(level, dir, gA, aA, depth, skip);
        spill(level, dir, gB, aB, depth, skip);
        return;
    }
    coldOpen();
    val seq = gCC.seqNext;
    gCC.seqNext = seq + 1;
    gCC.seqs.set(seq, {
        level: level, dir: dir, group: gB, amount: aB, depth: depth, skip: skip, at: blockchain.now(),
        gas: earmark(SPILL_VALUE + FWD)
    });
    ev(EvSpillWaiting { userId: gId, seq: seq, level: level, group: gB, amount: aB });
    gCC.walkSeq = seq;
    gCC.walkTaken = 0;
    spill(level, dir, gA, aA, depth, skip);
    gCC.walkSeq = 0;
}

fun sweepSeqs() {
    coldOpen();
    var n = 0;
    var r = gCC.seqs.findFirst();
    while (r.isFound && n < SEQ_SWEEP) {
        val seq = r.getKey();
        val p = r.loadValue();
        if (blockchain.now() < p.at + SEQ_TIMEOUT) { return; }
        r = gCC.seqs.iterateNext(r);
        releaseSeq(seq, 0, true);
        n += 1;
    }
}

fun onMSpillDone(msg: MSpillDone) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    releaseSeq(msg.seq, msg.taken, false);
    sealAutoPayout();
}

fun spillSpot(level: int, dir: int, group: int): int {
    val s = gLevels.get(level);
    if (!s.isFound) { return 0; }
    val st = s.loadValue();
    if (!st.active || st.frozen) { return 0; }
    if (group == G_SPOT1) { return isFilled(st.spots, 1) ? 0 : 1; }
    if (group == G_LINE2) {
        val t = dir == DIR_UP ? 3 : (dir == DIR_DOWN ? 2 : 4);
        return isFilled(st.spots, t) ? 0 : t;
    }
    val first = dir == DIR_UP ? 8 : (dir == DIR_DOWN ? 5 : 11);
    var spot = first;
    while (spot < first + 3) {
        if (!isFilled(st.spots, spot)) { return spot; }
        spot += 1;
    }
    return 0;
}

fun deepBack(origin: int, level: int, group: int, amount: int, depth: int, want: int, at: int, found: bool, skip: int) {
    if (gSponsor == 0 || at == 0) { spillToEcosystem(amount, level, origin); return; }
    out(gSponsor, bodyOfSpill(MDeepBack {
        fromId: gId, origin: origin, level: level, group: group, amount: amount, depth: depth,
        want: want, at: at - 1, found: found, nextIdx: gChildIndex + 1, skip: skip
    }), SPILL_VALUE);
}

fun crossRingExhausted(msg: MCrossNext) {
    if (!spillable(msg.amount, msg.depth + 1)) {
        spillToEcosystem(msg.amount, msg.level, msg.origin);
        sealAutoPayout();
        return;
    }
    if (gSponsor == 0 || !gLinked) {
        spillToEcosystem(msg.amount, msg.level, msg.origin);
        sealAutoPayout();
        return;
    }
    out(gSponsor, bodyOfSpill(MCrossNext {
        fromId: gId, origin: msg.origin, originIdx: gChildIndex, checked: 0,
        level: msg.level, group: msg.group, amount: msg.amount, depth: msg.depth + 1, ringUp: msg.ringUp + 1
    }), SPILL_VALUE);
    sealAutoPayout();
}

fun layerBack(msg: MLayerDeep, k: int, found: bool) {
    if (gSponsor == 0 || msg.at == 0) { toEcosystem(layerRest(msg.amount, k), C_LAYER, msg.level, msg.activator); return; }
    out(gSponsor, bodyOf(MLayerDeepBack {
        fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: k,
        want: msg.want, at: msg.at - 1, found: found, walkRoot: msg.walkRoot, nextIdx: gChildIndex + 1
    }), MID);
}

fun layerCrossPick(refIdx: int, n: int, side: int, off: int): int {
    if (side == 0) { return (refIdx + off) % n; }
    var x = refIdx - off;
    if (x < 0) { x = x + n; }
    return x;
}

fun layerCrossAdvance(msg: MLayerCrossAlt, newOff: int) {
    if (newOff >= gChildCount) {
        layerCrossRingExhausted(msg);
        return;
    }
    var next = msg;
    next.off = newOff;
    out(gId, bodyOf(next), MID);
}

fun layerCrossRingExhausted(msg: MLayerCrossAlt) {
    if (gSponsor == 0 || !gLinked || msg.ringUp >= RING_UP_MAX) {
        toEcosystem(layerRest(msg.amount, msg.k), C_LAYER, msg.level, msg.activator);
        sealAutoPayout();
        return;
    }
    out(gSponsor, bodyOf(MLayerCrossAlt {
        fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: msg.k,
        refIdx: gChildIndex, side: 0, off: 1, ringUp: msg.ringUp + 1
    }), MID);
    sealAutoPayout();
}

struct HoldCont {
    mode: int
    walkRoot: int
    want: int
    refIdx: int
    side: int
    off: int
    ringUp: int
}

fun contUp(skip: int): HoldCont {
    return { mode: HOLD_UP, walkRoot: 0, want: skip, refIdx: 0, side: 0, off: 0, ringUp: 0 };
}
fun contDown(walkRoot: int, want: int): HoldCont {
    return { mode: HOLD_DOWN, walkRoot: walkRoot, want: want, refIdx: 0, side: 0, off: 0, ringUp: 0 };
}
fun contCross(refIdx: int, side: int, off: int, ringUp: int): HoldCont {
    return { mode: HOLD_CROSS, walkRoot: 0, want: 0, refIdx: refIdx, side: side, off: off, ringUp: ringUp };
}

fun layerHere(activator: int, level: int, share: int, k: int, c: HoldCont) {
    if (c.mode != HOLD_UP) { addReceipt(activator, level); }
    if (isEligible(level)) {
        creditSelf(share, R_LAYER, level, activator, k);
    } else {
        addLayerHold(level, activator, share, k, c);
    }
}

fun addLayerHold(level: int, activator: int, share: int, k: int, c: HoldCont) {
    if (share == 0) { return; }
    val id = gLH.nextId;
    gLH.nextId = id + 1;
    val deadline = blockchain.now() + HOLD_WINDOW;
    gLH.holds.set(id, {
        level: level, activator: activator, share: share, k: k, deadline: deadline, next: 0,
        mode: c.mode, walkRoot: c.walkRoot, want: c.want, refIdx: c.refIdx, side: c.side, off: c.off, ringUp: c.ringUp,
        gas: earmark(MID)
    });
    val q = gLH.queue.get(level);
    if (!q.isFound) {
        gLH.queue.set(level, { head: id, tail: id });
    } else {
        var qq = q.loadValue();
        var t = gLH.holds.mustGet(qq.tail, ERR_NULL);
        t.next = id;
        gLH.holds.set(qq.tail, t);
        qq.tail = id;
        gLH.queue.set(level, qq);
    }
    gPendingTotal += share;
    ev(EvLayerHeld { holdId: id, target: gId, level: level, activator: activator, k: k, amount: share, deadline: deadline });
}

fun flushLayerHolds(level: int, forceExpire: bool) {
    val eligible = isEligible(level);
    var i = 0;
    while (i < MAX_FLUSH) {
        val q = gLH.queue.get(level);
        if (!q.isFound) { return; }
        var qq = q.loadValue();
        val id = qq.head as int;
        val e = gLH.holds.mustGet(id, ERR_NULL);
        val expired = forceExpire || blockchain.now() > e.deadline;
        if (!expired && !eligible) { return; }
        gLH.holds.delete(id);
        if (e.next == 0) {
            gLH.queue.delete(level);
        } else {
            qq.head = e.next;
            gLH.queue.set(level, qq);
        }
        gPendingTotal -= e.share;
        unmark(e.gas);
        ev(EvLayerHoldResolved { holdId: id, target: gId, level: level, released: !expired });
        if (!expired) {
            creditSelf(e.share, R_LAYER, level, e.activator, e.k);
        } else if (passExpired(e.deadline)) {
            toEcosystem(e.share, C_LAYER, level, e.activator);
        } else {
            passOnLayer(e);
        }
        i += 1;
    }
}

fun passOnLayer(e: LayerHold) {
    if (e.mode == HOLD_DOWN) {
        out(gSponsor, bodyOf(MLayerSeekBack {
            fromId: gId, activator: e.activator, level: e.level, share: e.share, k: e.k,
            want: e.want, at: e.want - 1, found: true, walkRoot: e.walkRoot, nextIdx: gChildIndex + 1, deadline: e.deadline
        }), MID);
        return;
    }
    if (e.mode == HOLD_CROSS) {
        out(gSponsor, bodyOf(MLayerSeekCross {
            fromId: gId, activator: e.activator, level: e.level, share: e.share, k: e.k,
            refIdx: e.refIdx, side: e.side, off: e.off, ringUp: e.ringUp, deadline: e.deadline
        }), MID);
        return;
    }
    if (gSponsor == 0) { toEcosystem(e.share, C_LAYER, e.level, e.activator); return; }
    out(gSponsor, bodyOf(MLayerPassUp {
        fromId: gId, activator: e.activator, level: e.level, share: e.share, k: e.k, skip: e.want, deadline: e.deadline
    }), MID);
}

fun passExpired(deadline: int): bool {
    return blockchain.now() > deadline + PASS_LIMIT;
}

fun recRotate() {
    coldOpen();
    val g = blockchain.now() / REC_BUCKET;
    if (g == gCC.recGen) { return; }
    if (g == gCC.recGen + 1) { gCC.recPrev = gCC.recCur; } else { gCC.recPrev = []; }
    gCC.recCur = [];
    gCC.recGen = g;
}

fun hasReceipt(activator: int, level: int): bool {
    recRotate();
    val key = (activator << 8) | level;
    return gCC.recCur.exists(key) || gCC.recPrev.exists(key);
}

fun addReceipt(activator: int, level: int) {
    recRotate();
    gCC.recCur.set((activator << 8) | level, true);
}

fun seekCrossStep(activator: int, level: int, share: int, k: int, refIdx: int, side0: int, off0: int, ringUp: int, deadline: int) {
    val n = gChildCount;
    var side = side0;
    var off = off0;
    while (true) {
        if (n <= 1 || (off - 1) * 2 + side >= n - 1) {
            if (gSponsor == 0 || !gLinked || ringUp >= RING_UP_MAX) {
                toEcosystem(share, C_LAYER, level, activator);
                flushAutoPayout();
                return;
            }
            out(gSponsor, bodyOf(MLayerSeekCross {
                fromId: gId, activator: activator, level: level, share: share, k: k,
                refIdx: gChildIndex, side: 0, off: 1, ringUp: ringUp + 1, deadline: deadline
            }), MID);
            sealAutoPayout();
            return;
        }
        val candIdx = layerCrossPick(refIdx, n, side, off);
        val nextSide = side == 0 ? 1 : 0;
        val nextOff = side == 0 ? off : off + 1;
        if (candIdx != refIdx) {
            out(childAt(candIdx), bodyOf(MLayerCrossTry {
                fromId: gId, activator: activator, level: level, share: share, k: k,
                refIdx: refIdx, side: nextSide, off: nextOff, ringUp: ringUp, deadline: deadline
            }), MID);
            sealAutoPayout();
            return;
        }
        side = nextSide;
        off = nextOff;
    }
}

fun formerIndex(fromId: int): int {
    coldOpen();
    val r = gCC.oldParents.get(fromId);
    assert (r.isFound && sliceEq(senderAddr(), memberAddr(fromId))) throw ERR_AUTH;
    return r.loadValue();
}

fun detachedDeepTry(msg: MDeepTry) {
    val idx = formerIndex(msg.fromId);
    openBudget();
    if (msg.at == 0) { spillToEcosystem(msg.amount, msg.level, msg.origin); return; }
    out(msg.fromId, bodyOfSpill(MDeepBack {
        fromId: gId, origin: msg.origin, level: msg.level, group: msg.group, amount: msg.amount, depth: msg.depth,
        want: msg.want, at: msg.at - 1, found: msg.found, nextIdx: idx + 1, skip: msg.skip
    }), SPILL_VALUE);
}

fun detachedTryCross(msg: MTryCross) {
    formerIndex(msg.fromId);
    openBudget();
    out(msg.fromId, bodyOfSpill(MCrossNext {
        fromId: gId, origin: msg.origin, originIdx: msg.originIdx, checked: msg.checked + 1,
        level: msg.level, group: msg.group, amount: msg.amount, depth: msg.depth, ringUp: msg.ringUp
    }), SPILL_VALUE);
}

fun detachedLayerDeep(msg: MLayerDeep) {
    val idx = formerIndex(msg.fromId);
    openBudget();
    if (msg.at == 0) { toEcosystem(layerRest(msg.amount, msg.k), C_LAYER, msg.level, msg.activator); return; }
    out(msg.fromId, bodyOf(MLayerDeepBack {
        fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: msg.k,
        want: msg.want, at: msg.at - 1, found: msg.found, walkRoot: msg.walkRoot, nextIdx: idx + 1
    }), MID);
}

fun detachedLayerCrossCredit(msg: MLayerCrossCredit) {
    formerIndex(msg.fromId);
    openBudget();
    out(msg.fromId, bodyOf(MLayerSeekCross {
        fromId: gId, activator: msg.activator, level: msg.level, share: msg.share, k: msg.k,
        refIdx: msg.refIdx, side: msg.side, off: msg.off, ringUp: msg.ringUp, deadline: blockchain.now()
    }), MID);
}

fun detachedSeekDeep(msg: MLayerSeekDeep) {
    val idx = formerIndex(msg.fromId);
    openBudget();
    if (msg.at == 0) { toEcosystem(msg.share, C_LAYER, msg.level, msg.activator); return; }
    out(msg.fromId, bodyOf(MLayerSeekBack {
        fromId: gId, activator: msg.activator, level: msg.level, share: msg.share, k: msg.k,
        want: msg.want, at: msg.at - 1, found: msg.found, walkRoot: msg.walkRoot, nextIdx: idx + 1, deadline: msg.deadline
    }), MID);
}

fun detachedLayerCrossTry(msg: MLayerCrossTry) {
    formerIndex(msg.fromId);
    openBudget();
    out(msg.fromId, bodyOf(MLayerSeekCross {
        fromId: gId, activator: msg.activator, level: msg.level, share: msg.share, k: msg.k,
        refIdx: msg.refIdx, side: msg.side, off: msg.off, ringUp: msg.ringUp, deadline: msg.deadline
    }), MID);
}

fun onMSponsorChangeCheck(msg: MSponsorChangeCheck) {
    if (msg.fromId == 0) { requireVault(); } else { requireMember(msg.fromId); }
    var refuse = -1;
    if (!gSetup) { refuse = REFUSE_NOT_MEMBER; }
    else if (gId == msg.subject) { refuse = REFUSE_LOOP; }
    else if (gSponsor == 0) { refuse = 0; }
    if (refuse >= 0) {
        sendTact(gVault, 0, SendRemainingValue, false, bodyOf(VSponsorChangeChecked {
            fromId: gId, subject: msg.subject, newSponsor: msg.newSponsor, refuse: refuse, hops: msg.hops + 1
        }));
        return;
    }
    sendTact(memberAddr(gSponsor), 0, SendRemainingValue, false, bodyOf(MSponsorChangeCheck {
        fromId: gId, subject: msg.subject, newSponsor: msg.newSponsor, hops: msg.hops + 1
    }));
}

fun switchSponsor(newSponsor: int, idx: int) {
    val old = gSponsor;
    coldOpen();
    gCC.oldParents.set(old, gChildIndex);
    gSponsor = newSponsor;
    gChildIndex = idx;
    gLinked = true;
    gCold.sponsorChangedAt = blockchain.now();
    ev(EvSponsorChanged { userId: gId, oldSponsor: old, newSponsor: newSponsor, childIndex: idx });
}

fun onMSponsorSwitch(msg: MSponsorSwitch) {
    requireVault();
    assert (gSetup && gId != ROOT_ID && gLinked && msg.newSponsor != 0 && msg.newSponsor != gId
        && msg.newSponsor != gSponsor) throw ERR_BAD_SPONSOR_CHANGE;
    openBudget();
    gPayoutAcc = 0;
    var l = 1;
    while (l <= MAX_LEVEL) { flushLayerHolds(l, true); l += 1; }
    assert (gLH.queue.isEmpty()) throw ERR_HOLDS_LEFT;
    sealAutoPayout();
    coldOpen();
    val former = gCC.oldParents.get(msg.newSponsor);
    if (former.isFound) {
        val idx = former.loadValue();
        switchSponsor(msg.newSponsor, idx);
        gCC.oldParents.delete(msg.newSponsor);
        assert (room() >= LIGHT + FWD) throw ERR_ATTACH_01;
        gBudget -= LIGHT + FWD;
        sendTact(gVault, LIGHT, SendPayFwdFeesSeparately, false, bodyOf(VSponsorChangeDone { userId: gId, newSponsor: msg.newSponsor }));
        return;
    }
    gCold.pendingSponsor = msg.newSponsor;
    out(msg.newSponsor, bodyOf(MAddChild { childId: gId }), LIGHT);
}

fun onMUpgradeCode(msg: MUpgradeCode) {
    requireVault();
    assert (gSetup && msg.version > gCold.codeVersion) throw ERR_BAD_UPGRADE;
    gCold.codeVersion = msg.version;
    contract.setCodePostponed(msg.code);
    ev(EvMemberCodeUpdated { userId: gId, version: msg.version, codeHash: msg.code.hash() });
}

fun addPending(level: int, activator: int, matrix: int, layer: int, l2: int, recycle: bool) {
    val id = gNextPid;
    gNextPid = id + 1;
    val deadline = blockchain.now() + HOLD_WINDOW;
    gPendings.set(id, {
        level: level, activator: activator, matrixAmount: matrix, layerAmount: layer, l2Amount: l2,
        recycle: recycle, deadline: deadline, next: 0, gas: earmark(PLACE_VALUE)
    });
    val tail = gPendTail.get(level);
    if (!tail.isFound) {
        gPendHead.set(level, id);
    } else {
        val tailId = tail.loadValue();
        var t = gPendings.mustGet(tailId, ERR_NULL);
        t.next = id;
        gPendings.set(tailId, t);
    }
    gPendTail.set(level, id);
    gPendingTotal += matrix + layer + l2;
    ev(EvPending { pendingId: id, target: gId, level: level, activator: activator, deadline: deadline, matrixAmount: matrix });
}

fun flushPending(level: int) {
    var eligible = isEligible(level);
    var i = 0;
    while (i < MAX_FLUSH) {
        val h = gPendHead.get(level);
        if (!h.isFound) { return; }
        val id = h.loadValue();
        val p = gPendings.mustGet(id, ERR_NULL);
        val expired = blockchain.now() > p.deadline;
        if (!expired && !eligible) { return; }
        gPendings.delete(id);
        if (p.next == 0) {
            gPendHead.delete(level);
            gPendTail.delete(level);
        } else {
            gPendHead.set(level, p.next);
        }
        gPendingTotal -= p.matrixAmount + p.layerAmount + p.l2Amount;
        unmark(p.gas);
        ev(EvPendingResolved { pendingId: id, target: gId, level: level, received: !expired });
        if (!expired) {
            place(level, p.activator, p.matrixAmount, p.layerAmount, p.l2Amount, false, p.recycle);
            eligible = isEligible(level);
        } else {
            climb(level, p.activator, p.matrixAmount, p.layerAmount, p.l2Amount, p.recycle);
        }
        i += 1;
    }
}

fun requireVault() {
    assert (sliceEq(senderAddr(), gVault)) throw ERR_VAULT_ONLY;
    setGasLimitToMaximum();
}

fun requireMember(fromId: int) {
    assert (sliceEq(senderAddr(), memberAddr(fromId))) throw ERR_AUTH;
    setGasLimitToMaximum();
}

fun onMSetup(msg: MSetup) {
    requireVault();
    assert (!gSetup) throw ERR_ALREADY_SET_UP;
    gSetup = true;
    gWallet = msg.wallet;
    gSponsor = msg.sponsor;
    gCold.kind = msg.kind;
    gCold.feeExempt = msg.feeExempt;
    if (msg.kind == KIND_ROOT) {
        var l = 1;
        while (l <= MAX_LEVEL) {
            var st = emptyLevelState();
            st.active = true;
            gLevels.set(l, st);
            l += 1;
        }
        gMaxLevel = MAX_LEVEL;
        gLinked = true;
    }
    ev(EvRegistered { userId: gId, sponsor: msg.sponsor, kind: msg.kind });
    if (msg.sponsor != 0) {
        val code = contract.getCode();
        assert (code.hash() == gCold.addrCodeHash) throw ERR_CODE_MISMATCH;
        val data = memberInitData(msg.sponsor, gVault);
        val h = StateInit.calcHashCodeData(code, data);
        sendTactDeploy(address.fromWorkchainAndHash(0, h) as slice, LIGHT, SendPayFwdFeesSeparately, false,
            code, data, bodyOf(MAddChild { childId: gId }));
    }
    if (msg.kind == KIND_FOUNDER) {
        openBudget();
        gBudget = gBudget > LIGHT + FWD ? gBudget - LIGHT - FWD : 0;
        var l = 1;
        while (l <= MAX_LEVEL) {
            activateLevel(l, 0, FREE_GENESIS);
            l += 1;
        }
    }
}

fun applyImportedState(st: ImportState) {
    var r = st.levels.findFirst();
    while (r.isFound) {
        val level = r.getKey();
        val L = r.loadValue();
        assert (level >= 1 && level <= MAX_LEVEL) throw ERR_IMPORT_STATE;
        var s = emptyLevelState();
        s.active = L.active;
        s.frozen = L.frozen;
        s.freeKind = L.freeKind;
        s.spots = L.spots;
        s.cycles = L.cycles;
        gLevels.set(level, s);
        ev(EvLevelImported {
            userId: gId, level: level, spots: L.spots, cycles: L.cycles, frozen: L.frozen, freeKind: L.freeKind,
            v13Held: L.v13Held
        });
        r = st.levels.iterateNext(r);
    }
    gMaxLevel = st.maxLevel;
    gChildren = st.children;
    gChildCount = st.childCount;
    coldOpen();
    gCold.promoCount = st.promoCount;
    var g = st.grants.findFirst();
    while (g.isFound) {
        gCC.freeAvail.set(g.getKey(), g.loadValue());
        g = st.grants.iterateNext(g);
    }
}

fun onMImportSetup(msg: MImportSetup) {
    requireVault();
    assert (!gSetup) throw ERR_ALREADY_SET_UP;
    gSetup = true;
    gWallet = msg.wallet;
    gSponsor = msg.sponsor;
    gCold.kind = msg.kind;
    ev(EvRegistered { userId: gId, sponsor: msg.sponsor, kind: msg.kind });
}

fun onMImportProgress(msg: MImportProgress) {
    requireVault();
    assert (gSetup && msg.id == gId) throw ERR_IMPORT_STATE;
    if (gId == ROOT_ID) {
        assert (gChildCount == 0) throw ERR_IMPORT_STATE;
    } else {
        assert (!gLinked && gMaxLevel == 0 && gChildCount == 0) throw ERR_IMPORT_STATE;
    }
    val st = ImportState.fromCell(msg.state);
    applyImportedState(st);
    var idx = msg.childIndex;
    if (gId != ROOT_ID) {
        gCold.feeExempt = st.feeExempt;
        if (msg.linkViaSponsor) {
            val code = contract.getCode();
            assert (code.hash() == gCold.addrCodeHash) throw ERR_CODE_MISMATCH;
            val data = memberInitData(gSponsor, gVault);
            val h = StateInit.calcHashCodeData(code, data);
            sendTactDeploy(address.fromWorkchainAndHash(0, h) as slice, LIGHT, SendPayFwdFeesSeparately, false,
                code, data, bodyOf(MAddChild { childId: gId }));
        } else {
            gChildIndex = idx;
            gLinked = true;
        }
    } else {
        idx = 0;
    }
    ev(EvMemberImported {
        userId: gId, sponsor: gSponsor, childIndex: idx, childCount: st.childCount, maxLevel: st.maxLevel, kind: gCold.kind
    });
}

fun onMAddChild(msg: MAddChild) {
    requireMember(msg.childId);
    val idx = gChildCount;
    gChildren.set(idx, msg.childId);
    gChildCount = idx + 1;
    sendTact(senderAddr(), 0, SendRemainingValue, false, bodyOf(MChildLinked { fromId: gId, idx: idx }));
}

fun onMChildLinked(msg: MChildLinked) {
    if (gCold.pendingSponsor != 0 && msg.fromId == gCold.pendingSponsor) {
        assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
        gCold.pendingSponsor = 0;
        switchSponsor(msg.fromId, msg.idx);
        sendTact(gVault, 0, SendRemainingValue, false, bodyOf(VSponsorChangeDone { userId: gId, newSponsor: msg.fromId }));
        return;
    }
    assert (msg.fromId == gSponsor && sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    gChildIndex = msg.idx;
    gLinked = true;
}

fun onMActivate(msg: MActivate, received: int) {
    requireVault();
    openBudget();
    val budgetStart = gBudget;
    coldOpen();
    var ok = gSetup && gWallet != null;
    if (ok) {
        ok = sliceEq(msg.payer as slice, gWallet! as slice) && msg.fromLevel == gMaxLevel + 1 && msg.fromLevel >= 1
            && msg.toLevel <= MAX_LEVEL && msg.fromLevel <= msg.toLevel && gSponsor != 0
            && (msg.publicOpen || gCold.kind == KIND_GENESIS || gCold.kind == KIND_FOUNDER)
            && msg.extra >= msg.fee;
    }
    if (ok && msg.free) {
        var l = msg.fromLevel as int;
        while (l <= msg.toLevel) {
            if (!gCC.freeAvail.exists(l)) { ok = false; }
            l += 1;
        }
    }
    val charged = ok ? msg.fee as int : 0;
    var resultValue = (!ok || msg.extra > charged) ? RESULT_VALUE + REFUND_GAS : RESULT_VALUE;
    if (ok) {
        resultValue += BOOK_VALUE;
    }
    sendTact(gVault, resultValue, SendPayFwdFeesSeparately, false,
        bodyOf(VActivateResult { payId: msg.payId, userId: gId, ok: ok, fee: charged }));
    gBudget = gBudget > resultValue + FWD ? gBudget - resultValue - FWD : 0;
    if (!ok) { activationGas(msg.payId, msg.payer, received, budgetStart); return; }
    var lvl = msg.fromLevel as int;
    while (lvl <= msg.toLevel) {
        val fk = gCC.freeAvail.get(lvl);
        gCC.freeAvail.delete(lvl);
        if (msg.free) {
            assert (fk.isFound) throw ERR_NULL;
            activateLevel(lvl, 0, fk.loadValue());
        } else {
            activateLevel(lvl, levelPriceUsd(lvl), FREE_NONE);
        }
        lvl += 1;
    }
    activationGas(msg.payId, msg.payer, received, budgetStart);
}

fun activationGas(payId: int, payer: any_address, received: int, budgetStart: int) {
    val forwarded = budgetStart > gBudget ? budgetStart - gBudget : 0;
    val own: int = calculateGasFee(BASECHAIN, getGasConsumedAtTheMoment() + ACT_TAIL_GAS) as int;
    val ownExtra = own > SELF_GAS ? own - SELF_GAS : 0;
    var back = received - forwarded - ownExtra - ACT_KEEP;
    if (back > gBudget - FWD - ownExtra) { back = gBudget - FWD - ownExtra; }
    if (back < ACT_RETURN_MIN) { back = 0; }
    if (back > 0) {
        gBudget -= back + FWD;
        sendTact(payer as slice, back, SendPayFwdFeesSeparately, false, null);
    }
    ev(EvActivationGas { payId: payId, userId: gId, received: received, forwarded: forwarded, returned: back });
}

fun onMPlace(msg: MPlace) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    if (msg.bbSponsor > 0) {
        gBuyback += msg.bbSponsor;
        ev(EvBuyback { userId: gId, amount: msg.bbSponsor, level: msg.level, fromUser: msg.activator });
    }
    place(msg.level, msg.activator, msg.matrixAmount, msg.layerAmount, msg.l2Amount, msg.allowHold, msg.recycle);
    sealAutoPayout();
}

fun onMTryUp(msg: MTryUp) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    if (tryFill(msg.level, DIR_UP, msg.group, msg.amount, msg.depth, msg.origin)) { sealAutoPayout(); return; }
    if (gSponsor == 0) { spillToEcosystem(msg.amount, msg.level, msg.origin); sealAutoPayout(); return; }
    if (msg.amount < DUST) {
        spillToEcosystem(msg.amount, msg.level, msg.origin);
        sealAutoPayout();
        return;
    }
    out(gSponsor, bodyOfSpill(MTryUp {
        fromId: gId, origin: msg.origin, level: msg.level, group: msg.group, amount: msg.amount, depth: depthStep(msg.depth)
    }), SPILL_VALUE);
    sealAutoPayout();
}

fun onMDeepTry(msg: MDeepTry) {
    if (msg.fromId != gSponsor) { detachedDeepTry(msg); return; }
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    if (msg.at == msg.want) {
        if (gId != msg.skip && tryFill(msg.level, DIR_DOWN, msg.group, msg.amount, msg.depth, msg.origin)) { sealAutoPayout(); return; }
        deepBack(msg.origin, msg.level, msg.group, msg.amount, msg.depth, msg.want, msg.at, true, msg.skip);
    } else if (gChildCount > 0) {
        out(childAt(0), bodyOfSpill(MDeepTry {
            fromId: gId, origin: msg.origin, level: msg.level, group: msg.group, amount: msg.amount, depth: msg.depth,
            want: msg.want, at: msg.at + 1, found: msg.found, skip: msg.skip
        }), SPILL_VALUE);
    } else {
        deepBack(msg.origin, msg.level, msg.group, msg.amount, msg.depth, msg.want, msg.at, msg.found, msg.skip);
    }
    sealAutoPayout();
}

fun onMDeepBack(msg: MDeepBack) {
    requireMember(msg.fromId);
    val child = gChildren.get(msg.nextIdx - 1);
    assert (child.isFound && child.loadValue() == msg.fromId) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    if (msg.nextIdx < gChildCount) {
        out(childAt(msg.nextIdx), bodyOfSpill(MDeepTry {
            fromId: gId, origin: msg.origin, level: msg.level, group: msg.group, amount: msg.amount, depth: msg.depth,
            want: msg.want, at: msg.at + 1, found: msg.found, skip: msg.skip
        }), SPILL_VALUE);
    } else if (gId == msg.origin) {
        if (msg.found && spillable(msg.amount, msg.depth + 1)) {
            out(childAt(0), bodyOfSpill(MDeepTry {
                fromId: gId, origin: msg.origin, level: msg.level, group: msg.group, amount: msg.amount,
                depth: msg.depth + 1, want: msg.want + 1, at: 1, found: false, skip: msg.skip
            }), SPILL_VALUE);
        } else {
            spillToEcosystem(msg.amount, msg.level, msg.origin);
        }
    } else {
        deepBack(msg.origin, msg.level, msg.group, msg.amount, msg.depth, msg.want, msg.at, msg.found, msg.skip);
    }
    sealAutoPayout();
}

fun onMCrossNext(msg: MCrossNext) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    val n = gChildCount;
    if (n <= 1) { crossRingExhausted(msg); return; }
    val tries = n - 1;
    if (msg.checked >= tries) { crossRingExhausted(msg); return; }
    val candIdx = crossCandIdx(msg.originIdx, n, msg.checked);
    if (candIdx == msg.originIdx) {
        var next = msg;
        next.fromId = gId;
        next.checked = msg.checked + 1;
        out(gId, bodyOfSpill(next), SPILL_VALUE);
        return;
    }
    val cand = childAt(candIdx);
    out(cand, bodyOfSpill(MTryCross {
        fromId: gId, origin: msg.origin, originIdx: msg.originIdx, checked: msg.checked,
        level: msg.level, group: msg.group, amount: msg.amount, depth: msg.depth, ringUp: msg.ringUp
    }), SPILL_VALUE);
}

fun onMTryCross(msg: MTryCross) {
    if (msg.fromId != gSponsor) { detachedTryCross(msg); return; }
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    if (tryFill(msg.level, DIR_CROSS, msg.group, msg.amount, msg.depth, msg.origin)) { sealAutoPayout(); return; }
    out(gSponsor, bodyOfSpill(MCrossNext {
        fromId: gId, origin: msg.origin, originIdx: msg.originIdx, checked: msg.checked + 1,
        level: msg.level, group: msg.group, amount: msg.amount, depth: msg.depth, ringUp: msg.ringUp
    }), SPILL_VALUE);
}

fun onMStartLayers(msg: MStartLayers) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    val act = msg.activator;
    if (msg.dir == DIR_UP) {
        if (gSponsor == 0) { toEcosystem(msg.amount, C_LAYER, msg.level, act); flushAutoPayout(); return; }
        out(gSponsor, bodyOf(MLayerUp { fromId: gId, activator: act, level: msg.level, amount: msg.amount, k: 1 }), MID);
    } else if (msg.dir == DIR_DOWN) {
        if (gSponsor == 0) { toEcosystem(msg.amount, C_LAYER, msg.level, act); flushAutoPayout(); return; }
        out(gSponsor, bodyOf(MLayerBeginDown { fromId: gId, activator: act, level: msg.level, amount: msg.amount }), MID);
    } else {
        if (gSponsor == 0 || !gLinked) { toEcosystem(msg.amount, C_LAYER, msg.level, act); flushAutoPayout(); return; }
        out(gSponsor, bodyOf(MLayerCrossStart { fromId: gId, activator: act, level: msg.level, amount: msg.amount, activatorIdx: gChildIndex }), HEAVY);
    }
}

fun onMLayerUp(msg: MLayerUp) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    layerHere(msg.activator, msg.level, layerShare(msg.amount, msg.k), msg.k, contUp(8 - msg.k));
    if (msg.k == 8) { flushAutoPayout(); return; }
    if (gSponsor == 0) { toEcosystem(layerRest(msg.amount, msg.k + 1), C_LAYER, msg.level, msg.activator); flushAutoPayout(); return; }
    var next = msg;
    next.fromId = gId;
    next.k = msg.k + 1;
    out(gSponsor, bodyOf(next), MID);
    sealAutoPayout();
}

fun onMLayerBeginDown(msg: MLayerBeginDown) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    layerHere(msg.activator, msg.level, layerShare(msg.amount, 1), 1, contUp(0));
    if (gChildCount == 0) {
        toEcosystem(layerRest(msg.amount, 2), C_LAYER, msg.level, msg.activator);
        flushAutoPayout();
        return;
    }
    out(childAt(0), bodyOf(MLayerDeep {
        fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: 2,
        want: 1, at: 1, found: false, walkRoot: gId
    }), MID);
    sealAutoPayout();
}

fun onMLayerDeep(msg: MLayerDeep) {
    if (msg.fromId != gSponsor) { detachedLayerDeep(msg); return; }
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    var k = msg.k as int;
    if (msg.at == msg.want) {
        layerHere(msg.activator, msg.level, layerShare(msg.amount, k), k, contDown(msg.walkRoot, msg.want));
        if (k == 8) { flushAutoPayout(); return; }
        k += 1;
        layerBack(msg, k, true);
    } else if (gChildCount > 0) {
        out(childAt(0), bodyOf(MLayerDeep {
            fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: k,
            want: msg.want, at: msg.at + 1, found: msg.found, walkRoot: msg.walkRoot
        }), MID);
    } else {
        layerBack(msg, k, msg.found);
    }
    sealAutoPayout();
}

fun onMLayerDeepBack(msg: MLayerDeepBack) {
    requireMember(msg.fromId);
    val child = gChildren.get(msg.nextIdx - 1);
    assert (child.isFound && child.loadValue() == msg.fromId) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    if (msg.nextIdx < gChildCount) {
        out(childAt(msg.nextIdx), bodyOf(MLayerDeep {
            fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: msg.k,
            want: msg.want, at: msg.at + 1, found: msg.found, walkRoot: msg.walkRoot
        }), MID);
    } else if (gId == msg.walkRoot) {
        if (msg.found && msg.want < LAYER_DEPTH) {
            out(childAt(0), bodyOf(MLayerDeep {
                fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: msg.k,
                want: msg.want + 1, at: 1, found: false, walkRoot: msg.walkRoot
            }), MID);
        } else {
            toEcosystem(layerRest(msg.amount, msg.k), C_LAYER, msg.level, msg.activator);
            flushAutoPayout();
            return;
        }
    } else if (gSponsor == 0 || msg.at == 0) {
        toEcosystem(layerRest(msg.amount, msg.k), C_LAYER, msg.level, msg.activator);
    } else {
        out(gSponsor, bodyOf(MLayerDeepBack {
            fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: msg.k,
            want: msg.want, at: msg.at - 1, found: msg.found, walkRoot: msg.walkRoot, nextIdx: gChildIndex + 1
        }), MID);
    }
    sealAutoPayout();
}

fun onMLayerCrossStart(msg: MLayerCrossStart) {
    requireMember(msg.fromId);
    val c = gChildren.get(msg.activatorIdx);
    assert (msg.fromId == msg.activator && c.isFound && c.loadValue() == msg.fromId) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    layerHere(msg.activator, msg.level, layerShare(msg.amount, 1), 1, contUp(0));
    out(gId, bodyOf(MLayerCrossAlt {
        fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: 2,
        refIdx: msg.activatorIdx, side: 0, off: 1, ringUp: 0
    }), HEAVY);
    sealAutoPayout();
}

fun onMLayerCrossAlt(msg: MLayerCrossAlt) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    if (msg.k > 8) { flushAutoPayout(); return; }
    val n = gChildCount;
    if (n <= 1) { layerCrossRingExhausted(msg); return; }
    if ((msg.off - 1) * 2 + msg.side >= n - 1) { layerCrossRingExhausted(msg); return; }
    val candIdx = layerCrossPick(msg.refIdx, n, msg.side, msg.off);
    if (candIdx == msg.refIdx) {
        layerCrossAdvance(msg, msg.off + 1);
        return;
    }
    val share = layerShare(msg.amount, msg.k);
    val nextSide = msg.side == 0 ? 1 : 0;
    val nextOff = msg.side == 0 ? msg.off as int : msg.off + 1;
    out(childAt(candIdx), bodyOf(MLayerCrossCredit {
        fromId: gId, activator: msg.activator, level: msg.level, share: share, k: msg.k,
        refIdx: msg.refIdx, side: nextSide, off: nextOff, ringUp: msg.ringUp
    }), LIGHT);
    if (msg.k == 8) { sealAutoPayout(); return; }
    out(gId, bodyOf(MLayerCrossAlt {
        fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: msg.k + 1,
        refIdx: msg.refIdx, side: nextSide, off: nextOff, ringUp: msg.ringUp
    }), MID);
    sealAutoPayout();
}

fun onMLayerCrossCredit(msg: MLayerCrossCredit) {
    if (msg.fromId != gSponsor) { detachedLayerCrossCredit(msg); return; }
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    if (hasReceipt(msg.activator, msg.level)) {
        out(gSponsor, bodyOf(MLayerSeekCross {
            fromId: gId, activator: msg.activator, level: msg.level, share: msg.share, k: msg.k,
            refIdx: msg.refIdx, side: msg.side, off: msg.off, ringUp: msg.ringUp, deadline: blockchain.now()
        }), MID);
        sealAutoPayout();
        return;
    }
    layerHere(msg.activator, msg.level, msg.share, msg.k, contCross(msg.refIdx, msg.side, msg.off, msg.ringUp));
    flushAutoPayout();
}

fun onMLayerPassUp(msg: MLayerPassUp) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    if (passExpired(msg.deadline)) { toEcosystem(msg.share, C_LAYER, msg.level, msg.activator); flushAutoPayout(); return; }
    if (msg.skip == 0 && gId != msg.activator && isEligible(msg.level) && !hasReceipt(msg.activator, msg.level)) {
        addReceipt(msg.activator, msg.level);
        creditSelf(msg.share, R_LAYER, msg.level, msg.activator, msg.k);
        flushAutoPayout();
        return;
    }
    if (gSponsor == 0) { toEcosystem(msg.share, C_LAYER, msg.level, msg.activator); flushAutoPayout(); return; }
    if (gCold.sponsorChangedAt > msg.deadline - HOLD_WINDOW) {
        toEcosystem(msg.share, C_LAYER, msg.level, msg.activator);
        flushAutoPayout();
        return;
    }
    var next = msg;
    next.fromId = gId;
    if (msg.skip > 0) { next.skip = msg.skip - 1; }
    out(gSponsor, bodyOf(next), MID);
    sealAutoPayout();
}

fun seekBack(msg: MLayerSeekDeep, found: bool) {
    if (gSponsor == 0 || msg.at == 0) { toEcosystem(msg.share, C_LAYER, msg.level, msg.activator); return; }
    out(gSponsor, bodyOf(MLayerSeekBack {
        fromId: gId, activator: msg.activator, level: msg.level, share: msg.share, k: msg.k,
        want: msg.want, at: msg.at - 1, found: found, walkRoot: msg.walkRoot, nextIdx: gChildIndex + 1, deadline: msg.deadline
    }), MID);
}

fun onMLayerSeekDeep(msg: MLayerSeekDeep) {
    if (msg.fromId != gSponsor) { detachedSeekDeep(msg); return; }
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    if (msg.at == msg.want) {
        if (passExpired(msg.deadline)) { toEcosystem(msg.share, C_LAYER, msg.level, msg.activator); flushAutoPayout(); return; }
        if (isEligible(msg.level) && !hasReceipt(msg.activator, msg.level)) {
            addReceipt(msg.activator, msg.level);
            creditSelf(msg.share, R_LAYER, msg.level, msg.activator, msg.k);
            flushAutoPayout();
            return;
        }
        seekBack(msg, true);
    } else if (gChildCount > 0) {
        var next = msg;
        next.fromId = gId;
        next.at = msg.at + 1;
        out(childAt(0), bodyOf(next), MID);
    } else {
        seekBack(msg, msg.found);
    }
    sealAutoPayout();
}

fun onMLayerSeekBack(msg: MLayerSeekBack) {
    requireMember(msg.fromId);
    val child = gChildren.get(msg.nextIdx - 1);
    assert (child.isFound && child.loadValue() == msg.fromId) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    if (msg.nextIdx < gChildCount) {
        out(childAt(msg.nextIdx), bodyOf(MLayerSeekDeep {
            fromId: gId, activator: msg.activator, level: msg.level, share: msg.share, k: msg.k,
            want: msg.want, at: msg.at + 1, found: msg.found, walkRoot: msg.walkRoot, deadline: msg.deadline
        }), MID);
    } else if (gId == msg.walkRoot) {
        if (msg.found && msg.want < LAYER_DEPTH) {
            out(childAt(0), bodyOf(MLayerSeekDeep {
                fromId: gId, activator: msg.activator, level: msg.level, share: msg.share, k: msg.k,
                want: msg.want + 1, at: 1, found: false, walkRoot: msg.walkRoot, deadline: msg.deadline
            }), MID);
        } else {
            toEcosystem(msg.share, C_LAYER, msg.level, msg.activator);
            flushAutoPayout();
            return;
        }
    } else if (gSponsor == 0 || msg.at == 0) {
        toEcosystem(msg.share, C_LAYER, msg.level, msg.activator);
    } else {
        var next = msg;
        next.fromId = gId;
        next.at = msg.at - 1;
        next.nextIdx = gChildIndex + 1;
        out(gSponsor, bodyOf(next), MID);
    }
    sealAutoPayout();
}

fun onMLayerSeekCross(msg: MLayerSeekCross) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    seekCrossStep(msg.activator, msg.level, msg.share, msg.k, msg.refIdx, msg.side, msg.off, msg.ringUp, msg.deadline);
}

fun onMLayerCrossTry(msg: MLayerCrossTry) {
    if (msg.fromId != gSponsor) { detachedLayerCrossTry(msg); return; }
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    if (passExpired(msg.deadline)) { toEcosystem(msg.share, C_LAYER, msg.level, msg.activator); flushAutoPayout(); return; }
    if (gId != msg.activator && isEligible(msg.level) && !hasReceipt(msg.activator, msg.level)) {
        addReceipt(msg.activator, msg.level);
        creditSelf(msg.share, R_LAYER, msg.level, msg.activator, msg.k);
        flushAutoPayout();
        return;
    }
    out(gSponsor, bodyOf(MLayerSeekCross {
        fromId: gId, activator: msg.activator, level: msg.level, share: msg.share, k: msg.k,
        refIdx: msg.refIdx, side: msg.side, off: msg.off, ringUp: msg.ringUp, deadline: msg.deadline
    }), MID);
    sealAutoPayout();
}

fun onMCredit(msg: MCredit) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    creditSelf(msg.amount, msg.reason, msg.level, msg.srcUser, msg.tag);
    flushAutoPayout();
}

fun onFlushEcosystem() {
    assert (gEcosystemOwed > 0) throw ERR_NOTHING_TO_FLUSH;
    openBudgetPublic();
    unmark(gCold.flushGas);
    gCold.flushGas = 0;
    assert (room() >= FLUSH_ECOSYSTEM_VALUE + FWD) throw ERR_ATTACH_01;
    val a = gEcosystemOwed;
    gEcosystemOwed = 0;
    sendTact(gVault, FLUSH_ECOSYSTEM_VALUE, SendPayFwdFeesSeparately, true, bodyOf(VEcosystemFlush { userId: gId, amount: a }));
}

fun onProcessPending(msg: ProcessPending) {
    openBudgetPublic();
    gPayoutAcc = 0;
    flushPending(msg.level);
    flushLayerHolds(msg.level, false);
    sealAutoPayout();
}

fun onReleaseHeld(msg: ReleaseHeld) {
    openBudgetPublic();
    var st = stateOf(msg.level);
    var l2 = 0;
    var rec = 0;
    if (st.l2Held > 0 && blockchain.now() >= st.l2Start + RELEASE_PERIOD) {
        l2 = st.l2Held;
        st.l2Held = 0;
        st.l2Start = 0;
    }
    if (st.heldRecycle > 0 && blockchain.now() >= st.heldRecycleStart + RELEASE_PERIOD) {
        rec = st.heldRecycle;
        st.heldRecycle = 0;
        st.heldRecycleStart = 0;
    }
    assert (l2 > 0 || rec > 0) throw ERR_NOTHING_TO_RELEASE;
    gLevels.set(msg.level, st);
    gPayoutAcc = 0;
    payL2(msg.level, l2);
    reenter(msg.level, rec);
    sealAutoPayout();
}

fun onResume() {
    openBudgetPublic();
    drain(MAX_RESUME);
    sweepSeqs();
}

fun onFlushPayout() {
    openBudgetPublic();
    flushPayoutDue();
}

fun onVPayoutOk(msg: VPayoutOk) {
    requireVault();
    if (msg.amount <= gPayoutInFlight) {
        gPayoutInFlight -= msg.amount;
    } else {
        gPayoutInFlight = 0;
    }
    ev(EvPayoutConfirmed { userId: gId, payoutId: msg.payoutId, amount: msg.amount });
}

fun onMRestore(msg: MRestore) {
    requireVault();
    gPayoutDue += msg.amount;
    ev(EvPayoutQueued { userId: gId, payoutId: gNextPayoutId, amount: msg.amount, reason: PAY_Q_GAS });
}

fun onMSetWallet(msg: MSetWallet) {
    requireVault();
    gWallet = msg.wallet;
    ev(EvWalletChanged { userId: gId, newWallet: msg.wallet });
    openBudget();
    flushPayoutDue();
}

fun onMGrantFree(msg: MGrantFree) {
    requireVault();
    assert (gSetup && msg.upToLevel <= MAX_LEVEL) throw ERR_BAD_GRANT;
    assert (msg.kind != FREE_GENESIS || gCold.kind == KIND_GENESIS) throw ERR_NOT_GENESIS;
    grantFree(msg.upToLevel, msg.kind);
}

fun onMGrantPromo(msg: MGrantPromo) {
    requireVault();
    coldOpen();
    assert (gSetup && gCold.promoCount < MAX_PROMO_LEVELS && msg.directA != msg.directB) throw ERR_BAD_PROMO;
    assert (msg.level == gMaxLevel + 1 && !gCC.freeAvail.exists(msg.level)) throw ERR_OUT_OF_ORDER;
    openBudget();
    gCC.promoWait.set(msg.level, msg.directB);
    out(msg.directA, bodyOf(MPromoCheck { fromId: gId, leader: gId, level: msg.level, next: msg.directB, stage: 0 }), LIGHT);
}

fun onMPromoCheck(msg: MPromoCheck) {
    requireMember(msg.fromId);
    assert (gSponsor == msg.leader && stateOf(msg.level).active) throw ERR_NOT_QUALIFYING;
    openBudget();
    if (msg.stage == 0) {
        out(msg.next, bodyOf(MPromoCheck { fromId: gId, leader: msg.leader, level: msg.level, next: 0, stage: 1 }), LIGHT);
    } else {
        out(msg.leader, bodyOf(MPromoOk { fromId: gId, level: msg.level }), HEAVY);
    }
}

fun onMPromoOk(msg: MPromoOk) {
    requireMember(msg.fromId);
    coldOpen();
    val w = gCC.promoWait.get(msg.level);
    assert (w.isFound && w.loadValue() == msg.fromId && msg.level == gMaxLevel + 1) throw ERR_NO_PROMO_PENDING;
    gCC.promoWait.delete(msg.level);
    gCold.promoCount += 1;
    grantFree(msg.level, FREE_PROMO);
}

fun onMBurnLevel(msg: MBurnLevel) {
    requireVault();
    coldOpen();
    if (msg.level > gMaxLevel) {
        val fk = gCC.freeAvail.get(msg.level);
        assert (fk.isFound && fk.loadValue() == FREE_PROMO) throw ERR_NOT_FREE_PROMO;
        gCC.freeAvail.delete(msg.level);
        ev(EvLevelBurned { userId: gId, level: msg.level, active: false, heldRecycle: 0, l2Held: 0 });
        return;
    }
    val st = stateOf(msg.level);
    assert (msg.level == gMaxLevel && st.active && st.freeKind == FREE_PROMO) throw ERR_BURN_HIGHEST;
    burnActive(msg.level, st);
}

fun burnActive(level: int, st: LevelState) {
    openBudget();
    gPayoutAcc = 0;
    val rec = st.heldRecycle;
    val l2 = st.l2Held;
    var cleared = emptyLevelState();
    cleared.cycles = st.cycles;
    gLevels.set(level, cleared);
    gMaxLevel = level - 1;
    ev(EvLevelBurned { userId: gId, level: level, active: true, heldRecycle: rec, l2Held: l2 });
    payL2(level, l2);
    reenter(level, rec);
    var i = 0;
    while (i < MAX_FLUSH) {
        val h = gPendHead.get(level);
        if (!h.isFound) { i = MAX_FLUSH; } else {
            val id = h.loadValue();
            val p = gPendings.mustGet(id, ERR_NULL);
            gPendings.delete(id);
            if (p.next == 0) {
                gPendHead.delete(level);
                gPendTail.delete(level);
            } else {
                gPendHead.set(level, p.next);
            }
            gPendingTotal -= p.matrixAmount + p.layerAmount + p.l2Amount;
            unmark(p.gas);
            ev(EvPendingResolved { pendingId: id, target: gId, level: level, received: false });
            climb(level, p.activator, p.matrixAmount, p.layerAmount, p.l2Amount, p.recycle);
            i += 1;
        }
    }
    flushLayerHolds(level, true);
    sealAutoPayout();
}

const NO_END_CHECK: UnpackOptions = { assertEndAfterReading: false }

fun onInternalMessage(in: InMessage) {
    loadStorage();
    if (sliceEq(in.senderAddress as slice, gVault)) { setGasLimitToMaximum(); }
    val body = in.body;
    val len = body.remainingBitsCount();
    var op = 0;
    if (len >= 32) { op = body.preloadUint(32); }
    if (op == 0x54550201) { onMSetup(MSetup.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550214) { onMImportSetup(MImportSetup.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550216) { onMImportProgress(MImportProgress.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550301) { onMAddChild(MAddChild.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550302) { onMChildLinked(MChildLinked.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550202) { onMActivate(MActivate.fromSlice(body, NO_END_CHECK), in.valueCoins); }
    else if (op == 0x54550303) { onMPlace(MPlace.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550304) { var sp = body; val m = sp.loadAny<MTryUp>(); spillTail(sp); onMTryUp(m); }
    else if (op == 0x54550319) { var sp = body; val m = sp.loadAny<MDeepTry>(); spillTail(sp); onMDeepTry(m); }
    else if (op == 0x5455031a) { var sp = body; val m = sp.loadAny<MDeepBack>(); spillTail(sp); onMDeepBack(m); }
    else if (op == 0x54550307) { var sp = body; val m = sp.loadAny<MCrossNext>(); spillTail(sp); onMCrossNext(m); }
    else if (op == 0x54550308) { var sp = body; val m = sp.loadAny<MTryCross>(); spillTail(sp); onMTryCross(m); }
    else if (op == 0x54550325) { onMSpillDone(MSpillDone.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455030a) { onMStartLayers(MStartLayers.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455030b) { onMLayerUp(MLayerUp.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550314) { onMLayerBeginDown(MLayerBeginDown.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455031b) { onMLayerDeep(MLayerDeep.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455031c) { onMLayerDeepBack(MLayerDeepBack.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550323) { onMLayerCrossStart(MLayerCrossStart.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550317) { onMLayerCrossAlt(MLayerCrossAlt.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550322) { onMLayerCrossCredit(MLayerCrossCredit.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455031d) { onMLayerPassUp(MLayerPassUp.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455031e) { onMLayerSeekDeep(MLayerSeekDeep.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455031f) { onMLayerSeekBack(MLayerSeekBack.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550320) { onMLayerSeekCross(MLayerSeekCross.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550321) { onMLayerCrossTry(MLayerCrossTry.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550309) { onMCredit(MCredit.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550009) { FlushEcosystem.fromSlice(body, NO_END_CHECK); onFlushEcosystem(); }
    else if (op == 0x54550005) { onProcessPending(ProcessPending.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550006) { onReleaseHeld(ReleaseHeld.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455000a) { Resume.fromSlice(body, NO_END_CHECK); onResume(); }
    else if (op == 0x5455000b) { FlushPayout.fromSlice(body, NO_END_CHECK); onFlushPayout(); }
    else if (op == 0x54550209) { onVPayoutOk(VPayoutOk.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550004) { throw ERR_AUTO_PAYOUT_ONLY; }
    else if (op == 0xd53276db) { }
    else if (op == 0x54550212) {
        val msg = MSponsorCheck.fromSlice(body, NO_END_CHECK);
        requireVault();
        sendTact(gVault, 0, SendRemainingValue, false,
            bodyOf(VSponsorOk { payId: msg.payId, sponsor: gId, ok: gSetup && gWallet != null }));
    }
    else if (op == 0x54550205) { onMRestore(MRestore.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550206) { onMSetWallet(MSetWallet.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550207) { onMGrantFree(MGrantFree.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550208) { onMGrantPromo(MGrantPromo.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455030f) { onMPromoCheck(MPromoCheck.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550310) { onMPromoOk(MPromoOk.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455020a) { onMBurnLevel(MBurnLevel.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455020c) { onMUpgradeCode(MUpgradeCode.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550324) { onMSponsorChangeCheck(MSponsorChangeCheck.fromSlice(body, NO_END_CHECK)); return; }
    else if (op == 0x5455020e) { onMSponsorSwitch(MSponsorSwitch.fromSlice(body, NO_END_CHECK)); }
    else {
        assert (op == 0 && len <= 32) throw ERR_INVALID_MSG;
    }
    returnSurplus();
    saveStorage();
}

fun onBouncedMessage(in: InMessageBounced) {
    loadStorage();
    var body = in.bouncedBody;
    body.skipBouncedPrefix();
    var op = 0;
    if (body.remainingBitsCount() >= 32) { op = body.loadUint(32); }
    if (op == 0x54550204) {
        body.loadUint(32);
        val payoutId = body.loadUint(32);
        val amount = body.loadCoins() as int;
        requireVault();
        val a = amount < gPayoutInFlight ? amount : gPayoutInFlight;
        gPayoutInFlight -= a;
        gPayoutDue += a;
        ev(EvPayoutFailed { userId: gId, payoutId: payoutId, amount: a });
        ev(EvPayoutQueued { userId: gId, payoutId: gNextPayoutId, amount: gPayoutDue, reason: PAY_Q_GAS });
        saveStorage();
        return;
    }
    if (op == 0x5455020d) {
        body.loadUint(32);
        val amount = body.loadCoins() as int;
        requireVault();
        gEcosystemOwed += amount;
        saveStorage();
        return;
    }
}

get fun info(): MemberInfo {
    loadStorage();
    return {
        id: gId, setup: gSetup, wallet: gWallet, sponsor: gSponsor, kind: gCold.kind,
        maxLevel: gMaxLevel, linked: gLinked, childIndex: gChildIndex, childCount: gChildCount,
        claimable: 0, payoutDue: gPayoutDue, payoutInFlight: gPayoutInFlight, buyback: gBuyback,
        ecosystemOwed: gEcosystemOwed, pendingTotal: gPendingTotal, pendingGas: 0, promoCount: gCold.promoCount,
        outboxSize: gOutTail - gOutHead, feeExempt: gCold.feeExempt
    };
}

get fun levelsView(): map<uint8, Cell<LevelState>> {
    loadStorage();
    var outMap: map<uint8, Cell<LevelState>> = [];
    var r = gLevels.findFirst();
    while (r.isFound) {
        outMap.set(r.getKey(), r.loadValue().toCell());
        r = gLevels.iterateNext(r);
    }
    return outMap;
}

get fun spillWaiting(): SeqView {
    loadStorage();
    coldOpen();
    val r = gCC.seqs.findFirst();
    var n = 0;
    var x = gCC.seqs.findFirst();
    while (x.isFound) { n += 1; x = gCC.seqs.iterateNext(x); }
    return { count: n, oldestAt: r.isFound ? r.loadValue().at : 0, nextSeq: gCC.seqNext };
}

get fun levelState(level: int): LevelState {
    loadStorage();
    return stateOf(level);
}

get fun child(idx: int): int? {
    loadStorage();
    val r = gChildren.get(idx);
    return r.isFound ? r.loadValue() as int : null;
}

get fun pendingHeadId(level: int): int? {
    loadStorage();
    val r = gPendHead.get(level);
    return r.isFound ? r.loadValue() as int : null;
}

get fun pending(pid: int): tuple? {
    loadStorage();
    val r = gPendings.get(pid);
    if (!r.isFound) { return null; }
    return r.loadValue().toTuple();
}

get fun outboxAt(i: int): tuple? {
    loadStorage();
    val r = gOutbox.get(i);
    if (!r.isFound) { return null; }
    return r.loadValue().toTuple();
}

get fun layerHoldHeadId(level: int): int? {
    loadStorage();
    val r = gLH.queue.get(level);
    return r.isFound ? r.loadValue().head as int : null;
}

get fun layerHold(id: int): tuple? {
    loadStorage();
    val r = gLH.holds.get(id);
    if (!r.isFound) { return null; }
    return r.loadValue().toTuple();
}

get fun codeInfo(): (int, int, int) {
    loadStorage();
    return (gCold.codeVersion, gCold.addrCodeHash, gCold.addrCodeDepth);
}

get fun sponsorInfo(): (int, int) {
    loadStorage();
    return (gCold.pendingSponsor, gCold.sponsorChangedAt);
}

get fun formerSponsorIndex(sponsorId: int): int? {
    loadStorage();
    coldOpen();
    val r = gCC.oldParents.get(sponsorId);
    return r.isFound ? r.loadValue() as int : null;
}

get fun hasLayerReceipt(activator: int, level: int): bool {
    loadStorage();
    coldOpen();
    val key = (activator << 8) | level;
    val g = blockchain.now() / REC_BUCKET;
    if (g == gCC.recGen) { return gCC.recCur.exists(key) || gCC.recPrev.exists(key); }
    if (g == gCC.recGen + 1) { return gCC.recCur.exists(key); }
    return false;
}

get fun freeAvailable(level: int): int {
    loadStorage();
    coldOpen();
    val r = gCC.freeAvail.get(level);
    return r.isFound ? r.loadValue() as int : 0;
}

get fun gasInfo(): (int, int) {
    loadStorage();
    return (gCold.gasHeld, gCold.flushGas);
}

get fun releaseVersion(): int {
    return 1404;
}
