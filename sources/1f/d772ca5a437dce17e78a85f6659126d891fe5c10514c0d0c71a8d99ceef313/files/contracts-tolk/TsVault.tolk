tolk 1.5

import "TsCore"
import "@stdlib/gas-payments"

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
global gPayments: map<uint64, Cell<Payment>>
global gRefunds: map<uint32, Cell<RefundRecord>>
global gStuckRefunds: map<bits267, coins>
global gWalletChanges: map<uint32, Cell<WalletChangeRequest>>
global gMemberCode: cell
global gFunds: Funds
global gV: VaultV14
global gReg: Registry

global gMsgValue: int
global gPrereg: map<uint256, PreregEntry>
global gPreregIds: map<uint32, uint256>
global gPreregCount: int

struct Funds { buyback: slice; liquidity: slice; community: slice; fees: slice; ecosystem: slice }

struct VaultV14 {
    poolEcosystem: int
    memberVersion: int
    fundChanges: map<uint8, FundChangeRequest>
    upgrades: map<uint8, PendingUpgrade>
    memberCurrent: cell?
    nextSeq: int
    seqs: FundSeqs
    sponsorBusy: int
    sponsorChanges: map<uint32, SponsorChangeRequest>
    payoutsPaused: bool
    sponsorSwitching: bool
}

struct FundSeq { flushedTo: uint32; count: uint32 }
struct FundSeqs { s0: FundSeq; s1: FundSeq; s2: FundSeq; s3: FundSeq; s4: FundSeq }

fun loadFunds(c: cell): Funds {
    var s = c.beginParse();
    val bb = s.loadAddress() as slice;
    val lq = s.loadAddress() as slice;
    val cm = s.loadAddress() as slice;
    var t = s.loadRef().beginParse();
    return { buyback: bb, liquidity: lq, community: cm, fees: t.loadAddress() as slice, ecosystem: t.loadAddress() as slice };
}

fun fundsCell(): cell {
    return beginCell()
        .storeSlice(gFunds.buyback).storeSlice(gFunds.liquidity).storeSlice(gFunds.community)
        .storeRef(beginCell().storeSlice(gFunds.fees).storeSlice(gFunds.ecosystem).endCell())
        .endCell();
}

