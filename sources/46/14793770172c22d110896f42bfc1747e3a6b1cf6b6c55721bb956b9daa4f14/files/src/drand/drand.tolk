// Copyright (c) 2026 Lotton (lotton.io).
// Licensed under the Lotton Source-Available Audit License 1.0 (see LICENSE).

// drand quicknet beacon verification, and the winning ticket number derived from a beacon.
//
// quicknet (chain 52db9ba70e0cc0f6eaf7803dd07447a1f5477735fd3f661792ba94600c84e971, scheme
// bls-unchained-g1-rfc9380) signs every round r with BLS12-381:
//   message     m  = sha256(r as 8-byte big-endian)
//   signature   σ  = sk·H(m), a G1 point, 48-byte compressed encoding
//   public key  pk = sk·g2, a G2 point, 96-byte compressed encoding (QUICKNET_PUBLIC_KEY)
//   H              = RFC 9380 hash_to_curve, suite BLS12381G1_XMD:SHA-256_SSWU_RO_, DST QUICKNET_DST
// σ is valid iff e(σ, g2) == e(H(m), pk), that is e(σ, g2) · e(−H(m), pk) == 1.
//
// TVM's BLS_VERIFY cannot check this: it takes the public key in G1 and the signature in G2 (the
// opposite groups) and a different DST. So this file computes H(m) itself and checks the pairing
// equation with BLS_PAIRING.
//
// TVM behaviour the code relies on:
//   - BLS_G1_INGROUP, like the other G1 opcodes, reads the first 48 bytes of a slice and silently
//     ignores the rest, and throws cell underflow (exit code 9) when the slice is shorter;
//   - BLS_G1_INGROUP returns false, never throws, for 48 bytes that are not the canonical compressed
//     encoding of a point of the r-order subgroup;
//   - BLS_PAIRING accepts G1 points outside the r-order subgroup;
//   - BLS_MAP_TO_G1(u) = clear_cofactor(map_to_curve(u)) of RFC 9380.
import "@src/common/errors"

// ---------------------------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------------------------

// The BLS12-381 base field modulus, 381 bits:
//   p = 0x1a0111ea397fe69a4b1ba7b6434bacd764774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaab
// A TVM integer has 257 bits, so values modulo p are held as two limbs: hi * 2^256 + lo.
const P_HI = 0x1a0111ea397fe69a4b1ba7b6434bacd7
const P_LO = 0x64774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaab
// floor(p / 2^126): the top 255 bits of p, the divisor of the quotient estimate in reduce512ModP.
const P_SHR_126 = 0x680447a8e5ff9a692c6e9ed90d2eb35d91dd2e13ce144afd9cc34a83dac3d890
// 2^256 - P_LO
const TWO_256_MINUS_P_LO = 0x9b88b47b0c7aed4098cf2d5f094f09dbe15400014eac00004601000000005555
const UINT256_MAX = 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff
const UINT64_MAX = 0xffffffffffffffff

// A compressed G1 point (a quicknet signature) is 48 bytes.
const SIGNATURE_BITS = 384

const QUICKNET_DST = "BLS_SIG_BLS12381G1_XMD:SHA-256_SSWU_RO_NUL_".literalSlice()
// public_key of https://api.drand.sh/52db9ba70e0cc0f6eaf7803dd07447a1f5477735fd3f661792ba94600c84e971/info
const QUICKNET_PUBLIC_KEY = "83cf0f2896adee7eb8b5f01fcad3912212c437e0073e911fb90022d3e760183c8c4b450b6a0a6c3ac6a5776a2d1064510d1fec758c921cc22b0e17e63aaf4bcb5ed66304de9cf809bd274ca73bab4af5a6e9c76a4bc09e76eae8991ef5ece45a".hexToSlice()
// The standard generator of G2, compressed.
const G2_GENERATOR = "93e02b6052719f607dacd3a088274f65596bd0d09920b61ab5da61bbdc7f5049334cf11213945d57e5ac7d055d042b7e024aa2b2f08f0a91260805272dc51051c6e47ad4fa403b02b4510b647ae3d1770bac0326a805bbefd48056c8c121bdb8".hexToSlice()

