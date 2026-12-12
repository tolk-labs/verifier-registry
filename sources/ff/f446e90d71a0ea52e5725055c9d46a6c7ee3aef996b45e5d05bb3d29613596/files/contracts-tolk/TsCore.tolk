tolk 1.5

import "@stdlib/exotic-cells"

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
const MAX_DEPTH = 25
const LAYER_DEPTH = 24
const MAX_PROMO_LEVELS = 12
const MAX_FLUSH = 8
const MAX_RESUME = 16
const MAX_DRAIN = 8

const RESERVE = 20000000
const SELF_GAS = 10000000
const FWD = 2000000
const HEAVY = 50000000
const MID = 25000000
const LIGHT = 15000000
const RESULT_VALUE = 20000000
const REFUND_GAS = 80000000
const TREASURY_GAS = 80000000
const BOOK_VALUE = 20000000
const PLACE_VALUE = 200000000
const SPILL_VALUE = 100000000
const PAYOUT_ATTACH = 80000000

const PAY_Q_NOWALLET = 1
const PAY_Q_GAS = 2

const R_MATRIX = 1
const R_LAYER = 2
const R_L2 = 3
const R_ECOSYSTEM = 4
const R_RESTORE = 5
const TAG_FLUSH = 255

const C_SPILL = 1
const C_LAYER = 2
const C_PLACE = 3
const C_L2 = 4

const G_SPOT1 = 1
const G_LINE3 = 3
const G_LINE2 = 4

const VIA_DIRECT = 0
const VIA_SPILL = 1
const VIA_RECYCLE = 2
const STORM_FULL = 8191

const JETTON_GAS = 50000000
const REFUND_MIN_VALUE = 60000000
const TON_RESERVE = 5000000000
const WALLET_CHANGE_DELAY = 1800
const MIN_SETUP_VALUE = 100000000
const DEFAULT_FEE = 500000
const MAX_FEE = 5000000
const POOL_FEES = 3

const QID_CLAIM = 1152921504606846976
const QID_REFUND = 2305843009213693952
const QID_POOL = 3458764513820540928
const QID_TREASURY = 4611686018427387904
const QID_MASK = 1152921504606846975

const OP_ACTIVATE = 0x54550003
const OP_ACTIVATE_FREE = 0x5455000c

const ERR_NULL = 128
const ERR_INVALID_MSG = 130
const ERR_ACCESS_DENIED = 132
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

const SendDefaultMode = 0
const SendPayFwdFeesSeparately = 1
const SendRemainingValue = 64
const SendRemainingBalance = 128
const ReserveExact = 0

@pure
fun sliceEq(a: slice, b: slice): bool
    asm "SDEQ"

@pure
fun senderAddr(): slice
    asm "INMSG_SRC"

fun slice.loadTactAddrOpt(mutate self): any_address? {
    if (self.preloadUint(2) == 0) {
        self.skipBits(2);
        return null;
    }
    return self.loadAddressAny();
}

fun builder.storeTactAddrOpt(mutate self, a: any_address?): self {
    if (a == null) {
        return self.storeUint(0, 2);
    }
    return self.storeSlice(a as slice);
}

fun sendTact(to: slice, value: int, mode: int, bounce: bool, body: cell?) {
    val b = beginCell()
        .storeUint(1, 2)
        .storeBool(bounce)
        .storeUint(0, 3)
        .storeSlice(to)
        .storeCoins(value)
        .storeUint(0, 105)
        .storeUint(0, 1)
        .storeMaybeRef(body);
    sendRawMessage(b.endCell(), mode);
}

fun sendTactDeploy(to: slice, value: int, mode: int, bounce: bool, code: cell, data: cell, body: cell?) {
    val b = beginCell()
        .storeUint(1, 2)
        .storeBool(bounce)
        .storeUint(0, 3)
        .storeSlice(to)
        .storeCoins(value)
        .storeUint(0, 105)
        .storeUint(2, 2)
        .storeUint(0, 2)
        .storeMaybeRef(code)
        .storeMaybeRef(data)
        .storeUint(0, 1)
        .storeMaybeRef(body);
    sendRawMessage(b.endCell(), mode);
}

