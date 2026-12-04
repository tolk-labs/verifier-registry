// ============================================================================
//  TONSurge v14 (Tolk) — Member contract (one per member)
//
//  Phase 1: line-by-line port of contracts/member.tact (v13 mainnet). Function names match the Tact functions; the
//  order of every send / emit / storage write is the same as in Tact, so the action lists are identical.
//  Phase 2 (SPEC-v14 §2) changes, each marked "v14" below:
//    - Option B spillover targets (spillSpot);
//    - upline spillover climbing without the 24-hop limit (spill, onMTryUp); downline / crossline keep 24;
//    - Zone C layers start with the activator's own ring (onMStartLayers, onMLayerCrossStart);
//    - 24 h layer holds for inactive receivers, then the walk resumes (layerHere, addLayerHold, flushLayerHolds,
//      passOn and the MLayerPassUp / MLayerSeek* / MLayerCrossTry handlers).
//  Phase 3 (SPEC-v14 §3-§4) changes, each marked "v14 phase 3" below:
//    - company money (fallback) is booked by every member, ID 1 too, and FlushCompany sends it to the Company fund
//      through the Vault (VCompanyFlush); ID 1's own income is paid to ID 1's wallet like any member's;
//    - addresses of other members are derived from the hash of the code every member is deployed with (the
//      "address code", recorded at the first message), so a Member code upgrade (MUpgradeCode) never changes them;
//    - upline change (MUplineCheck loop check, MUplineSwitch, re-link through MAddChild / MChildLinked); walks of
//      a former sponsor that still reach my old place are answered as an empty place (formerIndex).
//  Phase 3b (owner, 3 Dec 2026 morning) removed the upline change; phase 3d restores it (see below).
//  Phase 3c (owner, 3 Dec 2026 afternoon), marked "v14 phase 3c":
//    - D-2 one layer share per member per activation: an expired 24 h layer hold moves on only to a member that did
//      not receive (or hold) a layer share of the same activation (layer receipts, see "layer receipts" below);
//    - D-6 downline / crossline spillover searches cover 24 levels (MAX_DEPTH 25; layer walks keep LAYER_DEPTH 24);
//    - D-9 paid and Genesis positions can no longer be burned (MBurnPosition removed; the v13 promo burn stays);
//    - D-7 the activation receipt no longer carries TON for fund transfers (the Vault only books the shares).
//  Phase 3d (owner's final decisions, 3 Dec 2026 afternoon), marked "v14 phase 3d":
//    - D-10 the upline change is back (phase 3 design, merged with 3c: oldParents in the cold cell, pendingUpline and
//      uplineChangedAt in ext2); an upline pass-on never crosses a sponsor link changed after its hold was created;
//    - Zone B layer walks count the activator: it takes its place in the referrer's downline order and is paid (or
//      held) like any member, also from its own activation (layer income only; spillover still skips the buyer).
//
//  Storage: Tact keeps all fields in one struct passed as `self`; here they are globals loaded once per
//  transaction (loadStorage) and written back once at the end of every successful handler (saveStorage),
//  which is exactly when Tact writes its storage. `payoutAcc` and `budget` were persisted by Tact but are
//  always set before use in every handler (see PHASE1-REPORT.md), so here they are transaction-local.
//  `claimable` is never written by v13 (always 0), so it is not stored; the getter returns 0 as Tact does.
// ============================================================================
tolk 1.5

import "common"
import "@stdlib/gas-payments"     // v14 phase 4a: the activation measures its own compute

// ---------------------------------------------------------------- storage (globals)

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
global gCompanyOwed: int
global gCold: MemberCold                 // v14: rarely used fields grouped (Tolk allows at most 31 globals)
global gCC: ColdCell                     // v14 phase 3c: the cold cell, parsed only when a handler needs it
global gLH: LayerHolds                   // v14: 24 h layer holds
global gPendings: map<uint32, Pending>
global gPendHead: map<uint8, uint32>
global gPendTail: map<uint8, uint32>
global gNextPid: int
global gPendingTotal: int
global gOutbox: map<uint32, OutMsg>
global gOutHead: int
global gOutTail: int

// transaction-local
global gPayoutAcc: int        // batch accumulator (same receive only)
global gBudget: int           // TON this transaction may still spend (set by openBudget)
global gBudgetOpen: bool      // v14 phase 4a: openBudget ran in this transaction (earmarks, surplus return)

struct MemberCold {
    kind: int
    feeExempt: bool
    promoCount: int
    // v14 phase 3
    addrCodeHash: int                    // hash and depth of the code members are deployed with (address derivation)
    addrCodeDepth: int
    codeVersion: int                     // Member code version applied by the Vault (0 = the deployed code)
    // v14 phase 3d (upline change)
    pendingUpline: int                   // the new sponsor that is adding me to its members (0 = none)
    uplineChangedAt: int                 // when my sponsor last changed (0 = never): guards the upline pass-on
    // v14 phase 4a (gas): TON kept in this contract for deferred work (24 h placements, 24 h layer holds, the company
    // flush); openBudget never spends it, the work that uses it releases it (unmark). flushGas = the company flush's part
    gasHeld: int
    flushGas: int
}

// v14 phase 3c: the cold cell (promo / free-level grants and the layer receipts). Most transactions never touch it:
// it is written back as it was loaded (no parsing, no new cell) unless a handler opened it (coldOpen).
struct ColdCell {
    raw: cell
    open: bool
    promoWait: map<uint8, uint32>
    freeAvail: map<uint8, uint8>
    recGen: int                     // REC_BUCKET period of recCur (recPrev = the period before)
    recCur: map<uint40, bool>       // layer receipts, key activator << 8 | level
    recPrev: map<uint40, bool>
    oldParents: map<uint32, uint32> // v14 phase 3d (upline change): former sponsor -> my index in its member list
}

// v14 phase 3c (D-2): a receipt lives between REC_BUCKET and 2 x REC_BUCKET; a pass-on later than its hold's deadline
// + PASS_LIMIT goes to the company, so every receipt a pass-on can meet still exists (see "layer receipts")
const REC_BUCKET = 2592000          // 30 days
const PASS_LIMIT = 1209600          // 14 days

// v14: how an expired layer hold continues its walk
const HOLD_UP = 1       // upline (Zone A, STRIKE, every Layer 1): the sponsor chain
const HOLD_DOWN = 2     // Zone B: the referrer's downline walk, after this member
const HOLD_CROSS = 3    // Zone C: the ring walk, after this member

// v14: one layer share held 24 h for this (inactive) member. pendingTotal includes the held shares.
struct LayerHold {
    level: uint8
    activator: uint32
    share: coins
    k: uint8              // layer number (1-8), kept as the credit tag
    deadline: uint32
    next: uint32          // next hold of the same level (FIFO), 0 = last
    mode: uint8           // HOLD_UP / HOLD_DOWN / HOLD_CROSS
    walkRoot: uint32      // HOLD_DOWN: the walk root (referrer) and this member's depth below it
    want: uint8           // HOLD_DOWN: the depth; HOLD_UP (phase 3c): uplines to pass (they hold layers k+1..8)
    refIdx: uint32        // HOLD_CROSS: the ring reference and the ring position AFTER this member
    side: uint8
    off: uint32
    ringUp: uint8
    gas: coins            // v14 phase 4a: TON kept for the pass-on message (earmarked when the hold was created)
}

struct LhQueue { head: uint32; tail: uint32 }

struct LayerHolds {
    holds: map<uint32, LayerHold>
    queue: map<uint8, LhQueue>      // per level: oldest / newest hold id
    nextId: int
}