// The most cells a message for hashToG1 may span: msg_prime is hashed from one tuple of at most 255
// slices and builders, four of which are Z_pad and the suffix after the message.
const MAX_MESSAGE_CELLS = 251

// RFC 9380 expand_message_xmd with SHA-256: Z_pad = I2OSP(0, s_in_bytes), s_in_bytes = 64.
const Z_PAD = "00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000".hexToSlice()

// ---------------------------------------------------------------------------------------------
// TVM instructions without a Tolk stdlib wrapper
// ---------------------------------------------------------------------------------------------

/// sha256 of the concatenated data bits of the slices and builders in `parts` (at most 255 of
/// them; refs are ignored). The concatenation must be a whole number of bytes.
@pure
fun sha256OfParts(parts: tuple): uint256
    asm "255 PUSHINT" "EXPLODEVAR" "HASHEXT_SHA256"

/// sha256 of the data bits of `head`, `middle` and `tail`, concatenated.
@pure
fun sha256Of3(head: builder, middle: slice, tail: builder): uint256
    asm "3 PUSHINT" "HASHEXT_SHA256"

/// sha256 of the data bits of a builder, without creating a cell (`builder.hash()` is a cell hash).
@pure
fun sha256OfBuilder(b: builder): uint256
    asm "ONE" "HASHEXT_SHA256"

/// (floor(x * y / 2^z), x * y mod 2^z), with an exact intermediate product.
@pure
fun mulRShiftMod(x: int, y: int, z: int): (int, int)
    asm "MULRSHIFTMOD"

/// x * y + w with an exact intermediate product: only the result must fit 257 bits.
@pure
fun mulAdd(x: int, y: int, w: int): int
    asm "ONE" "MULADDDIVMOD" "DROP"

/// clear_cofactor(map_to_curve(u)) of RFC 9380 for a 48-byte big-endian field element u.
@pure
fun blsMapToG1(fieldElement: slice): slice
    asm "BLS_MAP_TO_G1"

@pure
fun blsG1Add(a: slice, b: slice): slice
    asm "BLS_G1_ADD"

@pure
fun blsG1Neg(point: slice): slice
    asm "BLS_G1_NEG"

/// Whether the first 48 bytes of `point` are the canonical compressed encoding of a point of the
/// r-order subgroup of G1. Throws cell underflow (exit code 9) on fewer than 48 bytes.
@pure
fun blsG1InGroup(point: slice): bool
    asm "BLS_G1_INGROUP"

@pure
fun blsG1IsZero(point: slice): bool
    asm "BLS_G1_ISZERO"

/// e(p1, q1) · e(p2, q2) == 1 in GT. Does not check that the points are in their subgroups.
@pure
fun blsPairing2(p1: slice, q1: slice, p2: slice, q2: slice): bool
    asm "2 PUSHINT" "BLS_PAIRING"

// ---------------------------------------------------------------------------------------------
// Arithmetic modulo p
// ---------------------------------------------------------------------------------------------

/// X mod p for a 512-bit X = hi * 2^256 + lo (0 <= hi, lo < 2^256), as limbs (rHi, rLo) with
/// rHi * 2^256 + rLo < p, rHi < 2^125.
fun reduce512ModP(hi: int, lo: int): (int, int) {
    // Quotient estimate: q = floor(hi * 2^130 / floor(p / 2^126)). It differs from floor(X / p) by
    // at most 1 (ignoring lo and the low 126 bits of p shifts X / p by less than 2^-120), and
    // q < 2^132.
    val q = mulDivFloor(hi, 1 << 130, P_SHR_126);
    // r = X - q * p, with q * p = q * P_HI * 2^256 + q * P_LO and q * P_LO = c * 2^256 + d.
    val (c, d) = mulRShiftMod(q, P_LO, 256);
    // High limb hi - q * P_HI - c. q * P_HI alone can exceed 257 bits, so compute q * P_HI - hi
    // with an exact intermediate product.
    var rHi = -mulAdd(q, P_HI, -hi) - c;
    // Low limb lo - d, in (-2^256, 2^256); borrow from the high limb when negative.
    var rLo = lo - d;
    if (rLo < 0) {
        rLo = rLo & UINT256_MAX;
        rHi -= 1;
    }
    // Now -p <= r < 2p: each loop below runs at most once.
    while (rHi < 0) {
        // r += p, carrying when rLo + P_LO >= 2^256
        val t = rLo - TWO_256_MINUS_P_LO;
        if (t < 0) {
            rLo = t & UINT256_MAX;
            rHi += P_HI;
        } else {
            rLo = t;
            rHi += P_HI + 1;
        }
    }
    while ((rHi > P_HI) || ((rHi == P_HI) && (rLo >= P_LO))) {
        // r -= p, borrowing when rLo < P_LO
        val t = rLo - P_LO;
        if (t < 0) {
            rLo = t & UINT256_MAX;
            rHi -= P_HI + 1;
        } else {
            rLo = t;
            rHi -= P_HI;
        }
    }
    return (rHi, rLo);
}

