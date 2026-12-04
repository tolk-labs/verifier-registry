// ============================================================================
//  TONSurge v14 (Tolk) — shared definitions
//
//  Phase 1 ported the mainnet v13 Tact sources (contracts/messages.tact, member.tact, vault.tact; Tact 1.6.13,
//  code hashes Vault 355350e5…, Member 711bc15a…). Every v13 message opcode, body layout and event layout below is
//  bit-identical to what the Tact build serialises (see build/TonSurge_*.md "TL-B" lines).
//  Phase 2 (SPEC-v14 §2) adds new messages / events with NEW opcodes (marked "v14") and changes the meaning of
//  the spillover group G_LINE2 (value 4, same wire layout); see PHASE2-REPORT.md "Wire changes".
//  Phase 3 (SPEC-v14 §3-§4) adds the fund contracts, routing, timelocked upgrades, burn of any position and the
//  again only with NEW opcodes (end of this file); see PHASE3-REPORT.md "Wire changes". The phase 3 upline change
//  was removed in phase 3b (owner, 3 Dec 2026 morning) and restored in phase 3d (owner's final decision, 3 Dec 2026
//  afternoon; PHASE3D-REPORT.md) with the same opcodes.
//  Phase 3c (owner decisions, 3 Dec 2026 afternoon; PHASE3C-REPORT.md): one layer share per member per activation
//  (D-2), 24 searched levels for downline / crossline spills (D-6), no burn of paid / Genesis positions (D-9),
//  upgrades executed by the owner only (D-11), fund shares booked in the Vault and sent in batches (D-7, D-13).
//  Phase 3d: Zone B layer walks count the activator (layer income only; spillover still skips him).
//
//  Parity rules followed everywhere in this port:
//    - Tact `Address` fields are read with LDMSGADDR and written with STSLICE (no std-address validation), so
//      they are `any_address` here (Tolk's `address` type would validate and behave differently).
//    - Tact `Address?` is '00' for null, else the address slice (not a Maybe bit).
//    - Outgoing internal messages are built exactly like Tact's `send()` (body always in a ref, StateInit inline),
//      so forward fees are identical. Events are built exactly like Tact's `emit()`.
//    - `require(cond, "text")` keeps the Tact exit code (see build/*.md "Exit codes").
//    - Tact `x!!` throws 128 when x is null; Tolk's `x!` does not check, so explicit checks are used instead.
// ============================================================================
tolk 1.5

import "@stdlib/exotic-cells"     // v14 phase 4a (D-12): library references to the Member code

// ---------------------------------------------------------------- constants (member.tact)

const ROOT_ID = 1
const MAX_LEVEL = 15

const STRIKE = 0
const STORM = 1

const DIR_UP = 0
const DIR_DOWN = 1
const DIR_CROSS = 2

const KIND_NORMAL = 0
const KIND_GENESIS = 1
const KIND_ROOT = 2
const KIND_FOUNDER = 3

const FREE_NONE = 0
const FREE_GENESIS = 1
const FREE_PROMO = 2

const HOLD_WINDOW = 86400
const RELEASE_PERIOD = 2592000
const DUST = 10000
// v14 phase 3c (D-6, owner: "24 levels"): downline / crossline spillover searches cover 24 levels / rings. The first
// hop counts as depth 1 and the search continues while depth < MAX_DEPTH, so 25 means 24 searched levels (v13 and
// phases 1-3b: 24 = 23 searched levels). The upline climb has no limit (phase 2).
const MAX_DEPTH = 25
// Zone B layer walks (and their 24 h hold continuation) search 24 levels below the referrer (unchanged since v13:
// the walk goes one level deeper while want < 24)
const LAYER_DEPTH = 24
const MAX_PROMO_LEVELS = 12
const MAX_FLUSH = 8
const MAX_RESUME = 16
const MAX_DRAIN = 8

// v14 phase 4a: a member stores ~2,000 bits (its code is a library reference): rent is about 0.003 TON a year, so the
// storage reserve is 0.02 (v13: 0.05, with the whole Member code in every contract)
const RESERVE = 20000000
const SELF_GAS = 10000000
const FWD = 2000000
const HEAVY = 50000000
const MID = 25000000
const LIGHT = 15000000
const RESULT_VALUE = 20000000
const REFUND_GAS = 80000000
const TREASURY_GAS = 80000000         // v13: TON for the treasury transfer (v14 phase 3c: not used, nothing is sent)
const BOOK_VALUE = 20000000           // v14 phase 3c: what a successful activation receipt adds (the Vault books and emits)
const PLACE_VALUE = 200000000
const SPILL_VALUE = 100000000
// v14 phase 4a: what a payout needs of the member's free TON (VPayOut + the Vault's work + JETTON_GAS + VPayoutOk);
// measured about 0.065 (v13: 0.12, so payouts waited for the keeper far more often than needed)
const PAYOUT_ATTACH = 80000000

const PAY_Q_NOWALLET = 1
const PAY_Q_GAS = 2

const R_MATRIX = 1
const R_LAYER = 2
const R_L2 = 3
const R_COMPANY = 4
const R_RESTORE = 5
const TAG_FLUSH = 255

const C_SPILL = 1
const C_LAYER = 2
const C_PLACE = 3
const C_L2 = 4

// spillover target groups (the `group` field of MTryUp / MDeepTry / MDeepBack / MCrossNext / MTryCross)
// v14 Option B (client, 2 Dec): every piece lands only inside its target zone (search direction = source zone):
//   upline search (Zone A source):  20% -> spot 3 only,  60% -> spots 8, 9, 10
//   downline search (Zone B source): 20% -> spot 2 only,  60% -> spots 5, 6, 7
//   crossline search (Zone C source): 20% -> spot 4 only, 60% -> spots 11, 12, 13
//   spot 1 is outside the zones: it takes only direct placements and the 80% piece (G_SPOT1, upline, climbing)
const G_SPOT1 = 1     // the 80% piece of a spot-1 placement: spot 1 only (unchanged)
const G_LINE3 = 3     // 60% pieces and recycle overflow: the target zone's line-3 group (v14: Option B targets)
const G_LINE2 = 4     // 20% pieces: the target zone's line-2 spot only (v13 value 4 = "spot 1 or line-2 spot")

const VIA_DIRECT = 0
const VIA_SPILL = 1
const VIA_RECYCLE = 2
const STORM_FULL = 8191

// ---------------------------------------------------------------- constants (vault.tact)

const JETTON_GAS = 50000000
const REFUND_MIN_VALUE = 60000000
const TON_RESERVE = 5000000000
const WALLET_CHANGE_DELAY = 172800
const MIN_SETUP_VALUE = 100000000
const DEFAULT_FEE = 500000
const MAX_FEE = 5000000
const POOL_FEES = 3

const QID_CLAIM = 1152921504606846976      // 1 << 60
const QID_REFUND = 2305843009213693952     // 2 << 60
const QID_POOL = 3458764513820540928       // 3 << 60
const QID_TREASURY = 4611686018427387904   // 4 << 60
const QID_MASK = 1152921504606846975

const OP_ACTIVATE = 0x54550003
const OP_ACTIVATE_FREE = 0x5455000c