fun emitCell(body: cell) {
    sendRawMessage(beginCell().storeUint(15211807202738752817960438464513, 104).storeRef(body).endCell(), 0);
}

fun isStdAddr(a: slice): bool {
    if (a.remainingBitsCount() != 267 || a.remainingRefsCount() != 0) { return false; }
    var s = a;
    if (s.loadUint(3) != 4) { return false; }
    val wc = s.loadInt(8);
    return wc == 0 || wc == -1;
}

fun emitEv<T>(ev: T) {
    emitCell(beginCell().storeAny<T>(ev).endCell());
}

fun bodyOf<T>(msg: T): cell {
    return beginCell().storeAny<T>(msg).endCell();
}

fun memberInitData(id: int, vault: slice): cell {
    return beginCell().storeBool(false).storeInt(id, 257).storeSlice(vault).endCell();
}

fun memberAddressOf(code: cell, id: int, vault: slice): slice {
    val h = StateInit.calcHashCodeData(code, memberInitData(id, vault));
    return address.fromWorkchainAndHash(0, h) as slice;
}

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
    ecosystemOwed: int
    pendingTotal: int
    pendingGas: int
    promoCount: int
    outboxSize: int
    feeExempt: bool
}

struct (0x54550004) Claim {}
struct (0x54550007) ClaimRefund {}
struct (0x54550005) ProcessPending { level: uint8 }
struct (0x54550006) ReleaseHeld { level: uint8 }
struct (0x54550009) FlushEcosystem {}
struct (0x5455000a) Resume {}
struct (0x5455000b) FlushPayout {}
struct (0x54550008) PruneRefund { refundId: uint32 }

struct (0x54550101) AdminImportUser { id: uint32; wallet: any_address; sponsor: uint32; kind: uint8 }
struct (0x5455010b) AdminCloseImport {}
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

struct (0x54550325) MSpillDone { fromId: uint32; seq: uint32; taken: uint32 }
struct SeqPiece {
    level: uint8; dir: uint8; group: uint8; amount: coins; depth: uint8; skip: uint32; at: uint32; gas: coins
}
struct SeqView { count: uint32; oldestAt: uint32; nextSeq: uint32 }
const SEQ_TIMEOUT = 600
const SEQ_SWEEP = 4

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
struct (0x54550316) MLayerCrossBegin { fromId: uint32; activator: uint32; level: uint8; amount: coins }
struct (0x54550317) MLayerCrossAlt {
    fromId: uint32; activator: uint32; level: uint8; amount: coins; k: uint8
    refIdx: uint32; side: uint8; off: uint32; ringUp: uint8
}
struct (0x5455030b) MLayerUp { fromId: uint32; activator: uint32; level: uint8; amount: coins; k: uint8 }
struct (0x5455030e) MLayerCredit { fromId: uint32; activator: uint32; level: uint8; share: coins; k: uint8 }

struct (0x54550323) MLayerCrossStart { fromId: uint32; activator: uint32; level: uint8; amount: coins; activatorIdx: uint32 }
struct (0x54550322) MLayerCrossCredit {
    fromId: uint32; activator: uint32; level: uint8; share: coins; k: uint8
    refIdx: uint32; side: uint8; off: uint32; ringUp: uint8
}
struct (0x5455031d) MLayerPassUp { fromId: uint32; activator: uint32; level: uint8; share: coins; k: uint8; skip: uint8; deadline: uint32 }
struct (0x5455031e) MLayerSeekDeep {
    fromId: uint32; activator: uint32; level: uint8; share: coins; k: uint8
    want: uint8; at: uint8; found: bool; walkRoot: uint32; deadline: uint32
}
struct (0x5455031f) MLayerSeekBack {
    fromId: uint32; activator: uint32; level: uint8; share: coins; k: uint8
    want: uint8; at: uint8; found: bool; walkRoot: uint32; nextIdx: uint32; deadline: uint32
}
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

