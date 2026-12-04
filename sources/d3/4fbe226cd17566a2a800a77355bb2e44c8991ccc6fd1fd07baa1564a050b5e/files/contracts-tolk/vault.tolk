// ============================================================================
//  TONSurge v14 (Tolk port, phase 1: exact v13 parity) — Vault (one contract)
//
//  Line-by-line port of contracts/vault.tact (v13 mainnet). Holds all USDT, the three pools and the settings;
//  receives payments, pays withdrawals and deploys Member contracts. See vault.tact for the invariants.
//
//  Differences from the Tact build (none observable through messages, events or getters):
//    - storage layout (globals, see loadStorage / saveStorage);
//    - the Member code is kept in the Vault's data (set at deployment) instead of being compiled into the
//      Vault's code, so a later phase can deploy new members with new code (SPEC-v14 §4).
//  Phase 3 (SPEC-v14 §3-§4), marked "v14 phase 3":
//    - routing to five fund contracts (Company, Fees, Buyback, Liquidity, Community; addresses in the deploy data,
//      changed with a 48 h request -> execute / cancel); there is no treasury any more: ID 1's wallet is a member
//      wallet like any other (ID 1's income), company money (fallback) reaches the Company fund via VCompanyFlush;
//    - 48 h timelocked code upgrade of the Vault and of the Member code (applied per member, UpgradeMember);
//    - upline change (owner: 48 h request -> execute / cancel, on-chain loop check, one change at a time): removed in
//      phase 3b (3 Dec 2026 morning), restored in phase 3d (owner's final decision, 3 Dec 2026 afternoon).
//  Phase 3c (owner, 3 Dec 2026): the fund shares are booked here and sent in batches (FlushFunds, D-7 / D-13); only
//  the owner executes an approved upgrade (D-11); the burn of paid / Genesis positions is gone (D-9).
//  Phase 4a (owner, 3 Dec 2026): the Member code is a masterchain library (D-12: members are deployed with a
//  library reference; an upgrade sends a reference; new members get the current approved code right after setup);
//  a new member registers with its first paid activation (D-14, OP_REGISTER: no registration fee; its sponsor's contract
//  confirms the sponsor, so the Vault's storage still does not grow with members); the TON members return from their
//  contracts is counted in a gas pool (VGasReturn).
// ============================================================================
tolk 1.5

import "common"
import "@stdlib/gas-payments"     // pre-launch (review M1): ACCEPT after the sender check

// ---------------------------------------------------------------- storage (globals)

global gOwner: slice
global gJettonWallet: any_address?
global gRegistrar: any_address?
global gGasPerLevel: int
global gGasBase: int
global gPublicStart: int
global gPaused: bool
global gFee: int
global gImportOpen: bool
global gPoolBuyback: int
global gPoolLiquidity: int
global gPoolCommunity: int
global gLiabilities: int
global gRefundsOwed: int
global gFees: int
global gNextPayId: int
global gNextRefundId: int
global gPayments: map<uint64, Cell<Payment>>                  // in flight only (deleted on result)
global gRefunds: map<uint32, Cell<RefundRecord>>              // in flight only (pruned after 1 day)
global gStuckRefunds: map<bits267, coins>                    // key: the payer's address (Tact map<Address, ..>)
global gWalletChanges: map<uint32, Cell<WalletChangeRequest>>
global gMemberCode: cell                 // the Member "address code": every member is deployed with it, forever
global gFunds: Funds                     // v14 phase 3
global gV: VaultV14                      // v14 phase 3
global gReg: Registry                    // v14 phase 4a (D-14): next member ID, registrations in flight, gas pool

// transaction-local
global gMsgValue: int         // Tact context().value

struct Funds { buyback: slice; liquidity: slice; community: slice; fees: slice; company: slice }

struct VaultV14 {
    poolCompany: int                                   // Company money booked for the Company fund (in liabilities)
    memberVersion: int                                 // Member code version (0 = the address code)
    fundChanges: map<uint8, FundChangeRequest>
    upgrades: map<uint8, PendingUpgrade>               // TARGET_VAULT / TARGET_MEMBER
    memberCurrent: cell?                               // the Member code UpgradeMember applies
    // v14 phase 3c (D-7): booking numbers. nextSeq is one counter for all funds (EvFundBooked.seq); per fund the last
    // booking number already sent (flushedTo) and how many bookings with an amount for it wait (count)
    nextSeq: int
    seqs: FundSeqs
    // v14 phase 3 / 3d: upline change
    uplineBusy: int                                    // member whose upline change is in flight (0 = none)
    uplineChanges: map<uint32, UplineChangeRequest>
    payoutsPaused: bool                                // pre-launch (review M-5): owner's emergency brake on USDT leaving
    uplineSwitching: bool                              // pre-launch (review M-4): the loop check passed, the switch is on
}

struct FundSeq { flushedTo: uint32; count: uint32 }
struct FundSeqs { s0: FundSeq; s1: FundSeq; s2: FundSeq; s3: FundSeq; s4: FundSeq }

// funds cell: buyback liquidity community ^(fees company)  (std addresses)
fun loadFunds(c: cell): Funds {
    var s = c.beginParse();
    val bb = s.loadAddress() as slice;
    val lq = s.loadAddress() as slice;
    val cm = s.loadAddress() as slice;
    var t = s.loadRef().beginParse();
    return { buyback: bb, liquidity: lq, community: cm, fees: t.loadAddress() as slice, company: t.loadAddress() as slice };
}

fun fundsCell(): cell {
    return beginCell()
        .storeSlice(gFunds.buyback).storeSlice(gFunds.liquidity).storeSlice(gFunds.community)
        .storeRef(beginCell().storeSlice(gFunds.fees).storeSlice(gFunds.company).endCell())
        .endCell();
}

// Layout (initialized, first bit 1):
//   root:  1 | liabilities:coins refundsOwed:coins fees:coins nextPayId:uint64 nextRefundId:uint32 importOpen:bool
//          config:VaultConfig payments:dict refunds:dict ^addrs ^ext
//   addrs: owner:MsgAddress jettonWallet:(Tact Address?) ^funds ^v14
//   ext:   registrar:(Tact Address?) pools:Pools stuckRefunds:dict walletChanges:dict ^memberCode
//   v14:   poolCompany:coins memberVersion:uint16 fundChanges:dict upgrades:dict memberCurrent:(Maybe ^Cell)
//          nextSeq:uint32 seqs:5 x (flushedTo:uint32 count:uint32)   (phase 3c)
//          uplineBusy:uint32 uplineChanges:dict                        (phase 3d)
//   reg:   nextId:uint32 regs:dict imported:dict gasReturned:coins keeper:KeeperFlow ^walletCode   (phase 4a / 4a-2 / 4b)
// Deployment data (uninitialized):
//   0 | owner:MsgAddress id1Wallet:MsgAddress ^memberCode ^funds ^walletCode   (phase 4a-2: + the wallet-record code)
fun loadStorage(runInit: bool) {
    var s = contract.getData().beginParse();
    if (!s.loadBool()) {
        // init(owner, ID 1's wallet, Member address code, the five fund contracts)
        val owner = s.loadAddressAny() as slice;
        val id1Wallet = s.loadAddressAny() as slice;
        assert (isStdAddr(owner) && isStdAddr(id1Wallet)) throw ERR_BAD_ADDRESS;   // pre-launch L-2: deploy data
        gMemberCode = s.loadRef();
        gFunds = loadFunds(s.loadRef());
        val walletCode = s.loadRef();
        s.assertEnd();
        gOwner = owner;
        val z: FundSeq = { flushedTo: 0, count: 0 };
        gV = {
            poolCompany: 0, memberVersion: 0, fundChanges: [], upgrades: [], memberCurrent: null,
            nextSeq: 1, seqs: { s0: z, s1: z, s2: z, s3: z, s4: z },
            uplineBusy: 0, uplineChanges: [], payoutsPaused: false, uplineSwitching: false
        };
        gJettonWallet = null;
        gRegistrar = null;
        gPoolBuyback = 0;
        gPoolLiquidity = 0;
        gPoolCommunity = 0;
        gGasPerLevel = 250000000;     // ton("0.25")
        gGasBase = DEFAULT_GAS_BASE;  // v14 phase 3c: 0.1 TON again (as v13): an activation only books the fund shares
        gPublicStart = 0;
        gPaused = false;
        gFee = DEFAULT_FEE;
        gImportOpen = true;
        gLiabilities = 0;
        gRefundsOwed = 0;
        gFees = 0;
        gNextPayId = 1;
        gNextRefundId = 1;
        gPayments = [];
        gRefunds = [];
        gStuckRefunds = [];
        gWalletChanges = [];
        gReg = {
            nextId: 2, regs: [], imported: [], gasReturned: 0, walletCode: walletCode,
            keeper: { ceiling: KEEPER_CEILING_DEFAULT, reported: 0, sentSince: 0, reportAt: 0, toKeeper: 0 }
        };
        if (runInit) {
            // ID 1: company root (all levels, never frozen). v14 phase 3: its wallet is ID 1's own wallet; company
            // money goes to the Company fund
            val me = contract.getAddress() as slice;
            val data = memberInitData(ROOT_ID, me);
            val h = StateInit.calcHashCodeData(gMemberCode, data);
            sendTactDeploy(address.fromWorkchainAndHash(0, h) as slice, 500000000, SendDefaultMode, false,
                gMemberCode, data, bodyOf(MSetup { wallet: id1Wallet as any_address, sponsor: 0, kind: KIND_ROOT, feeExempt: true }));
            // phase 4a-2: ID 1's own wallet belongs to ID 1 (nobody can register another ID with it)
            claimWallet(id1Wallet, CLAIM_ROOT, 0, ROOT_ID, null, WALLET_CLAIM_COST, SendDefaultMode);
        }
        return;
    }
    gLiabilities = s.loadCoins();
    gRefundsOwed = s.loadCoins();
    gFees = s.loadCoins();
    gNextPayId = s.loadUint(64);
    gNextRefundId = s.loadUint(32);
    gImportOpen = s.loadBool();
    gGasPerLevel = s.loadCoins();
    gGasBase = s.loadCoins();
    gPublicStart = s.loadUint(32);
    gPaused = s.loadBool();
    gFee = s.loadCoins();
    gPayments = createMapFromLowLevelDict(s.loadDict());
    gRefunds = createMapFromLowLevelDict(s.loadDict());
    var a = s.loadRef().beginParse();
    gOwner = a.loadAddressAny() as slice;
    gJettonWallet = a.loadTactAddrOpt();
    gFunds = loadFunds(a.loadRef());
    var v = a.loadRef().beginParse();
    gV = {
        poolCompany: v.loadCoins(), memberVersion: v.loadUint(16),
        fundChanges: createMapFromLowLevelDict(v.loadDict()), upgrades: createMapFromLowLevelDict(v.loadDict()),
        memberCurrent: v.loadMaybeRef(),
        nextSeq: v.loadUint(32), seqs: v.loadAny<FundSeqs>(),
        uplineBusy: v.loadUint(32), uplineChanges: createMapFromLowLevelDict(v.loadDict()),
        payoutsPaused: v.loadBool(),                                 // pre-launch M-5
        uplineSwitching: v.loadBool()                                // pre-launch M-4
    };
    var e = s.loadRef().beginParse();
    gRegistrar = e.loadTactAddrOpt();
    gPoolBuyback = e.loadCoins();
    gPoolLiquidity = e.loadCoins();
    gPoolCommunity = e.loadCoins();
    gStuckRefunds = createMapFromLowLevelDict(e.loadDict());
    gWalletChanges = createMapFromLowLevelDict(e.loadDict());
    gMemberCode = e.loadRef();
    var r = e.loadRef().beginParse();                               // v14 phase 4a / 4a-2
    gReg = {
        nextId: r.loadUint(32), regs: createMapFromLowLevelDict(r.loadDict()), imported: createMapFromLowLevelDict(r.loadDict()),
        gasReturned: r.loadCoins(),
        keeper: r.loadAny<KeeperFlow>(), walletCode: r.loadRef()
    };
}