/// I2OSP(u, 48): the 48-byte big-endian encoding of field element u = hi * 2^256 + lo, which is
/// what BLS_MAP_TO_G1 takes.
@inline
fun fieldElementBytes(hi: int, lo: int): slice {
    return beginCell().storeUint(hi, 128).storeUint(lo, 256).toSlice();
}

// ---------------------------------------------------------------------------------------------
// RFC 9380 hash_to_curve for BLS12381G1_XMD:SHA-256_SSWU_RO_
//
// A message is passed as `msgParts`: byte-aligned slices and builders whose data bits, concatenated,
// are the message (at most MAX_MESSAGE_CELLS parts). `dst` is 1..127 bytes without refs.
// ---------------------------------------------------------------------------------------------

/// §5.3.1 expand_message_xmd with H = SHA-256 (b_in_bytes = 32, s_in_bytes = 64) and
/// len_in_bytes = 128, so ell = 4. Returns uniform_bytes = b_1 || b_2 || b_3 || b_4 as four 256-bit
/// big-endian integers.
fun expandMessageXmd128(msgParts: tuple, dst: slice): (int, int, int, int) {
    // DST_prime = DST || I2OSP(len(DST), 1)
    val dstLength = beginCell().storeUint(dst.remainingBitsCount() / 8, 8);
    // msg_prime = Z_pad || msg || I2OSP(len_in_bytes, 2) || I2OSP(0, 1) || DST_prime
    var msgPrime: tuple = [];
    msgPrime.push(Z_PAD);
    var i = 0;
    while (i < msgParts.size()) {
        msgPrime.push(msgParts.get(i));
        i += 1;
    }
    msgPrime.push(beginCell().storeUint(128, 16).storeUint(0, 8));
    msgPrime.push(dst);
    msgPrime.push(dstLength);
    // b_0 = H(msg_prime)
    val b0 = sha256OfParts(msgPrime);
    // b_1 = H(b_0 || I2OSP(1, 1) || DST_prime)
    val b1 = sha256Of3(beginCell().storeUint(b0, 256).storeUint(1, 8), dst, dstLength);
    // b_i = H(strxor(b_0, b_(i - 1)) || I2OSP(i, 1) || DST_prime)
    val b2 = sha256Of3(beginCell().storeUint(b0 ^ b1, 256).storeUint(2, 8), dst, dstLength);
    val b3 = sha256Of3(beginCell().storeUint(b0 ^ b2, 256).storeUint(3, 8), dst, dstLength);
    val b4 = sha256Of3(beginCell().storeUint(b0 ^ b3, 256).storeUint(4, 8), dst, dstLength);
    return (b1, b2, b3, b4);
}

/// §5.2 hash_to_field(msg, count = 2) for the BLS12-381 base field: m = 1, k = 128,
/// L = ceil((381 + 128) / 8) = 64, so u_i = OS2IP(uniform_bytes[64 * i, 64 * i + 64)) mod p.
/// Returns u_0 and u_1 as 48-byte big-endian encodings.
fun hashToFieldParts(msgParts: tuple, dst: slice): (slice, slice) {
    val (b1, b2, b3, b4) = expandMessageXmd128(msgParts, dst);
    val (u0Hi, u0Lo) = reduce512ModP(b1, b2);
    val (u1Hi, u1Lo) = reduce512ModP(b3, b4);
    return (fieldElementBytes(u0Hi, u0Lo), fieldElementBytes(u1Hi, u1Lo));
}