// ---------------------------------------------------------------- Tact exit codes (build/*.md)

const ERR_NULL = 128                 // Tact `!!` on null
const ERR_INVALID_MSG = 130          // no receiver for this opcode
const ERR_ACCESS_DENIED = 132        // Ownable.requireOwner
const ERR_NO_REQUEST = 2522
const ERR_BAD_GRANT = 6874
const ERR_AUTH = 7604
const ERR_TO_TREASURY = 12529
const ERR_EXCEEDS_FEES = 14277
const ERR_FEE_RANGE = 16679
const ERR_EXCEEDS_SURPLUS = 19976
const ERR_BURN_HIGHEST = 21097
const ERR_EXCEEDS_POOL = 21342
const ERR_BAD_KIND = 22001
const ERR_OUT_OF_ORDER = 23734
const ERR_BAD_PROMO = 24467
const ERR_BAD_BURN = 36469
const ERR_NOTHING_TO_RELEASE = 37132
const ERR_ALREADY_SET_UP = 37615
const ERR_NOT_GENESIS = 38001
const ERR_TOO_EARLY = 39703
const ERR_UNKNOWN_PAYMENT = 41238
const ERR_ATTACH_01 = 41402
const ERR_VAULT_ONLY = 41529
const ERR_NOT_QUALIFYING = 43819
const ERR_SPOT_FILLED = 44045
const ERR_NOTHING_TO_FLUSH = 44743
const ERR_BAD_LEVEL = 45467
const ERR_DELAY = 46002
const ERR_GASBASE_RANGE = 46618
const ERR_GENESIS_ONLY_IMPORT = 46858
const ERR_NO_PROMO_PENDING = 49088
const ERR_NOT_FREE_PROMO = 49314
const ERR_NO_RECORD = 51542
const ERR_BAD_POOL = 52050
const ERR_AUTO_PAYOUT_ONLY = 52297
const ERR_ALREADY_SET = 55815
const ERR_BAD_ID = 56598
const ERR_NOT_AUTHORIZED = 59118
const ERR_GASPERLEVEL_RANGE = 59329
const ERR_IMPORT_CLOSED = 62775
const ERR_NO_REFUND = 62851

// ---------------------------------------------------------------- send modes (Tact names)

const SendDefaultMode = 0
const SendPayFwdFeesSeparately = 1
const SendRemainingValue = 64
const SendRemainingBalance = 128
const ReserveExact = 0

// ---------------------------------------------------------------- low-level helpers (Tact-identical)

@pure
fun sliceEq(a: slice, b: slice): bool
    asm "SDEQ"

/// Tact `sender()`: source address of the inbound message (TVM 11+ inbound message params; this is what
/// Tolk's `in.senderAddress` compiles to). Valid in onInternalMessage and onBouncedMessage.
@pure
fun senderAddr(): slice
    asm "INMSG_SRC"

/// Tact `__tact_load_address_opt`: '00' -> null, else LDMSGADDR (no validation)
fun slice.loadTactAddrOpt(mutate self): any_address? {
    if (self.preloadUint(2) == 0) {
        self.skipBits(2);
        return null;
    }
    return self.loadAddressAny();
}

/// Tact `__tact_store_address_opt`: null -> '00', else the address slice as is
fun builder.storeTactAddrOpt(mutate self, a: any_address?): self {
    if (a == null) {
        return self.storeUint(0, 2);
    }
    return self.storeSlice(a as slice);
}

/// Tact `send(SendParameters{ to, value, mode, bounce, body })` — message layout of Tact 1.6 `$global_send`:
/// int_msg_info$0, ihr_disabled = 1, bounce, bounced = 0, src = addr_none, dest, value, 105 zero bits,
/// no StateInit, body as `Maybe ^Cell` (always a ref when present).
fun sendTact(to: slice, value: int, mode: int, bounce: bool, body: cell?) {
    val b = beginCell()
        .storeUint(1, 2)                // b{01}
        .storeBool(bounce)
        .storeUint(0, 3)                // b{000}
        .storeSlice(to)
        .storeCoins(value)
        .storeUint(0, 105)
        .storeUint(0, 1)                // no StateInit
        .storeMaybeRef(body);
    sendRawMessage(b.endCell(), mode);
}

/// Same as `sendTact`, with an inline StateInit (code + data), as Tact does when `code` and `data` are set.
fun sendTactDeploy(to: slice, value: int, mode: int, bounce: bool, code: cell, data: cell, body: cell?) {
    val b = beginCell()
        .storeUint(1, 2)                // b{01}
        .storeBool(bounce)
        .storeUint(0, 3)                // b{000}
        .storeSlice(to)
        .storeCoins(value)
        .storeUint(0, 105)
        .storeUint(2, 2)                // Maybe = 1, Either = 0 (inline StateInit)
        .storeUint(0, 2)                // split_depth: none, special: none
        .storeMaybeRef(code)
        .storeMaybeRef(data)
        .storeUint(0, 1)                // library: none
        .storeMaybeRef(body);
    sendRawMessage(b.endCell(), mode);
}

/// Tact `emit(body)`: ext_out_msg_info, src = addr_none, dest = addr_none, created_lt = 0, created_at = 0,
/// no StateInit, body in a ref; send mode 0.
fun emitCell(body: cell) {
    sendRawMessage(beginCell().storeUint(15211807202738752817960438464513, 104).storeRef(body).endCell(), 0);
}

// v14 pre-launch (review L-2): a standard internal address (addr_std, no anycast, workchain 0 or -1, 256-bit hash).
// An empty address (addr_none) would read back as "no wallet" (payouts queue for ever); others make transfers bounce.
fun isStdAddr(a: slice): bool {
    if (a.remainingBitsCount() != 267 || a.remainingRefsCount() != 0) { return false; }
    var s = a;
    if (s.loadUint(3) != 4) { return false; }          // b{10} addr_std + b{0} no anycast
    val wc = s.loadInt(8);
    return wc == 0 || wc == -1;
}

fun emitEv<T>(ev: T) {
    emitCell(beginCell().storeAny<T>(ev).endCell());
}

fun bodyOf<T>(msg: T): cell {
    return beginCell().storeAny<T>(msg).endCell();
}

// ---------------------------------------------------------------- Member address (identical scheme to Tact)

/// initial data of a Member contract, exactly as Tact 1.6 lazy init writes it: b{0} + id:int257 + vault
fun memberInitData(id: int, vault: slice): cell {
    return beginCell().storeBool(false).storeInt(id, 257).storeSlice(vault).endCell();
}

/// address of the Member contract `id` of `vault` deployed with `code` (StateInit hash, basechain)
fun memberAddressOf(code: cell, id: int, vault: slice): slice {
    val h = StateInit.calcHashCodeData(code, memberInitData(id, vault));
    return address.fromWorkchainAndHash(0, h) as slice;
}

// ---------------------------------------------------------------- structs (messages.tact)

struct LevelState {
    active: bool
    frozen: bool
    freeKind: uint8
    spots: uint16
    cycles: uint32
    heldRecycle: coins
    heldRecycleStart: uint32
    l2Held: coins
    l2Start: uint32
}

