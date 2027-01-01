// Post-quantum one-time signatures: LM-OTS of RFC 8554 (SHA-256, w = 4: 67 hash chains), checked inside the TVM.
// Security rests only on SHA-256, so a quantum computer that breaks Ed25519 (the wallets' signature) cannot forge them.
// Every key signs ONE message; each signed order carries the hash of the next key, so no Merkle tree is needed.
// Two differences from the RFC, for the TVM: the public key is a running hash of the 67 chain ends, and the message is
// the 256-bit pqMessage() below. Mirror: wrappers/pq.js.
tolk 1.5

const PQ_CHAINS = 67
const PQ_D_PBLC = 0x8080
const PQ_D_MESG = 0x8181

fun sha256Of(b: builder): uint256
    asm "ONE HASHEXT_SHA256"

// one step of a hash chain: sha256(chain prefix || j || y), without rebuilding the prefix
fun pqStep(chain: builder, j: int, y: int): int
    asm(y j chain) "8 STU" "256 STU" "ONE HASHEXT_SHA256"

fun networkId(): int
    asm "GLOBALID"

// binds an order to this network, to this contract and to its operation
fun pqMessage(op: int, order: cell): uint256 {
    val (_, me) = contract.getAddress().getWorkchainAndHash();
    return sha256Of(beginCell().storeInt(networkId(), 32).storeUint(me, 256).storeUint(op, 32).storeUint(order.hash(), 256));
}

// the public key that this signature belongs to (compare it with the stored one)
fun pqRecover(id: uint128, seq: uint32, message: uint256, signature: cell): uint256 {
    var s = signature.beginParse();
    val c = s.loadUint(256);
    var digits: int = sha256Of(beginCell().storeUint(id, 128).storeUint(seq, 32).storeUint(PQ_D_MESG, 16).storeUint(c, 256).storeUint(message, 256));
    var key = sha256Of(beginCell().storeUint(id, 128).storeUint(seq, 32).storeUint(PQ_D_PBLC, 16));
    var sum = 0;
    var i = 0;
    while (i < PQ_CHAINS) {
        if (s.remainingBitsCount() == 0) {
            s = s.loadRef().beginParse();
        }
        var y = s.loadUint(256);
        if (i == 64) {
            digits = sum << 244;                       // the last three digits are the checksum of the first 64
        }
        var j = digits >> 252;
        digits = (digits & ((1 << 252) - 1)) << 4;
        sum += 15 - j;
        if (j < 15) {
            val chain = beginCell().storeUint(id, 128).storeUint(seq, 32).storeUint(i, 16);
            do {
                y = pqStep(chain, j, y);
                j += 1;
            } while (j < 15);
        }
        key = sha256Of(beginCell().storeUint(key, 256).storeUint(y, 256));
        i += 1;
    }
    return key;
}