fun saveStorage() {
    val v = beginCell()
        .storeCoins(gV.poolCompany)
        .storeUint(gV.memberVersion, 16)
        .storeDict(gV.fundChanges.toLowLevelDict())
        .storeDict(gV.upgrades.toLowLevelDict())
        .storeMaybeRef(gV.memberCurrent)
        .storeUint(gV.nextSeq, 32)
        .storeAny<FundSeqs>(gV.seqs)
        .storeUint(gV.uplineBusy, 32)                       // phase 3d
        .storeDict(gV.uplineChanges.toLowLevelDict())
        .storeBool(gV.payoutsPaused)                        // pre-launch M-5
        .storeBool(gV.uplineSwitching)                      // pre-launch M-4
        .endCell();
    val a = beginCell()
        .storeSlice(gOwner)
        .storeTactAddrOpt(gJettonWallet)
        .storeRef(fundsCell())
        .storeRef(v)
        .endCell();
    val e = beginCell()
        .storeTactAddrOpt(gRegistrar)
        .storeCoins(gPoolBuyback)
        .storeCoins(gPoolLiquidity)
        .storeCoins(gPoolCommunity)
        .storeDict(gStuckRefunds.toLowLevelDict())
        .storeDict(gWalletChanges.toLowLevelDict())
        .storeRef(gMemberCode)
        .storeRef(beginCell()                                       // v14 phase 4a / 4a-2
            .storeUint(gReg.nextId, 32)
            .storeDict(gReg.regs.toLowLevelDict())
            .storeDict(gReg.imported.toLowLevelDict())               // phase 4b
            .storeCoins(gReg.gasReturned)
            .storeAny<KeeperFlow>(gReg.keeper)
            .storeRef(gReg.walletCode)
            .endCell())
        .endCell();
    val root = beginCell()
        .storeBool(true)
        .storeCoins(gLiabilities)
        .storeCoins(gRefundsOwed)
        .storeCoins(gFees)
        .storeUint(gNextPayId, 64)
        .storeUint(gNextRefundId, 32)
        .storeBool(gImportOpen)
        .storeCoins(gGasPerLevel)
        .storeCoins(gGasBase)
        .storeUint(gPublicStart, 32)
        .storeBool(gPaused)
        .storeCoins(gFee)
        .storeDict(gPayments.toLowLevelDict())
        .storeDict(gRefunds.toLowLevelDict())
        .storeRef(a)
        .storeRef(e)
        .endCell();
    contract.setData(root);
}

// ---------------------------------------------------------------- internals

fun myAddr(): slice {
    return contract.getAddress() as slice;
}

fun memberAddr(id: int): slice {
    return memberAddressOf(gMemberCode, id, myAddr());
}

// phase 4a-2: the wallet record of `wallet` (one ID per wallet)
fun walletRecAddr(wallet: slice): slice {
    val h = StateInit.calcHashCodeData(gReg.walletCode, walletRecordData(myAddr(), wallet));
    return address.fromWorkchainAndHash(0, h) as slice;
}

// claim `wallet` for `id` (deploy-if-absent); the record answers VWalletClaim with kind / key / id / ctx
fun claimWallet(wallet: slice, kind: int, key: int, id: int, ctx: cell?, value: int, mode: int) {
    sendTactDeploy(walletRecAddr(wallet), value, mode, true, gReg.walletCode, walletRecordData(myAddr(), wallet),
        bodyOf(WClaim { kind: kind, key: key, id: id, ctx: ctx }));
}

fun requireOwner() {
    assert (sliceEq(senderAddr(), gOwner)) throw ERR_ACCESS_DENIED;    // Tact Ownable: 132
}

fun emptyPayloadV(): slice {
    return beginCell().storeBool(false).endCell().beginParse();
}

fun toMember(id: int, body: cell) {
    sendTact(memberAddr(id), 0, SendRemainingValue, false, body);
}

fun sendJetton(to: slice, amount: int, queryId: int) {
    sendJettonFwd(to, amount, queryId, 1, emptyPayloadV());
    // 1 nanoTON: the receiver gets a transfer notification, so wallets list the incoming USDT
}

// v14 phase 3: transfers to fund contracts carry the FundTag and enough forward TON for the fund to count them
fun sendJettonTagged(to: slice, amount: int, queryId: int, payload: slice) {
    sendJettonFwd(to, amount, queryId, FUND_NOTIFY_TON, payload);
}

fun sendJettonFwd(to: slice, amount: int, queryId: int, forwardTon: int, payload: slice) {
    assert (gJettonWallet != null) throw ERR_NULL;          // Tact `self.jettonWallet!!`
    sendTact(gJettonWallet! as slice, JETTON_GAS, SendPayFwdFeesSeparately, true, bodyOf(JettonTransfer {
        queryId: queryId, amount: amount, destination: to as any_address, responseDestination: to as any_address,
        customPayload: null, forwardTonAmount: forwardTon, forwardPayload: payload
    }));
}

fun stuckOf(a: slice): int {
    val b = gStuckRefunds.get(a as bits267);
    return b.isFound ? b.loadValue() as int : 0;
}

fun sendRefundTransfer(to: slice, amount: int) {
    val id = gNextRefundId;
    gNextRefundId = id + 1;
    gRefunds.set(id, RefundRecord { to: to as any_address, amount: amount, at: blockchain.now() }.toCell());
    sendJetton(to, amount, QID_REFUND + id);
}

// pre-launch (review L1): a refund the payer claims later (ClaimRefund) because no TON is left to send it now
fun keepRefundStuck(to: slice, amount: int) {
    gStuckRefunds.set(to as bits267, stuckOf(to) + amount);
    gRefundsOwed += amount;
    emitEv(EvRefund { to: to as any_address, amount: amount, stuck: true });
}

// payWithInbound: the payer's own TON pays the transfer (else the refund waits for ClaimRefund);
// otherwise the Vault pays it
fun refund(to: slice, amount: int, payWithInbound: bool) {
    if (amount == 0) { return; }
    if (payWithInbound && gMsgValue < REFUND_MIN_VALUE) {
        gStuckRefunds.set(to as bits267, stuckOf(to) + amount);
        gRefundsOwed += amount;
        emitEv(EvRefund { to: to as any_address, amount: amount, stuck: true });
        return;
    }
    sendRefundTransfer(to, amount);
    emitEv(EvRefund { to: to as any_address, amount: amount, stuck: false });
}

// ======================================================== receivers

// phase 4b (security review 3 Dec: H-1, H-2, M-1): the rules every import follows.
// While the import window is open: owner or registrar; the registrar (a hot key) imports NORMAL members only; Genesis and
// the founder (ID 2 only, once) only by the owner; an ID can be imported once (ids imported in the window are listed and
// refused again; the list is cleared at the close). After the close: the owner only, normal members only, a fresh ID
// (>= nextId, above every existing one). IDs stay below MAX_USER_ID. Sponsors may be a later ID (Genesis), as in v13.
fun checkImport(id: int, sponsor: int, kind: int) {
    val isOwner = sliceEq(senderAddr(), gOwner);
    val isRegistrar = gRegistrar != null && sliceEq(senderAddr(), gRegistrar! as slice);
    assert (isOwner || isRegistrar) throw ERR_NOT_AUTHORIZED;
    assert (id > ROOT_ID && id < MAX_USER_ID && sponsor != 0 && sponsor != id && sponsor < MAX_USER_ID) throw ERR_BAD_ID;
    assert (kind == KIND_NORMAL || kind == KIND_GENESIS || kind == KIND_FOUNDER) throw ERR_BAD_KIND;
    if (gImportOpen) {
        assert (kind == KIND_NORMAL || isOwner) throw ERR_NOT_AUTHORIZED;
        assert (kind != KIND_FOUNDER || id == FOUNDER_ID) throw ERR_BAD_KIND;
        assert (!gReg.imported.exists(id)) throw ERR_ID_TAKEN;
        gReg.imported.set(id, true);
    } else {
        assert (isOwner) throw ERR_IMPORT_CLOSED;
        assert (kind == KIND_NORMAL) throw ERR_GENESIS_ONLY_IMPORT;
        assert (id >= gReg.nextId) throw ERR_ID_TAKEN;
    }
    // v14 phase 4a: self-registered IDs continue above every imported ID
    if (id >= gReg.nextId) { gReg.nextId = id + 1; }
}

// v13 import message (one step: identity + setup; no progress). Rules: checkImport.
fun onAdminImportUser(msg: AdminImportUser) {
    checkImport(msg.id, msg.sponsor, msg.kind);
    assert (isStdAddr(msg.wallet as slice)) throw ERR_BAD_ADDRESS;              // pre-launch L-2
    // phase 4a: + the current code, if any; phase 4a-2: + the wallet record's claim
    assert (gMsgValue >= MIN_SETUP_VALUE + newCodeCost() + WALLET_CLAIM_COST) throw ERR_ATTACH_01;
    // phase 4a-2: the wallet must not belong to another ID; the member is deployed when its record agrees
    // (members imported while the import window is open are the pre-registered ones: feeExempt marker)
    val ctx = ImportCtx {
        wallet: msg.wallet, sponsor: msg.sponsor, kind: msg.kind, feeExempt: gImportOpen, replyTo: senderAddr() as any_address
    }.toCell();
    claimWallet(msg.wallet as slice, CLAIM_IMPORT, msg.id, msg.id, ctx, 0, SendRemainingValue);
}