struct Pending {
    level: uint8
    activator: uint32
    matrixAmount: coins
    layerAmount: coins
    l2Amount: coins
    recycle: bool
    deadline: uint32
    next: uint32
    gas: coins
}

struct OutMsg {
    to: uint32
    value: coins
    body: cell
}

struct VaultConfig {
    gasPerLevel: coins
    gasBase: coins
    publicStart: uint32
    paused: bool
    fee: coins
}

struct Pools {
    buyback: coins
    liquidity: coins
    community: coins
}

struct Accounting {
    liabilities: coins
    refundsOwed: coins
}

struct Payment {
    userId: uint32
    payer: any_address
    total: coins
    fromLevel: uint8
    toLevel: uint8
    extra: coins
    free: bool
}

struct WalletChangeRequest {
    newWallet: any_address
    executeAfter: uint32
}

struct RefundRecord {
    to: any_address
    amount: coins
    at: uint32
}

/// getter shape of Member.info() (MemberInfo in messages.tact), returned flattened like Tact does
struct MemberInfo {
    id: int
    setup: bool
    wallet: any_address?
    sponsor: int
    kind: int
    maxLevel: int
    linked: bool
    childIndex: int
    childCount: int
    claimable: int
    payoutDue: int
    payoutInFlight: int
    buyback: int
    companyOwed: int
    pendingTotal: int
    pendingGas: int
    promoCount: int
    outboxSize: int
    feeExempt: bool
}

// ---------------------------------------------------------------- user / keeper -> contracts

struct (0x54550004) Claim {}
struct (0x54550007) ClaimRefund {}
struct (0x54550005) ProcessPending { level: uint8 }
struct (0x54550006) ReleaseHeld { level: uint8 }
struct (0x54550009) FlushCompany {}
struct (0x5455000a) Resume {}
struct (0x5455000b) FlushPayout {}
struct (0x54550008) PruneRefund { refundId: uint32 }

// ---------------------------------------------------------------- admin -> Vault

struct (0x54550101) AdminImportUser { id: uint32; wallet: any_address; sponsor: uint32; kind: uint8 }
struct (0x5455010b) AdminCloseImport {}
// AdminSetRegistrar (0x5455010e) { registrar: Address? } is parsed by hand (Tact optional-address encoding)
struct (0x54550102) AdminSetConfig { config: VaultConfig }
struct (0x54550104) AdminSetJettonWallet { wallet: any_address }
struct (0x54550105) AdminGrantGenesisLevels { userId: uint32; upToLevel: uint8 }
struct (0x5455010f) AdminGrantPromoLevels { userId: uint32; upToLevel: uint8 }
struct (0x54550106) AdminGrantPromoLevel { userId: uint32; level: uint8; directA: uint32; directB: uint32 }
struct (0x54550107) AdminRequestWalletChange { userId: uint32; newWallet: any_address }
struct (0x5455010c) AdminExecuteWalletChange { userId: uint32 }
struct (0x5455010d) AdminCancelWalletChange { userId: uint32 }
struct (0x54550108) AdminWithdrawPool { pool: uint8; amount: coins; to: any_address }
struct (0x54550110) AdminBurnFreeLevel { userId: uint32; level: uint8 }
struct (0x54550109) AdminWithdrawTonSurplus { amount: coins; to: any_address }

const OP_ADMIN_SET_REGISTRAR = 0x5455010e

// ---------------------------------------------------------------- Vault <-> Member

struct (0x54550201) MSetup { wallet: any_address; sponsor: uint32; kind: uint8; feeExempt: bool }
struct (0x54550202) MActivate {
    payId: uint64; payer: any_address; fromLevel: uint8; toLevel: uint8; publicOpen: bool; fee: coins; extra: coins; free: bool
}
struct (0x5455020a) MBurnLevel { level: uint8 }
struct (0x54550203) VActivateResult { payId: uint64; userId: uint32; ok: bool; fee: coins }
struct (0x54550204) VPayOut { userId: uint32; payoutId: uint32; amount: coins; to: any_address }
struct (0x54550205) MRestore { amount: coins }
struct (0x54550206) MSetWallet { wallet: any_address }
struct (0x54550209) VPayoutOk { payoutId: uint32; amount: coins }
struct (0x54550207) MGrantFree { upToLevel: uint8; kind: uint8 }
struct (0x54550208) MGrantPromo { level: uint8; directA: uint32; directB: uint32 }

// ---------------------------------------------------------------- Member <-> Member

struct (0x54550301) MAddChild { childId: uint32 }
struct (0x54550302) MChildLinked { fromId: uint32; idx: uint32 }

struct (0x54550303) MPlace {
    fromId: uint32
    level: uint8
    activator: uint32
    matrixAmount: coins
    layerAmount: coins
    l2Amount: coins
    bbSponsor: coins
    allowHold: bool
    recycle: bool
}

struct (0x54550304) MTryUp {
    fromId: uint32; origin: uint32; level: uint8; group: uint8; amount: coins; depth: uint8
}
struct (0x54550307) MCrossNext {
    fromId: uint32; origin: uint32; originIdx: uint32; checked: uint32
    level: uint8; group: uint8; amount: coins; depth: uint8; ringUp: uint8
}
struct (0x54550319) MDeepTry {
    fromId: uint32; origin: uint32; level: uint8; group: uint8
    amount: coins; depth: uint8; want: uint8; at: uint8; found: bool
    skip: uint32
}
struct (0x5455031a) MDeepBack {
    fromId: uint32; origin: uint32; level: uint8; group: uint8
    amount: coins; depth: uint8; want: uint8; at: uint8; found: bool; nextIdx: uint32
    skip: uint32
}
struct (0x54550308) MTryCross {
    fromId: uint32; origin: uint32; originIdx: uint32; checked: uint32
    level: uint8; group: uint8; amount: coins; depth: uint8; ringUp: uint8
}

struct (0x54550309) MCredit {
    fromId: uint32; amount: coins; reason: uint8; level: uint8; tag: uint8; srcUser: uint32
}

struct (0x5455030a) MStartLayers { fromId: uint32; activator: uint32; level: uint8; amount: coins; dir: uint8 }
struct (0x54550314) MLayerBeginDown { fromId: uint32; activator: uint32; level: uint8; amount: coins }
struct (0x5455031b) MLayerDeep {
    fromId: uint32; activator: uint32; level: uint8; amount: coins; k: uint8
    want: uint8; at: uint8; found: bool; walkRoot: uint32
}
struct (0x5455031c) MLayerDeepBack {
    fromId: uint32; activator: uint32; level: uint8; amount: coins; k: uint8
    want: uint8; at: uint8; found: bool; walkRoot: uint32; nextIdx: uint32
}
// v13 only: no longer sent or received by v14 (kept to document the v13 wire; replaced by MLayerCrossStart)
struct (0x54550316) MLayerCrossBegin { fromId: uint32; activator: uint32; level: uint8; amount: coins }
struct (0x54550317) MLayerCrossAlt {
    fromId: uint32; activator: uint32; level: uint8; amount: coins; k: uint8
    refIdx: uint32; side: uint8; off: uint32; ringUp: uint8
}
struct (0x5455030b) MLayerUp { fromId: uint32; activator: uint32; level: uint8; amount: coins; k: uint8 }
// v13 only: no longer sent or received by v14 (replaced by MLayerCrossCredit, which carries the ring position)
struct (0x5455030e) MLayerCredit { fromId: uint32; activator: uint32; level: uint8; share: coins; k: uint8 }