// Layout (initialized, first bit 1):
//   root: 1 | id:uint32 setup:bool sponsor:uint32 kind:uint8 maxLevel:uint8 linked:bool childIndex:uint32
//         childCount:uint32 payoutDue:coins payoutInFlight:coins nextPayoutId:uint32 buyback:coins companyOwed:coins
//         outHead:uint32 outTail:uint32 levels:dict children:dict outbox:dict ^ext
//   ext:  vault:MsgAddress wallet:(Tact Address?) feeExempt:bool promoCount:uint8 nextPid:uint32 pendingTotal:coins
//         pendings:dict pendHead:dict pendTail:dict ^ext2
//   ext2: layerHolds:dict layerHoldQueue:dict nextLayerHold:uint32 (v14) addrCodeHash:uint256 addrCodeDepth:uint16
//         codeVersion:uint16 (v14 phase 3) pendingUpline:uint32 uplineChangedAt:uint32 (phase 3d)
//         gasHeld:coins flushGas:coins (phase 4a) ^cold (phase 3c)
//   cold: promoWait:dict freeAvail:dict recGen:uint32 recCur:dict recPrev:dict (phase 3c; read only when needed)
//         oldParents:dict (phase 3d)
// Uninitialized (as deployed, identical to Tact 1.6 lazy init): 0 | id:int257 vault:MsgAddress
fun loadStorage() {
    var s = contract.getData().beginParse();
    gPayoutAcc = 0;
    gBudget = 0;
    gBudgetOpen = false;
    if (!s.loadBool()) {
        // Tact init(id, vault): every other field takes its default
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
        gCompanyOwed = 0;
        // v14 phase 3: the code running the first message is the code this contract was deployed with
        val code = contract.getCode();
        gCold = {
            kind: 0, feeExempt: false, promoCount: 0,
            addrCodeHash: code.hash(), addrCodeDepth: code.depth(), codeVersion: 0, pendingUpline: 0, uplineChangedAt: 0,
            gasHeld: 0, flushGas: 0
        };
        gCC = { raw: beginCell().endCell(), open: true, promoWait: [], freeAvail: [], recGen: 0, recCur: [], recPrev: [], oldParents: [] };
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
    gCompanyOwed = s.loadCoins();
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
    val pendingUpline = e2.loadUint(32);
    val uplineChangedAt = e2.loadUint(32);
    val gasHeld = e2.loadCoins();                                   // v14 phase 4a
    val flushGas = e2.loadCoins();
    gCold = {
        kind: kind, feeExempt: feeExempt, promoCount: promoCount,
        addrCodeHash: codeHash, addrCodeDepth: codeDepth, codeVersion: codeVersion,
        pendingUpline: pendingUpline, uplineChangedAt: uplineChangedAt, gasHeld: gasHeld, flushGas: flushGas
    };
    gCC = { raw: e2.loadRef(), open: false, promoWait: [], freeAvail: [], recGen: 0, recCur: [], recPrev: [], oldParents: [] };
}

// v14 phase 3c: parse the cold cell (once per transaction, only in the handlers that need it)
fun coldOpen() {
    if (gCC.open) { return; }
    var c = gCC.raw.beginParse();
    gCC.promoWait = createMapFromLowLevelDict(c.loadDict());
    gCC.freeAvail = createMapFromLowLevelDict(c.loadDict());
    gCC.recGen = c.loadUint(32);
    gCC.recCur = createMapFromLowLevelDict(c.loadDict());
    gCC.recPrev = createMapFromLowLevelDict(c.loadDict());
    gCC.oldParents = createMapFromLowLevelDict(c.loadDict());     // v14 phase 3d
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
        .storeDict(gCC.oldParents.toLowLevelDict())                 // v14 phase 3d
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
        .storeUint(gCold.pendingUpline, 32)                         // v14 phase 3d
        .storeUint(gCold.uplineChangedAt, 32)
        .storeCoins(gCold.gasHeld)                                  // v14 phase 4a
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
        .storeCoins(gCompanyOwed)
        .storeUint(gOutHead, 32)
        .storeUint(gOutTail, 32)
        .storeDict(gLevels.toLowLevelDict())
        .storeDict(gChildren.toLowLevelDict())
        .storeDict(gOutbox.toLowLevelDict())
        .storeRef(e)
        .endCell();
    contract.setData(root);
}

// ---------------------------------------------------------------- pure helpers (member.tact)

fun levelType(level: int): int {
    if (level == 1 || level == 4 || level == 7 || level == 10 || level == 13) { return STRIKE; }
    return STORM;
}

fun layerBps(layer: int): int { return 100 + 25 * layer; }   // 1.25% .. 3.00% of 1700 bps

// share of the 17% layer amount for layer k (layer 8 takes the rounding remainder)
fun layerShare(total: int, k: int): int {
    if (k < 8) { return total * layerBps(k) / 1700; }
    return layerRest(total, 8);
}

// sum of the shares of layers k..8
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

// v14: the upline climb has no hop limit (it ends at ID 1); the message keeps counting hops up to 255 (uint8)
fun depthStep(depth: int): int { return depth < 255 ? depth + 1 : 255; }

// the 70% matrix amount of a level (P), computed exactly as in activateLevel
fun matrixOf(level: int): int {
    val v = levelPriceUsd(level);
    return v - v * 5 / 100 - v * 2 / 100 - v * 3 / 100 - v * 17 / 100 - v * 3 / 100;
}

// what spot 5 / 13 holds from one direct placement: P - 2 x 20% (the 60% with its rounding remainder)
fun hold60(level: int): int {
    val p = matrixOf(level);
    return p - 2 * (p * 20 / 100);
}

// ---------------------------------------------------------------- internals

// v14 phase 3: from the address code's hash, not this contract's current code: a Member code upgrade
// (MUpgradeCode) does not change any member address (phase 1 open issue 2)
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
    return gChildren.mustGet(idx, ERR_NULL);    // Tact `self.children.get(idx)!!`
}

// ======================================================== gas bank

// TON this transaction may spend: balance (incl. the incoming value) minus reserve and own gas.
// v14 pre-launch (review M1): every caller of openBudget() has authenticated its sender first (the Vault, a member at
// its derived address, a former sponsor). Such a message carries money (a placement, a piece, a credit, a layer share)
// and is not bounceable: if its handler ran out of gas (its gas limit = the message's value / gas price, e.g. after a
// gas price rise or with a long outbox to drain) the whole transaction would roll back and the amount would be lost.
// So the trusted handlers raise the gas limit to what this contract's balance allows (ACCEPT); the member pays its own
// compute from its bank, and room() keeps the measured compute and the event fees out of what may be sent.
// Messages anyone may send (keeper triggers) use openBudgetPublic(): no ACCEPT, the caller's TON limits the gas.
fun openBudget() {
    setGasLimitToMaximum();
    openBudgetPublic();
}

fun openBudgetPublic() {
    // v14 phase 4a: the TON earmarked for deferred work is not part of the budget
    val b = contract.getOriginalBalance() - RESERVE - SELF_GAS - gCold.gasHeld;
    gBudget = b > 0 ? b : 0;
    gBudgetOpen = true;
}

// v14 pre-launch (review M1): what this transaction may still send: the budget minus its own compute beyond the SELF_GAS
// openBudget already left out (measured so far + MEM_TAIL_GAS for the rest; GETGASFEE uses the current gas price)
fun room(): int {
    val own: int = calculateGasFee(BASECHAIN, getGasConsumedAtTheMoment() + MEM_TAIL_GAS) as int;
    val extra = own > SELF_GAS ? own - SELF_GAS : 0;
    return gBudget > extra ? gBudget - extra : 0;
}

// v14 pre-launch (review M1): every event's forward fee is paid in the action phase: it is taken from the budget
fun ev<T>(e: T) {
    if (gBudgetOpen) { gBudget = gBudget > EV_FEE ? gBudget - EV_FEE : 0; }
    emitEv(e);
}

// v14 phase 4a: keep up to `want` of this transaction's budget for later work (returns what was kept). The TON came
// with the message that created the work (a placement brings PLACE_VALUE, a layer walk MID / HEAVY), so the keeper's
// trigger for the later work only pays its own receive.
fun earmark(want: int): int {
    if (!gBudgetOpen || want <= 0) { return 0; }
    val g = min(want, gBudget);
    gBudget -= g;
    gCold.gasHeld += g;
    return g;
}

// v14 phase 4a: earmarked TON goes back to this transaction's budget (the deferred work runs now)
fun unmark(g: int) {
    if (g <= 0) { return; }
    val x = min(g, gCold.gasHeld);
    gCold.gasHeld -= x;
    if (gBudgetOpen) { gBudget += x; }
}

// v14 phase 4a: the free TON above BANK_CAP goes to the Vault's gas pool (from BANK_RETURN_MIN up). Waiting messages
// and a waiting payout are served first.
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

// send waiting outbox messages in order while this transaction's budget allows (at most `limit`)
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

// send to a member if this contract can pay for it, otherwise keep it in the outbox
fun out(id: int, body: cell, value: int) {
    // a waiting outbox goes first (order is kept)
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

// ======================================================== automatic wallet payout (matrix / layer / L2)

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
    val wallet = gWallet!;    // checked non-null above
    val amount = gPayoutDue;
    val pid = gNextPayoutId;
    gNextPayoutId = pid + 1;
    gPayoutDue = 0;
    gPayoutInFlight += amount;
    ev(EvPayoutSent { userId: gId, payoutId: pid, amount: amount, to: wallet });
    val body = bodyOf(VPayOut { userId: gId, payoutId: pid, amount: amount, to: wallet });
    // TS-VAULT-002: bounce = true: if the Vault cannot process it, the amount comes back to the payout queue.
    // v14 phase 4a: the payout takes PAYOUT_ATTACH (the Vault sends back what it did not use with VPayoutOk). v13 sent
    // the whole balance above the reserve (TS-VAULT-001), which left the contract empty until VPayoutOk returned, so
    // a message arriving in between had to wait for the keeper's Resume.
    gBudget -= PAYOUT_ATTACH + FWD;
    sendTact(gVault, PAYOUT_ATTACH, SendPayFwdFeesSeparately, true, body);
}

// ======================================================== credits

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
    if (reason == R_COMPANY) {
        gCompanyOwed += amount;           // v14 phase 3: ID 1 too (no v14 member sends R_COMPANY credits)
        markFlush();
    }
}

// company money is booked locally (no message) and sent to the Company fund later by FlushCompany.
// v14 phase 3 (SPEC §3): ID 1 books it too; v13 paid ID 1's share straight to ID 1's wallet (= the treasury)
fun toCompany(amount: int, kind: int, level: int, fromUser: int) {
    if (amount == 0) { return; }
    ev(EvCompany { userId: gId, amount: amount, kind: kind, level: level, fromUser: fromUser });
    gCompanyOwed += amount;
    markFlush();
}

// v14 phase 4a: the first company money since the last flush keeps the TON its flush will need
fun markFlush() {
    if (gCold.flushGas == 0) { gCold.flushGas = earmark(FLUSH_COMPANY_VALUE + FWD); }
}

// ======================================================== activation

// free levels become available (not active): the member activates them manually, paying the fee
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

