/// Returns -1 for an invalid Game/match vector, 0 for no prize, 1 for jackpot,
/// and 2+ for a Game-local fixed-tier slot. Symmetric vectors that pay the same
/// epoch amount deliberately share one slot.
fun lotteryFixedPrizeSlotCount(gameId: int): int {
    if (gameId == 0) {
        return 5;
    }
    if (gameId == 1) {
        return 8;
    }
    if (gameId == 2) {
        return 4;
    }
    if (gameId == 3) {
        return 3;
    }
    if (gameId == 4) {
        return 5;
    }
    if (gameId == 5 || gameId == 6) {
        return 3;
    }
    return -1;
}

fun lotteryPrizeTier(gameId: int, pool0: int, pool1: int): int {
    if (gameId == 0) {
        if (pool0 < 0 || pool0 > 7 || pool1 != 0) {
            return -1;
        }
        if (pool0 == 7) {
            return 1;
        }
        if (pool0 >= 2) {
            return 8 - pool0;
        }
        return 0;
    }
    if (gameId == 1) {
        if (pool0 < 0 || pool0 > 8 || pool1 < 0 || pool1 > 1) {
            return -1;
        }
        if (pool0 == 8 && pool1 == 1) {
            return 1;
        }
        if (pool0 == 8) {
            return 2;
        }
        if (pool0 == 7) {
            return pool1 == 1 ? 3 : 4;
        }
        if (pool0 == 6) {
            return pool1 == 1 ? 5 : 6;
        }
        if (pool0 == 5) {
            return pool1 == 1 ? 7 : 8;
        }
        if (pool0 == 4 && pool1 == 1) {
            return 9;
        }
        return 0;
    }
    if (gameId == 2) {
        if (pool0 < 0 || pool0 > 12 || pool1 != 0) {
            return -1;
        }
        if (pool0 == 12 || pool0 == 0) {
            return 1;
        }
        if (pool0 == 11 || pool0 == 1) {
            return 2;
        }
        if (pool0 == 10 || pool0 == 2) {
            return 3;
        }
        if (pool0 == 9 || pool0 == 3) {
            return 4;
        }
        if (pool0 == 8 || pool0 == 4) {
            return 5;
        }
        return 0;
    }
    if (gameId == 3) {
        if (pool0 < 0 || pool0 > 2 || pool1 < 0 || pool1 > 2) {
            return -1;
        }
        if (pool0 == 2 && pool1 == 2) {
            return 1;
        }
        if ((pool0 == 2 && pool1 == 1) || (pool0 == 1 && pool1 == 2)) {
            return 2;
        }
        if (
            (pool0 == 2 && pool1 == 0) || (pool0 == 0 && pool1 == 2) || (pool0 == 1 && pool1 == 1)
        ) {
            return 3;
        }
        if ((pool0 == 1 && pool1 == 0) || (pool0 == 0 && pool1 == 1)) {
            return 4;
        }
        return 0;
    }
    if (gameId == 4) {
        if (pool0 < 0 || pool0 > 5 || pool1 < 0 || pool1 > 1) {
            return -1;
        }
        if (pool0 == 5 && pool1 == 1) {
            return 1;
        }
        if (pool0 == 5) {
            return 2;
        }
        if (pool0 == 4 && pool1 == 1) {
            return 3;
        }
        if ((pool0 == 4 && pool1 == 0) || (pool0 == 3 && pool1 == 1)) {
            return 4;
        }
        if ((pool0 == 3 && pool1 == 0) || (pool0 == 2 && pool1 == 1)) {
            return 5;
        }
        if ((pool0 == 1 || pool0 == 0) && pool1 == 1) {
            return 6;
        }
        return 0;
    }
    if (gameId == 5 || gameId == 6) {
        if (pool0 < 0 || pool0 > 5 || pool1 != 0) {
            return -1;
        }
        if (pool0 == 5) {
            return 1;
        }
        if (pool0 >= 2) {
            return 6 - pool0;
        }
        return 0;
    }
    return -1;
}