// ---------------------------------------------------------------- v14: layer income, Zone C start and 24 h layer holds
// Zone C layers (QA spec LC1-LC3): the activator -> its referrer. The referrer takes L1 and walks its own members'
// ring around the activator (activatorIdx), then the upline rings.
struct (0x54550323) MLayerCrossStart { fromId: uint32; activator: uint32; level: uint8; amount: coins; activatorIdx: uint32 }
// Zone C crossline layer for one ring member; side / off are the ring position AFTER this member (used to resume
// the walk from here if this member is inactive and its 24 h layer hold expires)
struct (0x54550322) MLayerCrossCredit {
    fromId: uint32; activator: uint32; level: uint8; share: coins; k: uint8
    refIdx: uint32; side: uint8; off: uint32; ringUp: uint8
}
// an expired layer hold moves on, one share, no new hold (like a placement after its 24 h window):
// v14 phase 3c (D-2, owner: "one layer per member, no double payment in one activation"): the share goes to the next
// eligible member in the same direction that has NOT received (or held) a layer share of the same activation. Every
// pass-on message carries the hold's deadline: a pass-on later than deadline + PASS_LIMIT goes to the company (the
// receipts that prove "already paid" are kept at least REC_BUCKET, see member.tolk). Layouts changed in phase 3c
// (these v14 messages were never deployed).
//   upline: the sponsor chain (Zone A, STRIKE and every Layer 1); `skip` = members of the original walk above the
//   held one (they received layers k+1..8 of this activation) that are passed without being considered
struct (0x5455031d) MLayerPassUp { fromId: uint32; activator: uint32; level: uint8; share: coins; k: uint8; skip: uint8; deadline: uint32 }
//   downline (Zone B): the referrer's downline walk resumes after the held member (same level-by-level order)
struct (0x5455031e) MLayerSeekDeep {
    fromId: uint32; activator: uint32; level: uint8; share: coins; k: uint8
    want: uint8; at: uint8; found: bool; walkRoot: uint32; deadline: uint32
}
struct (0x5455031f) MLayerSeekBack {
    fromId: uint32; activator: uint32; level: uint8; share: coins; k: uint8
    want: uint8; at: uint8; found: bool; walkRoot: uint32; nextIdx: uint32; deadline: uint32
}
//   crossline (Zone C): the ring walk resumes after the held member (ring owner picks, the candidate tries)
struct (0x54550320) MLayerSeekCross {
    fromId: uint32; activator: uint32; level: uint8; share: coins; k: uint8
    refIdx: uint32; side: uint8; off: uint32; ringUp: uint8; deadline: uint32
}
struct (0x54550321) MLayerCrossTry {
    fromId: uint32; activator: uint32; level: uint8; share: coins; k: uint8
    refIdx: uint32; side: uint8; off: uint32; ringUp: uint8; deadline: uint32
}

struct (0x5455030f) MPromoCheck { fromId: uint32; leader: uint32; level: uint8; next: uint32; stage: uint8 }
struct (0x54550310) MPromoOk { fromId: uint32; level: uint8 }

// ---------------------------------------------------------------- jetton (TEP-74)

struct (0x0f8a7ea5) JettonTransfer {
    queryId: uint64
    amount: coins
    destination: any_address
    responseDestination: any_address     // Tact `Address?`; the Vault always sets it (non-null -> plain slice)
    customPayload: cell?
    forwardTonAmount: coins
    forwardPayload: RemainingBitsAndRefs
}

struct (0x7362d09c) JettonTransferNotification {
    queryId: uint64
    amount: coins
    sender: any_address
    forwardPayload: RemainingBitsAndRefs
}

struct (0xd53276db) JettonExcesses { queryId: uint64 }

const OP_JETTON_TRANSFER = 0x0f8a7ea5

// ---------------------------------------------------------------- events

struct (0x54550401) EvCredit { userId: uint32; amount: coins; reason: uint8; level: uint8; fromUser: uint32; tag: uint8 }
struct (0x54550402) EvActivated { userId: uint32; level: uint8; amount: coins; freeKind: uint8 }
struct (0x54550403) EvPending { pendingId: uint32; target: uint32; level: uint8; activator: uint32; deadline: uint32; matrixAmount: coins }
struct (0x54550404) EvPlaced { owner: uint32; level: uint8; spot: uint8; fromUser: uint32; amount: coins; via: uint8 }
struct (0x54550405) EvRecycle { userId: uint32; level: uint8; cycle: uint32; frozen: bool }
struct (0x54550406) EvRegistered { userId: uint32; sponsor: uint32; kind: uint8 }
struct (0x54550407) EvWalletChanged { userId: uint32; newWallet: any_address }
struct (0x54550408) EvWalletChangeRequested { userId: uint32; newWallet: any_address; executeAfter: uint32 }
struct (0x54550409) EvRefund { to: any_address; amount: coins; stuck: bool }
struct (0x5455040a) EvPendingResolved { pendingId: uint32; target: uint32; level: uint8; received: bool }
struct (0x5455040b) EvPoolWithdraw { pool: uint8; amount: coins; to: any_address }
struct (0x5455040c) EvCompany { userId: uint32; amount: coins; kind: uint8; level: uint8; fromUser: uint32 }
struct (0x5455040e) EvDeferred { userId: uint32; queued: uint32 }
struct (0x54550411) EvFee { userId: uint32; amount: coins }
struct (0x54550414) EvFreeGranted { userId: uint32; level: uint8; kind: uint8 }
struct (0x54550415) EvLevelBurned { userId: uint32; level: uint8; active: bool; heldRecycle: coins; l2Held: coins }
struct (0x5455040d) EvBuyback { userId: uint32; amount: coins; level: uint8; fromUser: uint32 }
struct (0x5455040f) EvPayoutQueued { userId: uint32; payoutId: uint32; amount: coins; reason: uint8 }
struct (0x54550412) EvPayoutConfirmed { userId: uint32; payoutId: uint32; amount: coins }
struct (0x54550413) EvPayoutFailed { userId: uint32; payoutId: uint32; amount: coins }
struct (0x54550410) EvPayoutSent { userId: uint32; payoutId: uint32; amount: coins; to: any_address }
// v14: a layer share for an inactive receiver is held 24 h in the receiver's contract
struct (0x54550416) EvLayerHeld { holdId: uint32; target: uint32; level: uint8; activator: uint32; k: uint8; amount: coins; deadline: uint32 }
// v14: released = paid to the holder (it activated in time); otherwise it moved on in the same direction
struct (0x54550417) EvLayerHoldResolved { holdId: uint32; target: uint32; level: uint8; released: bool }

// ---------------------------------------------------------------- pure helpers (member.tact)