// value = 0 for free levels: no money moves, no placement, no buyback
fun activateLevel(level: int, value: int, freeKind: int) {
    assert (level == gMaxLevel + 1) throw ERR_OUT_OF_ORDER;
    var st = stateOf(level);
    st.active = true;
    st.freeKind = freeKind;
    gLevels.set(level, st);
    gMaxLevel = level;

    // Rule 1: activating level N unfreezes level N-1
    if (level > 1) {
        var prev = stateOf(level - 1);
        if (prev.frozen) {
            prev.frozen = false;
            gLevels.set(level - 1, prev);
        }
    }
    ev(EvActivated { userId: gId, level: level, amount: value, freeKind: freeKind });

    // income held for me in the 24h queue can now land in my matrix
    if (level > 1) { flushPending(level - 1); }
    flushPending(level);
    // v14: layer shares held for me (24 h) are released now (or move on if their 24 h have passed)
    if (level > 1) { flushLayerHolds(level - 1, false); }
    flushLayerHolds(level, false);

    if (value == 0) {
        // a free level takes a spot in the upline matrix exactly like a paid one, with no money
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

    // 70 matrix / 5 buyback / 2 liquidity / 3 community / 17 layers / 3 L2 (5/2/3 are booked by the Vault)
    val buyback = value * 5 / 100;
    val layer = value * 17 / 100;
    val l2 = value * 3 / 100;
    val matrix = value - buyback - value * 2 / 100 - value * 3 / 100 - layer - l2;
    // Buyback pool (5%): 40% position owner, 60% direct upline/sponsor (locked entitlement; no DEX).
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

// ======================================================== placement (direct entry, 24h release, recycle re-entry)

fun place(level: int, activator: int, matrix: int, layer: int, l2: int, allowHold: bool, recycle: bool) {
    val spot = directSpot(level);           // a recycle takes the first available spot too (1 -> 13)
    if (spot > 0) {
        settle(level, spot, activator, matrix, layer, l2, recycle);
        return;
    }
    // Rule 2: the direct sponsor gets 24 hours to activate this level
    if (allowHold && gSetup) {
        addPending(level, activator, matrix, layer, l2, recycle);
        return;
    }
    climb(level, activator, matrix, layer, l2, recycle);
}

// pass a placement to my sponsor (no 24h window beyond the direct sponsor)
fun climb(level: int, activator: int, matrix: int, layer: int, l2: int, recycle: bool) {
    if (gSponsor == 0) {
        toCompany(matrix + layer + l2, C_PLACE, level, activator);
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

// first empty spot if this member can receive at this level, else 0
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

// (Tact `recycleSpot` is declared in member.tact but never called; it is not ported.)

// ======================================================== spot fill

fun fill(level: int, spot: int, amount: int, depth: int, fromUser: int, via: int) {
    var st = stateOf(level);
    assert (!isFilled(st.spots, spot)) throw ERR_SPOT_FILLED;
    st.spots = st.spots | bit(spot);
    gLevels.set(level, st);
    ev(EvPlaced { owner: gId, level: level, spot: spot, fromUser: fromUser, amount: amount, via: via });

    if (levelType(level) == STRIKE) {
        if (spot < 4) {
            creditSelf(amount, R_MATRIX, level, fromUser, spot);       // spots 1-3: 70% to holder
        } else {
            recycle(level, amount);                                    // spot 4: 70% recycles upward
        }
        return;
    }

    // ---- STORM (see member.tact for the full rule text)
    val holdSpot = spot == 5 || spot == 13;
    if (via != VIA_DIRECT) {
        // Recycle 120% rule: a recycle landing on spot 5 / 13 holds at most the normal 60%; the rest moves on as
        // one normal line-3 spillover in the spot's zone; nobody eligible -> Protocol Fallback.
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
        recycleIfFull(level);                 // the last free spot: the matrix recycles first, then the spills go on
        if (spot == 1) {
            spill(level, dir, G_SPOT1, amount - own, depth, fromUser);
        } else {
            val p20 = amount * 20 / 100;
            val p60 = amount - own - p20;     // the rounding remainder goes with the 60% (never left unassigned)
            spill(level, dir, G_LINE2, p20, depth, fromUser);
            spill(level, dir, G_LINE3, p60, depth, fromUser);
        }
        return;
    }
    val s = amount * 20 / 100;
    val rest = amount - 2 * s;                // 60% (and the rounding remainder)
    if (holdSpot) {
        st.heldRecycle += rest;
        if (st.heldRecycleStart == 0) { st.heldRecycleStart = blockchain.now(); }
        gLevels.set(level, st);
    } else {
        creditSelf(rest, R_MATRIX, level, fromUser, spot);
    }
    recycleIfFull(level);
    spill(level, dir, G_LINE2, s, depth, fromUser);
    spill(level, dir, G_LINE2, s, depth, fromUser);
}

// STORM recycles only when all 13 spots are filled (its held 120% re-enters the sponsor's matrix)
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
    // Rule 1: recycling the highest active level freezes it (except level 15 / root)
    if (gId != ROOT_ID && level == gMaxLevel && level < MAX_LEVEL) {
        st.frozen = true;
    }
    gLevels.set(level, st);
    ev(EvRecycle { userId: gId, level: level, cycle: st.cycles, frozen: st.frozen });
    payL2(level, l2);
    reenter(level, amount);
}

// Layer-2 held reward goes to this member's sponsor
fun payL2(level: int, amount: int) {
    if (amount == 0) { return; }
    if (gSponsor == 0) { toCompany(amount, C_L2, level, gId); return; }
    out(gSponsor, bodyOf(MCredit { fromId: gId, amount: amount, reason: R_L2, level: level, tag: 0, srcUser: gId }), LIGHT);
}

// recycle amount re-enters the sponsor's matrix (climbing, no 24h hold)
fun reenter(level: int, amount: int) {
    if (amount == 0) { return; }
    if (gSponsor == 0) { toCompany(amount, C_PLACE, level, gId); return; }
    out(gSponsor, bodyOf(MPlace {
        fromId: gId, level: level, activator: gId, matrixAmount: amount, layerAmount: 0, l2Amount: 0,
        bbSponsor: 0, allowHold: false, recycle: true
    }), PLACE_VALUE);
}

// ======================================================== spillover search

// skip: the buyer whose direct placement caused this spill (never receives it; 0 = none)
fun spill(level: int, dir: int, group: int, amount: int, depth: int, skip: int) {
    if (amount == 0) { return; }
    // v14 (SPEC §2): dust always goes to the company; the 24-level limit stays for downline / crossline only
    if (amount < DUST || (dir != DIR_UP && depth >= MAX_DEPTH)) { toCompany(amount, C_SPILL, level, gId); return; }
    if (dir == DIR_UP) {
        if (gSponsor == 0) { toCompany(amount, C_SPILL, level, gId); return; }
        out(gSponsor, bodyOf(MTryUp { fromId: gId, origin: gId, level: level, group: group, amount: amount, depth: depthStep(depth) }), SPILL_VALUE);
    } else if (dir == DIR_DOWN) {
        if (gChildCount == 0) { toCompany(amount, C_SPILL, level, gId); return; }
        out(childAt(0), bodyOf(MDeepTry {
            fromId: gId, origin: gId, level: level, group: group, amount: amount, depth: depth + 1,
            want: 1, at: 1, found: false, skip: skip
        }), SPILL_VALUE);
    } else {
        if (gSponsor == 0 || !gLinked) { toCompany(amount, C_SPILL, level, gId); return; }
        out(gSponsor, bodyOf(MCrossNext {
            fromId: gId, origin: gId, originIdx: gChildIndex, checked: 0,
            level: level, group: group, amount: amount, depth: depth + 1, ringUp: 0
        }), SPILL_VALUE);
    }
}

// crossline spill order: the nearest peers first, alternating right / left of the origin in its ring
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

// receive a spillover if my matching spot is free; returns true if filled here
fun tryFill(level: int, dir: int, group: int, amount: int, depth: int, origin: int): bool {
    val spot = spillSpot(level, dir, group);
    if (spot == 0) { return false; }
    fill(level, spot, amount, depth, origin, VIA_SPILL);
    return true;
}

fun spillSpot(level: int, dir: int, group: int): int {
    val s = gLevels.get(level);
    if (!s.isFound) { return 0; }
    val st = s.loadValue();
    if (!st.active || st.frozen) { return 0; }
    if (group == G_SPOT1) { return isFilled(st.spots, 1) ? 0 : 1; }
    if (group == G_LINE2) {
        // v14 Option B: a 20% piece lands only on the target zone's line-2 spot, never on spot 1:
        // upline search -> spot 3, downline search -> spot 2, crossline search -> spot 4
        val t = dir == DIR_UP ? 3 : (dir == DIR_DOWN ? 2 : 4);
        return isFilled(st.spots, t) ? 0 : t;
    }
    // v14 Option B: a 60% piece (or recycle overflow) lands only on the target zone's line-3 group:
    // upline search -> spots 8-10, downline search -> spots 5-7, crossline search -> spots 11-13
    val first = dir == DIR_UP ? 8 : (dir == DIR_DOWN ? 5 : 11);
    var spot = first;
    while (spot < first + 3) {
        if (!isFilled(st.spots, spot)) { return spot; }
        spot += 1;
    }
    return 0;
}

// my part of this pass is done: my sponsor continues with my next sibling (at = my depth)
fun deepBack(origin: int, level: int, group: int, amount: int, depth: int, want: int, at: int, found: bool, skip: int) {
    // v14 phase 3 (kept in 3b, needed again since 3d): only a walk that straddled an upline change can climb past its
    // origin to ID 1; the piece then ends at the company instead of a message to a non-existent member
    // v14 pre-launch (review L2): `at` is a uint8 depth below the origin; at == 0 here means the walk climbed past its
    // origin (an upline change mid-walk): at - 1 would not fit and the message (and its piece) would be lost
    if (gSponsor == 0 || at == 0) { toCompany(amount, C_SPILL, level, origin); return; }
    out(gSponsor, bodyOf(MDeepBack {
        fromId: gId, origin: origin, level: level, group: group, amount: amount, depth: depth,
        want: want, at: at - 1, found: found, nextIdx: gChildIndex + 1, skip: skip
    }), SPILL_VALUE);
}

fun crossRingExhausted(msg: MCrossNext) {
    if (!spillable(msg.amount, msg.depth + 1)) {
        toCompany(msg.amount, C_SPILL, msg.level, msg.origin);
        sealAutoPayout();
        return;
    }
    if (gSponsor == 0 || !gLinked) {
        toCompany(msg.amount, C_SPILL, msg.level, msg.origin);
        sealAutoPayout();
        return;
    }
    out(gSponsor, bodyOf(MCrossNext {
        fromId: gId, origin: msg.origin, originIdx: gChildIndex, checked: 0,
        level: msg.level, group: msg.group, amount: msg.amount, depth: msg.depth + 1, ringUp: msg.ringUp + 1
    }), SPILL_VALUE);
    sealAutoPayout();
}

// ======================================================== 8-layer income

fun layerBack(msg: MLayerDeep, k: int, found: bool) {
    if (gSponsor == 0 || msg.at == 0) { toCompany(layerRest(msg.amount, k), C_LAYER, msg.level, msg.activator); return; }   // v14 phase 3 / 3d; pre-launch L2 (see deepBack)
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
    // v14 pre-launch (review L2): ringUp is a uint8 with no other limit on this climb: at the cap the rest goes to the company
    if (gSponsor == 0 || !gLinked || msg.ringUp >= RING_UP_MAX) {
        toCompany(layerRest(msg.amount, msg.k), C_LAYER, msg.level, msg.activator);
        sealAutoPayout();
        return;
    }
    out(gSponsor, bodyOf(MLayerCrossAlt {
        fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: msg.k,
        refIdx: gChildIndex, side: 0, off: 1, ringUp: msg.ringUp + 1
    }), MID);
    sealAutoPayout();
}

// v14: where an expired layer hold continues (see LayerHold)
struct HoldCont {
    mode: int
    walkRoot: int
    want: int
    refIdx: int
    side: int
    off: int
    ringUp: int
}

// skip (phase 3c, D-2): members of the sponsor chain above the held one that took layers k+1..8 of the same walk
fun contUp(skip: int): HoldCont {
    return { mode: HOLD_UP, walkRoot: 0, want: skip, refIdx: 0, side: 0, off: 0, ringUp: 0 };
}
fun contDown(walkRoot: int, want: int): HoldCont {
    return { mode: HOLD_DOWN, walkRoot: walkRoot, want: want, refIdx: 0, side: 0, off: 0, ringUp: 0 };
}
fun contCross(refIdx: int, side: int, off: int, ringUp: int): HoldCont {
    return { mode: HOLD_CROSS, walkRoot: 0, want: 0, refIdx: refIdx, side: side, off: off, ringUp: ringUp };
}

// paid only if this member has the level active and not frozen (ASSUMPTION A4)
// v14 (SPEC §2, QA D1): an inactive receiver no longer sends the share to the company: it is held 24 h for this
// member and level (released if the member can receive in time), then it moves on in the same direction
fun layerHere(activator: int, level: int, share: int, k: int, c: HoldCont) {
    // v14 phase 3c (D-2): every receiver of a downline / crossline walk (paid or held) keeps a receipt of this
    // activation, so an expired hold of the same activation that moves on passes it by. Upline walks need none: the
    // chain cannot change, so a pass-on simply skips the members that took layers k+1..8 (HoldCont.want).
    if (c.mode != HOLD_UP) { addReceipt(activator, level); }
    if (isEligible(level)) {
        creditSelf(share, R_LAYER, level, activator, k);
    } else {
        addLayerHold(level, activator, share, k, c);
    }
}

// v14: 24 h layer hold, same pattern as the placement hold (addPending): FIFO per level, counted in pendingTotal
fun addLayerHold(level: int, activator: int, share: int, k: int, c: HoldCont) {
    if (share == 0) { return; }
    val id = gLH.nextId;
    gLH.nextId = id + 1;
    val deadline = blockchain.now() + HOLD_WINDOW;
    gLH.holds.set(id, {
        level: level, activator: activator, share: share, k: k, deadline: deadline, next: 0,
        mode: c.mode, walkRoot: c.walkRoot, want: c.want, refIdx: c.refIdx, side: c.side, off: c.off, ringUp: c.ringUp,
        gas: earmark(MID)                              // v14 phase 4a: the pass-on message, if it expires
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

// v14: releases the layer holds of a level that are due (at most MAX_FLUSH per transaction, oldest first):
// to me if I can receive now and the 24 h have not passed; onward in the same direction once they have passed
// (or at once when `forceExpire`, i.e. the level was burned)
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
        unmark(e.gas);                                 // v14 phase 4a
        ev(EvLayerHoldResolved { holdId: id, target: gId, level: level, released: !expired });
        if (!expired) {
            creditSelf(e.share, R_LAYER, level, e.activator, e.k);
        } else if (passExpired(e.deadline)) {
            // v14 phase 3c: resolved more than PASS_LIMIT after its 24 h (keeper failure): the receipts that would
            // prove who was already paid may be gone, so the share goes to the company instead of a possible double
            toCompany(e.share, C_LAYER, level, e.activator);
        } else {
            passOnLayer(e);
        }
        i += 1;
    }
}

// v14: an expired layer hold moves on to the next eligible member in the same direction, one share, no new hold.
// v14 phase 3c (D-2): only to a member that has not received (or held) a layer share of the same activation.
fun passOnLayer(e: LayerHold) {
    if (e.mode == HOLD_DOWN) {
        // the referrer's downline walk resumes after me: my sponsor continues with my next sibling (my level of
        // the walk had members: found = true)
        out(gSponsor, bodyOf(MLayerSeekBack {
            fromId: gId, activator: e.activator, level: e.level, share: e.share, k: e.k,
            want: e.want, at: e.want - 1, found: true, walkRoot: e.walkRoot, nextIdx: gChildIndex + 1, deadline: e.deadline
        }), MID);
        return;
    }
    if (e.mode == HOLD_CROSS) {
        // the ring walk resumes after me, in my sponsor's ring
        out(gSponsor, bodyOf(MLayerSeekCross {
            fromId: gId, activator: e.activator, level: e.level, share: e.share, k: e.k,
            refIdx: e.refIdx, side: e.side, off: e.off, ringUp: e.ringUp, deadline: e.deadline
        }), MID);
        return;
    }
    // upline: the next eligible member of my sponsor chain above the walk's own receivers (ID 1 at the latest)
    if (gSponsor == 0) { toCompany(e.share, C_LAYER, e.level, e.activator); return; }
    out(gSponsor, bodyOf(MLayerPassUp {
        fromId: gId, activator: e.activator, level: e.level, share: e.share, k: e.k, skip: e.want, deadline: e.deadline
    }), MID);
}

// ---- v14 phase 3c (D-2): layer receipts
//
// "One layer per member, no double payment in one activation". A layer walk is identified by (activator, level):
// a member activates each level once (a paid level cannot be burned, and a burned promo level had no layer walk:
// free levels carry no money), and recycles re-enter without layers. Rules, proven per direction:
//   - upline (Zone A, STRIKE, Spot 1): uplines 1..8 of the activator take layers 1..8 (paid or held); the chain never
//     changes, so a hold at upline k moves on past exactly 8 - k members (MLayerPassUp.skip);
//   - Layer 1 of Zones B / C (the referrer, held): its uplines are never part of the downline / ring walk (skip 0);
//   - downline / crossline (Zones B / C): the BFS order and the rings can change when members join, so every walk
//     receiver (paid or held) records a receipt here, and a pass-on candidate with a receipt is passed by;
//   - every pass-on receiver records a receipt too, so two expired holds of one walk never pay the same member.
// Receipts are kept in two REC_BUCKET periods (current and previous): one lives at least REC_BUCKET (30 days). A
// pass-on is refused (company) once its hold is PASS_LIMIT (14 days) past its 24 h, so a receipt is always still
// there when a pass-on of the same walk checks it, as long as a layer walk itself finishes within 15 days (it runs in
// seconds; a member out of TON defers it until the keeper's Resume, which runs every minute).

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

// v14: one step of the crossline seek (single share) in my ring, from ring position (side, off); skips the
// reference itself (never reached for a valid position, kept like the v13 walk)
fun seekCrossStep(activator: int, level: int, share: int, k: int, refIdx: int, side0: int, off0: int, ringUp: int, deadline: int) {
    val n = gChildCount;
    var side = side0;
    var off = off0;
    while (true) {
        if (n <= 1 || (off - 1) * 2 + side >= n - 1) {
            // my ring is exhausted: the upline's ring (my sponsor's members around me)
            if (gSponsor == 0 || !gLinked || ringUp >= RING_UP_MAX) {   // v14 pre-launch (review L2): uint8 cap
                toCompany(share, C_LAYER, level, activator);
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

// ======================================================== v14 phase 3 / 3d: upline change and Member code upgrade

// my index in the member list of a former sponsor (a walk of that sponsor reached my old place there). Throws
// ERR_AUTH, like the v13 check, if `fromId` was never my sponsor or the message is not from its contract.
fun formerIndex(fromId: int): int {
    coldOpen();
    val r = gCC.oldParents.get(fromId);
    assert (r.isFound && sliceEq(senderAddr(), memberAddr(fromId))) throw ERR_AUTH;
    return r.loadValue();
}

// I left that sponsor's team (upline change): my old place in its list answers like a place with no free spot and
// no members, so the walk goes on in that sponsor's tree without me and my team. Nothing is credited or held here,
// and no layer receipt is written (the place is empty).
fun detachedDeepTry(msg: MDeepTry) {
    val idx = formerIndex(msg.fromId);
    openBudget();
    if (msg.at == 0) { toCompany(msg.amount, C_SPILL, msg.level, msg.origin); return; }   // pre-launch L2 (uint8)
    out(msg.fromId, bodyOf(MDeepBack {
        fromId: gId, origin: msg.origin, level: msg.level, group: msg.group, amount: msg.amount, depth: msg.depth,
        want: msg.want, at: msg.at - 1, found: msg.found, nextIdx: idx + 1, skip: msg.skip
    }), SPILL_VALUE);
}

fun detachedTryCross(msg: MTryCross) {
    formerIndex(msg.fromId);
    openBudget();
    out(msg.fromId, bodyOf(MCrossNext {
        fromId: gId, origin: msg.origin, originIdx: msg.originIdx, checked: msg.checked + 1,
        level: msg.level, group: msg.group, amount: msg.amount, depth: msg.depth, ringUp: msg.ringUp
    }), SPILL_VALUE);
}

fun detachedLayerDeep(msg: MLayerDeep) {
    val idx = formerIndex(msg.fromId);
    openBudget();
    if (msg.at == 0) { toCompany(layerRest(msg.amount, msg.k), C_LAYER, msg.level, msg.activator); return; }   // pre-launch L2
    out(msg.fromId, bodyOf(MLayerDeepBack {
        fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: msg.k,
        want: msg.want, at: msg.at - 1, found: msg.found, walkRoot: msg.walkRoot, nextIdx: idx + 1
    }), MID);
}

// a ring share for my old place: the former sponsor gives it to the next member of its ring (single share), as a
// phase 3c seek (deadline now). This seek runs while the ring walk itself is still going, and messages from
// different senders have no fixed order, so a ring member may see this seek before the walk's own credit for it:
// D-2 holds because every ring receiver checks the receipt first, the walk's credit too (onMLayerCrossCredit).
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
    if (msg.at == 0) { toCompany(msg.share, C_LAYER, msg.level, msg.activator); return; }   // pre-launch L2 (uint8)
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

// loop check (the Vault starts it at the proposed new upline): walk up the sponsor chain; reaching the member that
// moves means the new upline is in its own team (or is the member itself). Reads only; the router saves nothing.
fun onMUplineCheck(msg: MUplineCheck) {
    if (msg.fromId == 0) { requireVault(); } else { requireMember(msg.fromId); }
    var refuse = -1;
    if (!gSetup) { refuse = REFUSE_NOT_MEMBER; }          // only possible at the first hop (a sponsor chain is set up)
    else if (gId == msg.subject) { refuse = REFUSE_LOOP; }
    else if (gSponsor == 0) { refuse = 0; }               // ID 1 reached: no loop
    if (refuse >= 0) {
        sendTact(gVault, 0, SendRemainingValue, false, bodyOf(VUplineChecked {
            fromId: gId, subject: msg.subject, newSponsor: msg.newSponsor, refuse: refuse, hops: msg.hops + 1
        }));
        return;
    }
    sendTact(memberAddr(gSponsor), 0, SendRemainingValue, false, bodyOf(MUplineCheck {
        fromId: gId, subject: msg.subject, newSponsor: msg.newSponsor, hops: msg.hops + 1
    }));
}

fun switchUpline(newSponsor: int, idx: int) {
    val old = gSponsor;
    coldOpen();
    gCC.oldParents.set(old, gChildIndex);    // my old place stays in the former sponsor's list (see formerIndex)
    gSponsor = newSponsor;
    gChildIndex = idx;
    gLinked = true;
    gCold.uplineChangedAt = blockchain.now();    // v14 phase 3d: see onMLayerPassUp
    ev(EvUplineChanged { userId: gId, oldSponsor: old, newSponsor: newSponsor, childIndex: idx });
}

// the Vault applies an upline change (48 h passed, loop check passed). My matrix, my team and all past placements
// and payments stay; future placements, layers and spillovers go through the new upline.
fun onMUplineSwitch(msg: MUplineSwitch) {
    requireVault();
    assert (gSetup && gId != ROOT_ID && gLinked && msg.newSponsor != 0 && msg.newSponsor != gId
        && msg.newSponsor != gSponsor) throw ERR_BAD_UPLINE;
    openBudget();
    gPayoutAcc = 0;
    // layer shares held for me move on first, in the tree they came from (my current sponsor's)
    var l = 1;
    while (l <= MAX_LEVEL) { flushLayerHolds(l, true); l += 1; }
    assert (gLH.queue.isEmpty()) throw ERR_HOLDS_LEFT;      // more than MAX_FLUSH at one level: execute again
    sealAutoPayout();
    coldOpen();
    val former = gCC.oldParents.get(msg.newSponsor);
    if (former.isFound) {
        // back to a former sponsor: my old place in its list is mine again (never a second place)
        val idx = former.loadValue();
        switchUpline(msg.newSponsor, idx);
        gCC.oldParents.delete(msg.newSponsor);
        assert (room() >= LIGHT + FWD) throw ERR_ATTACH_01;
        gBudget -= LIGHT + FWD;
        sendTact(gVault, LIGHT, SendPayFwdFeesSeparately, false, bodyOf(VUplineDone { userId: gId, newSponsor: msg.newSponsor }));
        return;
    }
    // the new sponsor adds me to its members and answers with my index (MChildLinked): the switch happens then,
    // before any walk of the new sponsor can reach me (messages between two contracts keep their order)
    gCold.pendingUpline = msg.newSponsor;
    out(msg.newSponsor, bodyOf(MAddChild { childId: gId }), LIGHT);
}


// the Vault applies the current Member code (48 h timelock passed in the Vault); takes effect after this message
fun onMUpgradeCode(msg: MUpgradeCode) {
    requireVault();
    assert (gSetup && msg.version > gCold.codeVersion) throw ERR_BAD_UPGRADE;
    gCold.codeVersion = msg.version;
    contract.setCodePostponed(msg.code);
    ev(EvMemberCodeUpdated { userId: gId, version: msg.version, codeHash: msg.code.hash() });
}

// ======================================================== 24h queue (Rule 2)

fun addPending(level: int, activator: int, matrix: int, layer: int, l2: int, recycle: bool) {
    val id = gNextPid;
    gNextPid = id + 1;
    val deadline = blockchain.now() + HOLD_WINDOW;
    gPendings.set(id, {
        level: level, activator: activator, matrixAmount: matrix, layerAmount: layer, l2Amount: l2,
        recycle: recycle, deadline: deadline, next: 0, gas: earmark(PLACE_VALUE)      // v14 phase 4a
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

// releases entries that are due: into my matrix if I can receive now, upward if the 24h passed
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
        unmark(p.gas);                                 // v14 phase 4a: its kept TON pays its placement / climb
        ev(EvPendingResolved { pendingId: id, target: gId, level: level, received: !expired });
        if (!expired) {
            place(level, p.activator, p.matrixAmount, p.layerAmount, p.l2Amount, false, p.recycle);
            eligible = isEligible(level);   // a recycle may have frozen the level
        } else {
            climb(level, p.activator, p.matrixAmount, p.layerAmount, p.l2Amount, p.recycle);
        }
        i += 1;
    }
}

// ======================================================== receivers

// v14 pre-launch (review M1): an authenticated sender (the Vault, a member at its derived address) -> the handler may use
// the gas this contract's balance allows (ACCEPT): its message is not bounceable and may carry money or a confirmation
// (VPayoutOk, MRestore, credits) that must not be lost when the message's own value buys too little gas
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
        // deploys the sponsor's contract if it does not exist yet (Genesis may pick a later ID)
        val code = contract.getCode();
        assert (code.hash() == gCold.addrCodeHash) throw ERR_CODE_MISMATCH;   // v14 phase 3 (MUpgradeCode needs setup)
        val data = memberInitData(msg.sponsor, gVault);
        val h = StateInit.calcHashCodeData(code, data);
        sendTactDeploy(address.fromWorkchainAndHash(0, h) as slice, LIGHT, SendPayFwdFeesSeparately, false,
            code, data, bodyOf(MAddChild { childId: gId }));
    }
    if (msg.kind == KIND_FOUNDER) {
        // founder (ID 2): all 15 levels opened here, at import (free, each takes its spot like a paid one)
        openBudget();
        gBudget = gBudget > LIGHT + FWD ? gBudget - LIGHT - FWD : 0;   // the MAddChild above
        var l = 1;
        while (l <= MAX_LEVEL) {
            activateLevel(l, 0, FREE_GENESIS);
            l += 1;
        }
    }
}

// v14 phase 4b (migration import): the copied levels, free grants and member list of a v13 member. No money and no
// placement: every spot is set as v13 has it; amounts v13 still holds stay in v13 (v14 holds nothing for them).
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

// phase 4b, step 1: the identity of a v13 member (set up, not linked, no progress yet)
fun onMImportSetup(msg: MImportSetup) {
    requireVault();
    assert (!gSetup) throw ERR_ALREADY_SET_UP;
    gSetup = true;
    gWallet = msg.wallet;
    gSponsor = msg.sponsor;
    gCold.kind = msg.kind;
    ev(EvRegistered { userId: gId, sponsor: msg.sponsor, kind: msg.kind });
}

// phase 4b, step 2 (owner only, through the Vault): the member's place in its sponsor's list, its own member list and
// its levels / grants as v13 has them; once. ID 1 (set up since the Vault's deployment, all 15 levels active, nothing
// filled) takes only its progress.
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
            // the sponsor ID was never registered in v13: link the v13 way (its contract is deployed, uninitialized,
            // with me as its member); my index arrives with MChildLinked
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
    if (gCold.pendingUpline != 0 && msg.fromId == gCold.pendingUpline) {
        // v14 phase 3 / 3d (upline change): my new sponsor added me to its members at `idx`: I switch now
        assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
        gCold.pendingUpline = 0;
        switchUpline(msg.fromId, msg.idx);
        sendTact(gVault, 0, SendRemainingValue, false, bodyOf(VUplineDone { userId: gId, newSponsor: msg.fromId }));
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
        // the fee ($0.50 per level, computed by the Vault for the whole range) is paid by everyone
        ok = sliceEq(msg.payer as slice, gWallet! as slice) && msg.fromLevel == gMaxLevel + 1 && msg.fromLevel >= 1
            && msg.toLevel <= MAX_LEVEL && msg.fromLevel <= msg.toLevel && gSponsor != 0
            && (msg.publicOpen || gCold.kind == KIND_GENESIS || gCold.kind == KIND_FOUNDER)
            && msg.extra >= msg.fee;
    }
    if (ok && msg.free) {
        // free activation: every level of the range must have been granted
        var l = msg.fromLevel as int;
        while (l <= msg.toLevel) {
            if (!gCC.freeAvail.exists(l)) { ok = false; }
            l += 1;
        }
    }
    val charged = ok ? msg.fee as int : 0;
    // the receipt always goes out first; TON for a refund goes with it (TS-VAULT-001, v13)
    var resultValue = (!ok || msg.extra > charged) ? RESULT_VALUE + REFUND_GAS : RESULT_VALUE;
    if (ok) {
        // v14 phase 3c (D-7): the Vault only books the fund shares and emits its events (v13: + TREASURY_GAS for the
        // treasury transfer; phase 3: + TREASURY_GAS + 3 x FUND_GAS for four fund transfers)
        resultValue += BOOK_VALUE;
    }
    sendTact(gVault, resultValue, SendPayFwdFeesSeparately, false,
        bodyOf(VActivateResult { payId: msg.payId, userId: gId, ok: ok, fee: charged }));
    gBudget = gBudget > resultValue + FWD ? gBudget - resultValue - FWD : 0;
    if (!ok) { activationGas(msg.payId, msg.payer, received, budgetStart); return; }
    var lvl = msg.fromLevel as int;
    while (lvl <= msg.toLevel) {
        val fk = gCC.freeAvail.get(lvl);
        gCC.freeAvail.delete(lvl);                 // a paid activation also uses up a grant for that level
        if (msg.free) {
            assert (fk.isFound) throw ERR_NULL;   // Tact `fk!!`
            activateLevel(lvl, 0, fk.loadValue());
        } else {
            activateLevel(lvl, levelPriceUsd(lvl), FREE_NONE);
        }
        lvl += 1;
    }
    activationGas(msg.payId, msg.payer, received, budgetStart);
}

// v14 phase 4a (gas): what the activation brought (received from the Vault), what it sent into the flow or kept for
// deferred work (forwarded = the budget it used), and what goes back to the member's wallet: received - forwarded - its
// own compute - ACT_KEEP, from ACT_RETURN_MIN up (the return message costs about 0.0006 TON). Only this activation's
// TON is returned, never TON this contract held before.
fun activationGas(payId: int, payer: any_address, received: int, budgetStart: int) {
    val forwarded = budgetStart > gBudget ? budgetStart - gBudget : 0;
    // this transaction's own compute (measured so far + the rest of it); the budget already left SELF_GAS for it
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

// upline: nearest matching spot, then sponsor chain (MAX_DEPTH budget per hop)
fun onMTryUp(msg: MTryUp) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    if (tryFill(msg.level, DIR_UP, msg.group, msg.amount, msg.depth, msg.origin)) { sealAutoPayout(); return; }
    if (gSponsor == 0) { toCompany(msg.amount, C_SPILL, msg.level, msg.origin); sealAutoPayout(); return; }
    // v14 (SPEC §2): no hop limit on the upline climb, it continues up to ID 1 (dust was already sent to the company)
    if (msg.amount < DUST) {
        toCompany(msg.amount, C_SPILL, msg.level, msg.origin);
        sealAutoPayout();
        return;
    }
    out(gSponsor, bodyOf(MTryUp {
        fromId: gId, origin: msg.origin, level: msg.level, group: msg.group, amount: msg.amount, depth: depthStep(msg.depth)
    }), SPILL_VALUE);
    sealAutoPayout();
}

// downline: BFS through the whole downline (iterative deepening, see member.tact)
fun onMDeepTry(msg: MDeepTry) {
    if (msg.fromId != gSponsor) { detachedDeepTry(msg); return; }   // v14 phase 3 / 3d: a walk of a former sponsor
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    if (msg.at == msg.want) {
        // the buyer itself is skipped (it still counts as a member at this depth, so the search goes deeper)
        if (gId != msg.skip && tryFill(msg.level, DIR_DOWN, msg.group, msg.amount, msg.depth, msg.origin)) { sealAutoPayout(); return; }
        deepBack(msg.origin, msg.level, msg.group, msg.amount, msg.depth, msg.want, msg.at, true, msg.skip);
    } else if (gChildCount > 0) {
        out(childAt(0), bodyOf(MDeepTry {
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
        out(childAt(msg.nextIdx), bodyOf(MDeepTry {
            fromId: gId, origin: msg.origin, level: msg.level, group: msg.group, amount: msg.amount, depth: msg.depth,
            want: msg.want, at: msg.at + 1, found: msg.found, skip: msg.skip
        }), SPILL_VALUE);
    } else if (gId == msg.origin) {
        // one level searched: go one level deeper while that level had members, else the downline is exhausted
        if (msg.found && spillable(msg.amount, msg.depth + 1)) {
            out(childAt(0), bodyOf(MDeepTry {
                fromId: gId, origin: msg.origin, level: msg.level, group: msg.group, amount: msg.amount,
                depth: msg.depth + 1, want: msg.want + 1, at: 1, found: false, skip: msg.skip
            }), SPILL_VALUE);
        } else {
            toCompany(msg.amount, C_SPILL, msg.level, msg.origin);
        }
    } else {
        deepBack(msg.origin, msg.level, msg.group, msg.amount, msg.depth, msg.want, msg.at, msg.found, msg.skip);
    }
    sealAutoPayout();
}

// crossline: nearest ring (right/left), then upline crossline rings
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
        out(gId, bodyOf(next), SPILL_VALUE);
        return;
    }
    val cand = childAt(candIdx);
    out(cand, bodyOf(MTryCross {
        fromId: gId, origin: msg.origin, originIdx: msg.originIdx, checked: msg.checked,
        level: msg.level, group: msg.group, amount: msg.amount, depth: msg.depth, ringUp: msg.ringUp
    }), SPILL_VALUE);
}

fun onMTryCross(msg: MTryCross) {
    if (msg.fromId != gSponsor) { detachedTryCross(msg); return; }   // v14 phase 3 / 3d: a walk of a former sponsor
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    if (tryFill(msg.level, DIR_CROSS, msg.group, msg.amount, msg.depth, msg.origin)) { sealAutoPayout(); return; }
    out(gSponsor, bodyOf(MCrossNext {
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
        if (gSponsor == 0) { toCompany(msg.amount, C_LAYER, msg.level, act); flushAutoPayout(); return; }
        out(gSponsor, bodyOf(MLayerUp { fromId: gId, activator: act, level: msg.level, amount: msg.amount, k: 1 }), MID);
    } else if (msg.dir == DIR_DOWN) {
        if (gSponsor == 0) { toCompany(msg.amount, C_LAYER, msg.level, act); flushAutoPayout(); return; }
        out(gSponsor, bodyOf(MLayerBeginDown { fromId: gId, activator: act, level: msg.level, amount: msg.amount }), MID);
    } else {
        if (gSponsor == 0 || !gLinked) { toCompany(msg.amount, C_LAYER, msg.level, act); flushAutoPayout(); return; }
        // v14 (QA spec LC1-LC3): the referrer walks its own members' ring around me first, so it needs my index
        out(gSponsor, bodyOf(MLayerCrossStart { fromId: gId, activator: act, level: msg.level, amount: msg.amount, activatorIdx: gChildIndex }), HEAVY);
    }
}

// STRIKE and STORM Zone A: k-th upline
fun onMLayerUp(msg: MLayerUp) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    layerHere(msg.activator, msg.level, layerShare(msg.amount, msg.k), msg.k, contUp(8 - msg.k));
    if (msg.k == 8) { flushAutoPayout(); return; }
    if (gSponsor == 0) { toCompany(layerRest(msg.amount, msg.k + 1), C_LAYER, msg.level, msg.activator); flushAutoPayout(); return; }
    var next = msg;
    next.fromId = gId;
    next.k = msg.k + 1;
    out(gSponsor, bodyOf(next), MID);
    sealAutoPayout();
}

// STORM Zone B: L1 referrer, then L2-L8 to the referrer's downline in BFS order
fun onMLayerBeginDown(msg: MLayerBeginDown) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    layerHere(msg.activator, msg.level, layerShare(msg.amount, 1), 1, contUp(0));    // Layer 1: the referrer (upline)
    if (gChildCount == 0) {
        toCompany(layerRest(msg.amount, 2), C_LAYER, msg.level, msg.activator);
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
    if (msg.fromId != gSponsor) { detachedLayerDeep(msg); return; }   // v14 phase 3 / 3d: a walk of a former sponsor
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    var k = msg.k as int;
    if (msg.at == msg.want) {
        // v14 phase 3d (owner, 3 Dec: Zone B activator rule): the activator takes its place in the referrer's downline
        // order like any member and is paid (or held) from its own activation too (v13 - phase 3c: it was skipped).
        // Layer income only: the downline spillover search still skips the buyer (onMDeepTry).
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
            toCompany(layerRest(msg.amount, msg.k), C_LAYER, msg.level, msg.activator);
            flushAutoPayout();
            return;
        }
    } else if (gSponsor == 0 || msg.at == 0) {
        toCompany(layerRest(msg.amount, msg.k), C_LAYER, msg.level, msg.activator);   // v14 phase 3 / 3d; pre-launch L2 (see deepBack)
    } else {
        out(gSponsor, bodyOf(MLayerDeepBack {
            fromId: gId, activator: msg.activator, level: msg.level, amount: msg.amount, k: msg.k,
            want: msg.want, at: msg.at - 1, found: msg.found, walkRoot: msg.walkRoot, nextIdx: gChildIndex + 1
        }), MID);
    }
    sealAutoPayout();
}

// STORM Zone C: L1 referrer, L2-L8 alternating right/left crossline peers
// v14 (QA spec LC1-LC3, guide p.12): the first ring is the activator's own siblings (my members, around the
// activator), then my ring (my sponsor's members around me), then higher rings. v13 started at my ring.
fun onMLayerCrossStart(msg: MLayerCrossStart) {
    requireMember(msg.fromId);
    // the sender is the activator itself and it must be my member at the index it reports
    val c = gChildren.get(msg.activatorIdx);
    assert (msg.fromId == msg.activator && c.isFound && c.loadValue() == msg.fromId) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    layerHere(msg.activator, msg.level, layerShare(msg.amount, 1), 1, contUp(0));    // Layer 1: the referrer (upline)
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
    // step t = 0,1,2,.. visits +1,-1,+2,-2,..: after n-1 steps every peer was paid once, so the ring is exhausted
    if ((msg.off - 1) * 2 + msg.side >= n - 1) { layerCrossRingExhausted(msg); return; }
    val candIdx = layerCrossPick(msg.refIdx, n, msg.side, msg.off);
    if (candIdx == msg.refIdx) {
        layerCrossAdvance(msg, msg.off + 1);
        return;
    }
    val share = layerShare(msg.amount, msg.k);
    val nextSide = msg.side == 0 ? 1 : 0;
    val nextOff = msg.side == 0 ? msg.off as int : msg.off + 1;
    // v14: the credit carries the ring position after this member (to resume from here if its hold expires)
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
    if (msg.fromId != gSponsor) { detachedLayerCrossCredit(msg); return; }   // v14 phase 3 / 3d: a walk of a former sponsor
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    // v14 phase 3d (D-2 with the upline change): a seek of the same activation (from an old place, see
    // detachedLayerCrossCredit) reached me first and I took a share: this layer moves on to the next ring member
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

// ---- v14: an expired layer hold moving on (one share, the first eligible member; inactive members are passed)

fun onMLayerPassUp(msg: MLayerPassUp) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    if (passExpired(msg.deadline)) { toCompany(msg.share, C_LAYER, msg.level, msg.activator); flushAutoPayout(); return; }
    // v14 phase 3c (D-2): the walk's own receivers above the held member are passed (skip); a member that already
    // took a passed-on share of this activation is passed too (receipt)
    if (msg.skip == 0 && gId != msg.activator && isEligible(msg.level) && !hasReceipt(msg.activator, msg.level)) {
        addReceipt(msg.activator, msg.level);
        creditSelf(msg.share, R_LAYER, msg.level, msg.activator, msg.k);
        flushAutoPayout();
        return;
    }
    if (gSponsor == 0) { toCompany(msg.share, C_LAYER, msg.level, msg.activator); flushAutoPayout(); return; }
    // v14 phase 3d (D-2 with the upline change): `skip` counts the walk's receivers above the held member on the chain
    // as it was when the hold was created (deadline - 24 h). Every member reached so far came over links that have not
    // changed since then, so the count is right up to here; my own link changed after that, so the members above
    // me may not be the walk's chain any more (a receiver could come later): the share goes to the company.
    if (gCold.uplineChangedAt > msg.deadline - HOLD_WINDOW) {
        toCompany(msg.share, C_LAYER, msg.level, msg.activator);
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
    if (gSponsor == 0 || msg.at == 0) { toCompany(msg.share, C_LAYER, msg.level, msg.activator); return; }   // v14 phase 3 / 3d; pre-launch L2 (see deepBack)
    out(gSponsor, bodyOf(MLayerSeekBack {
        fromId: gId, activator: msg.activator, level: msg.level, share: msg.share, k: msg.k,
        want: msg.want, at: msg.at - 1, found: found, walkRoot: msg.walkRoot, nextIdx: gChildIndex + 1, deadline: msg.deadline
    }), MID);
}

fun onMLayerSeekDeep(msg: MLayerSeekDeep) {
    if (msg.fromId != gSponsor) { detachedSeekDeep(msg); return; }   // v14 phase 3 / 3d: a walk of a former sponsor
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    if (msg.at == msg.want) {
        if (passExpired(msg.deadline)) { toCompany(msg.share, C_LAYER, msg.level, msg.activator); flushAutoPayout(); return; }
        // v14 phase 3c (D-2): not a member that already took (or held) a layer share of this activation
        // v14 phase 3d (Zone B activator rule): the activator is a candidate like any member of the walk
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
        // one level of the walk searched: go one level deeper while it had members (24 levels at most)
        if (msg.found && msg.want < LAYER_DEPTH) {
            out(childAt(0), bodyOf(MLayerSeekDeep {
                fromId: gId, activator: msg.activator, level: msg.level, share: msg.share, k: msg.k,
                want: msg.want + 1, at: 1, found: false, walkRoot: msg.walkRoot, deadline: msg.deadline
            }), MID);
        } else {
            toCompany(msg.share, C_LAYER, msg.level, msg.activator);
            flushAutoPayout();
            return;
        }
    } else if (gSponsor == 0 || msg.at == 0) {
        toCompany(msg.share, C_LAYER, msg.level, msg.activator);   // v14 phase 3 / 3d; pre-launch L2 (see deepBack)
    } else {
        var next = msg;
        next.fromId = gId;
        next.at = msg.at - 1;
        next.nextIdx = gChildIndex + 1;
        out(gSponsor, bodyOf(next), MID);
    }
    sealAutoPayout();
}

// at the ring owner: the next member of the ring after the held / tried member
fun onMLayerSeekCross(msg: MLayerSeekCross) {
    requireMember(msg.fromId);
    openBudget();
    gPayoutAcc = 0;
    seekCrossStep(msg.activator, msg.level, msg.share, msg.k, msg.refIdx, msg.side, msg.off, msg.ringUp, msg.deadline);
}

// at the ring member: takes the share if it can receive, else the ring owner tries the next one
fun onMLayerCrossTry(msg: MLayerCrossTry) {
    if (msg.fromId != gSponsor) { detachedLayerCrossTry(msg); return; }   // v14 phase 3 / 3d: a walk of a former sponsor
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    openBudget();
    gPayoutAcc = 0;
    if (passExpired(msg.deadline)) { toCompany(msg.share, C_LAYER, msg.level, msg.activator); flushAutoPayout(); return; }
    // v14 phase 3c (D-2): not a member that already took (or held) a layer share of this activation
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

// v14 phase 3 (SPEC §3): the booked company money goes to the Company fund through the Vault (v13: MCredit to ID 1,
// paid to ID 1's wallet). Bounceable: if the Vault cannot take it, it comes back to companyOwed.
fun onFlushCompany() {
    assert (gCompanyOwed > 0) throw ERR_NOTHING_TO_FLUSH;
    openBudgetPublic();
    unmark(gCold.flushGas);                            // v14 phase 4a: the TON kept for this flush
    gCold.flushGas = 0;
    assert (room() >= FLUSH_COMPANY_VALUE + FWD) throw ERR_ATTACH_01;
    val a = gCompanyOwed;
    gCompanyOwed = 0;
    sendTact(gVault, FLUSH_COMPANY_VALUE, SendPayFwdFeesSeparately, true, bodyOf(VCompanyFlush { userId: gId, amount: a }));
}

fun onProcessPending(msg: ProcessPending) {
    openBudgetPublic();
    gPayoutAcc = 0;
    flushPending(msg.level);
    flushLayerHolds(msg.level, false);          // v14: the same keeper call also processes the 24 h layer holds
    sealAutoPayout();
}

// 30-day release (Rule 3)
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

// keeper: send waiting messages (in order) with the TON attached to this message
fun onResume() {
    openBudgetPublic();
    drain(MAX_RESUME);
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
    // the Vault's VPayoutOk for this payout already arrived (same sender, earlier) and cleared it from in-flight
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

// promo: both directs confirm (from their own contracts) that they are my members with this level active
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
    grantFree(msg.level, FREE_PROMO);        // available; the leader activates it (fee only)
}

// burn a free promo level (owner, through the Vault) — see member.tact for the rules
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

// v14 phase 3c (D-9, owner 3 Dec: "neither Genesis free positions nor paid positions should be burnable"): the phase 3
// burn of paid / Genesis positions (MBurnPosition, 0x5455020b) was removed; only the v13 promo burn above remains,
// with the v13 rule for what the level held (L2 hold to the sponsor, recycle hold re-enters the sponsor's matrix).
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
    // placements waiting 24 h for me at this level climb on now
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
            unmark(p.gas);                             // v14 phase 4a
            ev(EvPendingResolved { pendingId: id, target: gId, level: level, received: false });
            climb(level, p.activator, p.matrixAmount, p.layerAmount, p.l2Amount, p.recycle);
            i += 1;
        }
    }
    // v14: layer shares held for me at this level move on now, like the waiting placements
    flushLayerHolds(level, true);
    sealAutoPayout();
}

// ======================================================== entry points

const NO_END_CHECK: UnpackOptions = { assertEndAfterReading: false }    // Tact never checks for trailing data

fun onInternalMessage(in: InMessage) {
    loadStorage();
    // pre-launch (review M1): the Vault is trusted: its messages (VPayoutOk, MRestore, credits; not bounceable) may use
    // this contract's gas before the dispatch, so a small remaining value (a gas price rise) can never lose them
    if (sliceEq(in.senderAddress as slice, gVault)) { setGasLimitToMaximum(); }
    val body = in.body;
    val len = body.remainingBitsCount();
    var op = 0;
    if (len >= 32) { op = body.preloadUint(32); }
    // same receivers, same order as the Tact router
    if (op == 0x54550201) { onMSetup(MSetup.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550214) { onMImportSetup(MImportSetup.fromSlice(body, NO_END_CHECK)); }      // v14 phase 4b
    else if (op == 0x54550216) { onMImportProgress(MImportProgress.fromSlice(body, NO_END_CHECK)); }  // v14 phase 4b
    else if (op == 0x54550301) { onMAddChild(MAddChild.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550302) { onMChildLinked(MChildLinked.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550202) { onMActivate(MActivate.fromSlice(body, NO_END_CHECK), in.valueCoins); }
    else if (op == 0x54550303) { onMPlace(MPlace.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550304) { onMTryUp(MTryUp.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550319) { onMDeepTry(MDeepTry.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455031a) { onMDeepBack(MDeepBack.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550307) { onMCrossNext(MCrossNext.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550308) { onMTryCross(MTryCross.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455030a) { onMStartLayers(MStartLayers.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455030b) { onMLayerUp(MLayerUp.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550314) { onMLayerBeginDown(MLayerBeginDown.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455031b) { onMLayerDeep(MLayerDeep.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455031c) { onMLayerDeepBack(MLayerDeepBack.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550323) { onMLayerCrossStart(MLayerCrossStart.fromSlice(body, NO_END_CHECK)); }     // v14
    else if (op == 0x54550317) { onMLayerCrossAlt(MLayerCrossAlt.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550322) { onMLayerCrossCredit(MLayerCrossCredit.fromSlice(body, NO_END_CHECK)); }   // v14
    else if (op == 0x5455031d) { onMLayerPassUp(MLayerPassUp.fromSlice(body, NO_END_CHECK)); }             // v14
    else if (op == 0x5455031e) { onMLayerSeekDeep(MLayerSeekDeep.fromSlice(body, NO_END_CHECK)); }         // v14
    else if (op == 0x5455031f) { onMLayerSeekBack(MLayerSeekBack.fromSlice(body, NO_END_CHECK)); }         // v14
    else if (op == 0x54550320) { onMLayerSeekCross(MLayerSeekCross.fromSlice(body, NO_END_CHECK)); }       // v14
    else if (op == 0x54550321) { onMLayerCrossTry(MLayerCrossTry.fromSlice(body, NO_END_CHECK)); }         // v14
    else if (op == 0x54550309) { onMCredit(MCredit.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550009) { FlushCompany.fromSlice(body, NO_END_CHECK); onFlushCompany(); }
    else if (op == 0x54550005) { onProcessPending(ProcessPending.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550006) { onReleaseHeld(ReleaseHeld.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455000a) { Resume.fromSlice(body, NO_END_CHECK); onResume(); }
    else if (op == 0x5455000b) { FlushPayout.fromSlice(body, NO_END_CHECK); onFlushPayout(); }
    else if (op == 0x54550209) { onVPayoutOk(VPayoutOk.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550004) { throw ERR_AUTO_PAYOUT_ONLY; }      // Claim: auto payout only
    else if (op == 0xd53276db) { }      // v14 phase 4a: a payout's jetton excesses come back here (its TON, kept)
    else if (op == 0x54550212) {
        // v14 phase 4a (D-14): the Vault asks whether I can sponsor a new member; the TON goes back with the answer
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
    // v14 phase 3
    else if (op == 0x5455020c) { onMUpgradeCode(MUpgradeCode.fromSlice(body, NO_END_CHECK)); }
    // v14 phase 3 / 3d: upline change
    else if (op == 0x54550324) { onMUplineCheck(MUplineCheck.fromSlice(body, NO_END_CHECK)); return; }   // reads only
    else if (op == 0x5455020e) { onMUplineSwitch(MUplineSwitch.fromSlice(body, NO_END_CHECK)); }
    else {
        // Tact `receive() {}`: empty body (or fewer than 33 bits with a zero opcode); anything else -> 130
        assert (op == 0 && len <= 32) throw ERR_INVALID_MSG;
    }
    returnSurplus();                                   // v14 phase 4a (only if this message opened the budget)
    saveStorage();
}

fun onBouncedMessage(in: InMessageBounced) {
    loadStorage();
    var body = in.bouncedBody;
    body.skipBouncedPrefix();
    var op = 0;
    if (body.remainingBitsCount() >= 32) { op = body.loadUint(32); }
    if (op == 0x54550204) {
        // TS-VAULT-002: the Vault could not process the payout: the amount goes back to the payout queue
        // (Tact bounced<VPayOut> exposes userId, payoutId, amount; `to` does not fit in 256 bits)
        body.loadUint(32);                       // userId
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
        // v14 phase 3: VCompanyFlush (userId, amount) bounced: the amount is booked for the company again
        body.loadUint(32);
        val amount = body.loadCoins() as int;
        requireVault();
        gCompanyOwed += amount;
        saveStorage();
        return;
    }
    // any other bounce: accepted, nothing changes (Tact returns without writing storage)
}

// ======================================================== getters (names and stack shapes as in Tact)

get fun info(): MemberInfo {
    loadStorage();
    return {
        id: gId, setup: gSetup, wallet: gWallet, sponsor: gSponsor, kind: gCold.kind,
        maxLevel: gMaxLevel, linked: gLinked, childIndex: gChildIndex, childCount: gChildCount,
        claimable: 0, payoutDue: gPayoutDue, payoutInFlight: gPayoutInFlight, buyback: gBuyback,
        companyOwed: gCompanyOwed, pendingTotal: gPendingTotal, pendingGas: 0, promoCount: gCold.promoCount,
        outboxSize: gOutTail - gOutHead, feeExempt: gCold.feeExempt
    };
}

// Tact format: dict<uint8, ^LevelState> (each value in its own cell); levels are kept inline in storage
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

// v14: oldest 24 h layer hold of a level (null = none); the keeper sends ProcessPending(level) for it too
get fun layerHoldHeadId(level: int): int? {
    loadStorage();
    val r = gLH.queue.get(level);
    return r.isFound ? r.loadValue().head as int : null;
}

// v14: [level activator share k deadline next mode walkRoot want refIdx side off ringUp] or null
get fun layerHold(id: int): tuple? {
    loadStorage();
    val r = gLH.holds.get(id);
    if (!r.isFound) { return null; }
    return r.loadValue().toTuple();
}

// v14 phase 3: [codeVersion, addrCodeHash, addrCodeDepth] (phase 3b: the third value was pendingUpline)
get fun codeInfo(): (int, int, int) {
    loadStorage();
    return (gCold.codeVersion, gCold.addrCodeHash, gCold.addrCodeDepth);
}

// v14 phase 3d (upline change): [pendingUpline, uplineChangedAt]
get fun uplineInfo(): (int, int) {
    loadStorage();
    return (gCold.pendingUpline, gCold.uplineChangedAt);
}

// v14 phase 3 / 3d: my index in the member list of a former sponsor (upline change), null if it never was my sponsor
get fun formerSponsorIndex(sponsorId: int): int? {
    loadStorage();
    coldOpen();
    val r = gCC.oldParents.get(sponsorId);
    return r.isFound ? r.loadValue() as int : null;
}

// v14 phase 3c (D-2): does this member hold a layer receipt of (activator, level)?
get fun hasLayerReceipt(activator: int, level: int): bool {
    loadStorage();
    coldOpen();
    val key = (activator << 8) | level;
    val g = blockchain.now() / REC_BUCKET;
    if (g == gCC.recGen) { return gCC.recCur.exists(key) || gCC.recPrev.exists(key); }
    if (g == gCC.recGen + 1) { return gCC.recCur.exists(key); }
    return false;
}

// kind of a free level granted and not activated yet (0 = none)
get fun freeAvailable(level: int): int {
    loadStorage();
    coldOpen();
    val r = gCC.freeAvail.get(level);
    return r.isFound ? r.loadValue() as int : 0;
}

// v14 phase 4a: [TON earmarked for deferred work, of it the company flush's part]
get fun gasInfo(): (int, int) {
    loadStorage();
    return (gCold.gasHeld, gCold.flushGas);
}