// v14 phase 4b, step 1: a v13 member's identity (owner OR registrar; only while the import window is open). The TON-heavy
// part: it deploys the member (at least IMPORT_BANK goes with it as its gas bank) and claims its wallet record first
// (one ID per wallet). No progress: that comes with AdminImportProgress (owner only).
fun onAdminImportMember(msg: AdminImportMember) {
    assert (gImportOpen) throw ERR_IMPORT_CLOSED;              // a migration message: the window only
    checkImport(msg.id, msg.sponsor, msg.kind);
    assert (isStdAddr(msg.wallet as slice)) throw ERR_BAD_ADDRESS;              // pre-launch L-2
    assert (gMsgValue >= IMPORT_BANK + newCodeCost() + WALLET_CLAIM_COST) throw ERR_ATTACH_01;
    val ctx = ImportMemberCtx { wallet: msg.wallet, sponsor: msg.sponsor, kind: msg.kind, replyTo: senderAddr() as any_address }.toCell();
    claimWallet(msg.wallet as slice, CLAIM_IMPORT_MEMBER, msg.id, msg.id, ctx, 0, SendRemainingValue);
}

// phase 4b: deploy an imported member with its identity (same address code and upgrade handling as deployMember)
fun deployImported(id: int, c: ImportMemberCtx) {
    val data = memberInitData(id, myAddr());
    val h = StateInit.calcHashCodeData(gMemberCode, data);
    val addr = address.fromWorkchainAndHash(0, h) as slice;
    val setup = bodyOf(MImportSetup { wallet: c.wallet, sponsor: c.sponsor, kind: c.kind });
    if (gV.memberVersion == 0 || gV.memberCurrent == null) {
        sendTactDeploy(addr, 0, SendRemainingValue, true, gMemberCode, data, setup);
        return;
    }
    sendTactDeploy(addr, gMsgValue - newCodeCost() - VAULT_DEPLOY_GAS, SendPayFwdFeesSeparately, true,
        gMemberCode, data, setup);
    sendTact(addr, UPGRADE_NEW_VALUE, SendPayFwdFeesSeparately, false,
        bodyOf(MUpgradeCode { version: gV.memberVersion, code: gV.memberCurrent! }));
}

// v14 phase 4b, step 2: the progress of up to MAX_PROGRESS_ITEMS members (owner ONLY; only while the import window is
// open): each member gets its own message (PROGRESS_VALUE). A member whose identity is not imported yet bounces it
// (EvImportProgressFailed).
fun onAdminImportProgress(msg: AdminImportProgress) {
    requireOwner();
    assert (gImportOpen) throw ERR_IMPORT_CLOSED;
    assert (msg.count >= 1 && msg.count <= MAX_PROGRESS_ITEMS) throw ERR_IMPORT_STATE;
    assert (gMsgValue >= msg.count * (PROGRESS_VALUE + FWD)) throw ERR_ATTACH_01;
    var n = 0;
    var r = msg.items.findFirst();
    while (r.isFound) {
        val id = r.getKey();
        assert (id >= ROOT_ID && id < MAX_USER_ID) throw ERR_BAD_ID;
        val it = ProgressItem.fromCell(r.loadValue());
        sendTact(memberAddr(id), PROGRESS_VALUE, SendPayFwdFeesSeparately, true, bodyOf(MImportProgress {
            id: id, childIndex: it.childIndex, linkViaSponsor: it.linkViaSponsor, state: it.state
        }));
        n += 1;
        r = msg.items.iterateNext(r);
    }
    assert (n == msg.count) throw ERR_IMPORT_STATE;
}

// what the current-code message to a new member costs (its value + forward fee): nothing before an upgrade
fun newCodeCost(): int {
    if (gV.memberVersion == 0 || gV.memberCurrent == null) { return 0; }
    return isLibRef(gV.memberCurrent!) ? UPGRADE_NEW_VALUE + 2 * FWD : UPGRADE_NEW_VALUE + NEW_CODE_GAS;
}

// v14 phase 4a (D-12): deploy + set up a member with the address code (its address never changes); after an executed
// Member upgrade the member also gets the current approved code (a library reference) right after its setup: same
// sender and receiver, so it arrives after MSetup and before anything else this Vault sends it. value 0 + mode 64:
// the rest of the incoming value goes with the deployment (the upgrade message, if any, takes UPGRADE_NEW_VALUE of it)
fun deployMember(id: int, wallet: any_address, sponsor: int, kind: int, feeExempt: bool, value: int, mode: int) {
    val data = memberInitData(id, myAddr());
    val h = StateInit.calcHashCodeData(gMemberCode, data);
    val addr = address.fromWorkchainAndHash(0, h) as slice;
    val setup = bodyOf(MSetup { wallet: wallet, sponsor: sponsor, kind: kind, feeExempt: feeExempt });
    if (gV.memberVersion == 0 || gV.memberCurrent == null) {
        sendTactDeploy(addr, value, mode, true, gMemberCode, data, setup);
        return;
    }
    val up = bodyOf(MUpgradeCode { version: gV.memberVersion, code: gV.memberCurrent! });
    if (mode == SendRemainingValue) {
        // deployment with the incoming value minus the upgrade message and its forward fee
        sendTactDeploy(addr, gMsgValue - newCodeCost() - VAULT_DEPLOY_GAS, SendPayFwdFeesSeparately, true,
            gMemberCode, data, setup);
        sendTact(addr, UPGRADE_NEW_VALUE, SendPayFwdFeesSeparately, false, up);
        return;
    }
    sendTactDeploy(addr, value, mode, true, gMemberCode, data, setup);
    sendTact(addr, UPGRADE_NEW_VALUE, SendPayFwdFeesSeparately, false, up);
}

fun onJettonTransferNotification(msg: JettonTransferNotification) {
    if (gJettonWallet == null || !sliceEq(senderAddr(), gJettonWallet! as slice)) { return; }
    val payer = msg.sender as slice;
    var p: slice = msg.forwardPayload;
    if (p.remainingBitsCount() >= 1) {
        if (p.loadBool()) {
            if (p.remainingRefsCount() < 1) { refund(payer, msg.amount, true); return; }
            p = p.loadRef().beginParse();
        }
    }
    if (p.remainingBitsCount() < 80) { refund(payer, msg.amount, true); return; }
    val op = p.loadUint(32);
    val userId = p.loadUint(32);
    val fromLevel = p.loadUint(8);
    val toLevel = p.loadUint(8);
    if (op == OP_REGISTER) { onRegister(payer, msg.amount, userId, fromLevel, toLevel); return; }
    val free = op == OP_ACTIVATE_FREE;
    if ((op != OP_ACTIVATE && !free) || gPaused || fromLevel < 1 || toLevel > MAX_LEVEL || fromLevel > toLevel || userId <= ROOT_ID) {
        refund(payer, msg.amount, true);
        return;
    }
    var total = 0;
    var lvl = fromLevel;
    if (!free) {
        while (lvl <= toLevel) { total += levelPriceUsd(lvl); lvl += 1; }
    }
    val n = toLevel - fromLevel + 1;
    if (msg.amount < total || gMsgValue < gGasBase + gGasPerLevel * n) {
        refund(payer, msg.amount, true);
        return;
    }
    // the fee is per level, paid by everyone. Up to the fee above the price is kept with the payment until the
    // member contract answers; anything beyond price + fee is refunded now
    val fee = gFee * n;
    var extra = msg.amount - total;
    if (extra > fee) { refund(payer, extra - fee, false); extra = fee; }

    val payId = gNextPayId;
    gNextPayId = payId + 1;
    gPayments.set(payId, Payment {
        userId: userId, payer: payer as any_address, total: total, fromLevel: fromLevel, toLevel: toLevel, extra: extra, free: free
    }.toCell());
    emitEv(EvGasAttached { payId: payId, userId: userId, attached: gMsgValue });       // v14 phase 4a
    // the member contract checks the payer owns the ID, the level order and the fee, then reports back
    sendTact(memberAddr(userId), 0, SendRemainingValue, true, bodyOf(MActivate {
        payId: payId, payer: payer as any_address, fromLevel: fromLevel, toLevel: toLevel,
        publicOpen: blockchain.now() >= gPublicStart, fee: fee, extra: extra, free: free
    }));
}

// v14 phase 4a (D-14): a new member's first activation registers it. Refunded at once (nothing deployed) unless the
// Vault is open and not paused, it starts at level 1, the price and fee are paid, the TON covers the activation plus
// REG_GAS and the sponsor's ID can exist (1 .. nextId - 1). Then the sponsor's own contract confirms it is a set-up
// member (MSponsorCheck carries the member's TON there and back; a missing contract bounces): the Vault keeps no member
// list, so its storage does not grow with members (v13's scale rule). A wallet may own more than one ID (each one a
// fully paid position); the app guards against an accidental second registration.
fun onRegister(payer: slice, amount: int, sponsor: int, fromLevel: int, toLevel: int) {
    // phase 4b: no self-registration while the import window is open (H-1), none once the ID cap is reached (H-2)
    if (!isStdAddr(payer)) { keepRefundStuck(payer, amount); return; }          // pre-launch L-2 (never expected)
    if (gPaused || gImportOpen || gReg.nextId >= MAX_USER_ID || blockchain.now() < gPublicStart || fromLevel != 1
        || toLevel > MAX_LEVEL || toLevel < 1 || sponsor < ROOT_ID || sponsor >= gReg.nextId) {
        refund(payer, amount, true);
        return;
    }
    var total = 0;
    var lvl = fromLevel;
    while (lvl <= toLevel) { total += levelPriceUsd(lvl); lvl += 1; }
    val n = toLevel - fromLevel + 1;
    val fee = gFee * n;
    if (amount < total + fee || gMsgValue < gGasBase + gGasPerLevel * n + REG_GAS + WALLET_CLAIM_COST + newCodeCost()) {
        refund(payer, amount, true);
        return;
    }
    var extra = amount - total;
    if (extra > fee) { refund(payer, extra - fee, false); extra = fee; }
    val payId = gNextPayId;
    gNextPayId = payId + 1;
    gPayments.set(payId, Payment {
        userId: 0, payer: payer as any_address, total: total, fromLevel: fromLevel, toLevel: toLevel, extra: extra, free: false
    }.toCell());
    gReg.regs.set(payId, regEntry(sponsor));
    emitEv(EvGasAttached { payId: payId, userId: 0, attached: gMsgValue });     // userId 0: registration pending
    sendTact(memberAddr(sponsor), 0, SendRemainingValue, true, bodyOf(MSponsorCheck { payId: payId }));
}

