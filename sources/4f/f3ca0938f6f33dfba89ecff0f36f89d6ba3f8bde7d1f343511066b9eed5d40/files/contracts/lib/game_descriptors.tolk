import "hash_slices"

/// Immutable selection shape compiled into every Game generation. Pools are
/// ordered exactly as in the deployment manifest; an absent second pool is
/// represented by zero pick/range values.
struct LotteryGameDescriptor {
    gameId: uint3
    poolCount: uint2
    pool0PickCount: uint4
    pool0RangeMax: uint8
    pool1PickCount: uint4
    pool1RangeMax: uint8
}

fun lotteryGameDescriptor(gameId: int, errorCode: int): LotteryGameDescriptor {
    if (gameId == 0) {
        return LotteryGameDescriptor {
            gameId: 0,
            poolCount: 1,
            pool0PickCount: 7,
            pool0RangeMax: 49,
            pool1PickCount: 0,
            pool1RangeMax: 0,
        };
    }
    if (gameId == 1) {
        return LotteryGameDescriptor {
            gameId: 1,
            poolCount: 2,
            pool0PickCount: 8,
            pool0RangeMax: 20,
            pool1PickCount: 1,
            pool1RangeMax: 4,
        };
    }
    if (gameId == 2) {
        return LotteryGameDescriptor {
            gameId: 2,
            poolCount: 1,
            pool0PickCount: 12,
            pool0RangeMax: 24,
            pool1PickCount: 0,
            pool1RangeMax: 0,
        };
    }
    if (gameId == 3) {
        return LotteryGameDescriptor {
            gameId: 3,
            poolCount: 2,
            pool0PickCount: 2,
            pool0RangeMax: 26,
            pool1PickCount: 2,
            pool1RangeMax: 26,
        };
    }
    if (gameId == 4) {
        return LotteryGameDescriptor {
            gameId: 4,
            poolCount: 2,
            pool0PickCount: 5,
            pool0RangeMax: 69,
            pool1PickCount: 1,
            pool1RangeMax: 26,
        };
    }
    if (gameId == 5) {
        return LotteryGameDescriptor {
            gameId: 5,
            poolCount: 1,
            pool0PickCount: 5,
            pool0RangeMax: 47,
            pool1PickCount: 0,
            pool1RangeMax: 0,
        };
    }
    assert (gameId == 6) throw errorCode;
    return LotteryGameDescriptor {
        gameId: 6,
        poolCount: 1,
        pool0PickCount: 5,
        pool0RangeMax: 34,
        pool1PickCount: 0,
        pool1RangeMax: 0,
    };
}

fun LotteryGameDescriptor.pickCountForPool(self, poolIndex: int, errorCode: int): int {
    if (poolIndex == 0) {
        return self.pool0PickCount;
    }
    assert (poolIndex == 1 && self.poolCount == 2) throw errorCode;
    return self.pool1PickCount;
}

fun LotteryGameDescriptor.rangeMaxForPool(self, poolIndex: int, errorCode: int): int {
    if (poolIndex == 0) {
        return self.pool0RangeMax;
    }
    assert (poolIndex == 1 && self.poolCount == 2) throw errorCode;
    return self.pool1RangeMax;
}

fun LotteryGameDescriptor.totalPickCount(self): int {
    return self.pool0PickCount + self.pool1PickCount;
}

fun lotteryZeroPools(gameId: int, errorCode: int): cell {
    val descriptor = lotteryGameDescriptor(gameId, errorCode);
    return beginCell().storeUint(0, descriptor.totalPickCount() * 16).endCell();
}

/// Converts the compact raw ticket/winning cell into the canonical hash input:
/// uint8(poolCount) followed by uint8(pickCount) and uint16 values per pool.
/// `canonicalZero=true` is reserved for CANCELLED/EMPTY summaries.
fun canonicalLotteryPools(
    gameId: int,
    poolsCell: cell,
    canonicalZero: bool,
    errorCode: int,
): slice {
    val descriptor = lotteryGameDescriptor(gameId, errorCode);
    var values = poolsCell.beginParse();
    assert (
        values.remainingBitsCount() == descriptor.totalPickCount() * 16 &&
        values.remainingRefsCount() == 0
    ) throw errorCode;
    var canonical = beginCell().storeUint(descriptor.poolCount, 8);
    var poolIndex = 0;
    while (poolIndex < descriptor.poolCount) {
        val pickCount = descriptor.pickCountForPool(poolIndex, errorCode);
        val rangeMax = descriptor.rangeMaxForPool(poolIndex, errorCode);
        canonical.storeUint(pickCount, 8);
        var previous = 0;
        repeat (pickCount) {
            val number = values.loadUint(16);
            if (canonicalZero) {
                assert (number == 0) throw errorCode;
            } else {
                assert (number > previous && number <= rangeMax) throw errorCode;
                previous = number;
            }
            canonical.storeUint(number, 16);
        }
        poolIndex += 1;
    }
    values.assertEnd();
    return canonical.endCell().beginParse();
}

