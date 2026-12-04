// ============================================================================
//  TONSurge v14 (Tolk, phase 4a-2) — Wallet record (one ID per wallet)
//
//  One small contract per wallet that ever got an ID. Its address is derived from (this code, the Vault, the wallet),
//  so the Vault finds it without storing anything. Only the Vault talks to it: WClaim {kind, key, id, ctx} asks "may
//  `id` use this wallet?". Free (no ID yet) or already the same ID -> the record now belongs to `id`, ok; another ID
//  -> refused. Either way the record answers VWalletClaim with the claim's kind, key, ID, ctx and its current holder,
//  and returns all its TON except RECORD_KEEP (its storage). Messages are processed one at a time, so two claims of
//  one wallet in flight can never both succeed. A record is never released (a wallet stays with its ID for good;
//  the same ID may claim it again, e.g. a wallet change back to a former wallet), with one exception (pre-launch L1):
//  WRelease {id} from the Vault frees it when a self-registration was refunded before its member was deployed.
// ============================================================================
tolk 1.5

import "common"

const ReserveAtMost = 2

global rVault: slice
global rWallet: slice
global rId: int                    // 0 = free

// Layout (initialized): 1 | vault:MsgAddress wallet:MsgAddress id:uint32
// Deployment data:      0 | vault:MsgAddress wallet:MsgAddress            (walletRecordData in common.tolk)
fun loadRecord() {
    var s = contract.getData().beginParse();
    val init = s.loadBool();
    rVault = s.loadAddressAny() as slice;
    rWallet = s.loadAddressAny() as slice;
    rId = init ? s.loadUint(32) : 0;
}

fun saveRecord() {
    contract.setData(beginCell().storeBool(true).storeSlice(rVault).storeSlice(rWallet).storeUint(rId, 32).endCell());
}

fun onInternalMessage(in: InMessage) {
    loadRecord();
    val body = in.body;
    val len = body.remainingBitsCount();
    var op = 0;
    if (len >= 32) { op = body.preloadUint(32); }
    if (op == 0x54550701) {
        val msg = WClaim.fromSlice(body, { assertEndAfterReading: false });
        assert (sliceEq(senderAddr(), rVault)) throw ERR_RECORD_VAULT;
        val ok = rId == 0 || rId == msg.id;
        if (ok) { rId = msg.id; }
        saveRecord();
        // keep RECORD_KEEP for storage (at most what there is), everything else goes back with the answer
        reserveGramsOnBalance(RECORD_KEEP, ReserveAtMost);
        sendTact(rVault, 0, SendRemainingBalance, false, bodyOf(VWalletClaim {
            kind: msg.kind, key: msg.key, id: msg.id, holder: rId, ok: ok, wallet: rWallet as any_address, ctx: msg.ctx
        }));
        return;
    }
    if (op == 0x54550703) {
        // v14 pre-launch (review L1): the Vault releases the record of a registration that never deployed its member
        val msg = WRelease.fromSlice(body, { assertEndAfterReading: false });
        assert (sliceEq(senderAddr(), rVault)) throw ERR_RECORD_VAULT;
        if (rId == msg.id) { rId = 0; }
        saveRecord();
        return;
    }
    // TON top-ups (empty body / comment) are accepted; anything else is rejected
    assert (op == 0 || len == 0) throw ERR_INVALID_MSG;
}

// ---------------------------------------------------------------- getters

/// the ID this wallet belongs to (0 = none yet)
get fun walletId(): int {
    loadRecord();
    return rId;
}

get fun recordInfo(): (slice, slice, int) {
    loadRecord();
    return (rVault, rWallet, rId);
}