// the sponsor answered: a set-up member -> the new member gets the next ID, its contract and its activation (all
// from the TON that came back with the answer; the Vault keeps its own balance); otherwise everything is refunded
fun onVSponsorOk(msg: VSponsorOk) {
    val r = gReg.regs.get(msg.payId);
    assert (r.isFound && regSponsor(r.loadValue()) == msg.sponsor && sliceEq(senderAddr(), memberAddr(msg.sponsor))) throw ERR_AUTH;
    setGasLimitToMaximum();      // pre-launch (review M1)
    gReg.regs.delete(msg.payId);
    var pay = gPayments.mustGet(msg.payId, ERR_UNKNOWN_PAYMENT).load();
    // pre-launch (review L1): the TON that came back must still pay the wallet claim and the member's setup; checked
    // before anything is reserved, so a short answer is refunded instead of failing (and sticking) in the action phase
    if (!msg.ok || gReg.nextId >= MAX_USER_ID || gMsgValue < regContinueCost(pay)) {     // phase 4b (H-2): ID cap -> refunded
        gPayments.delete(msg.payId);
        refundRegistration(pay);
        return;
    }
    val id = gReg.nextId;
    gReg.nextId = id + 1;
    pay.userId = id;
    gPayments.set(msg.payId, pay.toCell());
    // phase 4a-2: the payer's wallet must not have an ID yet: its record is claimed for the new ID first (the
    // registration waits in regs until the record answers); all the member's TON goes along and comes back
    gReg.regs.set(msg.payId, regEntry(msg.sponsor));
    reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
    claimWallet(pay.payer as slice, CLAIM_REG, msg.payId, id, null, 0, SendRemainingBalance);
}

// the registration's wallet is free: the new member gets its contract and its activation (from the TON that came back)
fun completeRegistration(payId: int, pay: Payment, sponsor: int) {
    emitEv(EvSelfRegistered { userId: pay.userId, sponsor: sponsor, wallet: pay.payer, payId: payId });
    // the Vault keeps exactly the balance it had before this message; the member's TON pays everything below
    reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
    deployMember(pay.userId, pay.payer, sponsor, KIND_NORMAL, false, REG_SETUP_VALUE, SendPayFwdFeesSeparately);
    sendTact(memberAddr(pay.userId), 0, SendRemainingBalance, true, bodyOf(MActivate {
        payId: payId, payer: pay.payer, fromLevel: pay.fromLevel, toLevel: pay.toLevel,
        publicOpen: true, fee: gFee * (pay.toLevel - pay.fromLevel + 1), extra: pay.extra, free: false
    }));
}

// phase 4a-2: a wallet record answered a claim (only the record of that very wallet can: its address is derived from
// the Vault and the wallet in the answer)
fun onVWalletClaim(msg: VWalletClaim) {
    assert (sliceEq(senderAddr(), walletRecAddr(msg.wallet as slice))) throw ERR_AUTH;
    setGasLimitToMaximum();      // pre-launch (review M1)
    if (msg.kind == CLAIM_REG) {
        val r = gReg.regs.get(msg.key);
        assert (r.isFound) throw ERR_UNKNOWN_PAYMENT;
        val sponsor = regSponsor(r.loadValue());
        var pay = gPayments.mustGet(msg.key, ERR_UNKNOWN_PAYMENT).load();
        assert (pay.userId == msg.id && sliceEq(pay.payer as slice, msg.wallet as slice)) throw ERR_AUTH;
        gReg.regs.delete(msg.key);
        if (msg.ok && gMsgValue >= regSetupCost(pay)) {
            completeRegistration(msg.key, pay, sponsor);
            return;
        }
        if (msg.ok) {
            // pre-launch (review L1): too little TON left to deploy the member: the record (now holding this ID, which
            // will never be deployed) is released and the payer refunded, instead of a stuck registration
            reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
            sendTact(walletRecAddr(pay.payer as slice), WRELEASE_VALUE, SendPayFwdFeesSeparately, false,
                bodyOf(WRelease { id: msg.id }));
            gPayments.delete(msg.key);
            if (gMsgValue >= REFUND_MIN_VALUE + WRELEASE_VALUE + FWD) { refund(pay.payer as slice, pay.total + pay.extra, false); }
            else { keepRefundStuck(pay.payer as slice, pay.total + pay.extra); }      // claimable with ClaimRefund
            return;
        }
        emitEv(EvWalletClaimRefused { kind: msg.kind, id: msg.id, holder: msg.holder, wallet: msg.wallet });
        gPayments.delete(msg.key);
        refundRegistration(pay);
        return;
    }
    if (msg.kind == CLAIM_IMPORT) {
        assert (msg.ctx != null) throw ERR_INVALID_MSG;
        val c = ImportCtx.fromCell(msg.ctx!);
        assert (sliceEq(c.wallet as slice, msg.wallet as slice)) throw ERR_AUTH;
        if (msg.ok) {
            deployMember(msg.id, c.wallet, c.sponsor, c.kind, c.feeExempt, 0, SendRemainingValue);
            return;
        }
        emitEv(EvWalletClaimRefused { kind: msg.kind, id: msg.id, holder: msg.holder, wallet: msg.wallet });
        gReg.imported.delete(msg.id);                                           // phase 4b: the ID is free again
        sendTact(c.replyTo as slice, 0, SendRemainingValue, false, null);        // the import's TON back
        return;
    }
    if (msg.kind == CLAIM_IMPORT_MEMBER) {
        assert (msg.ctx != null) throw ERR_INVALID_MSG;
        val c = ImportMemberCtx.fromCell(msg.ctx!);
        assert (sliceEq(c.wallet as slice, msg.wallet as slice)) throw ERR_AUTH;
        if (msg.ok) {
            deployImported(msg.id, c);
            return;
        }
        emitEv(EvWalletClaimRefused { kind: msg.kind, id: msg.id, holder: msg.holder, wallet: msg.wallet });
        gReg.imported.delete(msg.id);                                           // the ID is free again
        sendTact(c.replyTo as slice, 0, SendRemainingValue, false, null);        // the import's TON back
        return;
    }
    if (msg.kind == CLAIM_WALLET_CHANGE) {
        if (msg.ok) {
            toMember(msg.id, bodyOf(MSetWallet { wallet: msg.wallet }));
            return;
        }
        emitEv(EvWalletClaimRefused { kind: msg.kind, id: msg.id, holder: msg.holder, wallet: msg.wallet });
        return;
    }
    // CLAIM_ROOT: nothing more to do (the TON stays with the Vault, which paid it)
    if (!msg.ok) { emitEv(EvWalletClaimRefused { kind: msg.kind, id: msg.id, holder: msg.holder, wallet: msg.wallet }); }
}

// pre-launch (review L1): registry entries carry their time (since << 32 | sponsor)
fun regEntry(sponsor: int): int { return (blockchain.now() << 32) | sponsor; }
fun regSponsor(v: int): int { return v & 0xFFFFFFFF; }
fun regSince(v: int): int { return v >> 32; }

// pre-launch (review L1): what the rest of a registration needs from the TON coming back to the Vault: the wallet claim
// (from the sponsor's answer only), the member's setup and deployment, and its activation's gas
fun regSetupCost(pay: Payment): int {
    val n = pay.toLevel - pay.fromLevel + 1;
    return REG_SETUP_VALUE + VAULT_DEPLOY_GAS + newCodeCost() + gGasBase + gGasPerLevel * n + 2 * FWD;
}
fun regContinueCost(pay: Payment): int {
    return WALLET_CLAIM_COST + regSetupCost(pay);
}

// pre-launch (review L1): the owner recovers a self-registration that is still waiting after REG_RECOVER_AFTER (its
// sponsor's or wallet record's answer was lost): the payer gets the USDT back (the owner's TON pays the transfer; with
// less than REFUND_MIN_VALUE it becomes a ClaimRefund) and, if the ID was already given, the wallet record is released
// (that ID was never deployed: a deployed one has no registry entry left)
fun onRecoverPayment(msg: RecoverPayment) {
    requireOwner();
    val r = gReg.regs.get(msg.payId);
    assert (r.isFound) throw ERR_UNKNOWN_PAYMENT;
    assert (blockchain.now() >= regSince(r.loadValue()) + REG_RECOVER_AFTER) throw ERR_TOO_EARLY_RECOVER;
    val pay = gPayments.mustGet(msg.payId, ERR_UNKNOWN_PAYMENT).load();
    assert (pay.userId == 0 || gMsgValue >= REFUND_MIN_VALUE + WRELEASE_VALUE + FWD) throw ERR_ATTACH_01;
    gReg.regs.delete(msg.payId);
    gPayments.delete(msg.payId);
    if (pay.userId != 0) {
        sendTact(walletRecAddr(pay.payer as slice), WRELEASE_VALUE, SendPayFwdFeesSeparately, false,
            bodyOf(WRelease { id: pay.userId }));
    }
    refund(pay.payer as slice, pay.total + pay.extra, true);
    emitEv(EvPaymentRecovered { payId: msg.payId, payer: pay.payer, amount: pay.total + pay.extra, id: pay.userId });
}

// a registration that cannot go on: the USDT back (its transfer paid from the member's returning TON) and the rest of
// that TON back to the member's wallet; the Vault keeps its own balance
fun refundRegistration(pay: Payment) {
    reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
    refund(pay.payer as slice, pay.total + pay.extra, true);
    sendTact(pay.payer as slice, 0, SendRemainingBalance, false, null);
}

fun onVActivateResult(msg: VActivateResult) {
    val pm = gPayments.get(msg.payId);
    assert (pm.isFound) throw ERR_UNKNOWN_PAYMENT;
    val pay = pm.loadValue().load();
    assert (msg.userId == pay.userId && sliceEq(senderAddr(), memberAddr(pay.userId))) throw ERR_AUTH;
    setGasLimitToMaximum();      // pre-launch (review M1): authenticated, not bounceable, books the payment: never out of gas
    gPayments.delete(msg.payId);
    if (!msg.ok) {
        refund(pay.payer as slice, pay.total + pay.extra, false);   // nothing is charged on a rejected activation
        return;
    }
    // fee: the member contract reports what it charged; never more than was paid
    val fee = min(msg.fee, pay.extra);
    if (pay.extra > fee) { refund(pay.payer as slice, pay.extra - fee, false); }
    // the 5 / 2 / 3 shares of every paid position (free positions have none)
    var bb = 0;
    var lq = 0;
    var cm = 0;
    if (!pay.free) {
        var lvl = pay.fromLevel as int;
        while (lvl <= pay.toLevel) {
            val v = levelPriceUsd(lvl);
            bb += v * 5 / 100;
            lq += v * 2 / 100;
            cm += v * 3 / 100;
            lvl += 1;
        }
    }
    // members' part (matrix 70%, layers 17%, L2 3%) stays here for the members.
    // v14 phase 3c (D-7, owner: "most cost-efficient, every fund accurately tracked"): the four company shares are
    // booked here for their fund contracts (pools inside the liabilities, the fee in the fee balance, as v13) and
    // leave in batches (FlushFunds, one transfer per fund). The per-activation events stay as in v13 / phase 3:
    // EvFee and one EvPoolWithdraw per share naming the fund it is booked for; EvFundBooked adds the member, the
    // positions and the booking number the fund's batch transfer refers to.
    gLiabilities += pay.total - bb - lq - cm;
    if (fee > 0) { emitEv(EvFee { userId: pay.userId, amount: fee }); }
    poolEvent(FUND_BUYBACK, bb);
    poolEvent(FUND_LIQUIDITY, lq);
    poolEvent(FUND_COMMUNITY, cm);
    poolEvent(FUND_FEES, fee);
    book(pay.userId, pay.fromLevel, pay.toLevel, bb, lq, cm, fee, 0);
}

