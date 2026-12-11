tolk 1.4.2

import "gram_pricing_math"
import "hash_slices"

const MAX_FIXED_PRIZE_TIERS = 16

fun storeFixedPrizeTargets(values: array<int>, errorCode: int): cell {
    assert (values.size() > 0 && values.size() <= MAX_FIXED_PRIZE_TIERS) throw errorCode;
    var result = createEmptyCell();
    var hasTail = false;
    var index = values.size() - 1;
    while (index >= 0) {
        val target = values.get(index);
        assert (target > 0 && target < (1 << 64)) throw errorCode;
        var builder = beginCell().storeUint(target, 64);
        if (hasTail) {
            builder.storeRef(result);
        }
        result = builder.endCell();
        hasTail = true;
        index -= 1;
    }
    return result;
}

/// Canonical target table: one uint64 USD-micro amount per cell, one tail ref
/// on every cell except the last. Tier identity/order is frozen by Game config.
fun loadFixedPrizeTargets(root: cell, count: int, errorCode: int): array<int> {
    assert (count > 0 && count <= MAX_FIXED_PRIZE_TIERS) throw errorCode;
    var result: array<int> = [];
    var cursor = root.beginParse();
    var index = 0;
    while (index < count) {
        assert (cursor.remainingBitsCount() == 64) throw errorCode;
        val target = cursor.loadUint(64);
        assert (target > 0) throw errorCode;
        result.push(target);
        index += 1;
        if (index < count) {
            assert (cursor.remainingRefsCount() == 1) throw errorCode;
            cursor = cursor.loadRef().beginParse();
        } else {
            assert (cursor.remainingRefsCount() == 0) throw errorCode;
        }
    }
    return result;
}

/// Canonical raw table: one VarUInteger-16 coin amount per cell.
fun loadFixedPrizeAmounts(root: cell, count: int, errorCode: int): array<int> {
    assert (count > 0 && count <= MAX_FIXED_PRIZE_TIERS) throw errorCode;
    var result: array<int> = [];
    var cursor = root.beginParse();
    var index = 0;
    while (index < count) {
        val amount = cursor.loadCoins();
        assert (amount > 0 && cursor.remainingBitsCount() == 0) throw errorCode;
        result.push(amount);
        index += 1;
        if (index < count) {
            assert (cursor.remainingRefsCount() == 1) throw errorCode;
            cursor = cursor.loadRef().beginParse();
        } else {
            assert (cursor.remainingRefsCount() == 0) throw errorCode;
        }
    }
    return result;
}

fun storeFixedPrizeAmounts(values: array<int>, errorCode: int): cell {
    assert (values.size() > 0 && values.size() <= MAX_FIXED_PRIZE_TIERS) throw errorCode;
    var result = createEmptyCell();
    var hasTail = false;
    var index = values.size() - 1;
    while (index >= 0) {
        val amount = values.get(index);
        assert (amount > 0) throw errorCode;
        var builder = beginCell().storeCoins(amount);
        if (hasTail) {
            builder.storeRef(result);
        }
        result = builder.endCell();
        hasTail = true;
        index -= 1;
    }
    return result;
}

/// Scales the complete frozen USD target table using one authenticated reserve
/// snapshot. The returned table preserves Game-local tier-slot order exactly.
fun deriveFixedPrizeAmounts(
    targetRoot: cell,
    count: int,
    gramReserveRaw: int,
    stableReserveRaw: int,
    stablecoinDecimals: int,
    errorCode: int,
): cell {
    val targets = loadFixedPrizeTargets(targetRoot, count, errorCode);
    var amounts: array<int> = [];
    var index = 0;
    while (index < count) {
        val amount = targetGramFloor(
            targets.get(index),
            gramReserveRaw,
            stableReserveRaw,
            stablecoinDecimals,
            errorCode,
        );
        assert (amount > 0) throw errorCode;
        amounts.push(amount);
        index += 1;
    }
    return storeFixedPrizeAmounts(amounts, errorCode);
}

fun fixedPrizeAmountAt(root: cell, count: int, wantedIndex: int, errorCode: int): int {
    assert (wantedIndex >= 0 && wantedIndex < count) throw errorCode;
    val values = loadFixedPrizeAmounts(root, count, errorCode);
    return values.get(wantedIndex);
}

/// Canonical commitment used by draw summaries. Up to eight uint128 amounts are
/// split across two byte-aligned slices so the preimage is independent of the
/// linked-cell storage representation.
fun fixedPrizeTableHash(root: cell, count: int, errorCode: int): uint256 {
    assert (count >= 0 && count <= 8) throw errorCode;
    var amounts: array<int> = [];
    if (count == 0) {
        val empty = root.beginParse();
        assert (empty.remainingBitsCount() == 0 && empty.remainingRefsCount() == 0) throw errorCode;
    } else {
        amounts = loadFixedPrizeAmounts(root, count, errorCode);
    }
    val prefix = beginCell()
        .storeSlice("544f4e5f4c4f54544552595f46495845445f5052495a455f5441424c45".hexToSlice())
        .storeUint(1, 8)
        .storeUint(count, 8)
        .endCell()
        .beginParse();
    var first = beginCell();
    var second = beginCell();
    var index = 0;
    while (index < count) {
        val amount = amounts.get(index);
        assert (amount > 0 && amount < (1 << 128)) throw errorCode;
        if (index < 4) {
            first.storeUint(amount, 128);
        } else {
            second.storeUint(amount, 128);
        }
        index += 1;
    }
    return sha256ThreeSlices(
        prefix,
        first.endCell().beginParse(),
        second.endCell().beginParse(),
    );
}
