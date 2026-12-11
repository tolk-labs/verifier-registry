tolk 1.4.2

import "hash_slices"

/// Drand quicknet ciphersuite domain from `bls-unchained-g1-rfc9380`.
const QUICKNET_G1_DST_HEX = "424c535f5349475f424c53313233383147315f584d443a5348412d3235365f535357555f524f5f4e554c5f"
const QUICKNET_G1_DST_LENGTH = 43
const QUICKNET_PUBLIC_KEY_HEX = "83cf0f2896adee7eb8b5f01fcad3912212c437e0073e911fb90022d3e760183c8c4b450b6a0a6c3ac6a5776a2d1064510d1fec758c921cc22b0e17e63aaf4bcb5ed66304de9cf809bd274ca73bab4af5a6e9c76a4bc09e76eae8991ef5ece45a"
const BLS12_381_G2_GENERATOR_HEX = "93e02b6052719f607dacd3a088274f65596bd0d09920b61ab5da61bbdc7f5049334cf11213945d57e5ac7d055d042b7e024aa2b2f08f0a91260805272dc51051c6e47ad4fa403b02b4510b647ae3d1770bac0326a805bbefd48056c8c121bdb8"

struct Xmd128 {
    b0: uint256
    b1: uint256
    b2: uint256
    b3: uint256
    b4: uint256
}

struct QuicknetFieldElements {
    u0: cell
    u1: cell
}

fun quicknetXmdBlock(b0: uint256, previous: uint256, counter: uint8): uint256 {
    return beginCell()
        .storeUint(b0 ^ previous, 256)
        .storeUint(counter, 8)
        .storeSlice(QUICKNET_G1_DST_HEX.hexToSlice())
        .storeUint(QUICKNET_G1_DST_LENGTH, 8)
        .endCell()
        .beginParse()
        .bitsHash();
}

/// RFC 9380 expand_message_xmd using SHA-256 for the quicknet G1 ciphersuite.
/// The quicknet hash_to_field invocation needs exactly 128 uniform bytes, so
/// the fixed-size result is represented as four 256-bit blocks.
fun quicknetExpandMessageXmd128(message: uint256): Xmd128 {
    val zeroPad = beginCell().storeUint(0, 256).storeUint(0, 256).endCell().beginParse();
    val messageSlice = beginCell().storeUint(message, 256).endCell().beginParse();
    val b0Suffix = beginCell()
        .storeUint(128, 16)
        .storeUint(0, 8)
        .storeSlice(QUICKNET_G1_DST_HEX.hexToSlice())
        .storeUint(QUICKNET_G1_DST_LENGTH, 8)
        .endCell()
        .beginParse();
    val b0 = sha256ThreeSlices(zeroPad, messageSlice, b0Suffix);

    val b1 = beginCell()
        .storeUint(b0, 256)
        .storeUint(1, 8)
        .storeSlice(QUICKNET_G1_DST_HEX.hexToSlice())
        .storeUint(QUICKNET_G1_DST_LENGTH, 8)
        .endCell()
        .beginParse()
        .bitsHash();
    val b2 = quicknetXmdBlock(b0, b1, 2);
    val b3 = quicknetXmdBlock(b0, b2, 3);
    val b4 = quicknetXmdBlock(b0, b3, 4);
    return Xmd128 { b0, b1, b2, b3, b4 };
}