fun onVPayOut(msg: VPayOut) {
    assert (sliceEq(senderAddr(), memberAddr(msg.userId))) throw ERR_AUTH;
    // pre-launch (review M-5): paused by the owner: the payout bounces back to the member, which queues it again
    assert (!gV.payoutsPaused) throw ERR_PAYOUTS_PAUSED;
    // pre-launch (review M1): VPayoutOk (not bounceable) carries the payout's confirmation; it must reach the member with
    // TON for its handler. Too little (a gas price rise): refused; the payout bounces back to the member's queue and waits
    assert (gMsgValue >= JETTON_GAS + 2 * FWD + calculateGasFee(BASECHAIN, PAYOUT_VAULT_GAS + PAYOUT_OK_GAS)) throw ERR_ATTACH_01;
    // TS-VAULT-001: the payout pays for itself (the Vault keeps the TON it had before this message).
    // TS-VAULT-002: if that is not enough the transaction fails and the message bounces to the member.
    reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
    gLiabilities -= msg.amount;
    val qid = QID_CLAIM + (msg.userId << 32) + msg.payoutId;
    // v14 phase 4a: the jetton transfer's unused TON (excesses) goes back to the paying member's contract, where the
    // payout's TON came from (v13: to the member's wallet, about 0.03 TON per payout taken from the flow's gas)
    assert (gJettonWallet != null) throw ERR_NULL;
    sendTact(gJettonWallet! as slice, JETTON_GAS, SendPayFwdFeesSeparately, true, bodyOf(JettonTransfer {
        queryId: qid, amount: msg.amount, destination: msg.to, responseDestination: senderAddr() as any_address,
        customPayload: null, forwardTonAmount: 1, forwardPayload: emptyPayloadV()
    }));
    sendTact(memberAddr(msg.userId), 0, SendRemainingBalance, false, bodyOf(VPayoutOk { payoutId: msg.payoutId, amount: msg.amount }));
}

fun onClaimRefund() {
    val sender = senderAddr();
    val s = gStuckRefunds.get(sender as bits267);
    assert (s.isFound) throw ERR_NO_REFUND;
    assert (gMsgValue >= 100000000) throw ERR_ATTACH_01;   // ton("0.1")
    val amount = s.loadValue() as int;
    gStuckRefunds.delete(sender as bits267);
    gRefundsOwed -= amount;
    sendRefundTransfer(sender, amount);
}

fun onPruneRefund(msg: PruneRefund) {
    val r = gRefunds.get(msg.refundId);
    assert (r.isFound) throw ERR_NO_RECORD;
    assert (blockchain.now() > r.loadValue().load().at + 86400) throw ERR_TOO_EARLY;
    gRefunds.delete(msg.refundId);
}

fun onAdminSetConfig(msg: AdminSetConfig) {
    requireOwner();
    val c = msg.config;
    assert (c.gasPerLevel >= 50000000 && c.gasPerLevel <= 2000000000) throw ERR_GASPERLEVEL_RANGE;
    assert (c.gasBase <= 1000000000) throw ERR_GASBASE_RANGE;
    assert (c.fee <= MAX_FEE) throw ERR_FEE_RANGE;
    gGasPerLevel = c.gasPerLevel;
    gGasBase = c.gasBase;
    gPublicStart = c.publicStart;
    gPaused = c.paused;
    gFee = c.fee;
}

fun onAdminSetJettonWallet(msg: AdminSetJettonWallet) {
    requireOwner();
    assert (gJettonWallet == null) throw ERR_ALREADY_SET;
    assert (isStdAddr(msg.wallet as slice)) throw ERR_BAD_ADDRESS;              // pre-launch L-2
    gJettonWallet = msg.wallet;
}

fun onAdminBurnFreeLevel(msg: AdminBurnFreeLevel) {
    requireOwner();
    assert (msg.userId > ROOT_ID && msg.level >= 1 && msg.level <= MAX_LEVEL) throw ERR_BAD_BURN;
    toMember(msg.userId, bodyOf(MBurnLevel { level: msg.level }));
}

fun onAdminRequestWalletChange(msg: AdminRequestWalletChange) {
    requireOwner();
    assert (isStdAddr(msg.newWallet as slice)) throw ERR_BAD_ADDRESS;           // pre-launch L-2
    val after = blockchain.now() + WALLET_CHANGE_DELAY;
    gWalletChanges.set(msg.userId, WalletChangeRequest { newWallet: msg.newWallet, executeAfter: after }.toCell());
    emitEv(EvWalletChangeRequested { userId: msg.userId, newWallet: msg.newWallet, executeAfter: after });
}

fun onAdminExecuteWalletChange(msg: AdminExecuteWalletChange) {
    requireOwner();
    val r = gWalletChanges.get(msg.userId);
    assert (r.isFound) throw ERR_NO_REQUEST;
    val req = r.loadValue().load();
    assert (blockchain.now() >= req.executeAfter) throw ERR_DELAY;
    gWalletChanges.delete(msg.userId);
    // v14 phase 3: ID 1's wallet is ID 1's own wallet; it no longer moves any company money (v13: the treasury)
    // phase 4a-2: the new wallet must not belong to another ID: its record is claimed first; the member's wallet
    // changes when the record agrees (refused: EvWalletClaimRefused, nothing changes). The old wallet stays
    // reserved for this ID (a change back to it works).
    assert (gMsgValue >= WALLET_CLAIM_COST + 20000000) throw ERR_ATTACH_01;
    claimWallet(req.newWallet as slice, CLAIM_WALLET_CHANGE, msg.userId, msg.userId, null, 0, SendRemainingValue);
}

// what is booked for one fund (pools 0-2, fees = pool 3, company = pool 4); member balances, held and pending amounts
// are unreachable. v14 phase 3c: the owner sends one fund its WHOLE booked amount now, to that fund's own contract
// only, as the same tagged batch FlushFunds would send (v13: any amount up to the pool, to the treasury). A partial
// amount is refused, so every transfer to a fund is exactly a range of bookings.
fun onAdminWithdrawPool(msg: AdminWithdrawPool) {
    requireOwner();
    assert (gMsgValue >= 100000000) throw ERR_ATTACH_01;                         // ton("0.1")
    assert (sliceEq(msg.to as slice, fundAddr(msg.pool))) throw ERR_TO_TREASURY;
    val booked = bookedOf(msg.pool);
    if (msg.pool == POOL_FEES) {
        assert (msg.amount == booked && booked >= FUND_FLUSH_MIN) throw ERR_EXCEEDS_FEES;
    } else {
        assert (msg.amount == booked && booked >= FUND_FLUSH_MIN) throw ERR_EXCEEDS_POOL;
    }
    flushOne(msg.pool);
}

// TON from fees above the reserve (no USDT is touched)
fun onAdminWithdrawTonSurplus(msg: AdminWithdrawTonSurplus) {
    requireOwner();
    assert (contract.getOriginalBalance() - gMsgValue >= msg.amount + TON_RESERVE) throw ERR_EXCEEDS_SURPLUS;
    sendTact(msg.to as slice, msg.amount, SendPayFwdFeesSeparately, false, null);
}

// ======================================================== v14 phase 3: funds, upgrades, burn, upline change

fun fundAddr(i: int): slice {
    if (i == FUND_BUYBACK) { return gFunds.buyback; }
    if (i == FUND_LIQUIDITY) { return gFunds.liquidity; }
    if (i == FUND_COMMUNITY) { return gFunds.community; }
    if (i == FUND_FEES) { return gFunds.fees; }
    assert (i == FUND_COMPANY) throw ERR_BAD_POOL;
    return gFunds.company;
}

fun setFund(i: int, a: slice) {
    if (i == FUND_BUYBACK) { gFunds.buyback = a; }
    else if (i == FUND_LIQUIDITY) { gFunds.liquidity = a; }
    else if (i == FUND_COMMUNITY) { gFunds.community = a; }
    else if (i == FUND_FEES) { gFunds.fees = a; }
    else { gFunds.company = a; }
}

// the source kind a fund's money carries (FundTag.kind)
fun fundSourceKind(i: int): int {
    if (i == FUND_BUYBACK) { return SRC_BUYBACK; }
    if (i == FUND_LIQUIDITY) { return SRC_LIQUIDITY; }
    if (i == FUND_COMMUNITY) { return SRC_COMMUNITY; }
    if (i == FUND_FEES) { return SRC_ACT_FEE; }
    return SRC_FALLBACK;
}

// ---- v14 phase 3c (D-7, D-13): booked fund shares, sent in batches
//
// Every amount booked for a fund gets a booking number (EvFundBooked.seq, one counter for all funds). A fund's batch
// transfer carries FundBatchTag {kind, count, firstSeq, lastSeq}: its amount is exactly the sum of that fund's
// amounts in the bookings firstSeq..lastSeq (count = how many of them are not 0), so anyone can reconcile every
// fund inflow with the Vault's events. Booked money is accounted like v13's pools (buyback / liquidity / community
// and company inside the liabilities, the fee in the fee balance) and can only go to that fund's configured address.

fun bookedOf(i: int): int {
    if (i == FUND_BUYBACK) { return gPoolBuyback; }
    if (i == FUND_LIQUIDITY) { return gPoolLiquidity; }
    if (i == FUND_COMMUNITY) { return gPoolCommunity; }
    if (i == FUND_FEES) { return gFees; }
    return gV.poolCompany;
}

// pools and company money are inside the liabilities, the fee outside (as v13)
fun addBooked(i: int, amount: int) {
    if (amount == 0) { return; }
    if (i == FUND_FEES) { gFees += amount; return; }
    gLiabilities += amount;
    if (i == FUND_BUYBACK) { gPoolBuyback += amount; }
    else if (i == FUND_LIQUIDITY) { gPoolLiquidity += amount; }
    else if (i == FUND_COMMUNITY) { gPoolCommunity += amount; }
    else { gV.poolCompany += amount; }
}

fun takeBooked(i: int): int {
    val a = bookedOf(i);
    if (i == FUND_FEES) { gFees = 0; return a; }
    gLiabilities -= a;
    if (i == FUND_BUYBACK) { gPoolBuyback = 0; }
    else if (i == FUND_LIQUIDITY) { gPoolLiquidity = 0; }
    else if (i == FUND_COMMUNITY) { gPoolCommunity = 0; }
    else { gV.poolCompany = 0; }
    return a;
}