struct (0x0f8a7ea5) JettonTransfer {
    queryId: uint64
    amount: coins
    destination: any_address
    responseDestination: any_address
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
struct (0x5455040c) EvEcosystem { userId: uint32; amount: coins; kind: uint8; level: uint8; fromUser: uint32 }
struct (0x5455040e) EvDeferred { userId: uint32; queued: uint32 }
struct (0x54550438) EvSpillWaiting { userId: uint32; seq: uint32; level: uint8; group: uint8; amount: coins }
struct (0x54550439) EvSpillReleased { userId: uint32; seq: uint32; taken: uint32; late: bool }
struct (0x54550411) EvFee { userId: uint32; amount: coins }
struct (0x54550414) EvFreeGranted { userId: uint32; level: uint8; kind: uint8 }
struct (0x54550415) EvLevelBurned { userId: uint32; level: uint8; active: bool; heldRecycle: coins; l2Held: coins }
struct (0x5455040d) EvBuyback { userId: uint32; amount: coins; level: uint8; fromUser: uint32 }
struct (0x5455040f) EvPayoutQueued { userId: uint32; payoutId: uint32; amount: coins; reason: uint8 }
struct (0x54550412) EvPayoutConfirmed { userId: uint32; payoutId: uint32; amount: coins }
struct (0x54550413) EvPayoutFailed { userId: uint32; payoutId: uint32; amount: coins }
struct (0x54550410) EvPayoutSent { userId: uint32; payoutId: uint32; amount: coins; to: any_address }
struct (0x54550416) EvLayerHeld { holdId: uint32; target: uint32; level: uint8; activator: uint32; k: uint8; amount: coins; deadline: uint32 }
struct (0x54550417) EvLayerHoldResolved { holdId: uint32; target: uint32; level: uint8; released: bool }

fun levelPriceUsd(level: int): int {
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

const FUND_BUYBACK = 0
const FUND_LIQUIDITY = 1
const FUND_COMMUNITY = 2
const FUND_FEES = 3
const FUND_ECOSYSTEM = 4

const SRC_OTHER = 0
const SRC_BUYBACK = 1
const SRC_LIQUIDITY = 2
const SRC_COMMUNITY = 3
const SRC_ACT_FEE = 4
const SRC_FALLBACK = 5
const SRC_REG_FEE = 6

const QID_FUND = 5764607523034234880
const SEQ_MASK = 268435455

const CHANGE_DELAY = 1800
const TARGET_VAULT = 0
const TARGET_MEMBER = 1

const FUND_NOTIFY_TON = 10000000
const DEFAULT_GAS_BASE = 100000000
const FLUSH_ECOSYSTEM_VALUE = 30000000
const FUND_FLUSH_GAS = 60000000
const FLUSH_SELF_GAS = 30000000
const FUND_FLUSH_MIN = 10000
const SPONSOR_MIN_VALUE = 500000000
const UPGRADE_MEMBER_VALUE = 100000000
const UPGRADE_MEMBER_VALUE_LIB = 50000000

const REFUSE_LOOP = 1
const REFUSE_NOT_MEMBER = 2
const REFUSE_SWITCH = 3

const ERR_BAD_TARGET = 60101
const ERR_CODE_HASH = 60102
const ERR_NO_UPGRADE = 60103
const ERR_BAD_SPONSOR_CHANGE = 60104
const ERR_SPONSOR_BUSY = 60105
const ERR_HOLDS_LEFT = 60106
const ERR_BAD_UPGRADE = 60107
const ERR_FUND_BALANCE = 60109
const ERR_FUND_NO_WALLET = 60110
const ERR_CODE_MISMATCH = 60112
const ERR_FUND_TON = 60113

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

struct (0x54550600) FundTag { kind: uint8; memberId: uint32; fromLevel: uint8; toLevel: uint8 }
struct (0x54550605) FundBatchTag { kind: uint8; count: uint32; firstSeq: uint32; lastSeq: uint32 }

struct PendingUpgrade { codeHash: uint256; executeAfter: uint32 }
struct FundChangeRequest { newAddress: address; executeAfter: uint32 }
struct SponsorChangeRequest { newSponsor: uint32; executeAfter: uint32 }

struct (0x54550112) AdminRequestFundChange { fund: uint8; newAddress: address }
struct (0x54550113) AdminExecuteFundChange { fund: uint8 }
struct (0x54550114) AdminCancelFundChange { fund: uint8 }
struct (0x54550115) AdminRequestUpgrade { target: uint8; codeHash: uint256 }
struct (0x54550116) ExecuteUpgrade { target: uint8; code: cell }
struct (0x54550117) AdminCancelUpgrade { target: uint8 }
struct (0x54550118) UpgradeMember { userId: uint32 }
struct (0x54550119) AdminRequestSponsorChange { userId: uint32; newSponsor: uint32 }
struct (0x5455011a) AdminExecuteSponsorChange { userId: uint32 }
struct (0x5455011b) AdminCancelSponsorChange { userId: uint32 }
struct (0x5455011c) FlushFunds {}

struct (0x5455020c) MUpgradeCode { version: uint16; code: cell }
struct (0x5455020d) VEcosystemFlush { userId: uint32; amount: coins }
struct (0x5455020e) MSponsorSwitch { newSponsor: uint32 }
struct (0x5455020f) VSponsorChangeChecked { fromId: uint32; subject: uint32; newSponsor: uint32; refuse: uint8; hops: uint32 }
struct (0x54550210) VSponsorChangeDone { userId: uint32; newSponsor: uint32 }
struct (0x54550324) MSponsorChangeCheck { fromId: uint32; subject: uint32; newSponsor: uint32; hops: uint32 }

struct (0x54550601) FundWithdraw { queryId: uint64; amount: coins; to: address; untracked: bool }
struct (0x54550602) FundSetJettonWallet { wallet: address }
struct (0x54550603) FundSetVault { vault: address }
struct (0x54550604) FundWithdrawTon { amount: coins; to: address }

struct (0x54550418) EvFundChangeRequested { fund: uint8; newAddress: address; executeAfter: uint32 }
struct (0x54550419) EvFundChanged { fund: uint8; newAddress: address }
struct (0x5455041a) EvUpgradeRequested { target: uint8; codeHash: uint256; executeAfter: uint32 }
struct (0x5455041b) EvUpgradeExecuted { target: uint8; codeHash: uint256; version: uint16 }
struct (0x5455041c) EvUpgradeCancelled { target: uint8 }
struct (0x5455041d) EvMemberCodeUpdated { userId: uint32; version: uint16; codeHash: uint256 }
struct (0x5455041e) EvSponsorChangeRequested { userId: uint32; newSponsor: uint32; executeAfter: uint32 }
struct (0x5455041f) EvSponsorChanged { userId: uint32; oldSponsor: uint32; newSponsor: uint32; childIndex: uint32 }
struct (0x54550420) EvSponsorChangeRefused { userId: uint32; newSponsor: uint32; reason: uint8 }
struct (0x54550421) EvFundInflow {
    fund: uint8; kind: uint8; memberId: uint32; fromLevel: uint8; toLevel: uint8; amount: coins; sender: any_address; verified: bool
}
struct (0x54550422) EvFundWithdraw { fund: uint8; withdrawId: uint64; amount: coins; to: address; untracked: bool }
struct (0x54550423) EvFundWithdrawFailed { fund: uint8; withdrawId: uint64; amount: coins }
struct (0x54550424) EvFundBooked {
    seq: uint32; memberId: uint32; fromLevel: uint8; toLevel: uint8
    buyback: coins; liquidity: coins; community: coins; fees: coins; ecosystem: coins
}
struct (0x54550425) EvFundFlush { fund: uint8; amount: coins; count: uint32; firstSeq: uint32; lastSeq: uint32; to: any_address }
struct (0x54550426) EvFundFlushFailed { fund: uint8; amount: coins; firstSeq: uint32; lastSeq: uint32; rebookSeq: uint32 }
struct (0x54550427) EvFundBatchInflow {
    fund: uint8; kind: uint8; count: uint32; firstSeq: uint32; lastSeq: uint32; amount: coins; sender: any_address; verified: bool
}

fun libRefOf(codeHash: int): cell {
    return beginCell().storeUint(2, 8).storeUint(codeHash, 256).endCellSpecial();
}

fun isLibRef(c: cell): bool {
    val (_, exotic) = c.beginParseSpecial();
    return exotic;
}

fun codeHashBehind(c: cell): int {
    val (s, exotic) = c.beginParseSpecial();
    if (!exotic) { return c.hash(); }
    var p = s;
    assert (p.loadUint(8) == 2) throw ERR_CODE_HASH;
    return p.loadUint(256);
}

const OP_REGISTER = 0x5455000d
const REG_SETUP_VALUE = 200000000
const REG_GAS = 220000000
const UPGRADE_NEW_VALUE = 20000000
const NEW_CODE_GAS = 50000000
const VAULT_DEPLOY_GAS = 10000000
const ERR_BAD_SPONSOR = 60114

struct Registry {
    nextId: uint32
    regs: map<uint64, uint64>
    imported: map<uint32, bool>
    gasReturned: coins
    walletCode: cell
    keeper: KeeperFlow
}

struct (0x5455011d) AdminSetNextUserId { nextId: uint32 }
struct (0x54550211) VGasReturn { userId: uint32 }
struct (0x54550212) MSponsorCheck { payId: uint64 }
struct (0x54550213) VSponsorOk { payId: uint64; sponsor: uint32; ok: bool }
struct (0x54550428) EvSelfRegistered { userId: uint32; sponsor: uint32; wallet: any_address; payId: uint64 }
struct (0x54550429) EvGasReturned { userId: uint32; amount: coins }
struct (0x5455042a) EvGasAttached { payId: uint64; userId: uint32; attached: coins }
struct (0x5455042b) EvActivationGas { payId: uint64; userId: uint32; received: coins; forwarded: coins; returned: coins }

const BANK_CAP = 200000000
const BANK_RETURN_MIN = 50000000
const ACT_RETURN_MIN = 10000000
const ACT_KEEP = 10000000
const ACT_TAIL_GAS = 40000
const MEM_TAIL_GAS = 40000
const EV_FEE = 1000000
const RING_UP_MAX = 250
const PAYOUT_VAULT_GAS = 30000
const PAYOUT_OK_GAS = 25000

const WALLET_CLAIM_COST = 30000000
const RECORD_KEEP = 10000000
const CLAIM_REG = 1
const CLAIM_IMPORT = 2
const CLAIM_WALLET_CHANGE = 3
const CLAIM_ROOT = 4
const ERR_RECORD_VAULT = 60116

@overflow1023_policy("suppress")
struct ImportCtx { wallet: any_address; sponsor: uint32; kind: uint8; feeExempt: bool; replyTo: any_address }

struct (0x54550701) WClaim { kind: uint8; key: uint64; id: uint32; ctx: cell? }
struct (0x54550702) VWalletClaim {
    kind: uint8; key: uint64; id: uint32; holder: uint32; ok: bool; wallet: any_address; ctx: cell?
}
struct (0x5455042c) EvWalletClaimRefused { kind: uint8; id: uint32; holder: uint32; wallet: any_address }

fun walletRecordData(vault: slice, wallet: slice): cell {
    return beginCell().storeBool(false).storeSlice(vault).storeSlice(wallet).endCell();
}

const KEEPER_CEILING_DEFAULT = 50000000000
const KEEPER_REPORT_TTL = 86400
struct (0x5455011e) KeeperReport { balance: coins }
struct (0x5455011f) AdminSetKeeperCeiling { ceiling: coins }
struct (0x5455042d) EvGasToKeeper { userId: uint32; amount: coins; keeperEstimate: coins }
struct (0x5455042e) EvKeeperReport { balance: coins }
struct KeeperFlow {
    ceiling: coins
    reported: coins
    sentSince: coins
    reportAt: uint32
    toKeeper: coins
}

const CLAIM_IMPORT_MEMBER = 5
const ERR_IMPORT_STATE = 60117
const IMPORT_BANK = 50000000
const PROGRESS_VALUE = 30000000
const MAX_PROGRESS_ITEMS = 100
const MAX_USER_ID = 268435456
const FOUNDER_ID = 2
const ERR_ID_TAKEN = 60118
const ERR_TOO_EARLY_RECOVER = 60119
const ERR_PAYOUTS_PAUSED = 60120
const ERR_BAD_ADDRESS = 60121

const REG_RECOVER_AFTER = 86400
const WRELEASE_VALUE = 20000000
struct (0x54550122) RecoverPayment { payId: uint64 }
struct (0x54550123) AdminPausePayouts { on: bool }
struct (0x54550703) WRelease { id: uint32 }
struct (0x54550432) EvPaymentRecovered { payId: uint64; payer: any_address; amount: coins; id: uint32 }
struct (0x54550433) EvPayoutsPaused { on: bool }

struct ImportedLevel { active: bool; frozen: bool; freeKind: uint8; spots: uint16; cycles: uint32; v13Held: coins }
struct ImportState {
    maxLevel: uint8
    promoCount: uint8
    feeExempt: bool
    childCount: uint32
    children: map<uint32, uint32>
    levels: map<uint8, ImportedLevel>
    grants: map<uint8, uint8>
}
struct (0x54550120) AdminImportMember { id: uint32; wallet: any_address; sponsor: uint32; kind: uint8 }
@overflow1023_policy("suppress")
struct ImportMemberCtx { wallet: any_address; sponsor: uint32; kind: uint8; replyTo: any_address }
struct (0x54550214) MImportSetup { wallet: any_address; sponsor: uint32; kind: uint8 }
struct ProgressItem { childIndex: uint32; linkViaSponsor: bool; state: cell }
struct (0x54550121) AdminImportProgress { count: uint16; items: map<uint32, cell> }
struct (0x54550216) MImportProgress { id: uint32; childIndex: uint32; linkViaSponsor: bool; state: cell }
struct (0x5455042f) EvMemberImported {
    userId: uint32; sponsor: uint32; childIndex: uint32; childCount: uint32; maxLevel: uint8; kind: uint8
}
struct (0x54550430) EvLevelImported {
    userId: uint32; level: uint8; spots: uint16; cycles: uint32; frozen: bool; freeKind: uint8; v13Held: coins
}
struct (0x54550431) EvImportProgressFailed { id: uint32 }

struct PreregEntry { id: uint32; sponsor: uint32; pending: uint64 }
struct (0x54550124) AdminAddPrereg { entries: map<uint256, PreregEntry> }
struct (0x54550125) AdminRemovePrereg { walletHash: uint256 }
struct (0x54550126) RegistrarImportPrereg { wallet: any_address }
struct (0x54550434) EvPreregAdded { count: uint32; total: uint32 }
struct (0x54550435) EvPreregUsed { walletHash: uint256; id: uint32; sponsor: uint32; how: uint8 }
struct (0x54550436) EvPreregRemoved { walletHash: uint256; id: uint32 }
const CLAIM_PREREG_IMPORT = 6
const PREREG_IMPORTING = 0xFFFFFFFFFFFFFFFF
const PREREG_BY_REGISTRATION = 1
const PREREG_BY_IMPORT = 2
const ERR_PREREG_BAD = 60122
const ERR_PREREG_TAKEN = 60123
const ERR_PREREG_UNKNOWN = 60124
const ERR_PREREG_BUSY = 60125
struct (0x54550127) AdminResetPrereg { walletHash: uint256; remove: bool }
struct (0x54550437) EvPreregRefused { walletHash: uint256; id: uint32; reason: uint8 }
const PREREG_PROBE_FLAG = 0x4000000000000000
const PREREG_PROBE_COST = 20000000
const PREREG_REFUSED_EXISTS = 1
const PREREG_REFUSED_SPONSOR = 2
const PREREG_REFUSED_TON = 3
const PREREG_REFUSED_WALLET = 4
const ERR_PREREG_SPONSOR = 60126