/// Reduces one 64-byte hash_to_field chunk modulo the BLS12-381 base-field
/// modulus. Limbs use base 2^32 so every intermediate product remains within
/// TVM's 257-bit integer range. The division is Knuth Algorithm D with the
/// fixed normalization factor floor(2^32 / (p[11] + 1)) = 9.
fun quicknetReduceWideFieldElement(high: uint256, low: uint256): cell {
    val limbBase = 1 << 32;
    val limbMask = limbBase - 1;
    val normalization = 9;

    // Little-endian limbs of the BLS12-381 base-field modulus.
    val modulus: array<int> = [
        0xffffaaab,
        0xb9feffff,
        0xb153ffff,
        0x1eabfffe,
        0xf6b0f624,
        0x6730d2a0,
        0xf38512bf,
        0x64774b84,
        0x434bacd7,
        0x4b1ba7b6,
        0x397fe69a,
        0x1a0111ea,
    ];
    var normalizedModulus: array<int> = [];
    var carry = 0;
    var index = 0;
    repeat (12) {
        val product = modulus.get(index) * normalization + carry;
        normalizedModulus.push(product & limbMask);
        carry = product >> 32;
        index += 1;
    }
    assert (carry == 0) throw 5;

    // 512-bit input as 16 little-endian limbs, followed by Algorithm D's
    // extra high limb. `low` is the least-significant 256-bit half.
    var dividend: array<int> = [];
    var shift = 0;
    repeat (8) {
        dividend.push((low >> shift) & limbMask);
        shift += 32;
    }
    shift = 0;
    repeat (8) {
        dividend.push((high >> shift) & limbMask);
        shift += 32;
    }

    carry = 0;
    index = 0;
    repeat (16) {
        val product = dividend.get(index) * normalization + carry;
        dividend.set(product & limbMask, index);
        carry = product >> 32;
        index += 1;
    }
    dividend.push(carry);

    val divisorHigh = normalizedModulus.get(11);
    var quotientIndex = 4;
    while (quotientIndex >= 0) {
        val numerator = dividend.get(quotientIndex + 12) * limbBase +
            dividend.get(quotientIndex + 11);
        var quotientHat = numerator / divisorHigh;
        var remainderHat = numerator % divisorHigh;
        if (quotientHat >= limbBase) {
            quotientHat = limbBase - 1;
            remainderHat += divisorHigh;
        }
        while (
            remainderHat < limbBase &&
            quotientHat * normalizedModulus.get(10) >
            remainderHat * limbBase + dividend.get(quotientIndex + 10)
        ) {
            quotientHat -= 1;
            remainderHat += divisorHigh;
        }

        var borrow = 0;
        carry = 0;
        index = 0;
        repeat (12) {
            val product = quotientHat * normalizedModulus.get(index) + carry;
            carry = product >> 32;
            val difference = dividend.get(quotientIndex + index) - (product & limbMask) - borrow;
            if (difference < 0) {
                dividend.set(difference + limbBase, quotientIndex + index);
                borrow = 1;
            } else {
                dividend.set(difference, quotientIndex + index);
                borrow = 0;
            }
            index += 1;
        }

        var highDifference = dividend.get(quotientIndex + 12) - carry - borrow;
        if (highDifference < 0) {
            highDifference += limbBase;
            var additionCarry = 0;
            index = 0;
            repeat (12) {
                var sum = dividend.get(quotientIndex + index) + normalizedModulus.get(index) +
                    additionCarry;
                if (sum >= limbBase) {
                    sum -= limbBase;
                    additionCarry = 1;
                } else {
                    additionCarry = 0;
                }
                dividend.set(sum, quotientIndex + index);
                index += 1;
            }
            highDifference = (highDifference + additionCarry) & limbMask;
        }
        dividend.set(highDifference, quotientIndex + 12);
        quotientIndex -= 1;
    }

    // Divide the normalized remainder by 9 and serialize as 48-byte big-endian.
    var fieldLimbs: array<int> = [];
    repeat (12) {
        fieldLimbs.push(0);
    }
    carry = 0;
    index = 11;
    while (index >= 0) {
        val current = carry * limbBase + dividend.get(index);
        fieldLimbs.set(current / normalization, index);
        carry = current % normalization;
        index -= 1;
    }
    assert (carry == 0) throw 5;

    var result = beginCell();
    index = 11;
    while (index >= 0) {
        result.storeUint(fieldLimbs.get(index), 32);
        index -= 1;
    }
    return result.endCell();
}