fun seqOf(i: int): FundSeq {
    if (i == FUND_BUYBACK) { return gV.seqs.s0; }
    if (i == FUND_LIQUIDITY) { return gV.seqs.s1; }
    if (i == FUND_COMMUNITY) { return gV.seqs.s2; }
    if (i == FUND_FEES) { return gV.seqs.s3; }
    return gV.seqs.s4;
}

fun setSeq(i: int, x: FundSeq) {
    if (i == FUND_BUYBACK) { gV.seqs.s0 = x; }
    else if (i == FUND_LIQUIDITY) { gV.seqs.s1 = x; }
    else if (i == FUND_COMMUNITY) { gV.seqs.s2 = x; }
    else if (i == FUND_FEES) { gV.seqs.s3 = x; }
    else { gV.seqs.s4 = x; }
}

fun countBooking(i: int, amount: int) {
    if (amount == 0) { return; }
    var x = seqOf(i);
    x.count += 1;
    setSeq(i, x);
}

// one booking: adds the amounts to the funds' booked balances under the next booking number
fun book(memberId: int, fromLevel: int, toLevel: int, bb: int, lq: int, cm: int, fee: int, co: int) {
    if (bb + lq + cm + fee + co == 0) { return; }
    val seq = gV.nextSeq;
    gV.nextSeq = seq + 1;
    addBooked(FUND_BUYBACK, bb);
    addBooked(FUND_LIQUIDITY, lq);
    addBooked(FUND_COMMUNITY, cm);
    addBooked(FUND_FEES, fee);
    addBooked(FUND_COMPANY, co);
    countBooking(FUND_BUYBACK, bb);
    countBooking(FUND_LIQUIDITY, lq);
    countBooking(FUND_COMMUNITY, cm);
    countBooking(FUND_FEES, fee);
    countBooking(FUND_COMPANY, co);
    emitEv(EvFundBooked {
        seq: seq, memberId: memberId, fromLevel: fromLevel, toLevel: toLevel,
        buyback: bb, liquidity: lq, community: cm, fees: fee, company: co
    });
}

// the per-share event of v13 / phase 3 (the fund the share is booked for)
fun poolEvent(i: int, amount: int) {
    if (amount == 0) { return; }
    emitEv(EvPoolWithdraw { pool: i, amount: amount, to: fundAddr(i) as any_address });
}

fun batchTag(kind: int, count: int, firstSeq: int, lastSeq: int): slice {
    return beginCell().storeBool(false)
        .storeAny<FundBatchTag>({ kind: kind, count: count, firstSeq: firstSeq, lastSeq: lastSeq })
        .toSlice();
}

// one batch: the whole booked amount of fund i, to its configured address only, tagged with its booking range
fun flushOne(i: int) {
    val amount = takeBooked(i);
    val sq = seqOf(i);
    val first = sq.flushedTo + 1;
    val last = gV.nextSeq - 1;
    setSeq(i, { flushedTo: last, count: 0 });
    val to = fundAddr(i);
    emitEv(EvFundFlush { fund: i, amount: amount, count: sq.count, firstSeq: first, lastSeq: last, to: to as any_address });
    sendJettonTagged(to, amount, QID_FUND + (i << 56) + ((first & SEQ_MASK) << 28) + (last & SEQ_MASK),
        batchTag(fundSourceKind(i), sq.count, first, last));
}

// a batch (or an old-style pool / treasury transfer) bounced: the amount is booked again for that fund, under a new
// booking number, and leaves with a later batch
fun rebook(fund: int, amount: int, firstSeq: int, lastSeq: int) {
    if (fund > FUND_COMPANY || amount == 0) { return; }
    emitEv(EvFundFlushFailed { fund: fund, amount: amount, firstSeq: firstSeq, lastSeq: lastSeq, rebookSeq: gV.nextSeq });
    book(0, 0, 0,
        fund == FUND_BUYBACK ? amount : 0, fund == FUND_LIQUIDITY ? amount : 0, fund == FUND_COMMUNITY ? amount : 0,
        fund == FUND_FEES ? amount : 0, fund == FUND_COMPANY ? amount : 0);
}

// anyone (keeper): every fund with at least FUND_FLUSH_MIN booked gets one batch transfer. The caller pays: one
// transfer per FUND_FLUSH_GAS attached (funds in index order), the Vault keeps the TON it had before this message,
// and the TON not used goes back to the caller. Nothing to send -> refused (the message bounces with its TON).
fun onFlushFunds() {
    assert (!gV.payoutsPaused) throw ERR_PAYOUTS_PAUSED;                  // pre-launch (review M-5)
    reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
    var budget = gMsgValue - FLUSH_SELF_GAS;
    var n = 0;
    var i = 0;
    while (i <= FUND_COMPANY) {
        if (bookedOf(i) >= FUND_FLUSH_MIN && budget >= FUND_FLUSH_GAS) {
            flushOne(i);
            budget -= FUND_FLUSH_GAS;
            n += 1;
        }
        i += 1;
    }
    assert (n > 0) throw ERR_NOTHING_TO_FLUSH;
    sendTact(senderAddr(), 0, SendRemainingBalance, false, null);
}

// a member's booked company money (fallback) -> booked for the Company fund (it stays inside the liabilities)
fun onVCompanyFlush(msg: VCompanyFlush) {
    assert (sliceEq(senderAddr(), memberAddr(msg.userId))) throw ERR_AUTH;
    setGasLimitToMaximum();      // pre-launch (review M1)
    gLiabilities -= msg.amount;                         // book() adds it back as Company money
    poolEvent(FUND_COMPANY, msg.amount);
    book(msg.userId, 0, 0, 0, 0, 0, 0, msg.amount);
}

// ---- fund addresses: 48 h request -> execute / cancel (owner)

fun onAdminRequestFundChange(msg: AdminRequestFundChange) {
    requireOwner();
    fundAddr(msg.fund);                                  // valid index (ERR_BAD_POOL)
    val after = blockchain.now() + CHANGE_DELAY;
    gV.fundChanges.set(msg.fund, { newAddress: msg.newAddress, executeAfter: after });
    emitEv(EvFundChangeRequested { fund: msg.fund, newAddress: msg.newAddress, executeAfter: after });
}

fun onAdminExecuteFundChange(msg: AdminExecuteFundChange) {
    requireOwner();
    val r = gV.fundChanges.get(msg.fund);
    assert (r.isFound) throw ERR_NO_REQUEST;
    val req = r.loadValue();
    assert (blockchain.now() >= req.executeAfter) throw ERR_DELAY;
    gV.fundChanges.delete(msg.fund);
    setFund(msg.fund, req.newAddress as slice);
    emitEv(EvFundChanged { fund: msg.fund, newAddress: req.newAddress });
}

// ---- code upgrades: owner requests (code hash, 48 h), the owner executes, owner cancels any time
// v14 phase 3c (D-11, owner: "upgrades remain under multisig control"): ExecuteUpgrade is owner-only too (phase 3:
// anyone with the approved code). UpgradeMember stays open to the keeper: it can only push the Member code that the
// owner already requested, waited 48 h for and executed, to one member.

fun onAdminRequestUpgrade(msg: AdminRequestUpgrade) {
    requireOwner();
    assert (msg.target == TARGET_VAULT || msg.target == TARGET_MEMBER) throw ERR_BAD_TARGET;
    val after = blockchain.now() + CHANGE_DELAY;
    gV.upgrades.set(msg.target, { codeHash: msg.codeHash, executeAfter: after });
    emitEv(EvUpgradeRequested { target: msg.target, codeHash: msg.codeHash, executeAfter: after });
}

fun onExecuteUpgrade(msg: ExecuteUpgrade) {
    requireOwner();
    val r = gV.upgrades.get(msg.target);
    assert (r.isFound) throw ERR_NO_REQUEST;
    val u = r.loadValue();
    assert (blockchain.now() >= u.executeAfter) throw ERR_DELAY;
    // Vault: the code itself. Member (phase 4a, D-12): the code or a library reference to it (the code must already be
    // published as a masterchain library: members run it from there)
    val given: int = msg.target == TARGET_VAULT ? msg.code.hash() as int : codeHashBehind(msg.code);
    assert (given == u.codeHash) throw ERR_CODE_HASH;
    gV.upgrades.delete(msg.target);
    if (msg.target == TARGET_VAULT) {
        // the new code runs from the next message; it reads this storage layout (see PHASE3-REPORT.md)
        contract.setCodePostponed(msg.code);
        emitEv(EvUpgradeExecuted { target: msg.target, codeHash: u.codeHash, version: 0 });
        return;
    }
    // Member: the Vault keeps the new code; members get it one by one (UpgradeMember). Addresses never change:
    // they are derived from the address code (gMemberCode), with which every member is still deployed.
    gV.memberVersion += 1;
    gV.memberCurrent = msg.code;                    // phase 4a: the code itself or a library reference to it
    emitEv(EvUpgradeExecuted { target: msg.target, codeHash: u.codeHash, version: gV.memberVersion });
}

fun onAdminCancelUpgrade(msg: AdminCancelUpgrade) {
    requireOwner();
    assert (msg.target == TARGET_VAULT || msg.target == TARGET_MEMBER) throw ERR_BAD_TARGET;
    gV.upgrades.delete(msg.target);
    emitEv(EvUpgradeCancelled { target: msg.target });
}

// anyone (keeper): the current Member code to one member (the code was approved through the 48 h timelock)
fun onUpgradeMember(msg: UpgradeMember) {
    assert (gV.memberVersion > 0 && gV.memberCurrent != null) throw ERR_NO_UPGRADE;
    assert (gMsgValue >= (isLibRef(gV.memberCurrent!) ? UPGRADE_MEMBER_VALUE_LIB : UPGRADE_MEMBER_VALUE)) throw ERR_ATTACH_01;
    sendTact(memberAddr(msg.userId), 0, SendRemainingValue, true,
        bodyOf(MUpgradeCode { version: gV.memberVersion, code: gV.memberCurrent! }));
}

// ---- burn: phase 3c (D-9, owner: "neither Genesis free positions nor paid positions should be burnable"):
// AdminBurnPosition (0x54550111) was removed; only the v13 AdminBurnFreeLevel (free promo levels) remains.

// ---- upline change (phase 3, restored in phase 3d): 48 h request -> execute (loop check, then the switch) / cancel,
// by the owner (multisig) only. One change at a time, so two changes can never pass their loop checks against each
// other and close a loop together.

fun onAdminRequestUplineChange(msg: AdminRequestUplineChange) {
    requireOwner();
    assert (msg.userId > ROOT_ID && msg.newSponsor >= ROOT_ID && msg.newSponsor != msg.userId) throw ERR_BAD_UPLINE;
    val after = blockchain.now() + CHANGE_DELAY;
    gV.uplineChanges.set(msg.userId, { newSponsor: msg.newSponsor, executeAfter: after });
    emitEv(EvUplineChangeRequested { userId: msg.userId, newSponsor: msg.newSponsor, executeAfter: after });
}