fun levelPriceUsd(level: int): int {   // USDT units (6 decimals)
    if (level == 1) { return 5000000; }
    if (level == 2) { return 10000000; }
    if (level == 3) { return 25000000; }
    if (level == 4) { return 50000000; }
    if (level == 5) { return 100000000; }
    if (level == 6) { return 200000000; }
    if (level == 7) { return 400000000; }
    if (level == 8) { return 700000000; }
    if (level == 9) { return 1100000000; }
    if (level == 10) { return 1700000000; }
    if (level == 11) { return 2500000000; }
    if (level == 12) { return 3210000000; }
    if (level == 13) { return 4000000000; }
    if (level == 14) { return 5000000000; }
    assert (level == 15) throw ERR_BAD_LEVEL;
    return 6000000000;
}

// ============================================================================================================
//  v14 phase 3 (SPEC-v14 §3 and §4): fund contracts and routing, timelocked upgrades, upline change (removed in 3b,
//  restored in 3d). Every message / event below is new (new opcodes); v13 layouts above are unchanged.
//  Phase 3c (D-9): burn of paid / Genesis positions removed. Reserved: opcodes 0x54550111 (AdminBurnPosition),
//  0x5455020b (MBurnPosition), EvCompany kind 6 (C_BURN), error 60108. Only the v13 AdminBurnFreeLevel remains.
// ============================================================================================================

// fund index: Vault routing, the `pool` number of AdminWithdrawPool / EvPoolWithdraw and a fund contract's kind
const FUND_BUYBACK = 0
const FUND_LIQUIDITY = 1
const FUND_COMMUNITY = 2
const FUND_FEES = 3            // = POOL_FEES
const FUND_COMPANY = 4

// source kind of a fund inflow (FundTag.kind)
const SRC_OTHER = 0            // untagged, or a Vault-only kind sent by someone other than the Vault
const SRC_BUYBACK = 1          // 5% of a paid activation
const SRC_LIQUIDITY = 2        // 2%
const SRC_COMMUNITY = 3        // 3%
const SRC_ACT_FEE = 4          // activation fee
const SRC_FALLBACK = 5         // protocol fallback booked by a member (spill / layer / placement / L2) and flushed
const SRC_REG_FEE = 6          // registration fee, paid by the user straight to the Company fund (the only user kind)

// 5 << 60: Vault -> fund batch transfer (phase 3c), id = fund << 56 | firstSeq << 28 | lastSeq (seq: 28 bits)
const QID_FUND = 5764607523034234880
const SEQ_MASK = 268435455                 // (1 << 28) - 1

const CHANGE_DELAY = 172800                // 48 h: upgrades, fund address changes, upline changes
const TARGET_VAULT = 0
const TARGET_MEMBER = 1

// forward TON of a transfer to a fund: the fund's notification handler runs on it (an internal message's gas limit is
// its value / gas price: with v13's 1 nanoTON the fund's compute phase would be skipped and the inflow not counted).
// Taken out of JETTON_GAS: forward TON and excess both end in the fund, so it costs the Vault nothing extra.
const FUND_NOTIFY_TON = 10000000
// v14 phase 3c (D-7, D-13): an activation only books the fund shares in the Vault (no transfer), so the default
// gasBase is v13's 0.1 TON again and the member no longer attaches transfer TON to its activation receipt
const DEFAULT_GAS_BASE = 100000000
const FLUSH_COMPANY_VALUE = 30000000       // a member's fallback flush: the Vault only books it (phase 3: 0.08 TON)
// FlushFunds: the caller pays every transfer (the Vault's own TON is never used) and gets the rest back
const FUND_FLUSH_GAS = 60000000            // per fund transfer: JETTON_GAS + its forward fee
const FLUSH_SELF_GAS = 30000000            // the FlushFunds transaction itself
const FUND_FLUSH_MIN = 10000               // 0.01 USDT: a fund is sent its booked amount from this amount up
const UPLINE_MIN_VALUE = 500000000         // the loop check walks up from the new upline (one message per level)
// UpgradeMember: 0.1 TON with the whole Member code (about 20 KB; measured network fees 0.008 at 2026 prices),
// 0.05 with a library reference (0.0035) (phase 4a, D-12; phase 3: 0.2)
const UPGRADE_MEMBER_VALUE = 100000000
const UPGRADE_MEMBER_VALUE_LIB = 50000000

const REFUSE_LOOP = 1          // the new upline is the member itself or in its downline
const REFUSE_NOT_MEMBER = 2    // the new upline is not a registered member
const REFUSE_SWITCH = 3        // the member could not switch (see onMUplineSwitch); the request stays

const ERR_BAD_TARGET = 60101
const ERR_CODE_HASH = 60102
const ERR_NO_UPGRADE = 60103
const ERR_BAD_UPLINE = 60104
const ERR_UPLINE_BUSY = 60105
const ERR_HOLDS_LEFT = 60106
const ERR_BAD_UPGRADE = 60107
const ERR_FUND_BALANCE = 60109
const ERR_FUND_NO_WALLET = 60110
const ERR_CODE_MISMATCH = 60112
const ERR_FUND_TON = 60113

/// StateInit hash of (code, data) computed from the code's hash and depth only, so a contract can derive the
/// addresses of contracts deployed with a code it no longer runs (Member code upgrade). It is the representation
/// hash of the ordinary cell b{00110} ^code ^data: sha256(d1 = 2 refs, d2 = 1 (5 data bits), data byte 0x34
/// (00110 + completion tag), depth(code), depth(data), hash(code), hash(data)). Same value as
/// StateInit.calcHashCodeData(code, data) (checked by every spec: all Member <-> Member auth depends on it).
fun stateInitHashOf(codeHash: int, codeDepth: int, data: cell): int {
    return beginCell()
        .storeUint(0x020134, 24)
        .storeUint(codeDepth, 16)
        .storeUint(data.depth(), 16)
        .storeUint(codeHash, 256)
        .storeUint(data.hash(), 256)
        .toSlice()
        .bitsHash();
}

// forward payload of a tagged transfer to a fund contract (inline, Either bit 0): the registration fee a user pays
// to the Company fund (SRC_REG_FEE + member ID)
struct (0x54550600) FundTag { kind: uint8; memberId: uint32; fromLevel: uint8; toLevel: uint8 }
// v14 phase 3c (D-7): forward payload of every Vault -> fund transfer: one batch = every booking of this fund with
// a sequence number firstSeq..lastSeq (EvFundBooked events of the Vault); count = how many of them were not 0
struct (0x54550605) FundBatchTag { kind: uint8; count: uint32; firstSeq: uint32; lastSeq: uint32 }

struct PendingUpgrade { codeHash: uint256; executeAfter: uint32 }
struct FundChangeRequest { newAddress: address; executeAfter: uint32 }
struct UplineChangeRequest { newSponsor: uint32; executeAfter: uint32 }

// ---------------------------------------------------------------- admin / anyone -> Vault (phase 3)