fun lotterySampleWord(finalSeed: uint256, poolIndex: int, counter: int): uint256 {
    return beginCell()
        .storeSlice("544f4e5f4c4f54544552595f53414d504c45".hexToSlice())
        .storeUint(1, 8)
        .storeUint(finalSeed, 256)
        .storeUint(poolIndex, 8)
        .storeUint(counter, 32)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun lotteryWinningPool(
    finalSeed: uint256,
    poolIndex: int,
    pickCount: int,
    rangeMax: int,
): cell {
    var values: array<int> = [];
    var value = 1;
    repeat (rangeMax) {
        values.push(value);
        value += 1;
    }
    var counter = 0;
    var selected = 0;
    while (selected < pickCount) {
        val remaining = rangeMax - selected;
        val maximumWord = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;
        val rejectedTail = ((maximumWord % remaining) + 1) % remaining;
        val maximumAccepted = maximumWord - rejectedTail;
        var word = lotterySampleWord(finalSeed, poolIndex, counter);
        counter += 1;
        while (word > maximumAccepted) {
            word = lotterySampleWord(finalSeed, poolIndex, counter);
            counter += 1;
        }
        val swapIndex = selected + (word % remaining);
        val current = values.get(selected);
        values.set(values.get(swapIndex), selected);
        values.set(current, swapIndex);
        selected += 1;
    }
    var left = 0;
    while (left < pickCount) {
        var right = left + 1;
        while (right < pickCount) {
            if (values.get(right) < values.get(left)) {
                val temporary = values.get(left);
                values.set(values.get(right), left);
                values.set(temporary, right);
            }
            right += 1;
        }
        left += 1;
    }
    var result = beginCell();
    var index = 0;
    while (index < pickCount) {
        result.storeUint(values.get(index), 16);
        index += 1;
    }
    return result.endCell();
}

fun lotteryWinningPools(gameId: int, finalSeed: uint256, errorCode: int): cell {
    val descriptor = lotteryGameDescriptor(gameId, errorCode);
    val pool0 = lotteryWinningPool(
        finalSeed,
        0,
        descriptor.pool0PickCount,
        descriptor.pool0RangeMax,
    );
    var result = beginCell().storeSlice(pool0.beginParse());
    if (descriptor.poolCount == 2) {
        val pool1 = lotteryWinningPool(
            finalSeed,
            1,
            descriptor.pool1PickCount,
            descriptor.pool1RangeMax,
        );
        result.storeSlice(pool1.beginParse());
    }
    return result.endCell();
}

fun lotteryMatchCounts(
    gameId: int,
    winningPools: cell,
    selectedPools: cell,
    errorCode: int,
): (int, int) {
    val descriptor = lotteryGameDescriptor(gameId, errorCode);
    canonicalLotteryPools(gameId, winningPools, false, errorCode);
    canonicalLotteryPools(gameId, selectedPools, false, errorCode);
    var winning = winningPools.beginParse();
    var selected = selectedPools.beginParse();
    var matches: array<int> = [0, 0];
    var poolIndex = 0;
    while (poolIndex < descriptor.poolCount) {
        val pickCount = descriptor.pickCountForPool(poolIndex, errorCode);
        var winningValues: array<int> = [];
        repeat (pickCount) {
            winningValues.push(winning.loadUint(16));
        }
        repeat (pickCount) {
            val selectedValue = selected.loadUint(16);
            var winningIndex = 0;
            while (winningIndex < pickCount) {
                if (selectedValue == winningValues.get(winningIndex)) {
                    matches.set(matches.get(poolIndex) + 1, poolIndex);
                }
                winningIndex += 1;
            }
        }
        poolIndex += 1;
    }
    winning.assertEnd();
    selected.assertEnd();
    return (matches.get(0), matches.get(1));
}