fun onAdminExecuteUplineChange(msg: AdminExecuteUplineChange) {
    requireOwner();
    val r = gV.uplineChanges.get(msg.userId);
    assert (r.isFound) throw ERR_NO_REQUEST;
    val req = r.loadValue();
    assert (blockchain.now() >= req.executeAfter) throw ERR_DELAY;
    assert (gV.uplineBusy == 0) throw ERR_UPLINE_BUSY;
    assert (gMsgValue >= UPLINE_MIN_VALUE) throw ERR_ATTACH_01;
    gV.uplineBusy = msg.userId;
    gV.uplineSwitching = false;
    // loop check: from the new upline up to ID 1 (the attached TON pays one message per level)
    sendTact(memberAddr(req.newSponsor), 0, SendRemainingValue, true, bodyOf(MUplineCheck {
        fromId: 0, subject: msg.userId, newSponsor: req.newSponsor, hops: 0
    }));
}

fun onVUplineChecked(msg: VUplineChecked) {
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    setGasLimitToMaximum();      // pre-launch (review M1)
    val r = gV.uplineChanges.get(msg.subject);
    if (gV.uplineBusy != msg.subject || !r.isFound || r.loadValue().newSponsor != msg.newSponsor) { return; }  // cancelled
    if (msg.refuse != 0) {
        gV.uplineBusy = 0;                               // the request stays; the owner cancels it or tries again
        emitEv(EvUplineChangeRefused { userId: msg.subject, newSponsor: msg.newSponsor, reason: msg.refuse });
        return;
    }
    // pre-launch (review M-4): from here on the member may already be re-linking (MAddChild can wait in its outbox);
    // the change stays "busy" until VUplineDone (or the switch's bounce), even if the owner cancels the request
    gV.uplineSwitching = true;
    sendTact(memberAddr(msg.subject), 0, SendRemainingValue, true, bodyOf(MUplineSwitch { newSponsor: msg.newSponsor }));
}

fun onVUplineDone(msg: VUplineDone) {
    assert (sliceEq(senderAddr(), memberAddr(msg.userId))) throw ERR_AUTH;
    setGasLimitToMaximum();      // pre-launch (review M1)
    if (gV.uplineBusy == msg.userId) { gV.uplineBusy = 0; gV.uplineSwitching = false; }
    val r = gV.uplineChanges.get(msg.userId);
    if (r.isFound && r.loadValue().newSponsor == msg.newSponsor) { gV.uplineChanges.delete(msg.userId); }
}

// pre-launch (review M-4): a cancel releases the in-flight lock only while the loop check runs (nothing changed at the
// member yet). Once the switch was sent, the member may complete it at any time (its MAddChild may wait in its outbox),
// so the lock stays until VUplineDone or the switch's bounce: a second change can never start against the old tree.
// The request is deleted either way; a switch already under way finishes (the owner can request a change back).
fun onAdminCancelUplineChange(msg: AdminCancelUplineChange) {
    requireOwner();
    gV.uplineChanges.delete(msg.userId);
    if (gV.uplineBusy == msg.userId && !gV.uplineSwitching) { gV.uplineBusy = 0; }
}

// ======================================================== entry points

// v14 phase 4a: a member returns the TON above its BANK_CAP (the message's value) to the gas pool
// phase 4a-2 (owner: "return to keeper"): straight on to the keeper while its reported balance + what it got since
// stays under the ceiling and its report is fresh; otherwise to the gas pool as in phase 4a
fun onVGasReturn(msg: VGasReturn) {
    assert (sliceEq(senderAddr(), memberAddr(msg.userId))) throw ERR_AUTH;
    setGasLimitToMaximum();      // pre-launch (review M1)
    val k = gReg.keeper;
    val estimate = k.reported + k.sentSince + gMsgValue;
    if (gRegistrar != null && k.ceiling > 0 && k.reportAt > 0 && blockchain.now() - k.reportAt <= KEEPER_REPORT_TTL
        && estimate <= k.ceiling) {
        gReg.keeper.sentSince = k.sentSince + gMsgValue;
        gReg.keeper.toKeeper = k.toKeeper + gMsgValue;
        emitEv(EvGasToKeeper { userId: msg.userId, amount: gMsgValue, keeperEstimate: estimate });
        // the Vault keeps exactly its balance; the returned TON (minus this transaction's fees) goes on
        reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
        sendTact(gRegistrar! as slice, 0, SendRemainingBalance, false, null);
        return;
    }
    gReg.gasReturned += gMsgValue;
    emitEv(EvGasReturned { userId: msg.userId, amount: gMsgValue });
}

fun onKeeperReport(msg: KeeperReport) {
    assert (gRegistrar != null && sliceEq(senderAddr(), gRegistrar! as slice)) throw ERR_NOT_AUTHORIZED;
    gReg.keeper.reported = msg.balance;
    gReg.keeper.sentSince = 0;
    gReg.keeper.reportAt = blockchain.now();
    emitEv(EvKeeperReport { balance: msg.balance });
}

const NO_END_CHECK: UnpackOptions = { assertEndAfterReading: false }    // Tact never checks for trailing data