struct (0x54550112) AdminRequestFundChange { fund: uint8; newAddress: address }
struct (0x54550113) AdminExecuteFundChange { fund: uint8 }
struct (0x54550114) AdminCancelFundChange { fund: uint8 }
struct (0x54550115) AdminRequestUpgrade { target: uint8; codeHash: uint256 }        // TARGET_VAULT / TARGET_MEMBER
struct (0x54550116) ExecuteUpgrade { target: uint8; code: cell }                    // owner (phase 3c, D-11), after 48 h
struct (0x54550117) AdminCancelUpgrade { target: uint8 }
struct (0x54550118) UpgradeMember { userId: uint32 }                                // anyone: apply the current Member code
struct (0x54550119) AdminRequestUplineChange { userId: uint32; newSponsor: uint32 }
struct (0x5455011a) AdminExecuteUplineChange { userId: uint32 }
struct (0x5455011b) AdminCancelUplineChange { userId: uint32 }
struct (0x5455011c) FlushFunds {}                                                   // anyone (keeper): send the booked shares

// ---------------------------------------------------------------- Vault <-> Member (phase 3)

struct (0x5455020c) MUpgradeCode { version: uint16; code: cell }
struct (0x5455020d) VCompanyFlush { userId: uint32; amount: coins }
struct (0x5455020e) MUplineSwitch { newSponsor: uint32 }
struct (0x5455020f) VUplineChecked { fromId: uint32; subject: uint32; newSponsor: uint32; refuse: uint8; hops: uint32 }
struct (0x54550210) VUplineDone { userId: uint32; newSponsor: uint32 }
// the loop check: from the proposed upline up the sponsor chain (fromId 0 = the Vault, first hop)
struct (0x54550324) MUplineCheck { fromId: uint32; subject: uint32; newSponsor: uint32; hops: uint32 }

// ---------------------------------------------------------------- owner -> fund contract

struct (0x54550601) FundWithdraw { queryId: uint64; amount: coins; to: address; untracked: bool }
struct (0x54550602) FundSetJettonWallet { wallet: address }
struct (0x54550603) FundSetVault { vault: address }
struct (0x54550604) FundWithdrawTon { amount: coins; to: address }

// ---------------------------------------------------------------- events (phase 3)

struct (0x54550418) EvFundChangeRequested { fund: uint8; newAddress: address; executeAfter: uint32 }
struct (0x54550419) EvFundChanged { fund: uint8; newAddress: address }
struct (0x5455041a) EvUpgradeRequested { target: uint8; codeHash: uint256; executeAfter: uint32 }
struct (0x5455041b) EvUpgradeExecuted { target: uint8; codeHash: uint256; version: uint16 }
struct (0x5455041c) EvUpgradeCancelled { target: uint8 }
struct (0x5455041d) EvMemberCodeUpdated { userId: uint32; version: uint16; codeHash: uint256 }
struct (0x5455041e) EvUplineChangeRequested { userId: uint32; newSponsor: uint32; executeAfter: uint32 }
struct (0x5455041f) EvUplineChanged { userId: uint32; oldSponsor: uint32; newSponsor: uint32; childIndex: uint32 }
struct (0x54550420) EvUplineChangeRefused { userId: uint32; newSponsor: uint32; reason: uint8 }
struct (0x54550421) EvFundInflow {
    fund: uint8; kind: uint8; memberId: uint32; fromLevel: uint8; toLevel: uint8; amount: coins; sender: any_address; verified: bool
}
struct (0x54550422) EvFundWithdraw { fund: uint8; withdrawId: uint64; amount: coins; to: address; untracked: bool }
struct (0x54550423) EvFundWithdrawFailed { fund: uint8; withdrawId: uint64; amount: coins }
// ---------------------------------------------------------------- events (phase 3c, D-7: booked fund shares)
// one per booking (paid / free activation, a member's company flush, a bounced batch booked again): the amounts it
// adds to each fund's booked balance; seq is one counter for all funds
struct (0x54550424) EvFundBooked {
    seq: uint32; memberId: uint32; fromLevel: uint8; toLevel: uint8
    buyback: coins; liquidity: coins; community: coins; fees: coins; company: coins
}
// one per batch transfer: the fund's bookings firstSeq..lastSeq (count of them not 0), to its configured address
struct (0x54550425) EvFundFlush { fund: uint8; amount: coins; count: uint32; firstSeq: uint32; lastSeq: uint32; to: any_address }
// a batch transfer bounced: its amount is booked again under rebookSeq (and sent with a later batch)
struct (0x54550426) EvFundFlushFailed { fund: uint8; amount: coins; firstSeq: uint32; lastSeq: uint32; rebookSeq: uint32 }
// fund contract: a batch arrived (verified = sent by the TonSurge Vault)
struct (0x54550427) EvFundBatchInflow {
    fund: uint8; kind: uint8; count: uint32; firstSeq: uint32; lastSeq: uint32; amount: coins; sender: any_address; verified: bool
}

// ============================================================================ v14 phase 4a
//
// D-12 (owner, 3 Dec: "new members receive the latest approved contract directly"): a member deployed after an
// executed Member upgrade receives the current approved code right after its setup (MUpgradeCode, same transaction of
// the Vault), so it runs that code from its second message on; no separate UpgradeMember. Two ways to hold the code,
// chosen per deployment / per upgrade (both supported and tested):
//   - full code: the Vault's "address code" is the Member code itself (every member stores it, about 0.02 TON a year
//     each at 2026 prices); an upgrade sends the whole code (~20 KB, about 0.008 TON of fees per member);
//   - masterchain library: contracts hold a library reference (exotic cell: type 2 + the code's hash), 264 bits; an
//     upgrade sends the reference (about 0.0035 TON per member); the library itself costs about 149 TON a year in
//     masterchain rent at 2026 prices, so it pays off only from about 7,500 members. A library-reference address code
//     must stay published for ever (every new member's first message runs it).
// Either way the address code never changes, so member addresses never change.
// D-14 (owner: no separate registration fee; chosen: the member contract is created at the first activation): a new
// member's first activation (OP_REGISTER, from the member's own wallet) also registers it: the sponsor's contract
// confirms it is a set-up member (MSponsorCheck -> VSponsorOk, one round trip; the Vault stores no member list, so its
// storage does not grow with members), then the Vault assigns the next ID, deploys the contract, sets it up and
// processes the activation, all paid from that activation's TON.
// Gas (owner, 3 Dec: "members pay their own gas, transparent accounting; the keeper only sends cheap triggers"):
//   - deferred work keeps the TON it needs in the member contract (earmarked, gasHeld): a placement waiting 24 h, a
//     24 h layer hold, the company flush; the keeper's trigger then pays only its own receive;
//   - a payout needs PAYOUT_ATTACH of the member's free TON (v13: 0.12; measured need about 0.06);
//   - the activator's contract returns what its activation did not need to the member's wallet (EvActivationGas);
//   - a member contract keeps at most BANK_CAP of free TON; more goes to the Vault's gas pool (VGasReturn,
//     EvGasReturned), out of which the owner funds the keeper (AdminWithdrawTonSurplus): the company no longer pays it.

/// the library reference to a code cell with this (representation) hash
fun libRefOf(codeHash: int): cell {
    return beginCell().storeUint(2, 8).storeUint(codeHash, 256).endCellSpecial();
}

/// a library reference (exotic cell) rather than the code itself
fun isLibRef(c: cell): bool {
    val (_, exotic) = c.beginParseSpecial();
    return exotic;
}