fun quicknetHashToField(message: uint256): QuicknetFieldElements {
    val expanded = quicknetExpandMessageXmd128(message);
    return QuicknetFieldElements {
        u0: quicknetReduceWideFieldElement(expanded.b1, expanded.b2),
        u1: quicknetReduceWideFieldElement(expanded.b3, expanded.b4),
    };
}

/// # Safety
/// The caller supplies exactly 48 bytes produced by the canonical field
/// reducer above. TVM returns a 48-byte compressed G1 point.
fun blsMapToG1(fieldElement: slice): slice
    asm "BLS_MAP_TO_G1"

/// # Safety
/// Both operands are validated compressed G1 points produced by TVM or checked
/// with `BLS_G1_INGROUP` before this helper is used.
fun blsG1Add(left: slice, right: slice): slice
    asm "BLS_G1_ADD"

/// # Safety
/// The operand is a validated compressed G1 point.
fun blsG1Neg(point: slice): slice
    asm "BLS_G1_NEG"

/// # Safety
/// The operand contains exactly one 48-byte compressed G1 point. This opcode
/// catches invalid encodings and reports `false`.
fun blsG1InGroup(point: slice): bool
    asm "BLS_G1_INGROUP"

/// # Safety
/// The operand contains exactly one 48-byte compressed G1 point.
fun blsG1IsZero(point: slice): bool
    asm "BLS_G1_ISZERO"

/// # Safety
/// The operand contains exactly one 96-byte compressed G2 point. This opcode
/// catches invalid encodings and reports `false`.
fun blsG2InGroup(point: slice): bool
    asm "BLS_G2_INGROUP"

/// # Safety
/// The operand contains exactly one 96-byte compressed G2 point.
fun blsG2IsZero(point: slice): bool
    asm "BLS_G2_ISZERO"

/// # Safety
/// Each argument is a validated, non-zero compressed point in its respective
/// prime-order subgroup. The fixed arity places two G1/G2 pairs on the stack.
fun blsPairingProduct2(g1a: slice, g2a: slice, g1b: slice, g2b: slice): bool
    asm "2 PUSHINT BLS_PAIRING"

fun quicknetHashToCurve(message: uint256): slice {
    val fields = quicknetHashToField(message);
    return blsG1Add(
        blsMapToG1(fields.u0.beginParse()),
        blsMapToG1(fields.u1.beginParse()),
    );
}

fun quicknetVerifyWithPublicKey(round: uint64, signature: slice, publicKey: slice): bool {
    if (
        signature.remainingBitsCount() != 384 || signature.remainingRefsCount() != 0 ||
        publicKey.remainingBitsCount() != 768 ||
        publicKey.remainingRefsCount() != 0
    ) {
        return false;
    }
    val generator = BLS12_381_G2_GENERATOR_HEX.hexToSlice();
    if (
        !blsG1InGroup(signature) || blsG1IsZero(signature) || !blsG2InGroup(publicKey) ||
        blsG2IsZero(publicKey) ||
        !blsG2InGroup(generator) ||
        blsG2IsZero(generator)
    ) {
        return false;
    }

    val message = beginCell().storeUint(round, 64).endCell().beginParse().bitsHash();
    val messagePoint = quicknetHashToCurve(message);
    if (!blsG1InGroup(messagePoint) || blsG1IsZero(messagePoint)) {
        return false;
    }
    return blsPairingProduct2(
        signature,
        generator,
        blsG1Neg(messagePoint),
        publicKey,
    );
}

/// Verifies a quicknet `bls-unchained-g1-rfc9380` signature against the
/// immutable network public key. Round bytes are uint64 big-endian before the
/// scheme's SHA-256 message prehash.
fun quicknetVerify(round: uint64, signature: slice): bool {
    return quicknetVerifyWithPublicKey(
        round,
        signature,
        QUICKNET_PUBLIC_KEY_HEX.hexToSlice(),
    );
}

fun quicknetRandomness(signature: slice): uint256 {
    assert (signature.remainingBitsCount() == 384 && signature.remainingRefsCount() == 0) throw 5;
    return signature.bitsHash();
}