fun onInternalMessage(in: InMessage) {
    gMsgValue = in.valueCoins;
    loadStorage(true);
    val body = in.body;
    val len = body.remainingBitsCount();
    var op = 0;
    if (len >= 32) { op = body.preloadUint(32); }
    // same receivers, same order as the Tact router; message fields are parsed before any check, as in Tact
    if (op == 0xd53276db) { JettonExcesses.fromSlice(body, NO_END_CHECK); }
    else if (op == 0x54550101) { onAdminImportUser(AdminImportUser.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550120) { onAdminImportMember(AdminImportMember.fromSlice(body, NO_END_CHECK)); }   // phase 4b
    else if (op == 0x54550121) { onAdminImportProgress(AdminImportProgress.fromSlice(body, NO_END_CHECK)); }   // phase 4b
    else if (op == 0x5455010b) {
        AdminCloseImport.fromSlice(body, NO_END_CHECK);
        requireOwner();
        gImportOpen = false;
        gReg.imported = [];                                         // phase 4b: from now on imports need id >= nextId
    }
    else if (op == OP_ADMIN_SET_REGISTRAR) {
        var s = body;
        s.skipBits(32);
        val registrar = s.loadTactAddrOpt();
        requireOwner();
        assert (registrar == null || isStdAddr(registrar! as slice)) throw ERR_BAD_ADDRESS;   // pre-launch L-2
        gRegistrar = registrar;
    }
    else if (op == 0x7362d09c) { onJettonTransferNotification(JettonTransferNotification.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550203) { onVActivateResult(VActivateResult.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550204) { onVPayOut(VPayOut.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550007) { ClaimRefund.fromSlice(body, NO_END_CHECK); onClaimRefund(); }
    else if (op == 0x54550008) { onPruneRefund(PruneRefund.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550102) { onAdminSetConfig(AdminSetConfig.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550104) { onAdminSetJettonWallet(AdminSetJettonWallet.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550105) {
        val msg = AdminGrantGenesisLevels.fromSlice(body, NO_END_CHECK);
        requireOwner();
        toMember(msg.userId, bodyOf(MGrantFree { upToLevel: msg.upToLevel, kind: FREE_GENESIS }));
    }
    else if (op == 0x5455010f) {
        val msg = AdminGrantPromoLevels.fromSlice(body, NO_END_CHECK);
        requireOwner();
        toMember(msg.userId, bodyOf(MGrantFree { upToLevel: msg.upToLevel, kind: FREE_PROMO }));
    }
    else if (op == 0x54550106) {
        val msg = AdminGrantPromoLevel.fromSlice(body, NO_END_CHECK);
        requireOwner();
        toMember(msg.userId, bodyOf(MGrantPromo { level: msg.level, directA: msg.directA, directB: msg.directB }));
    }
    else if (op == 0x54550110) { onAdminBurnFreeLevel(AdminBurnFreeLevel.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550107) { onAdminRequestWalletChange(AdminRequestWalletChange.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455010d) {
        val msg = AdminCancelWalletChange.fromSlice(body, NO_END_CHECK);
        requireOwner();
        gWalletChanges.delete(msg.userId);
    }
    else if (op == 0x5455010c) { onAdminExecuteWalletChange(AdminExecuteWalletChange.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550108) { onAdminWithdrawPool(AdminWithdrawPool.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550109) { onAdminWithdrawTonSurplus(AdminWithdrawTonSurplus.fromSlice(body, NO_END_CHECK)); }
    // v14 phase 3
    else if (op == 0x5455020d) { onVCompanyFlush(VCompanyFlush.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455020f) { onVUplineChecked(VUplineChecked.fromSlice(body, NO_END_CHECK)); }      // phase 3 / 3d
    else if (op == 0x54550210) { onVUplineDone(VUplineDone.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550112) { onAdminRequestFundChange(AdminRequestFundChange.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550113) { onAdminExecuteFundChange(AdminExecuteFundChange.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550114) {
        val msg = AdminCancelFundChange.fromSlice(body, NO_END_CHECK);
        requireOwner();
        gV.fundChanges.delete(msg.fund);
    }
    else if (op == 0x54550115) { onAdminRequestUpgrade(AdminRequestUpgrade.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550116) { onExecuteUpgrade(ExecuteUpgrade.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550117) { onAdminCancelUpgrade(AdminCancelUpgrade.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550118) { onUpgradeMember(UpgradeMember.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455011c) { FlushFunds.fromSlice(body, NO_END_CHECK); onFlushFunds(); }      // phase 3c
    // v14 phase 4a
    else if (op == 0x54550211) { onVGasReturn(VGasReturn.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550213) { onVSponsorOk(VSponsorOk.fromSlice(body, NO_END_CHECK)); }
    // v14 phase 4a-2
    else if (op == 0x54550702) { onVWalletClaim(VWalletClaim.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455011e) { onKeeperReport(KeeperReport.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455011f) {
        val msg = AdminSetKeeperCeiling.fromSlice(body, NO_END_CHECK);
        requireOwner();
        gReg.keeper.ceiling = msg.ceiling;
    }
    else if (op == 0x5455011d) {
        val msg = AdminSetNextUserId.fromSlice(body, NO_END_CHECK);
        requireOwner();
        assert (msg.nextId >= gReg.nextId && msg.nextId < MAX_USER_ID) throw ERR_BAD_SPONSOR;     // phase 4b: H-2
        gReg.nextId = msg.nextId;
    }
    else if (op == 0x54550119) { onAdminRequestUplineChange(AdminRequestUplineChange.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455011a) { onAdminExecuteUplineChange(AdminExecuteUplineChange.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455011b) { onAdminCancelUplineChange(AdminCancelUplineChange.fromSlice(body, NO_END_CHECK)); }
    // v14 pre-launch (security review)
    else if (op == 0x54550122) { onRecoverPayment(RecoverPayment.fromSlice(body, NO_END_CHECK)); }      // L1
    else if (op == 0x54550123) {                                                                        // M-5
        val msg = AdminPausePayouts.fromSlice(body, NO_END_CHECK);
        requireOwner();
        gV.payoutsPaused = msg.on;
        emitEv(EvPayoutsPaused { on: msg.on });
    }
    // phase 3c: AdminBurnPosition 0x54550111 was removed: it now fails like any unknown message (130)
    else {
        // Tact `receive() {}`: empty body (or fewer than 33 bits with a zero opcode); anything else -> 130
        assert (op == 0 && len <= 32) throw ERR_INVALID_MSG;
    }
    saveStorage();
}

fun onBouncedMessage(in: InMessageBounced) {
    gMsgValue = in.valueCoins;
    loadStorage(true);
    var body = in.bouncedBody;
    body.skipBouncedPrefix();
    var op = 0;
    if (body.remainingBitsCount() >= 32) { op = body.loadUint(32); }

    // v14 phase 4a: the sponsor's contract does not exist: the registration is refunded
    if (op == 0x54550212) {
        val payId = body.loadUint(64);
        if (gReg.regs.exists(payId)) {
            gReg.regs.delete(payId);
            val pay = gPayments.mustGet(payId, ERR_UNKNOWN_PAYMENT).load();
            gPayments.delete(payId);
            refundRegistration(pay);
        }
        saveStorage();
        return;
    }

    // phase 4b: a progress import reached a member whose identity is not imported yet
    if (op == 0x54550216) {
        emitEv(EvImportProgressFailed { id: body.loadUint(32) });
        saveStorage();
        return;
    }

    // phase 4a-2: a wallet record could not process a claim (Tact-style bounce: kind, key, id survive)
    if (op == 0x54550701) {
        val kind = body.loadUint(8);
        val key = body.loadUint(64);
        val id = body.loadUint(32);
        if (kind == CLAIM_REG && gReg.regs.exists(key)) {
            val pay = gPayments.mustGet(key, ERR_UNKNOWN_PAYMENT).load();
            if (pay.userId == id && sliceEq(senderAddr(), walletRecAddr(pay.payer as slice))) {
                gReg.regs.delete(key);
                gPayments.delete(key);
                refundRegistration(pay);
            }
        }
        // phase 4b: an import's claim bounced: nothing was deployed, the ID is free again
        if (kind == CLAIM_IMPORT || kind == CLAIM_IMPORT_MEMBER) { gReg.imported.delete(id); }
        saveStorage();
        return;
    }

    // the member contract does not exist (ID not on-chain yet): refund
    if (op == 0x54550202) {
        val payId = body.loadUint(64);              // Tact bounced<MActivate>: payId only
        val pm = gPayments.get(payId);
        if (pm.isFound) {
            val pay = pm.loadValue().load();
            gPayments.delete(payId);
            refund(pay.payer as slice, pay.total + pay.extra, false);
        }
        saveStorage();
        return;
    }

    if (op == OP_JETTON_TRANSFER) {
        val queryId = body.loadUint(64);            // Tact bounced<JettonTransfer>: queryId, amount
        val amount = body.loadCoins() as int;
        if (gJettonWallet == null || !sliceEq(senderAddr(), gJettonWallet! as slice)) { saveStorage(); return; }
        val kind = queryId / QID_CLAIM;
        val id = queryId & QID_MASK;
        if (kind == 1) {
            gLiabilities += amount;
            var uid = id >> 32;
            if (uid == 0) { uid = id; }
            sendTact(memberAddr(uid), 50000000, SendPayFwdFeesSeparately, false, bodyOf(MRestore { amount: amount }));
        } else if (kind == 2) {
            val r = gRefunds.get(id);
            if (r.isFound) {
                val rec = r.loadValue().load();
                gRefunds.delete(id);
                gStuckRefunds.set(rec.to as slice as bits267, stuckOf(rec.to as slice) + amount);
                gRefundsOwed += amount;
            }
        } else if (kind == 4) {
            // v13 treasury transfer (v14 never sends one): booked again as fees for the Fees fund
            rebook(FUND_FEES, amount, 0, 0);
        } else if (kind == 3) {
            // v13 pool withdrawal (v14 never sends one): booked again for that pool's fund
            rebook(id, amount, 0, 0);
        } else if (kind == 5) {
            // v14 phase 3c: a batch transfer to a fund bounced: booked again for that fund, sent with a later batch
            rebook((id >> 56) & 7, amount, (id >> 28) & SEQ_MASK, id & SEQ_MASK);
        }
        saveStorage();
        return;
    }

    // v14 phase 3 / 3d: the loop check could not start (the new upline's contract does not exist)
    if (op == 0x54550324) {
        body.loadUint(32);                          // fromId
        val subject = body.loadUint(32);
        val newSponsor = body.loadUint(32);
        if (gV.uplineBusy == subject && sliceEq(senderAddr(), memberAddr(newSponsor))) {
            gV.uplineBusy = 0;
            emitEv(EvUplineChangeRefused { userId: subject, newSponsor: newSponsor, reason: REFUSE_NOT_MEMBER });
            saveStorage();
        }
        return;
    }
    // v14 phase 3 / 3d: the member could not switch (onMUplineSwitch refused); the request stays
    if (op == 0x5455020e) {
        val newSponsor = body.loadUint(32);
        val subject = gV.uplineBusy;
        if (subject != 0 && sliceEq(senderAddr(), memberAddr(subject))) {
            gV.uplineBusy = 0;
            gV.uplineSwitching = false;
            emitEv(EvUplineChangeRefused { userId: subject, newSponsor: newSponsor, reason: REFUSE_SWITCH });
            saveStorage();
        }
        return;
    }
    // any other bounce: accepted, nothing changes (Tact returns without writing storage)
}

// ======================================================== getters (names and stack shapes as in Tact)

get fun memberAddress(id: int): slice {
    loadStorage(false);
    return memberAddr(id);
}

get fun settings(): VaultConfig {
    loadStorage(false);
    return { gasPerLevel: gGasPerLevel, gasBase: gGasBase, publicStart: gPublicStart, paused: gPaused, fee: gFee };
}

get fun poolBalances(): Pools {
    loadStorage(false);
    return { buyback: gPoolBuyback, liquidity: gPoolLiquidity, community: gPoolCommunity };
}

get fun accounting(): Accounting {
    loadStorage(false);
    return { liabilities: gLiabilities, refundsOwed: gRefundsOwed };
}

get fun feeBalance(): int {
    loadStorage(false);
    return gFees;
}

get fun payment(id: int): tuple? {
    loadStorage(false);
    val r = gPayments.get(id);
    if (!r.isFound) { return null; }
    return r.loadValue().load().toTuple();
}

get fun stuckRefund(a: slice): int {
    loadStorage(false);
    return stuckOf(a);
}

get fun walletChange(id: int): tuple? {
    loadStorage(false);
    val r = gWalletChanges.get(id);
    if (!r.isFound) { return null; }
    return r.loadValue().load().toTuple();
}

get fun isImportOpen(): bool {
    loadStorage(false);
    return gImportOpen;
}

get fun registrarAddress(): any_address? {
    loadStorage(false);
    return gRegistrar;
}

get fun ourJettonWallet(): any_address? {
    loadStorage(false);
    return gJettonWallet;
}

get fun nextRefund(): int {
    loadStorage(false);
    return gNextRefundId;
}

get fun levelPrice(level: int): int {
    return levelPriceUsd(level);
}

// v14 phase 3: there is no treasury any more; kept for the Worker / tools: the Company fund
get fun treasuryAddress(): slice {
    loadStorage(false);
    return gFunds.company;
}

// v14 phase 3: [buyback, liquidity, community, fees, company]
get fun funds(): Funds {
    loadStorage(false);
    return gFunds;
}

get fun pendingFundChange(fund: int): tuple? {
    loadStorage(false);
    val r = gV.fundChanges.get(fund);
    if (!r.isFound) { return null; }
    return r.loadValue().toTuple();
}

// [codeHash, executeAfter] of the pending upgrade of the Vault (0) or the Member code (1), or null
get fun pendingUpgrade(target: int): tuple? {
    loadStorage(false);
    val r = gV.upgrades.get(target);
    if (!r.isFound) { return null; }
    return r.loadValue().toTuple();
}

// [version, hash of the code UpgradeMember applies (the address code while version = 0), address code hash]
get fun memberCodeInfo(): (int, int, int) {
    loadStorage(false);
    // phase 4a (D-12): [version, hash of the Member code members get now (behind its library reference), hash of the
    // address code (the library reference every member is deployed with)]
    val current = gV.memberCurrent == null ? gMemberCode : gV.memberCurrent!;
    return (gV.memberVersion, codeHashBehind(current), gMemberCode.hash());
}

// v14 phase 3 / 3d: [newSponsor, executeAfter] of a requested upline change, or null
get fun uplineChange(userId: int): tuple? {
    loadStorage(false);
    val r = gV.uplineChanges.get(userId);
    if (!r.isFound) { return null; }
    return r.loadValue().toTuple();
}

get fun uplineBusy(): int {
    loadStorage(false);
    return gV.uplineBusy;
}

// Company money booked for the Company fund (inside the liabilities, like the three pools)
get fun companyPool(): int {
    loadStorage(false);
    return gV.poolCompany;
}

// v14 phase 3c: what fund i would receive from FlushFunds now: [booked amount, count, firstSeq, lastSeq]
get fun fundBook(fund: int): (int, int, int, int) {
    loadStorage(false);
    val sq = seqOf(fund);
    return (bookedOf(fund), sq.count, sq.flushedTo + 1, gV.nextSeq - 1);
}

// Tact Ownable trait getter
get fun owner(): slice {
    loadStorage(false);
    return gOwner;
}

// ---- v14 phase 4a getters

// the TON a new member attaches to its first activation of `levels` levels (OP_REGISTER): the activation's TON, the
// deployment with its working balance and, after a Member upgrade, the current code's message
get fun registrationTon(levels: int): int {
    loadStorage(false);
    return gGasBase + gGasPerLevel * levels + REG_GAS + WALLET_CLAIM_COST + newCodeCost();
}

get fun nextUserId(): int {
    loadStorage(false);
    return gReg.nextId;
}

// TON returned by member contracts to the gas pool so far (the Vault's TON above TON_RESERVE funds the keeper)
// phase 4a-2: the wallet record of a wallet (getter `walletId` there: the ID it belongs to, 0 = none)
get fun walletRecordAddress(wallet: slice): slice {
    loadStorage(false);
    return walletRecAddr(wallet);
}

get fun keeperFlow(): KeeperFlow {
    loadStorage(false);
    return gReg.keeper;
}

get fun gasReturned(): int {
    loadStorage(false);
    return gReg.gasReturned;
}