/// the code hash a cell stands for: the library's code hash for a library reference, else the cell's own hash
fun codeHashBehind(c: cell): int {
    val (s, exotic) = c.beginParseSpecial();
    if (!exotic) { return c.hash(); }
    var p = s;
    assert (p.loadUint(8) == 2) throw ERR_CODE_HASH;
    return p.loadUint(256);
}

// first activation of a new member (forward payload of the USDT transfer to the Vault): same 80 bits as an
// activation, with the sponsor's ID in place of the member's ID: op:uint32 sponsor:uint32 fromLevel:uint8 toLevel:uint8
const OP_REGISTER = 0x5455000d
// TON the Vault forwards with the new member's deployment + setup (StateInit, MSetup, MAddChild to the sponsor and its
// MChildLinked back, about 0.012); the rest stays in the new contract as its working balance: a payout needs
// PAYOUT_ATTACH of it in flight (most comes back with VPayoutOk and the jetton excess), so a new member's payouts go
// out at once instead of waiting for the keeper. Part of what the member attaches to its first activation (REG_GAS)
const REG_SETUP_VALUE = 200000000
const REG_GAS = 220000000                  // REG_SETUP_VALUE + the sponsor check round trip + the Vault's two receipts
const UPGRADE_NEW_VALUE = 20000000         // MUpgradeCode to a member deployed after an upgrade (its value)
const NEW_CODE_GAS = 50000000              // + the forward fee of the whole code (~20 KB) when it is not a library reference
const VAULT_DEPLOY_GAS = 10000000          // the Vault's own work when it deploys a member from the incoming value
const ERR_BAD_SPONSOR = 60114          // owner setter only (a bad registration is refunded, never thrown)

struct Registry {
    nextId: uint32                         // the ID the next self-registered member gets (above every imported ID)
    regs: map<uint64, uint64>              // registrations waiting for their sponsor's / wallet record's answer: payId ->
                                           // since << 32 | sponsor (pre-launch L1: the time lets the owner recover a stuck one)
    imported: map<uint32, bool>            // phase 4b: IDs imported while the import window is open (cleared at the close)
    gasReturned: coins                     // TON members returned to the gas pool so far (VGasReturn)
    walletCode: cell                       // phase 4a-2: the wallet-record code (one ID per wallet)
    keeper: KeeperFlow                     // phase 4a-2: payout leftovers to the keeper, up to its ceiling
}

struct (0x5455011d) AdminSetNextUserId { nextId: uint32 }               // owner: start self-registered IDs higher
struct (0x54550211) VGasReturn { userId: uint32 }                       // member -> Vault: surplus TON (the value)
struct (0x54550212) MSponsorCheck { payId: uint64 }                     // Vault -> sponsor: are you a set-up member?
struct (0x54550213) VSponsorOk { payId: uint64; sponsor: uint32; ok: bool }   // sponsor -> Vault (the TON goes back)
struct (0x54550428) EvSelfRegistered { userId: uint32; sponsor: uint32; wallet: any_address; payId: uint64 }
struct (0x54550429) EvGasReturned { userId: uint32; amount: coins }
// Vault: the TON a member attached to an activation (payId links it to the member's EvActivationGas)
struct (0x5455042a) EvGasAttached { payId: uint64; userId: uint32; attached: coins }
// member: what its activation received from the Vault, sent on into the flow (placements, layers, receipt) or kept
// for its own work and earmarks, and returned to the member's wallet
struct (0x5455042b) EvActivationGas { payId: uint64; userId: uint32; received: coins; forwarded: coins; returned: coins }

// Gas model constants (see above). Values are TON (nanoTON).
const BANK_CAP = 200000000                 // free TON a member contract keeps for its own work
const BANK_RETURN_MIN = 50000000           // a surplus is returned once it reaches this (the return costs ~0.004)
const ACT_RETURN_MIN = 10000000            // an activation's unused TON is returned from 0.01 up (cost ~0.0006)
const ACT_KEEP = 10000000                  // margin the activator's contract keeps of its activation (storage, rounding)
const ACT_TAIL_GAS = 40000                 // gas the activation transaction still runs after it measured itself
// v14 pre-launch (review M1): a trusted member handler's compute after a budget check (rest of the handler, the surplus
// return and the storage write) and the forward fee kept per event (an external out message)
const MEM_TAIL_GAS = 40000
const EV_FEE = 1000000                     // 0.001 TON
// v14 pre-launch (review L2): highest ringUp (uint8) a crossline layer walk / ring seek may reach before the company
const RING_UP_MAX = 250
// pre-launch (review M1): a payout's TON must cover the Vault's onVPayOut and the member's VPayoutOk (measured 26,287
// and 19,604 gas at 3 Dec 2026), or the Vault refuses it and it waits in the member's queue
const PAYOUT_VAULT_GAS = 30000
const PAYOUT_OK_GAS = 25000

// ============================================================================ v14 phase 4a-2
//
// One ID per wallet (owner, 3 Dec), enforced on-chain without growing the Vault's storage: every wallet that ever
// gets an ID has a small wallet-record contract (walletrec.tolk) at an address derived from (record code, Vault,
// wallet). The Vault claims the record before an ID gets that wallet: self-registration (after the sponsor check, a
// claim for the newly assigned ID), the migration import (a claim for the imported ID) and the 48 h wallet change (a
// claim for the member's ID on the new wallet); ID 1's own wallet is claimed when the Vault is deployed. The record
// answers the claim: free (or already holding the same ID) -> taken by that ID, ok; held by another ID -> refused.
// A record processes its messages one at a time, so two registrations of one wallet in flight give exactly one ID.
// The claim carries a deploy StateInit (deploy-if-absent) and all the TON of its flow; the record keeps RECORD_KEEP
// for its storage and returns the rest with its answer. Refusals never throw: a registration is refunded in full
// (its provisional ID stays unused: IDs are not contiguous anyway), an import or a wallet change is not carried out.
// A wallet released by a wallet change stays reserved for its ID (documented choice: no release message, so no race
// between a release and a claim; changing back to a former wallet of the same ID works).
const WALLET_CLAIM_COST = 30000000         // 0.03 TON: RECORD_KEEP + the claim (with StateInit) + the answer + receipts
const RECORD_KEEP = 10000000               // 0.01 TON a record keeps for its storage (about 14 years at 2026 prices)
const CLAIM_REG = 1                        // key = payId (self-registration)
const CLAIM_IMPORT = 2                     // key = the imported ID; ctx = ImportCtx
const CLAIM_WALLET_CHANGE = 3              // key = the member's ID
const CLAIM_ROOT = 4                       // ID 1's wallet at deployment
const ERR_RECORD_VAULT = 60116             // wallet record: a claim not from its Vault

// std addresses (267 bits each): 575 bits in practice; only an exotic address could overflow (admin import only)
@overflow1023_policy("suppress")
struct ImportCtx { wallet: any_address; sponsor: uint32; kind: uint8; feeExempt: bool; replyTo: any_address }

struct (0x54550701) WClaim { kind: uint8; key: uint64; id: uint32; ctx: cell? }              // Vault -> record
struct (0x54550702) VWalletClaim {                                                          // record -> Vault
    kind: uint8; key: uint64; id: uint32; holder: uint32; ok: bool; wallet: any_address; ctx: cell?
}
// the claim was refused: the wallet already belongs to `holder`; nothing was deployed or changed for `id`
struct (0x5455042c) EvWalletClaimRefused { kind: uint8; id: uint32; holder: uint32; wallet: any_address }