/// §3 hash_to_curve: P = clear_cofactor(map_to_curve(u_0) + map_to_curve(u_1)). clear_cofactor is
/// multiplication by a constant, so it distributes over the sum, and BLS_MAP_TO_G1 applies
/// map_to_curve (including the 11-isogeny of §6.6.3) and clear_cofactor:
/// P = BLS_MAP_TO_G1(u_0) + BLS_MAP_TO_G1(u_1). Returns the 48-byte compressed point.
fun hashToCurveParts(msgParts: tuple, dst: slice): slice {
    val (u0, u1) = hashToFieldParts(msgParts, dst);
    return blsG1Add(blsMapToG1(u0), blsMapToG1(u1));
}

/// The parts of a message stored as a snake: the data bits of `msg`, continued in its first ref,
/// recursively. Other refs are ignored.
fun snakeParts(msg: slice): tuple {
    var parts: tuple = [];
    var cellData = msg;
    parts.push(cellData);
    while (cellData.remainingRefsCount() > 0) {
        cellData = cellData.preloadRef().beginParse();
        parts.push(cellData);
    }
    return parts;
}

/// hash_to_field(msg, 2) for a message stored as a snake (see snakeParts).
fun hashToField(msg: slice, dst: slice): (slice, slice) {
    return hashToFieldParts(snakeParts(msg), dst);
}

/// RFC 9380 hash_to_curve with suite BLS12381G1_XMD:SHA-256_SSWU_RO_ and tag `dst` (1..127 bytes,
/// no refs). `msg` is a byte string stored as a snake: the data bits of `msg`, continued in its first
/// ref, recursively (at most MAX_MESSAGE_CELLS cells; other refs are ignored). Returns the 48-byte
/// compressed point.
fun hashToG1(msg: slice, dst: slice): slice {
    return hashToCurveParts(snakeParts(msg), dst);
}

// ---------------------------------------------------------------------------------------------
// drand quicknet
// ---------------------------------------------------------------------------------------------

/// The message quicknet signs for `round` (1..2^64-1): sha256(round as 8-byte big-endian).
@inline
fun quicknetMessage(round: int): int {
    return sha256OfBuilder(beginCell().storeUint(round, 64));
}

/// Whether `signature` is drand quicknet's signature of `round`. Returns false, never throws, for
/// any other input: a round outside 1..2^64-1, a slice that is not exactly 48 bytes without refs,
/// bytes that are not the canonical compressed encoding of a G1 subgroup point, the point at
/// infinity, and any valid point that fails the pairing equation.
fun verifyQuicknet(round: int, signature: slice): bool {
    if ((round < 1) || (round > UINT64_MAX)) {
        return false;
    }
    // Exactly 48 bytes and no refs: the BLS opcodes would ignore anything after the first 48 bytes,
    // and throw on fewer.
    if (
        (signature.remainingBitsCount() != SIGNATURE_BITS) || (signature.remainingRefsCount() != 0)
    ) {
        return false;
    }
    // A canonical encoding of a point on the curve and in the r-order subgroup. Required before
    // BLS_PAIRING, which checks neither.
    if (!blsG1InGroup(signature)) {
        return false;
    }
    // The identity is in the subgroup, but it is never a signature.
    if (blsG1IsZero(signature)) {
        return false;
    }
    var messageParts: tuple = [];
    messageParts.push(beginCell().storeUint(quicknetMessage(round), 256));
    val h = hashToCurveParts(messageParts, QUICKNET_DST);
    // e(σ, g2) · e(−H(m), pk) == 1
    return blsPairing2(signature, G2_GENERATOR, blsG1Neg(h), QUICKNET_PUBLIC_KEY);
}

/// The winning ticket of a round of `ticketCount` tickets: uint256(sha256(signature)) mod
/// ticketCount + 1, in 1..ticketCount. sha256(signature) is the randomness drand publishes with the
/// beacon. `signature` must be one that verifyQuicknet accepted. `ticketCount` is the validated size
/// of a round, so it is at least 1; anything less is a caller bug and throws ERR_NO_TICKETS.
fun winningNumber(signature: slice, ticketCount: int): int {
    assert (ticketCount >= 1) throw ERR_NO_TICKETS;
    return signature.bitsHash() % ticketCount + 1;
}