fun loadStorage(runInit: bool) {
    var s = contract.getData().beginParse();
    if (!s.loadBool()) {
        val owner = s.loadAddressAny() as slice;
        val id1Wallet = s.loadAddressAny() as slice;
        assert (isStdAddr(owner) && isStdAddr(id1Wallet)) throw ERR_BAD_ADDRESS;
        gMemberCode = s.loadRef();
        gFunds = loadFunds(s.loadRef());
        val walletCode = s.loadRef();
        s.assertEnd();
        gOwner = owner;
        val z: FundSeq = { flushedTo: 0, count: 0 };
        gV = {
            poolEcosystem: 0, memberVersion: 0, fundChanges: [], upgrades: [], memberCurrent: null,
            nextSeq: 1, seqs: { s0: z, s1: z, s2: z, s3: z, s4: z },
            sponsorBusy: 0, sponsorChanges: [], payoutsPaused: false, sponsorSwitching: false
        };
        gJettonWallet = null;
        gRegistrar = null;
        gPoolBuyback = 0;
        gPoolLiquidity = 0;
        gPoolCommunity = 0;
        gGasPerLevel = 250000000;
        gGasBase = DEFAULT_GAS_BASE;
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
        gPrereg = [];
        gPreregIds = [];
        gPreregCount = 0;
        if (runInit) {
            val me = contract.getAddress() as slice;
            val data = memberInitData(ROOT_ID, me);
            val h = StateInit.calcHashCodeData(gMemberCode, data);
            sendTactDeploy(address.fromWorkchainAndHash(0, h) as slice, 500000000, SendDefaultMode, false,
                gMemberCode, data, bodyOf(MSetup { wallet: id1Wallet as any_address, sponsor: 0, kind: KIND_ROOT, feeExempt: true }));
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
        poolEcosystem: v.loadCoins(), memberVersion: v.loadUint(16),
        fundChanges: createMapFromLowLevelDict(v.loadDict()), upgrades: createMapFromLowLevelDict(v.loadDict()),
        memberCurrent: v.loadMaybeRef(),
        nextSeq: v.loadUint(32), seqs: v.loadAny<FundSeqs>(),
        sponsorBusy: v.loadUint(32), sponsorChanges: createMapFromLowLevelDict(v.loadDict()),
        payoutsPaused: v.loadBool(),
        sponsorSwitching: v.loadBool()
    };
    var e = s.loadRef().beginParse();
    gRegistrar = e.loadTactAddrOpt();
    gPoolBuyback = e.loadCoins();
    gPoolLiquidity = e.loadCoins();
    gPoolCommunity = e.loadCoins();
    gStuckRefunds = createMapFromLowLevelDict(e.loadDict());
    gWalletChanges = createMapFromLowLevelDict(e.loadDict());
    gMemberCode = e.loadRef();
    var r = e.loadRef().beginParse();
    gReg = {
        nextId: r.loadUint(32), regs: createMapFromLowLevelDict(r.loadDict()), imported: createMapFromLowLevelDict(r.loadDict()),
        gasReturned: r.loadCoins(),
        keeper: r.loadAny<KeeperFlow>(), walletCode: r.loadRef()
    };
    gPrereg = [];
    gPreregIds = [];
    gPreregCount = 0;
    if (r.remainingBitsCount() >= 1) {
        val pc = r.loadMaybeRef();
        if (pc != null) {
            var q = pc!.beginParse();
            gPreregCount = q.loadUint(32);
            gPrereg = createMapFromLowLevelDict(q.loadDict());
            gPreregIds = createMapFromLowLevelDict(q.loadDict());
        }
    }
}

fun saveStorage() {
    val v = beginCell()
        .storeCoins(gV.poolEcosystem)
        .storeUint(gV.memberVersion, 16)
        .storeDict(gV.fundChanges.toLowLevelDict())
        .storeDict(gV.upgrades.toLowLevelDict())
        .storeMaybeRef(gV.memberCurrent)
        .storeUint(gV.nextSeq, 32)
        .storeAny<FundSeqs>(gV.seqs)
        .storeUint(gV.sponsorBusy, 32)
        .storeDict(gV.sponsorChanges.toLowLevelDict())
        .storeBool(gV.payoutsPaused)
        .storeBool(gV.sponsorSwitching)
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
        .storeRef(beginCell()
            .storeUint(gReg.nextId, 32)
            .storeDict(gReg.regs.toLowLevelDict())
            .storeDict(gReg.imported.toLowLevelDict())
            .storeCoins(gReg.gasReturned)
            .storeAny<KeeperFlow>(gReg.keeper)
            .storeRef(gReg.walletCode)
            .storeMaybeRef(preregCell())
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

fun myAddr(): slice {
    return contract.getAddress() as slice;
}

fun memberAddr(id: int): slice {
    return memberAddressOf(gMemberCode, id, myAddr());
}

fun walletRecAddr(wallet: slice): slice {
    val h = StateInit.calcHashCodeData(gReg.walletCode, walletRecordData(myAddr(), wallet));
    return address.fromWorkchainAndHash(0, h) as slice;
}

fun claimWallet(wallet: slice, kind: int, key: int, id: int, ctx: cell?, value: int, mode: int) {
    sendTactDeploy(walletRecAddr(wallet), value, mode, true, gReg.walletCode, walletRecordData(myAddr(), wallet),
        bodyOf(WClaim { kind: kind, key: key, id: id, ctx: ctx }));
}

fun requireOwner() {
    assert (sliceEq(senderAddr(), gOwner)) throw ERR_ACCESS_DENIED;
}

fun emptyPayloadV(): slice {
    return beginCell().storeBool(false).endCell().beginParse();
}

fun toMember(id: int, body: cell) {
    sendTact(memberAddr(id), 0, SendRemainingValue, false, body);
}

fun sendJetton(to: slice, amount: int, queryId: int) {
    sendJettonFwd(to, amount, queryId, 1, emptyPayloadV());
}

fun sendJettonTagged(to: slice, amount: int, queryId: int, payload: slice) {
    sendJettonFwd(to, amount, queryId, FUND_NOTIFY_TON, payload);
}

fun sendJettonFwd(to: slice, amount: int, queryId: int, forwardTon: int, payload: slice) {
    assert (gJettonWallet != null) throw ERR_NULL;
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

fun keepRefundStuck(to: slice, amount: int) {
    gStuckRefunds.set(to as bits267, stuckOf(to) + amount);
    gRefundsOwed += amount;
    emitEv(EvRefund { to: to as any_address, amount: amount, stuck: true });
}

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

fun preregCell(): cell? {
    if (gPreregCount == 0 && gPreregIds.isEmpty()) { return null; }
    return beginCell().storeUint(gPreregCount, 32).storeDict(gPrereg.toLowLevelDict()).storeDict(gPreregIds.toLowLevelDict()).endCell();
}

fun walletKey(a: slice): int {
    if (!isStdAddr(a)) { return -1; }
    var s = a;
    s.skipBits(3);
    if (s.loadInt(8) != 0) { return -1; }
    return s.loadUint(256);
}

fun preregPendingId(payer: slice, payId: int): int {
    val key = walletKey(payer);
    if (key < 0) { return 0; }
    val pe = gPrereg.get(key);
    if (!pe.isFound) { return 0; }
    val e = pe.loadValue();
    return e.pending == payId ? e.id : 0;
}

fun preregRelease(payer: slice, payId: int) {
    val key = walletKey(payer);
    if (key < 0) { return; }
    val pe = gPrereg.get(key);
    if (!pe.isFound) { return; }
    var e = pe.loadValue();
    if (e.pending != payId) { return; }
    e.pending = 0;
    gPrereg.set(key, e);
}

fun preregRefuse(payer: slice, payId: int, reason: int) {
    val key = walletKey(payer);
    if (key < 0) { return; }
    val pe = gPrereg.get(key);
    if (!pe.isFound) { return; }
    var e = pe.loadValue();
    if (e.pending != payId) { return; }
    e.pending = 0;
    gPrereg.set(key, e);
    emitEv(EvPreregRefused { walletHash: key, id: e.id, reason: reason });
}

fun refundEarly(payer: slice, amount: int) {
    reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
    refund(payer, amount, true);
    sendTact(payer, 0, SendRemainingBalance, false, null);
}

fun sponsorUnusedEntry(sponsor: int): bool {
    val w = gPreregIds.get(sponsor);
    return w.isFound && gPrereg.exists(w.loadValue());
}

fun preregPayback(): slice {
    return gRegistrar != null ? gRegistrar! as slice : gOwner;
}

fun preregByIdImporting(id: int): int {
    val w = gPreregIds.get(id);
    if (!w.isFound) { return -1; }
    val key = w.loadValue();
    val pe = gPrereg.get(key);
    if (!pe.isFound || pe.loadValue().pending != PREREG_IMPORTING) { return -1; }
    return key;
}

fun preregImportRefuse(key: int, reason: int) {
    var e = gPrereg.mustGet(key, ERR_PREREG_UNKNOWN);
    e.pending = 0;
    gPrereg.set(key, e);
    emitEv(EvPreregRefused { walletHash: key, id: e.id, reason: reason });
}

fun onImportProbeAnswered(msg: VSponsorOk) {
    val id = msg.payId & 0xFFFFFFFF;
    assert (sliceEq(senderAddr(), memberAddr(id))) throw ERR_AUTH;
    val key = preregByIdImporting(id);
    if (key >= 0) { preregImportRefuse(key, PREREG_REFUSED_EXISTS); }
    sendTact(preregPayback(), 0, SendRemainingValue, false, null);
}

fun onImportProbeBounced(id: int) {
    if (!sliceEq(senderAddr(), memberAddr(id))) { return; }
    val key = preregByIdImporting(id);
    if (key < 0) { return; }
    val e = gPrereg.mustGet(key, ERR_PREREG_UNKNOWN);
    if (gMsgValue < MIN_SETUP_VALUE + newCodeCost() + WALLET_CLAIM_COST) {
        preregImportRefuse(key, PREREG_REFUSED_TON);
        reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
        sendTact(preregPayback(), 0, SendRemainingBalance, false, null);
        return;
    }
    val w = address.fromWorkchainAndHash(0, key) as slice;
    val ctx = ImportCtx { wallet: w as any_address, sponsor: e.sponsor, kind: KIND_NORMAL, feeExempt: false, replyTo: preregPayback() as any_address }.toCell();
    reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
    claimWallet(w, CLAIM_PREREG_IMPORT, id, id, ctx, 0, SendRemainingBalance);
}

fun preregConsume(payer: slice, payId: int, how: int) {
    val key = walletKey(payer);
    if (key < 0) { return; }
    val pe = gPrereg.get(key);
    if (!pe.isFound) { return; }
    val e = pe.loadValue();
    if (e.pending != payId) { return; }
    gPrereg.delete(key);
    gPreregCount -= 1;
    emitEv(EvPreregUsed { walletHash: key, id: e.id, sponsor: e.sponsor, how: how });
}

fun onAdminAddPrereg(msg: AdminAddPrereg) {
    requireOwner();
    var n = 0;
    var r = msg.entries.findFirst();
    while (r.isFound) {
        val key = r.getKey();
        val e = r.loadValue();
        assert (e.id > FOUNDER_ID && e.id < gReg.nextId && e.sponsor >= ROOT_ID && e.sponsor < gReg.nextId && e.sponsor != e.id) throw ERR_PREREG_BAD;
        assert (!gPrereg.exists(key) && !gPreregIds.exists(e.id)) throw ERR_PREREG_TAKEN;
        gPrereg.set(key, { id: e.id, sponsor: e.sponsor, pending: 0 });
        gPreregIds.set(e.id, key);
        n += 1;
        r = msg.entries.iterateNext(r);
    }
    assert (n >= 1) throw ERR_PREREG_BAD;
    gPreregCount += n;
    emitEv(EvPreregAdded { count: n, total: gPreregCount });
}

fun onAdminRemovePrereg(msg: AdminRemovePrereg) {
    requireOwner();
    val pe = gPrereg.get(msg.walletHash);
    assert (pe.isFound) throw ERR_PREREG_UNKNOWN;
    val e = pe.loadValue();
    assert (e.pending == 0) throw ERR_PREREG_BUSY;
    gPrereg.delete(msg.walletHash);
    gPreregIds.delete(e.id);
    gPreregCount -= 1;
    emitEv(EvPreregRemoved { walletHash: msg.walletHash, id: e.id });
}

fun onAdminResetPrereg(msg: AdminResetPrereg) {
    requireOwner();
    val pe = gPrereg.get(msg.walletHash);
    assert (pe.isFound) throw ERR_PREREG_UNKNOWN;
    var e = pe.loadValue();
    assert (e.pending == 0 || e.pending == PREREG_IMPORTING || !gPayments.exists(e.pending)) throw ERR_PREREG_BUSY;
    if (msg.remove) {
        gPrereg.delete(msg.walletHash);
        gPreregIds.delete(e.id);
        gPreregCount -= 1;
        emitEv(EvPreregRemoved { walletHash: msg.walletHash, id: e.id });
        return;
    }
    e.pending = 0;
    gPrereg.set(msg.walletHash, e);
}

fun onRegistrarImportPrereg(msg: RegistrarImportPrereg) {
    val isOwner = sliceEq(senderAddr(), gOwner);
    val isRegistrar = gRegistrar != null && sliceEq(senderAddr(), gRegistrar! as slice);
    assert (isOwner || isRegistrar) throw ERR_NOT_AUTHORIZED;
    assert (!gImportOpen) throw ERR_IMPORT_STATE;
    val w = msg.wallet as slice;
    val key = walletKey(w);
    assert (key >= 0) throw ERR_BAD_ADDRESS;
    val pe = gPrereg.get(key);
    assert (pe.isFound) throw ERR_PREREG_UNKNOWN;
    var e = pe.loadValue();
    assert (e.pending == 0) throw ERR_PREREG_BUSY;
    assert (e.sponsor >= ROOT_ID && e.sponsor < gReg.nextId && !sponsorUnusedEntry(e.sponsor)) throw ERR_PREREG_SPONSOR;
    assert (gMsgValue >= MIN_SETUP_VALUE + newCodeCost() + WALLET_CLAIM_COST + PREREG_PROBE_COST) throw ERR_ATTACH_01;
    e.pending = PREREG_IMPORTING;
    gPrereg.set(key, e);
    sendTact(memberAddr(e.id), 0, SendRemainingValue, true, bodyOf(MSponsorCheck { payId: PREREG_PROBE_FLAG | e.id }));
}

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
    if (id >= gReg.nextId) { gReg.nextId = id + 1; }
}

fun onAdminImportUser(msg: AdminImportUser) {
    checkImport(msg.id, msg.sponsor, msg.kind);
    assert (isStdAddr(msg.wallet as slice)) throw ERR_BAD_ADDRESS;
    assert (gMsgValue >= MIN_SETUP_VALUE + newCodeCost() + WALLET_CLAIM_COST) throw ERR_ATTACH_01;
    val ctx = ImportCtx {
        wallet: msg.wallet, sponsor: msg.sponsor, kind: msg.kind, feeExempt: gImportOpen, replyTo: senderAddr() as any_address
    }.toCell();
    claimWallet(msg.wallet as slice, CLAIM_IMPORT, msg.id, msg.id, ctx, 0, SendRemainingValue);
}

fun onAdminImportMember(msg: AdminImportMember) {
    assert (gImportOpen) throw ERR_IMPORT_CLOSED;
    checkImport(msg.id, msg.sponsor, msg.kind);
    assert (isStdAddr(msg.wallet as slice)) throw ERR_BAD_ADDRESS;
    assert (gMsgValue >= IMPORT_BANK + newCodeCost() + WALLET_CLAIM_COST) throw ERR_ATTACH_01;
    val ctx = ImportMemberCtx { wallet: msg.wallet, sponsor: msg.sponsor, kind: msg.kind, replyTo: senderAddr() as any_address }.toCell();
    claimWallet(msg.wallet as slice, CLAIM_IMPORT_MEMBER, msg.id, msg.id, ctx, 0, SendRemainingValue);
}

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

fun newCodeCost(): int {
    if (gV.memberVersion == 0 || gV.memberCurrent == null) { return 0; }
    return isLibRef(gV.memberCurrent!) ? UPGRADE_NEW_VALUE + 2 * FWD : UPGRADE_NEW_VALUE + NEW_CODE_GAS;
}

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
    val fee = gFee * n;
    var extra = msg.amount - total;
    if (extra > fee) { refund(payer, extra - fee, false); extra = fee; }

    val payId = gNextPayId;
    gNextPayId = payId + 1;
    gPayments.set(payId, Payment {
        userId: userId, payer: payer as any_address, total: total, fromLevel: fromLevel, toLevel: toLevel, extra: extra, free: free
    }.toCell());
    emitEv(EvGasAttached { payId: payId, userId: userId, attached: gMsgValue });
    sendTact(memberAddr(userId), 0, SendRemainingValue, true, bodyOf(MActivate {
        payId: payId, payer: payer as any_address, fromLevel: fromLevel, toLevel: toLevel,
        publicOpen: blockchain.now() >= gPublicStart, fee: fee, extra: extra, free: free
    }));
}

fun onRegister(payer: slice, amount: int, payloadSponsor: int, fromLevel: int, toLevel: int) {
    if (!isStdAddr(payer)) { keepRefundStuck(payer, amount); return; }
    var sponsor = payloadSponsor;
    val key = walletKey(payer);
    var reserved = false;
    if (key >= 0) {
        val pe = gPrereg.get(key);
        if (pe.isFound) {
            val e = pe.loadValue();
            if (e.pending != 0) { refundEarly(payer, amount); return; }
            if (sponsorUnusedEntry(e.sponsor)) {
                emitEv(EvPreregRefused { walletHash: key, id: e.id, reason: PREREG_REFUSED_SPONSOR });
                refundEarly(payer, amount);
                return;
            }
            sponsor = e.sponsor;
            reserved = true;
        }
    }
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
    if (amount < total + fee || gMsgValue < gGasBase + gGasPerLevel * n + REG_GAS + WALLET_CLAIM_COST + newCodeCost() + (reserved ? PREREG_PROBE_COST : 0)) {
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
    if (reserved) {
        var e = gPrereg.mustGet(key, ERR_PREREG_UNKNOWN);
        e.pending = payId;
        gPrereg.set(key, e);
    }
    emitEv(EvGasAttached { payId: payId, userId: 0, attached: gMsgValue });
    sendTact(memberAddr(sponsor), 0, SendRemainingValue, true, bodyOf(MSponsorCheck { payId: payId }));
}

fun onVSponsorOk(msg: VSponsorOk) {
    if (msg.payId >= PREREG_PROBE_FLAG) { onImportProbeAnswered(msg); return; }
    val r = gReg.regs.get(msg.payId);
    assert (r.isFound && regSponsor(r.loadValue()) == msg.sponsor && sliceEq(senderAddr(), memberAddr(msg.sponsor))) throw ERR_AUTH;
    setGasLimitToMaximum();
    gReg.regs.delete(msg.payId);
    var pay = gPayments.mustGet(msg.payId, ERR_UNKNOWN_PAYMENT).load();
    if (pay.userId != 0) {
        gPayments.delete(msg.payId);
        preregRefuse(pay.payer as slice, msg.payId, PREREG_REFUSED_EXISTS);
        refundRegistration(pay);
        return;
    }
    val reservedId = preregPendingId(pay.payer as slice, msg.payId);
    if (!msg.ok || (reservedId == 0 && gReg.nextId >= MAX_USER_ID)
        || gMsgValue < regContinueCost(pay) + (reservedId != 0 ? PREREG_PROBE_COST : 0)) {
        gPayments.delete(msg.payId);
        preregRelease(pay.payer as slice, msg.payId);
        refundRegistration(pay);
        return;
    }
    if (reservedId != 0) {
        pay.userId = reservedId;
        gPayments.set(msg.payId, pay.toCell());
        gReg.regs.set(msg.payId, regEntry(reservedId));
        reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
        sendTact(memberAddr(reservedId), 0, SendRemainingBalance, true, bodyOf(MSponsorCheck { payId: msg.payId }));
        return;
    }
    val id = gReg.nextId;
    gReg.nextId = id + 1;
    pay.userId = id;
    gPayments.set(msg.payId, pay.toCell());
    gReg.regs.set(msg.payId, regEntry(msg.sponsor));
    reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
    claimWallet(pay.payer as slice, CLAIM_REG, msg.payId, id, null, 0, SendRemainingBalance);
}

fun completeRegistration(payId: int, pay: Payment, sponsor: int) {
    preregConsume(pay.payer as slice, payId, PREREG_BY_REGISTRATION);
    emitEv(EvSelfRegistered { userId: pay.userId, sponsor: sponsor, wallet: pay.payer, payId: payId });
    reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
    deployMember(pay.userId, pay.payer, sponsor, KIND_NORMAL, false, REG_SETUP_VALUE, SendPayFwdFeesSeparately);
    sendTact(memberAddr(pay.userId), 0, SendRemainingBalance, true, bodyOf(MActivate {
        payId: payId, payer: pay.payer, fromLevel: pay.fromLevel, toLevel: pay.toLevel,
        publicOpen: true, fee: gFee * (pay.toLevel - pay.fromLevel + 1), extra: pay.extra, free: false
    }));
}

fun onVWalletClaim(msg: VWalletClaim) {
    assert (sliceEq(senderAddr(), walletRecAddr(msg.wallet as slice))) throw ERR_AUTH;
    setGasLimitToMaximum();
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
        preregRelease(pay.payer as slice, msg.key);
        if (msg.ok) {
            reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
            sendTact(walletRecAddr(pay.payer as slice), WRELEASE_VALUE, SendPayFwdFeesSeparately, false,
                bodyOf(WRelease { id: msg.id }));
            gPayments.delete(msg.key);
            if (gMsgValue >= REFUND_MIN_VALUE + WRELEASE_VALUE + FWD) { refund(pay.payer as slice, pay.total + pay.extra, false); }
            else { keepRefundStuck(pay.payer as slice, pay.total + pay.extra); }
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
        gReg.imported.delete(msg.id);
        sendTact(c.replyTo as slice, 0, SendRemainingValue, false, null);
        return;
    }
    if (msg.kind == CLAIM_PREREG_IMPORT) {
        assert (msg.ctx != null) throw ERR_INVALID_MSG;
        val c = ImportCtx.fromCell(msg.ctx!);
        assert (sliceEq(c.wallet as slice, msg.wallet as slice)) throw ERR_AUTH;
        if (msg.ok) {
            preregConsume(c.wallet as slice, PREREG_IMPORTING, PREREG_BY_IMPORT);
            deployMember(msg.id, c.wallet, c.sponsor, KIND_NORMAL, false, 0, SendRemainingValue);
            return;
        }
        emitEv(EvWalletClaimRefused { kind: msg.kind, id: msg.id, holder: msg.holder, wallet: msg.wallet });
        preregRefuse(c.wallet as slice, PREREG_IMPORTING, PREREG_REFUSED_WALLET);
        sendTact(c.replyTo as slice, 0, SendRemainingValue, false, null);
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
        gReg.imported.delete(msg.id);
        sendTact(c.replyTo as slice, 0, SendRemainingValue, false, null);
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
    if (!msg.ok) { emitEv(EvWalletClaimRefused { kind: msg.kind, id: msg.id, holder: msg.holder, wallet: msg.wallet }); }
}

fun regEntry(sponsor: int): int { return (blockchain.now() << 32) | sponsor; }
fun regSponsor(v: int): int { return v & 0xFFFFFFFF; }
fun regSince(v: int): int { return v >> 32; }

fun regSetupCost(pay: Payment): int {
    val n = pay.toLevel - pay.fromLevel + 1;
    return REG_SETUP_VALUE + VAULT_DEPLOY_GAS + newCodeCost() + gGasBase + gGasPerLevel * n + 2 * FWD;
}
fun regContinueCost(pay: Payment): int {
    return WALLET_CLAIM_COST + regSetupCost(pay);
}

fun onRecoverPayment(msg: RecoverPayment) {
    requireOwner();
    val r = gReg.regs.get(msg.payId);
    assert (r.isFound) throw ERR_UNKNOWN_PAYMENT;
    assert (blockchain.now() >= regSince(r.loadValue()) + REG_RECOVER_AFTER) throw ERR_TOO_EARLY_RECOVER;
    val pay = gPayments.mustGet(msg.payId, ERR_UNKNOWN_PAYMENT).load();
    assert (pay.userId == 0 || gMsgValue >= REFUND_MIN_VALUE + WRELEASE_VALUE + FWD) throw ERR_ATTACH_01;
    gReg.regs.delete(msg.payId);
    gPayments.delete(msg.payId);
    preregRelease(pay.payer as slice, msg.payId);
    if (pay.userId != 0) {
        sendTact(walletRecAddr(pay.payer as slice), WRELEASE_VALUE, SendPayFwdFeesSeparately, false,
            bodyOf(WRelease { id: pay.userId }));
    }
    refund(pay.payer as slice, pay.total + pay.extra, true);
    emitEv(EvPaymentRecovered { payId: msg.payId, payer: pay.payer, amount: pay.total + pay.extra, id: pay.userId });
}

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
    setGasLimitToMaximum();
    gPayments.delete(msg.payId);
    if (!msg.ok) {
        refund(pay.payer as slice, pay.total + pay.extra, false);
        return;
    }
    val fee = min(msg.fee, pay.extra);
    if (pay.extra > fee) { refund(pay.payer as slice, pay.extra - fee, false); }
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
    assert (!gV.payoutsPaused) throw ERR_PAYOUTS_PAUSED;
    assert (gMsgValue >= JETTON_GAS + 2 * FWD + calculateGasFee(BASECHAIN, PAYOUT_VAULT_GAS + PAYOUT_OK_GAS)) throw ERR_ATTACH_01;
    reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
    gLiabilities -= msg.amount;
    val qid = QID_CLAIM + (msg.userId << 32) + msg.payoutId;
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
    assert (gMsgValue >= 100000000) throw ERR_ATTACH_01;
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
    assert (isStdAddr(msg.wallet as slice)) throw ERR_BAD_ADDRESS;
    gJettonWallet = msg.wallet;
}

fun onAdminBurnFreeLevel(msg: AdminBurnFreeLevel) {
    requireOwner();
    assert (msg.userId > ROOT_ID && msg.level >= 1 && msg.level <= MAX_LEVEL) throw ERR_BAD_BURN;
    toMember(msg.userId, bodyOf(MBurnLevel { level: msg.level }));
}

fun onAdminRequestWalletChange(msg: AdminRequestWalletChange) {
    requireOwner();
    assert (isStdAddr(msg.newWallet as slice)) throw ERR_BAD_ADDRESS;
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
    assert (gMsgValue >= WALLET_CLAIM_COST + 20000000) throw ERR_ATTACH_01;
    claimWallet(req.newWallet as slice, CLAIM_WALLET_CHANGE, msg.userId, msg.userId, null, 0, SendRemainingValue);
}

fun onAdminWithdrawPool(msg: AdminWithdrawPool) {
    requireOwner();
    assert (gMsgValue >= 100000000) throw ERR_ATTACH_01;
    assert (sliceEq(msg.to as slice, fundAddr(msg.pool))) throw ERR_TO_TREASURY;
    val booked = bookedOf(msg.pool);
    if (msg.pool == POOL_FEES) {
        assert (msg.amount == booked && booked >= FUND_FLUSH_MIN) throw ERR_EXCEEDS_FEES;
    } else {
        assert (msg.amount == booked && booked >= FUND_FLUSH_MIN) throw ERR_EXCEEDS_POOL;
    }
    flushOne(msg.pool);
}

fun onAdminWithdrawTonSurplus(msg: AdminWithdrawTonSurplus) {
    requireOwner();
    assert (contract.getOriginalBalance() - gMsgValue >= msg.amount + TON_RESERVE) throw ERR_EXCEEDS_SURPLUS;
    sendTact(msg.to as slice, msg.amount, SendPayFwdFeesSeparately, false, null);
}

fun fundAddr(i: int): slice {
    if (i == FUND_BUYBACK) { return gFunds.buyback; }
    if (i == FUND_LIQUIDITY) { return gFunds.liquidity; }
    if (i == FUND_COMMUNITY) { return gFunds.community; }
    if (i == FUND_FEES) { return gFunds.fees; }
    assert (i == FUND_ECOSYSTEM) throw ERR_BAD_POOL;
    return gFunds.ecosystem;
}

fun setFund(i: int, a: slice) {
    if (i == FUND_BUYBACK) { gFunds.buyback = a; }
    else if (i == FUND_LIQUIDITY) { gFunds.liquidity = a; }
    else if (i == FUND_COMMUNITY) { gFunds.community = a; }
    else if (i == FUND_FEES) { gFunds.fees = a; }
    else { gFunds.ecosystem = a; }
}

fun fundSourceKind(i: int): int {
    if (i == FUND_BUYBACK) { return SRC_BUYBACK; }
    if (i == FUND_LIQUIDITY) { return SRC_LIQUIDITY; }
    if (i == FUND_COMMUNITY) { return SRC_COMMUNITY; }
    if (i == FUND_FEES) { return SRC_ACT_FEE; }
    return SRC_FALLBACK;
}

fun bookedOf(i: int): int {
    if (i == FUND_BUYBACK) { return gPoolBuyback; }
    if (i == FUND_LIQUIDITY) { return gPoolLiquidity; }
    if (i == FUND_COMMUNITY) { return gPoolCommunity; }
    if (i == FUND_FEES) { return gFees; }
    return gV.poolEcosystem;
}

fun addBooked(i: int, amount: int) {
    if (amount == 0) { return; }
    if (i == FUND_FEES) { gFees += amount; return; }
    gLiabilities += amount;
    if (i == FUND_BUYBACK) { gPoolBuyback += amount; }
    else if (i == FUND_LIQUIDITY) { gPoolLiquidity += amount; }
    else if (i == FUND_COMMUNITY) { gPoolCommunity += amount; }
    else { gV.poolEcosystem += amount; }
}

fun takeBooked(i: int): int {
    val a = bookedOf(i);
    if (i == FUND_FEES) { gFees = 0; return a; }
    gLiabilities -= a;
    if (i == FUND_BUYBACK) { gPoolBuyback = 0; }
    else if (i == FUND_LIQUIDITY) { gPoolLiquidity = 0; }
    else if (i == FUND_COMMUNITY) { gPoolCommunity = 0; }
    else { gV.poolEcosystem = 0; }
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

fun book(memberId: int, fromLevel: int, toLevel: int, bb: int, lq: int, cm: int, fee: int, co: int) {
    if (bb + lq + cm + fee + co == 0) { return; }
    val seq = gV.nextSeq;
    gV.nextSeq = seq + 1;
    addBooked(FUND_BUYBACK, bb);
    addBooked(FUND_LIQUIDITY, lq);
    addBooked(FUND_COMMUNITY, cm);
    addBooked(FUND_FEES, fee);
    addBooked(FUND_ECOSYSTEM, co);
    countBooking(FUND_BUYBACK, bb);
    countBooking(FUND_LIQUIDITY, lq);
    countBooking(FUND_COMMUNITY, cm);
    countBooking(FUND_FEES, fee);
    countBooking(FUND_ECOSYSTEM, co);
    emitEv(EvFundBooked {
        seq: seq, memberId: memberId, fromLevel: fromLevel, toLevel: toLevel,
        buyback: bb, liquidity: lq, community: cm, fees: fee, ecosystem: co
    });
}

fun poolEvent(i: int, amount: int) {
    if (amount == 0) { return; }
    emitEv(EvPoolWithdraw { pool: i, amount: amount, to: fundAddr(i) as any_address });
}

fun batchTag(kind: int, count: int, firstSeq: int, lastSeq: int): slice {
    return beginCell().storeBool(false)
        .storeAny<FundBatchTag>({ kind: kind, count: count, firstSeq: firstSeq, lastSeq: lastSeq })
        .toSlice();
}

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

fun rebook(fund: int, amount: int, firstSeq: int, lastSeq: int) {
    if (fund > FUND_ECOSYSTEM || amount == 0) { return; }
    emitEv(EvFundFlushFailed { fund: fund, amount: amount, firstSeq: firstSeq, lastSeq: lastSeq, rebookSeq: gV.nextSeq });
    book(0, 0, 0,
        fund == FUND_BUYBACK ? amount : 0, fund == FUND_LIQUIDITY ? amount : 0, fund == FUND_COMMUNITY ? amount : 0,
        fund == FUND_FEES ? amount : 0, fund == FUND_ECOSYSTEM ? amount : 0);
}

fun onFlushFunds() {
    assert (!gV.payoutsPaused) throw ERR_PAYOUTS_PAUSED;
    reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
    var budget = gMsgValue - FLUSH_SELF_GAS;
    var n = 0;
    var i = 0;
    while (i <= FUND_ECOSYSTEM) {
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

fun onVEcosystemFlush(msg: VEcosystemFlush) {
    assert (sliceEq(senderAddr(), memberAddr(msg.userId))) throw ERR_AUTH;
    setGasLimitToMaximum();
    gLiabilities -= msg.amount;
    poolEvent(FUND_ECOSYSTEM, msg.amount);
    book(msg.userId, 0, 0, 0, 0, 0, 0, msg.amount);
}

fun onAdminRequestFundChange(msg: AdminRequestFundChange) {
    requireOwner();
    fundAddr(msg.fund);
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
    val given: int = msg.target == TARGET_VAULT ? msg.code.hash() as int : codeHashBehind(msg.code);
    assert (given == u.codeHash) throw ERR_CODE_HASH;
    gV.upgrades.delete(msg.target);
    if (msg.target == TARGET_VAULT) {
        contract.setCodePostponed(msg.code);
        emitEv(EvUpgradeExecuted { target: msg.target, codeHash: u.codeHash, version: 0 });
        return;
    }
    gV.memberVersion += 1;
    gV.memberCurrent = msg.code;
    emitEv(EvUpgradeExecuted { target: msg.target, codeHash: u.codeHash, version: gV.memberVersion });
}

fun onAdminCancelUpgrade(msg: AdminCancelUpgrade) {
    requireOwner();
    assert (msg.target == TARGET_VAULT || msg.target == TARGET_MEMBER) throw ERR_BAD_TARGET;
    gV.upgrades.delete(msg.target);
    emitEv(EvUpgradeCancelled { target: msg.target });
}

fun onUpgradeMember(msg: UpgradeMember) {
    assert (gV.memberVersion > 0 && gV.memberCurrent != null) throw ERR_NO_UPGRADE;
    assert (gMsgValue >= (isLibRef(gV.memberCurrent!) ? UPGRADE_MEMBER_VALUE_LIB : UPGRADE_MEMBER_VALUE)) throw ERR_ATTACH_01;
    sendTact(memberAddr(msg.userId), 0, SendRemainingValue, true,
        bodyOf(MUpgradeCode { version: gV.memberVersion, code: gV.memberCurrent! }));
}

fun onAdminRequestSponsorChange(msg: AdminRequestSponsorChange) {
    requireOwner();
    assert (msg.userId > ROOT_ID && msg.newSponsor >= ROOT_ID && msg.newSponsor != msg.userId) throw ERR_BAD_SPONSOR_CHANGE;
    val after = blockchain.now() + CHANGE_DELAY;
    gV.sponsorChanges.set(msg.userId, { newSponsor: msg.newSponsor, executeAfter: after });
    emitEv(EvSponsorChangeRequested { userId: msg.userId, newSponsor: msg.newSponsor, executeAfter: after });
}

fun onAdminExecuteSponsorChange(msg: AdminExecuteSponsorChange) {
    requireOwner();
    val r = gV.sponsorChanges.get(msg.userId);
    assert (r.isFound) throw ERR_NO_REQUEST;
    val req = r.loadValue();
    assert (blockchain.now() >= req.executeAfter) throw ERR_DELAY;
    assert (gV.sponsorBusy == 0) throw ERR_SPONSOR_BUSY;
    assert (gMsgValue >= SPONSOR_MIN_VALUE) throw ERR_ATTACH_01;
    gV.sponsorBusy = msg.userId;
    gV.sponsorSwitching = false;
    sendTact(memberAddr(req.newSponsor), 0, SendRemainingValue, true, bodyOf(MSponsorChangeCheck {
        fromId: 0, subject: msg.userId, newSponsor: req.newSponsor, hops: 0
    }));
}

fun onVSponsorChangeChecked(msg: VSponsorChangeChecked) {
    assert (sliceEq(senderAddr(), memberAddr(msg.fromId))) throw ERR_AUTH;
    setGasLimitToMaximum();
    val r = gV.sponsorChanges.get(msg.subject);
    if (gV.sponsorBusy != msg.subject || !r.isFound || r.loadValue().newSponsor != msg.newSponsor) { return; }
    if (msg.refuse != 0) {
        gV.sponsorBusy = 0;
        emitEv(EvSponsorChangeRefused { userId: msg.subject, newSponsor: msg.newSponsor, reason: msg.refuse });
        return;
    }
    gV.sponsorSwitching = true;
    sendTact(memberAddr(msg.subject), 0, SendRemainingValue, true, bodyOf(MSponsorSwitch { newSponsor: msg.newSponsor }));
}

fun onVSponsorChangeDone(msg: VSponsorChangeDone) {
    assert (sliceEq(senderAddr(), memberAddr(msg.userId))) throw ERR_AUTH;
    setGasLimitToMaximum();
    if (gV.sponsorBusy == msg.userId) { gV.sponsorBusy = 0; gV.sponsorSwitching = false; }
    val r = gV.sponsorChanges.get(msg.userId);
    if (r.isFound && r.loadValue().newSponsor == msg.newSponsor) { gV.sponsorChanges.delete(msg.userId); }
}

fun onAdminCancelSponsorChange(msg: AdminCancelSponsorChange) {
    requireOwner();
    gV.sponsorChanges.delete(msg.userId);
    if (gV.sponsorBusy == msg.userId && !gV.sponsorSwitching) { gV.sponsorBusy = 0; }
}

fun onVGasReturn(msg: VGasReturn) {
    assert (sliceEq(senderAddr(), memberAddr(msg.userId))) throw ERR_AUTH;
    setGasLimitToMaximum();
    val k = gReg.keeper;
    val estimate = k.reported + k.sentSince + gMsgValue;
    if (gRegistrar != null && k.ceiling > 0 && k.reportAt > 0 && blockchain.now() - k.reportAt <= KEEPER_REPORT_TTL
        && estimate <= k.ceiling) {
        gReg.keeper.sentSince = k.sentSince + gMsgValue;
        gReg.keeper.toKeeper = k.toKeeper + gMsgValue;
        emitEv(EvGasToKeeper { userId: msg.userId, amount: gMsgValue, keeperEstimate: estimate });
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

const NO_END_CHECK: UnpackOptions = { assertEndAfterReading: false }

fun onInternalMessage(in: InMessage) {
    gMsgValue = in.valueCoins;
    loadStorage(true);
    val body = in.body;
    val len = body.remainingBitsCount();
    var op = 0;
    if (len >= 32) { op = body.preloadUint(32); }
    if (op == 0xd53276db) { JettonExcesses.fromSlice(body, NO_END_CHECK); }
    else if (op == 0x54550101) { onAdminImportUser(AdminImportUser.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550120) { onAdminImportMember(AdminImportMember.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550121) { onAdminImportProgress(AdminImportProgress.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455010b) {
        AdminCloseImport.fromSlice(body, NO_END_CHECK);
        requireOwner();
        gImportOpen = false;
        gReg.imported = [];
    }
    else if (op == OP_ADMIN_SET_REGISTRAR) {
        var s = body;
        s.skipBits(32);
        val registrar = s.loadTactAddrOpt();
        requireOwner();
        assert (registrar == null || isStdAddr(registrar! as slice)) throw ERR_BAD_ADDRESS;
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
    else if (op == 0x5455020d) { onVEcosystemFlush(VEcosystemFlush.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455020f) { onVSponsorChangeChecked(VSponsorChangeChecked.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550210) { onVSponsorChangeDone(VSponsorChangeDone.fromSlice(body, NO_END_CHECK)); }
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
    else if (op == 0x5455011c) { FlushFunds.fromSlice(body, NO_END_CHECK); onFlushFunds(); }
    else if (op == 0x54550211) { onVGasReturn(VGasReturn.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550213) { onVSponsorOk(VSponsorOk.fromSlice(body, NO_END_CHECK)); }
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
        assert (msg.nextId >= gReg.nextId && msg.nextId < MAX_USER_ID) throw ERR_BAD_SPONSOR;
        gReg.nextId = msg.nextId;
    }
    else if (op == 0x54550119) { onAdminRequestSponsorChange(AdminRequestSponsorChange.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455011a) { onAdminExecuteSponsorChange(AdminExecuteSponsorChange.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x5455011b) { onAdminCancelSponsorChange(AdminCancelSponsorChange.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550122) { onRecoverPayment(RecoverPayment.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550124) { onAdminAddPrereg(AdminAddPrereg.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550125) { onAdminRemovePrereg(AdminRemovePrereg.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550126) { onRegistrarImportPrereg(RegistrarImportPrereg.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550127) { onAdminResetPrereg(AdminResetPrereg.fromSlice(body, NO_END_CHECK)); }
    else if (op == 0x54550123) {
        val msg = AdminPausePayouts.fromSlice(body, NO_END_CHECK);
        requireOwner();
        gV.payoutsPaused = msg.on;
        emitEv(EvPayoutsPaused { on: msg.on });
    }
    else {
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

    if (op == 0x54550212) {
        val payId = body.loadUint(64);
        if (payId >= PREREG_PROBE_FLAG) {
            onImportProbeBounced(payId & 0xFFFFFFFF);
            saveStorage();
            return;
        }
        if (gReg.regs.exists(payId)) {
            val pz = gPayments.mustGet(payId, ERR_UNKNOWN_PAYMENT).load();
            if (pz.userId != 0 && sliceEq(senderAddr(), memberAddr(pz.userId)) && preregPendingId(pz.payer as slice, payId) == pz.userId) {
                val ez = gPrereg.mustGet(walletKey(pz.payer as slice), ERR_PREREG_UNKNOWN);
                if (gMsgValue >= regContinueCost(pz)) {
                    gReg.regs.set(payId, regEntry(ez.sponsor));
                    reserveGramsOnBalance(contract.getOriginalBalance() - gMsgValue, ReserveExact);
                    claimWallet(pz.payer as slice, CLAIM_REG, payId, pz.userId, null, 0, SendRemainingBalance);
                    saveStorage();
                    return;
                }
                preregRefuse(pz.payer as slice, payId, PREREG_REFUSED_TON);
            }
            gReg.regs.delete(payId);
            val pay = gPayments.mustGet(payId, ERR_UNKNOWN_PAYMENT).load();
            gPayments.delete(payId);
            preregRelease(pay.payer as slice, payId);
            refundRegistration(pay);
        }
        saveStorage();
        return;
    }

    if (op == 0x54550216) {
        emitEv(EvImportProgressFailed { id: body.loadUint(32) });
        saveStorage();
        return;
    }

    if (op == 0x54550701) {
        val kind = body.loadUint(8);
        val key = body.loadUint(64);
        val id = body.loadUint(32);
        if (kind == CLAIM_REG && gReg.regs.exists(key)) {
            val pay = gPayments.mustGet(key, ERR_UNKNOWN_PAYMENT).load();
            if (pay.userId == id && sliceEq(senderAddr(), walletRecAddr(pay.payer as slice))) {
                gReg.regs.delete(key);
                gPayments.delete(key);
                preregRelease(pay.payer as slice, key);
                refundRegistration(pay);
            }
        }
        if (kind == CLAIM_IMPORT || kind == CLAIM_IMPORT_MEMBER) { gReg.imported.delete(id); }
        if (kind == CLAIM_PREREG_IMPORT) {
            val wk = gPreregIds.get(id);
            if (wk.isFound) {
                val k2 = wk.loadValue();
                val pe = gPrereg.get(k2);
                if (pe.isFound) {
                    var e = pe.loadValue();
                    if (e.pending == PREREG_IMPORTING) {
                        e.pending = 0;
                        gPrereg.set(k2, e);
                    }
                }
            }
        }
        saveStorage();
        return;
    }

    if (op == 0x54550202) {
        val payId = body.loadUint(64);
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
        val queryId = body.loadUint(64);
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
            rebook(FUND_FEES, amount, 0, 0);
        } else if (kind == 3) {
            rebook(id, amount, 0, 0);
        } else if (kind == 5) {
            rebook((id >> 56) & 7, amount, (id >> 28) & SEQ_MASK, id & SEQ_MASK);
        }
        saveStorage();
        return;
    }

    if (op == 0x54550324) {
        body.loadUint(32);
        val subject = body.loadUint(32);
        val newSponsor = body.loadUint(32);
        if (gV.sponsorBusy == subject && sliceEq(senderAddr(), memberAddr(newSponsor))) {
            gV.sponsorBusy = 0;
            emitEv(EvSponsorChangeRefused { userId: subject, newSponsor: newSponsor, reason: REFUSE_NOT_MEMBER });
            saveStorage();
        }
        return;
    }
    if (op == 0x5455020e) {
        val newSponsor = body.loadUint(32);
        val subject = gV.sponsorBusy;
        if (subject != 0 && sliceEq(senderAddr(), memberAddr(subject))) {
            gV.sponsorBusy = 0;
            gV.sponsorSwitching = false;
            emitEv(EvSponsorChangeRefused { userId: subject, newSponsor: newSponsor, reason: REFUSE_SWITCH });
            saveStorage();
        }
        return;
    }
}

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

get fun treasuryAddress(): slice {
    loadStorage(false);
    return gFunds.ecosystem;
}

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

get fun pendingUpgrade(target: int): tuple? {
    loadStorage(false);
    val r = gV.upgrades.get(target);
    if (!r.isFound) { return null; }
    return r.loadValue().toTuple();
}

get fun memberCodeInfo(): (int, int, int) {
    loadStorage(false);
    val current = gV.memberCurrent == null ? gMemberCode : gV.memberCurrent!;
    return (gV.memberVersion, codeHashBehind(current), gMemberCode.hash());
}

get fun sponsorChange(userId: int): tuple? {
    loadStorage(false);
    val r = gV.sponsorChanges.get(userId);
    if (!r.isFound) { return null; }
    return r.loadValue().toTuple();
}

get fun sponsorBusy(): int {
    loadStorage(false);
    return gV.sponsorBusy;
}

get fun ecosystemPool(): int {
    loadStorage(false);
    return gV.poolEcosystem;
}

get fun fundBook(fund: int): (int, int, int, int) {
    loadStorage(false);
    val sq = seqOf(fund);
    return (bookedOf(fund), sq.count, sq.flushedTo + 1, gV.nextSeq - 1);
}

get fun owner(): slice {
    loadStorage(false);
    return gOwner;
}

get fun registrationTon(levels: int): int {
    loadStorage(false);
    return gGasBase + gGasPerLevel * levels + REG_GAS + WALLET_CLAIM_COST + newCodeCost() + PREREG_PROBE_COST;
}

get fun nextUserId(): int {
    loadStorage(false);
    return gReg.nextId;
}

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

get fun preregOf(walletHash: int): tuple? {
    loadStorage(false);
    val r = gPrereg.get(walletHash);
    if (!r.isFound) { return null; }
    return r.loadValue().toTuple();
}

get fun preregCount(): int {
    loadStorage(false);
    return gPreregCount;
}

get fun preregIdWallet(id: int): int {
    loadStorage(false);
    val r = gPreregIds.get(id);
    return r.isFound ? r.loadValue() : 0;
}

get fun releaseVersion(): int {
    return 1403;
}