/// initial data of a wallet record: b{0} + the Vault + the wallet (both fixed: they make the address)
fun walletRecordData(vault: slice, wallet: slice): cell {
    return beginCell().storeBool(false).storeSlice(vault).storeSlice(wallet).endCell();
}

// Payout leftovers to the keeper (owner, 3 Dec: "return to keeper"): the TON members return above BANK_CAP
// (VGasReturn) goes straight to the keeper (the registrar address) while the keeper stays under a ceiling, else to the
// Vault's gas pool as in phase 4a. The Vault cannot read another account's balance, so the keeper reports its own
// (KeeperReport, registrar only); forwarding stops when reported + forwarded since that report would pass the ceiling,
// when the report is older than KEEPER_REPORT_TTL, or when the owner sets the ceiling to 0. A keeper that reports too
// low can at most receive the members' surplus flow it would have got without a ceiling; the owner can stop it at once
// (ceiling 0 or another registrar).
const KEEPER_CEILING_DEFAULT = 50000000000     // 50 TON
const KEEPER_REPORT_TTL = 86400                // a report older than one day stops forwarding
struct (0x5455011e) KeeperReport { balance: coins }                     // registrar (keeper) -> Vault
struct (0x5455011f) AdminSetKeeperCeiling { ceiling: coins }            // owner
struct (0x5455042d) EvGasToKeeper { userId: uint32; amount: coins; keeperEstimate: coins }
struct (0x5455042e) EvKeeperReport { balance: coins }
struct KeeperFlow {
    ceiling: coins
    reported: coins
    sentSince: coins
    reportAt: uint32
    toKeeper: coins                            // total forwarded to the keeper
}

// ============================================================================ v14 phase 4b (migration import)
//
// The switch-over copies every v13 member's identity, place in the tree and matrix progress into v14; no money moves
// (v13 keeps and pays every amount it still holds). Two steps, both only while the import window is open
// (AdminCloseImport, owner only, ends it for good; nothing reopens it):
//   1. identity (AdminImportMember: owner OR registrar, the TON-heavy part: it deploys the member and claims its wallet
//      record, one ID per wallet): ID, wallet, sponsor, kind. The member is set up, not linked, holds no progress.
//   2. progress (AdminImportProgress: owner ONLY, up to MAX_PROGRESS_ITEMS members per message, light): each member's
//      index in its sponsor's list, its own member list, every level (active, frozen, free kind, filled spots, cycles),
//      the free levels granted but not opened, fee-exempt and promo count, and per level the amount v13 still holds
//      ("settled by v13": EvLevelImported.v13Held; v14 holds nothing for it, heldRecycle / l2Held start at 0, so a copied
//      cycle recycles only what v14 itself holds). ID 1 exists since the Vault's deployment: only its progress is copied.
// Every member takes its whole progress in one message and no member-to-member message is sent, so the result does not
// depend on arrival order. Exception: linkViaSponsor, for a member whose sponsor ID was never registered in v13 (it links
// the v13 way, deploying the sponsor's contract with MAddChild). A progress message to a member whose identity is not
// imported yet bounces: EvImportProgressFailed {id} (send it again after the identity).
const CLAIM_IMPORT_MEMBER = 5              // key = the imported ID; ctx = ImportMemberCtx
const ERR_IMPORT_STATE = 60117             // progress for a member that already has progress (or ID 1 copied twice)
const IMPORT_BANK = 50000000               // 0.05 TON: at least this goes with an identity import (the member's gas bank)
const PROGRESS_VALUE = 30000000            // 0.03 TON per member of a progress import (forward + the member's compute)
const MAX_PROGRESS_ITEMS = 100
// security review (3 Dec) H-1 / H-2 / M-1: every import follows checkImport (vault.tolk)
const MAX_USER_ID = 268435456              // 2^28: member IDs stay below it (payout query ids carry the ID)
const FOUNDER_ID = 2                       // the only ID that may be imported as founder (owner, once)
const ERR_ID_TAKEN = 60118                 // an ID imported before, or below nextId after the window
const ERR_TOO_EARLY_RECOVER = 60119        // pre-launch L1: RecoverPayment before REG_RECOVER_AFTER
const ERR_PAYOUTS_PAUSED = 60120           // pre-launch M-5: VPayOut / FlushFunds while the owner paused payouts
const ERR_BAD_ADDRESS = 60121              // pre-launch L-2: not a standard (workchain 0 / -1, 256-bit) address

// v14 pre-launch (review L1): a registration still waiting for its sponsor's / wallet record's answer after this long can
// be recovered by the owner (RecoverPayment): the payer is refunded and the wallet record released
const REG_RECOVER_AFTER = 86400
const WRELEASE_VALUE = 20000000            // 0.02 TON with the release message to a wallet record
struct (0x54550122) RecoverPayment { payId: uint64 }                      // owner: refund a stuck self-registration
struct (0x54550123) AdminPausePayouts { on: bool }                        // owner: emergency brake on USDT leaving
struct (0x54550703) WRelease { id: uint32 }                               // Vault -> wallet record: free it again
struct (0x54550432) EvPaymentRecovered { payId: uint64; payer: any_address; amount: coins; id: uint32 }
struct (0x54550433) EvPayoutsPaused { on: bool }

struct ImportedLevel { active: bool; frozen: bool; freeKind: uint8; spots: uint16; cycles: uint32; v13Held: coins }
struct ImportState {
    maxLevel: uint8
    promoCount: uint8
    feeExempt: bool
    childCount: uint32
    children: map<uint32, uint32>          // index -> member ID, exactly as in v13
    levels: map<uint8, ImportedLevel>
    grants: map<uint8, uint8>              // free levels granted in v13 but not opened yet: level -> free kind
}
struct (0x54550120) AdminImportMember { id: uint32; wallet: any_address; sponsor: uint32; kind: uint8 }
// std addresses in practice (like ImportCtx); only an exotic address could overflow (admin import only)
@overflow1023_policy("suppress")
struct ImportMemberCtx { wallet: any_address; sponsor: uint32; kind: uint8; replyTo: any_address }
struct (0x54550214) MImportSetup { wallet: any_address; sponsor: uint32; kind: uint8 }
struct ProgressItem { childIndex: uint32; linkViaSponsor: bool; state: cell }
struct (0x54550121) AdminImportProgress { count: uint16; items: map<uint32, cell> }     // member ID -> ProgressItem
struct (0x54550216) MImportProgress { id: uint32; childIndex: uint32; linkViaSponsor: bool; state: cell }
struct (0x5455042f) EvMemberImported {
    userId: uint32; sponsor: uint32; childIndex: uint32; childCount: uint32; maxLevel: uint8; kind: uint8
}
struct (0x54550430) EvLevelImported {
    userId: uint32; level: uint8; spots: uint16; cycles: uint32; frozen: bool; freeKind: uint8; v13Held: coins
}
struct (0x54550431) EvImportProgressFailed { id: uint32 }
