tolk 1.4.2

const TREE_TICKET = 0
const TREE_HISTORY = 1
const TREE_SPEND = 2
const TREE_KEEPER_REWARD = 3
const TREE_REDEMPTION = 4
const TREE_PRIZE_MINT = 5
const KEEPER_EVENT_HISTORY_DEPTH = 48

enum AccumulatorErrors {
    InvalidTreeKind = 200
    InvalidProofCell = 201
    TrailingProofData = 202
    TicketAccumulatorFull = 203
    StaleAccumulatorRoot = 204
    HistoryAccumulatorFull = 205
}

fun ticketEmptyLeafHash(): uint256 {
    return beginCell()
        .storeSlice("544f4e5f4c4f54544552595f454d5054595f4c454146".hexToSlice())
        .storeUint(1, 8)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun historyEmptyLeafHash(): uint256 {
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f445241575f484953544f52595f454d5054595f4c454146".hexToSlice(),
        )
        .storeUint(1, 8)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun redemptionEmptyLeafHash(): uint256 {
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f42414e4b5f524544454d5054494f4e5f454d5054595f4c454146".hexToSlice(),
        )
        .storeUint(1, 8)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun prizeMintEmptyLeafHash(): uint256 {
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f5052495a455f4d494e545f454d5054595f4c454146".hexToSlice(),
        )
        .storeUint(1, 8)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun spendEmptyLeafHash(): uint256 {
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f5350454e445f454d5054595f4c454146".hexToSlice(),
        )
        .storeUint(1, 8)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun keeperRewardEmptyLeafHash(): uint256 {
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f4b45455045525f5245574152445f454d5054595f4c454146".hexToSlice(),
        )
        .storeUint(1, 8)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun keeperRewardEmptyRoot(): uint256 {
    var empty = keeperRewardEmptyLeafHash();
    var level = 0;
    repeat (68) {
        empty = keeperRewardNodeHash(level as uint8, empty, empty);
        level += 1;
    }
    return empty;
}

fun ticketNodeHash(level: uint8, left: uint256, right: uint256): uint256 {
    return beginCell()
        .storeSlice("544f4e5f4c4f54544552595f4e4f4445".hexToSlice())
        .storeUint(1, 8)
        .storeUint(level, 8)
        .storeUint(left, 256)
        .storeUint(right, 256)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun historyNodeHash(level: uint8, left: uint256, right: uint256): uint256 {
    return beginCell()
        .storeSlice("544f4e5f4c4f54544552595f445241575f484953544f52595f4e4f4445".hexToSlice())
        .storeUint(1, 8)
        .storeUint(level, 8)
        .storeUint(left, 256)
        .storeUint(right, 256)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun spendNodeHash(level: uint8, left: uint256, right: uint256): uint256 {
    return beginCell()
        .storeSlice("544f4e5f4c4f54544552595f5350454e445f4e4f4445".hexToSlice())
        .storeUint(1, 8)
        .storeUint(level, 8)
        .storeUint(left, 256)
        .storeUint(right, 256)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun keeperRewardNodeHash(level: uint8, left: uint256, right: uint256): uint256 {
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f4b45455045525f5245574152445f4e4f4445".hexToSlice(),
        )
        .storeUint(1, 8)
        .storeUint(level, 8)
        .storeUint(left, 256)
        .storeUint(right, 256)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun redemptionNodeHash(level: uint8, left: uint256, right: uint256): uint256 {
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f42414e4b5f524544454d5054494f4e5f4e4f4445".hexToSlice(),
        )
        .storeUint(1, 8)
        .storeUint(level, 8)
        .storeUint(left, 256)
        .storeUint(right, 256)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun prizeMintNodeHash(level: uint8, left: uint256, right: uint256): uint256 {
    return beginCell()
        .storeSlice(
            "544f4e5f4c4f54544552595f5052495a455f4d494e545f4e4f4445".hexToSlice(),
        )
        .storeUint(1, 8)
        .storeUint(level, 8)
        .storeUint(left, 256)
        .storeUint(right, 256)
        .endCell()
        .beginParse()
        .bitsHash();
}

fun accumulatorNodeHash(
    treeKind: uint8,
    level: uint8,
    left: uint256,
    right: uint256,
): uint256 {
    if (treeKind == TREE_TICKET) {
        return ticketNodeHash(level, left, right);
    }
    if (treeKind == TREE_HISTORY) {
        return historyNodeHash(level, left, right);
    }
    if (treeKind == TREE_SPEND) {
        return spendNodeHash(level, left, right);
    }
    if (treeKind == TREE_KEEPER_REWARD) {
        return keeperRewardNodeHash(level, left, right);
    }
    if (treeKind == TREE_REDEMPTION) {
        return redemptionNodeHash(level, left, right);
    }
    assert (treeKind == TREE_PRIZE_MINT) throw AccumulatorErrors.InvalidTreeKind;
    return prizeMintNodeHash(level, left, right);
}

/// Recomputes a fixed-depth Merkle root. Path bits are consumed LSB-first.
/// The canonical proof snake stores exactly one 256-bit sibling in every cell
/// and exactly one ref in every non-final cell.
fun accumulatorRootFromProof(
    treeKind: uint8,
    depth: int,
    leaf: uint256,
    index: int,
    proof: cell,
): uint256 {
    var current = leaf;
    var path = index;
    var cursor = proof.beginParse();
    var level = 0;

    while (level < depth) {
        assert (cursor.remainingBitsCount() == 256) throw AccumulatorErrors.InvalidProofCell;
        val sibling = cursor.loadUint(256);

        current = (path & 1) == 0
            ? accumulatorNodeHash(treeKind, level as uint8, current, sibling)
            : accumulatorNodeHash(treeKind, level as uint8, sibling, current);
        path >>= 1;
        level += 1;

        if (level < depth) {
            assert (cursor.remainingRefsCount() == 1) throw AccumulatorErrors.InvalidProofCell;
            cursor = cursor.loadRef().beginParse();
        } else {
            assert (cursor.remainingRefsCount() == 0) throw AccumulatorErrors.TrailingProofData;
        }
    }
    return current;
}

/// Recomputes old and updated roots while parsing a sparse proof once.
fun accumulatorUpdateRootsFromProof(
    treeKind: uint8,
    depth: int,
    oldLeaf: uint256,
    newLeaf: uint256,
    index: int,
    proof: cell,
): (uint256, uint256) {
    var oldRoot = oldLeaf;
    var newRoot = newLeaf;
    var path = index;
    var cursor = proof.beginParse();
    var level = 0;

    while (level < depth) {
        assert (cursor.remainingBitsCount() == 256) throw AccumulatorErrors.InvalidProofCell;
        val sibling = cursor.loadUint(256);

        if ((path & 1) == 0) {
            oldRoot = accumulatorNodeHash(treeKind, level as uint8, oldRoot, sibling);
            newRoot = accumulatorNodeHash(treeKind, level as uint8, newRoot, sibling);
        } else {
            oldRoot = accumulatorNodeHash(treeKind, level as uint8, sibling, oldRoot);
            newRoot = accumulatorNodeHash(treeKind, level as uint8, sibling, newRoot);
        }
        path >>= 1;
        level += 1;

        if (level < depth) {
            assert (cursor.remainingRefsCount() == 1) throw AccumulatorErrors.InvalidProofCell;
            cursor = cursor.loadRef().beginParse();
        } else {
            assert (cursor.remainingRefsCount() == 0) throw AccumulatorErrors.TrailingProofData;
        }
    }
    return (oldRoot, newRoot);
}

/// Loads a canonical one-hash-per-cell snake into a bounded array.
fun loadHashSnake(root: cell, depth: int): array<uint256> {
    var result: array<uint256> = [];
    var cursor = root.beginParse();
    var level = 0;
    while (level < depth) {
        assert (cursor.remainingBitsCount() == 256) throw AccumulatorErrors.InvalidProofCell;
        result.push(cursor.loadUint(256));
        level += 1;
        if (level < depth) {
            assert (cursor.remainingRefsCount() == 1) throw AccumulatorErrors.InvalidProofCell;
            cursor = cursor.loadRef().beginParse();
        } else {
            assert (cursor.remainingRefsCount() == 0) throw AccumulatorErrors.TrailingProofData;
        }
    }
    return result;
}

fun storeHashSnake(values: array<uint256>): cell {
    assert (values.size() > 0) throw AccumulatorErrors.InvalidProofCell;
    var result = createEmptyCell();
    var hasTail = false;
    var index = values.size() - 1;
    while (index >= 0) {
        var builder = beginCell().storeUint(values.get(index), 256);
        if (hasTail) {
            builder.storeRef(result);
        }
        result = builder.endCell();
        hasTail = true;
        index -= 1;
    }
    return result;
}

fun ticketEmptyRoot(): uint256 {
    var empty = ticketEmptyLeafHash();
    var level = 0;
    repeat (32) {
        empty = ticketNodeHash(level as uint8, empty, empty);
        level += 1;
    }
    return empty;
}

fun prizeMintEmptyRoot(): uint256 {
    var empty = prizeMintEmptyLeafHash();
    var level = 0;
    repeat (99) {
        empty = prizeMintNodeHash(level as uint8, empty, empty);
        level += 1;
    }
    return empty;
}

fun spendEmptyRoot(): uint256 {
    var empty = spendEmptyLeafHash();
    var level = 0;
    repeat (96) {
        empty = spendNodeHash(level as uint8, empty, empty);
        level += 1;
    }
    return empty;
}

fun ticketRootFromFrontier(count: int, frontier: array<uint256>): uint256 {
    assert (count >= 0 && count < (1 << 32)) throw 5;
    assert (frontier.size() == 32) throw AccumulatorErrors.InvalidProofCell;
    var current = ticketEmptyLeafHash();
    var empty = current;
    var path = count;
    var level = 0;
    repeat (32) {
        current = (path & 1) == 1
            ? ticketNodeHash(level as uint8, frontier.get(level), current)
            : ticketNodeHash(level as uint8, current, empty);
        empty = ticketNodeHash(level as uint8, empty, empty);
        path >>= 1;
        level += 1;
    }
    return current;
}

/// Updates a depth-32 append-only frontier and returns count/root/new frontier.
fun ticketAccumulatorAppend(
    count: int,
    leaf: uint256,
    frontierCell: cell,
): (int, uint256, cell) {
    assert (count >= 0 && count < (1 << 32)) throw AccumulatorErrors.TicketAccumulatorFull;
    var frontier = loadHashSnake(frontierCell, 32);
    var path = count;
    var carry = leaf;
    var inserted = false;
    var level = 0;

    repeat (32) {
        if (!inserted) {
            if ((path & 1) == 1) {
                carry = ticketNodeHash(level as uint8, frontier.get(level), carry);
                frontier.set(0, level);
            } else {
                frontier.set(carry, level);
                inserted = true;
            }
            path >>= 1;
        }
        level += 1;
    }

    val newCount = count + 1;
    val newRoot = newCount == (1 << 32) ? carry : ticketRootFromFrontier(newCount, frontier);
    return (newCount, newRoot, storeHashSnake(frontier));
}

fun historyEmptyRoot(): uint256 {
    var empty = historyEmptyLeafHash();
    var level = 0;
    repeat (64) {
        empty = historyNodeHash(level as uint8, empty, empty);
        level += 1;
    }
    return empty;
}

fun redemptionEmptyRoot(): uint256 {
    var empty = redemptionEmptyLeafHash();
    var level = 0;
    repeat (64) {
        empty = redemptionNodeHash(level as uint8, empty, empty);
        level += 1;
    }
    return empty;
}

fun historyRootFromFrontier(count: int, frontier: array<uint256>): uint256 {
    assert (count >= 0 && count < (1 << 64)) throw 5;
    assert (frontier.size() == 64) throw AccumulatorErrors.InvalidProofCell;
    var current = historyEmptyLeafHash();
    var empty = current;
    var path = count;
    var level = 0;
    repeat (64) {
        current = (path & 1) == 1
            ? historyNodeHash(level as uint8, frontier.get(level), current)
            : historyNodeHash(level as uint8, current, empty);
        empty = historyNodeHash(level as uint8, empty, empty);
        path >>= 1;
        level += 1;
    }
    return current;
}

fun historyAccumulatorAppend(
    count: int,
    leaf: uint256,
    frontierCell: cell,
): (int, uint256, cell) {
    assert (count >= 0 && count < (1 << 64)) throw AccumulatorErrors.HistoryAccumulatorFull;
    var frontier = loadHashSnake(frontierCell, 64);
    var path = count;
    var carry = leaf;
    var inserted = false;
    var level = 0;

    repeat (64) {
        if (!inserted) {
            if ((path & 1) == 1) {
                carry = historyNodeHash(level as uint8, frontier.get(level), carry);
                frontier.set(0, level);
            } else {
                frontier.set(carry, level);
                inserted = true;
            }
            path >>= 1;
        }
        level += 1;
    }

    val newCount = count + 1;
    val newRoot = newCount == (1 << 64) ? carry : historyRootFromFrontier(newCount, frontier);
    return (newCount, newRoot, storeHashSnake(frontier));
}

/// Keeper event volume is bounded by 2^48 while preserving millions of years
/// even at one event per second. A separate fixed frontier avoids paying for 16
/// unreachable history levels on every permissionless action.
fun keeperEventHistoryEmptyRoot(): uint256 {
    var empty = historyEmptyLeafHash();
    var level = 0;
    repeat (KEEPER_EVENT_HISTORY_DEPTH) {
        empty = historyNodeHash(level as uint8, empty, empty);
        level += 1;
    }
    return empty;
}

fun keeperEventHistoryRootFromFrontier(count: int, frontier: array<uint256>): uint256 {
    assert (
        count >= 0 && count < (1 << KEEPER_EVENT_HISTORY_DEPTH)
    ) throw AccumulatorErrors.HistoryAccumulatorFull;
    assert (frontier.size() == KEEPER_EVENT_HISTORY_DEPTH) throw AccumulatorErrors.InvalidProofCell;
    var current = historyEmptyLeafHash();
    var empty = current;
    var path = count;
    var level = 0;
    repeat (KEEPER_EVENT_HISTORY_DEPTH) {
        current = (path & 1) == 1
            ? historyNodeHash(level as uint8, frontier.get(level), current)
            : historyNodeHash(level as uint8, current, empty);
        empty = historyNodeHash(level as uint8, empty, empty);
        path >>= 1;
        level += 1;
    }
    return current;
}

fun keeperEventHistoryAppend(
    count: int,
    leaf: uint256,
    frontierCell: cell,
): (int, uint256, cell) {
    assert (
        count >= 0 && count < (1 << KEEPER_EVENT_HISTORY_DEPTH)
    ) throw AccumulatorErrors.HistoryAccumulatorFull;
    var frontier = loadHashSnake(frontierCell, KEEPER_EVENT_HISTORY_DEPTH);
    var path = count;
    var carry = leaf;
    var inserted = false;
    var level = 0;
    repeat (KEEPER_EVENT_HISTORY_DEPTH) {
        if (!inserted) {
            if ((path & 1) == 1) {
                carry = historyNodeHash(level as uint8, frontier.get(level), carry);
                frontier.set(0, level);
            } else {
                frontier.set(carry, level);
                inserted = true;
            }
            path >>= 1;
        }
        level += 1;
    }
    val newCount = count + 1;
    val newRoot = newCount == (1 << KEEPER_EVENT_HISTORY_DEPTH)
        ? carry
        : keeperEventHistoryRootFromFrontier(newCount, frontier);
    return (newCount, newRoot, storeHashSnake(frontier));
}
