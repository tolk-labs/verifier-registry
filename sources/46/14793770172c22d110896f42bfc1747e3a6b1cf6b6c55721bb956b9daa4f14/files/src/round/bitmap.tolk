// Copyright (c) 2026 Lotton (lotton.io).
// Licensed under the Lotton Source-Available Audit License 1.0 (see LICENSE).

// The ticket map of a Round: which of its numbers 1..ticketCount are taken.
//
// Layout. A tree over the numbers' 0-based indices (number n is index n - 1), written so that a
// client can read it too. Every subtree is one of five kinds of cell, told apart by refs and bits:
//   - EMPTY, the empty cell: no number of the round in it is taken;
//   - FULL, the cell of a single 1 bit: every number is taken, or past the round's last ticket;
//   - ONE, a cell of one uint32: the index of the subtree's only free number;
//   - a leaf, for a subtree of 1024 numbers: 1023 data bits and at most one ref. Data bit p (in
//     order, from the cell's first bit) is set when number start + p + 1 is taken; the last number,
//     start + 1024, is taken when the leaf has a ref (the empty cell). Positions past the last
//     ticket are set as well;
//   - a node, for a subtree of 1024 * 4^L numbers (L >= 1): a 4-bit mask, bit c (the value 2^c) set
//     when child c is FULL, then four refs, the children in order, each a quarter of its numbers.
// Canonical form: for a given set of taken numbers there is exactly one tree. A subtree is FULL if
// none of its numbers is free, else EMPTY if none of them is taken, else ONE if one is free, else a
// leaf or a node. So a leaf or a node holds two free numbers or more (a node never has four FULL
// children, nor three and a ONE, nor three and an EMPTY child holding a single number: the last
// ticket). Every rebuild of a node (nodeOf, and takeInLeaf's way back up) keeps to it; the tests
// check it against a tree built from the taken numbers alone.
// The root is at level ticketMapHeight(ticketCount), the least h >= 1 with 1024 * 4^h >=
// ticketCount (6 for MAX_TICKET_COUNT); it starts EMPTY and ends FULL. In code a leaf is also read
// as four 256-bit words: word k holds its numbers 256k + 1 .. 256k + 256, the first of them in the
// word's most significant bit (word 3 ends with the ref's bit).
//
// Size: the 4 096 leaves and 1 365 nodes of a round of MAX_TICKET_COUNT tickets are the most there
// can be (every leaf partly sold); FULL and ONE subtrees collapse into one cell.
//
// Cost (gas bounds a purchase). Taking a number rebuilds the cells on its path, once
// each: an explicit list opens the top of the map once and takes each number below it; an EMPTY
// subtree it lands in is built at once. Any-free first finds its numbers by an in-order walk that
// only reads, from the seed's position: it skips FULL children by the mask, reads a leaf's free
// numbers off its bits a run at a time (LDONES, LDZEROES), an EMPTY subtree's off its position and
// a ONE's off its cell, goes down a node with one child to visit in a loop, and recurses only where
// the walk branches; so a free number costs O(levels) to reach whatever the fill, and a free number
// alone in its subtree one cell. It then sets the whole interval from the seed's position to the
// last number found (every number in it is now taken), which rebuilds only the paths to the
// interval's two ends. Helpers are inlined: a call costs ~300 gas.
//
// Gas cap. Explicit lists and any-free check the gas the transaction has consumed (GASCONSUMED)
// wherever their work depends on their input, against TicketMap.gasCap, and abandon at it: they
// refuse, the map unchanged, and set mapAbandoned. The Round sets the cap so that a purchase never
// runs out of gas nor spends more than its budget, whatever the map. A range is bounded by the two
// words it can touch and has no cap.
//
// The taking functions are all or nothing: on refusal the map is unchanged.
import "@stdlib/gas-payments"
import "@src/common/params"

/// Numbers per leaf: four 256-bit words.
const LEAF_SHIFT = 10
const LEAF_NUMBERS = 1024
const LEAF_MASK = 1023
/// A leaf's data bits; its last number is its ref.
const LEAF_DATA_BITS = 1023
const WORD_SHIFT = 8
const WORD_BITS = 256
const WORD_MASK = 255
/// A word with every number taken.
const ALL_TAKEN = 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff
/// The mask of a node's FULL children: 4 bits, bit c for child c.
const MASK_BITS = 4
const ALL_CHILDREN = 15
const NODE_REFS = 4
/// Hash of the FULL marker, the cell of a single 1 bit.
const FULL_HASH = 0x7c6c1a965fd501d2938c2c0e06626bdaa3531357016e169070c9ef79c4c46bc0

// The kinds of subtree; EMPTY and FULL equal their cells' bit counts.
const KIND_EMPTY = 0
const KIND_FULL = 1
const KIND_LEAF = 2
const KIND_NODE = 3
const KIND_ONE = 4
/// A ONE cell: the index of its subtree's only free number.
const INDEX_BITS = 32

/// The size of the map being worked on (its ticketCount): set by every TicketMap function before it
/// calls the helpers below, which read it rather than take it as an argument.
global mapSize: int

/// A gas cap no transaction reaches: the map's work is not limited.
const NO_GAS_CAP = 1 << 40

/// The gas cap of the take under way (TicketMap.gasCap).
global mapGasCap: int

/// Whether the last take refused because it was abandoned at its gas cap (set by every take).
global mapAbandoned: bool

/// Whether the transaction has consumed more gas than the take under way may let it; if so, the take
/// is abandoned (mapAbandoned). Checked where a take's work depends on its input: per node and per
/// run of free numbers the any-free walk visits, per number and per rebuilt node of an explicit list.
@inline
fun overGasCap(): bool {
    if (getGasConsumedAtTheMoment() > mapGasCap) {
        mapAbandoned = true;
        return true;
    }
    return false;
}

// ---------------------------------------------------------------------------------------------
// Constant cells (pushed from the code: no cell is created for them) and TVM helpers
// ---------------------------------------------------------------------------------------------

/// Marker: every number below is free. Also a leaf's ref: its last number is taken.
@pure
fun emptyMarker(): cell
    asm "<b b> PUSHREF"

/// Marker: every number below is taken, or past the round's last ticket.
@pure
fun fullMarker(): cell
    asm "<b 1 1 u, b> PUSHREF"

/// A node with nothing taken: four EMPTY children.
@pure
fun untakenNode4(): cell
    asm "<b 0 4 u, <b b> ref, <b b> ref, <b b> ref, <b b> ref, b> PUSHREF"

/// The same with its last child past the round's last ticket (FULL).
@pure
fun untakenNode3(): cell
    asm "<b 8 4 u, <b b> ref, <b b> ref, <b b> ref, <b 1 1 u, b> ref, b> PUSHREF"

/// The same with its last two children past the last ticket.
@pure
fun untakenNode2(): cell
    asm "<b 12 4 u, <b b> ref, <b b> ref, <b 1 1 u, b> ref, <b 1 1 u, b> ref, b> PUSHREF"

/// The same with its last three children past the last ticket.
@pure
fun untakenNode1(): cell
    asm "<b 14 4 u, <b b> ref, <b 1 1 u, b> ref, <b 1 1 u, b> ref, <b 1 1 u, b> ref, b> PUSHREF"

/// The `index`-th ref of a slice.
@pure
fun slice.preloadRefAt(self, index: int): cell
    asm "PLDREFVAR"

/// The node `node` (its slice) with child `c` replaced by `child`, its mask unchanged: a new cell.
@pure
fun replaceChild(node: slice, c: int, child: cell): cell
    asm
        "NEWC"
        "s3 s2 PUSH2"
        "4 PUSHINT"
        "SWAP"
        "SCUTFIRST"
        "STSLICER"
        "STREF"
        "-ROT"
        "INC"
        "4 PUSHINT"
        "SWAP"
        "SSKIPFIRST"
        "STSLICER"
        "ENDC"

/// The node `node` (its slice) with child `c` replaced by `child` and mask `mask`: a new cell.
@pure
fun replaceChildAndMask(node: slice, c: int, child: cell, mask: int): cell
    asm
        "NEWC"
        "4 STU"
        "s3 s2 PUSH2"
        "4 PUSHINT"
        "SWAP"
        "SCUTFIRST"
        "4 PUSHINT"
        "SDSKIPFIRST"
        "STSLICER"
        "STREF"
        "-ROT"
        "INC"
        "4 PUSHINT"
        "SWAP"
        "SSKIPFIRST"
        "STSLICER"
        "ENDC"

/// The slice after its first `bits` bits (refs kept).
@pure
fun slice.after(self, bits: int): slice
    asm "SDSKIPFIRST"

/// The first `bits` bits of a slice (no refs).
@pure
fun slice.first(self, bits: int): slice
    asm "SDCUTFIRST"

/// Loads the leading 1 bits of the slice; returns how many there were.
@pure
fun slice.loadOnes(mutate self): int
    asm( -> 1 0) "LDONES"

/// Loads the leading 0 bits of the slice; returns how many there were.
@pure
fun slice.loadZeroes(mutate self): int
    asm( -> 1 0) "LDZEROES"

/// The least w with 0 <= x < 2^w.
@pure
fun bitWidth(x: int): int
    asm "UBITSIZE"

// ---------------------------------------------------------------------------------------------
// Words, leaves and kinds. A subtree's level is given by `shift`: a node's children cover 2^shift
// numbers each; a leaf is below LEAF_SHIFT. Indices are global; a subtree is the one holding them.
// ---------------------------------------------------------------------------------------------

/// Levels of nodes above the leaves: the least h >= 1 with 1024 * 4^h >= ticketCount.
fun ticketMapHeight(ticketCount: int): int {
    var height = 1;
    while ((LEAF_NUMBERS << (2 * height)) < ticketCount) {
        height += 1;
    }
    return height;
}

/// The children of the root cover 2^rootShift numbers each.
@inline
fun rootShift(ticketCount: int): int {
    return LEAF_SHIFT + 2 * ticketMapHeight(ticketCount) - 2;
}

/// The kind of the subtree `s` (its slice).
@inline
fun kindOf(s: slice): int {
    val bits = s.remainingBitsCount();
    return (s.remainingRefsCount() == NODE_REFS)
        ? KIND_NODE
        : (bits == LEAF_DATA_BITS) ? KIND_LEAF : (bits == INDEX_BITS) ? KIND_ONE : bits;
}

/// The ONE cell of index `index`.
@inline
fun oneOf(index: int): cell {
    return beginCell().storeUint(index, INDEX_BITS).endCell();
}

@inline
fun isFull(subtree: cell): bool {
    return subtree.hash() == FULL_HASH;
}

/// The bit of position `q` (0..255) of a word: its first position is its most significant bit.
@inline
fun positionBit(q: int): int {
    return 1 << (WORD_MASK - q);
}

/// The positions q1..q2-1 of a word (0 <= q1 < q2 <= 256).
@inline
fun positionRun(q1: int, q2: int): int {
    val width = q2 - q1;
    return ((width == WORD_BITS) ? ALL_TAKEN : (1 << width) - 1) << (WORD_BITS - q2);
}

/// The word starting at index `wordStart` with nothing taken: its positions past the last ticket.
@inline
fun untakenWord(wordStart: int): int {
    val inRound = mapSize - wordStart;
    return (inRound >= WORD_BITS)
        ? 0
        : (inRound <= 0) ? ALL_TAKEN : (1 << (WORD_BITS - inRound)) - 1;
}

/// Word `k` (0..3) of the leaf `leaf` (its slice).
@inline
fun leafWord(leaf: slice, k: int): int {
    val rest = leaf.after(k << WORD_SHIFT);
    return (k == 3)
        ? (rest.preloadUint(WORD_BITS - 1) << 1) | leaf.remainingRefsCount()
        : rest.preloadUint(WORD_BITS);
}

/// The leaf `leaf` (its slice) with word `k` replaced by `word`: a new cell.
@inline
fun leafWithWord(leaf: slice, k: int, word: int): cell {
    var b = beginCell().storeSlice(leaf.first(k << WORD_SHIFT));
    if (k == 3) {
        b.storeUint(word >> 1, WORD_BITS - 1);
        if ((word & 1) != 0) {
            b.storeRef(emptyMarker());
        }
    } else {
        b.storeUint(word, WORD_BITS).storeSlice(leaf.after((k + 1) << WORD_SHIFT));
    }
    return b.endCell();
}

/// The subtree of the leaf starting at index `start` whose words are w0..w3: FULL if every number is
/// taken, ONE if all but one are, else the leaf.
fun leafOf(w0: int, w1: int, w2: int, w3: int, start: int): cell {
    val f0 = ALL_TAKEN ^ w0;
    val f1 = ALL_TAKEN ^ w1;
    val f2 = ALL_TAKEN ^ w2;
    val f3 = ALL_TAKEN ^ w3;
    val any = f0 | f1 | f2 | f3;
    if (any == 0) {
        return fullMarker();
    }
    // one free number: one word with one free bit, the others none
    val words = ((f0 != 0) ? 1 : 0) + ((f1 != 0) ? 1 : 0) + ((f2 != 0) ? 1 : 0) +
        ((f3 != 0) ? 1 : 0);
    if ((words == 1) & ((any & (any - 1)) == 0)) {
        val k = (f0 != 0) ? 0 : (f1 != 0) ? 1 : (f2 != 0) ? 2 : 3;
        return oneOf(start + (k << WORD_SHIFT) + WORD_BITS - bitWidth(any));
    }
    var b = beginCell()
        .storeUint(w0, WORD_BITS)
        .storeUint(w1, WORD_BITS)
        .storeUint(w2, WORD_BITS)
        .storeUint(w3 >> 1, WORD_BITS - 1);
    if ((w3 & 1) != 0) {
        b.storeRef(emptyMarker());
    }
    return b.endCell();
}

/// The word holding index `index` of a subtree `s` of kind `kind` that holds it and is not a node.
@inline
fun wordOf(s: slice, kind: int, index: int): int {
    var word = ALL_TAKEN;
    if (kind == KIND_LEAF) {
        word = leafWord(s, (index >> WORD_SHIFT) & 3);
    } else if (kind == KIND_EMPTY) {
        word = untakenWord(index & ~WORD_MASK);
    } else if (kind == KIND_ONE) {
        val offset = s.preloadUint(INDEX_BITS) - (index & ~WORD_MASK);
        if ((offset >= 0) & (offset < WORD_BITS)) {
            word ^= positionBit(offset);
        }
    }
    return word;
}

/// The node holding index `index` with nothing taken, its children covering 2^shift numbers each.
@inline
fun untakenNode(index: int, shift: int): slice {
    val nodeStart = (index >> (shift + 2)) << (shift + 2);
    val inRound = ((mapSize - nodeStart - 1) >> shift) + 1;
    var node = untakenNode1();
    if (inRound >= 4) {
        node = untakenNode4();
    } else if (inRound == 3) {
        node = untakenNode3();
    } else if (inRound == 2) {
        node = untakenNode2();
    }
    return node.beginParse();
}

/// The ONE that a node's only child that is not FULL makes of the node: the child itself if it is a
/// ONE, the ONE of its number if it is EMPTY and holds a single number of the round (the last one,
/// in the subtree that starts at index `start`); null if it holds two free numbers or more.
fun singleFree(child: cell, start: int): cell? {
    val bits = child.beginParse().remainingBitsCount();
    if (bits == INDEX_BITS) {
        return child;
    }
    if ((bits == 0) & (mapSize - start == 1)) {
        return oneOf(start);
    }
    return null;
}

/// The subtree with these four children, a node starting at index `start` whose children cover
/// 2^shift numbers each and in which a number is taken: FULL if all four children are, a ONE if the
/// one child that is not FULL holds a single free number (singleFree), else the node (FULL children
/// marked in its mask). This and takeInLeaf's way back up keep the map canonical: for a given set of
/// taken numbers there is exactly one tree.
fun nodeOf(
    c0: cell,
    c1: cell,
    c2: cell,
    c3: cell,
    start: int,
    shift: int,
): cell {
    // bit c set when child c is FULL (a comparison is -1 or 0)
    val full = FULL_HASH;
    val mask = -(((c0.hash() == full) as int) + (((c1.hash() == full) as int) << 1) +
        (((c2.hash() == full) as int) << 2) +
        (((c3.hash() == full) as int) << 3));
    if (mask == ALL_CHILDREN) {
        return fullMarker();
    }
    if (countChildren(mask) == 3) {
        val o = bitWidth(ALL_CHILDREN ^ mask) - 1;
        val single = singleFree(
            (o == 0) ? c0 : (o == 1) ? c1 : (o == 2) ? c2 : c3,
            start + (o << shift),
        );
        if (single != null) {
            return single;
        }
    }
    return beginCell()
        .storeUint(mask, MASK_BITS)
        .storeRef(c0)
        .storeRef(c1)
        .storeRef(c2)
        .storeRef(c3)
        .endCell();
}

/// How many of a node's 4 mask bits are set.
@inline
fun countChildren(mask: int): int {
    return (mask & 1) + ((mask >> 1) & 1) + ((mask >> 2) & 1) + (mask >> 3);
}

/// The four children of the subtree `subtree` holding index `index` whose children cover 2^shift
/// numbers each: those of a node, untaken ones for EMPTY (FULL past the last ticket), FULL for FULL.
fun childrenOf(subtree: cell, index: int, shift: int): array<cell> {
    var s = subtree.beginParse();
    val kind = kindOf(s);
    if (kind == KIND_FULL) {
        val full = fullMarker();
        return [full, full, full, full];
    }
    if (kind == KIND_ONE) {
        // the ONE in the child that holds its number, the others FULL
        val full = fullMarker();
        var children: array<cell> = [full, full, full, full];
        children.set(subtree, (s.preloadUint(INDEX_BITS) >> shift) & 3);
        return children;
    }
    if (kind == KIND_EMPTY) {
        s = untakenNode(index, shift);
    }
    return [s.preloadRefAt(0), s.preloadRefAt(1), s.preloadRefAt(2), s.preloadRefAt(3)];
}

// ---------------------------------------------------------------------------------------------
// Taking numbers: each returns the new subtree, or null if the numbers cannot all be taken.
// ---------------------------------------------------------------------------------------------

// What a rebuilt subtree is, for the node above it: FULL, ONE, or anything else (OTHER).
const REBUILT_FULL = 1
const REBUILT_ONE = 4
const REBUILT_OTHER = 0

/// The leaf with the positions `mask` of its word `k` taken and nothing else.
fun leafWithOnly(k: int, mask: int): cell {
    var b = beginCell();
    repeat (k) {
        b.storeUint(0, WORD_BITS);
    }
    if (k == 3) {
        b.storeUint(mask >> 1, WORD_BITS - 1);
        if ((mask & 1) != 0) {
            b.storeRef(emptyMarker());
        }
    } else {
        b.storeUint(mask, WORD_BITS);
        repeat (2 - k) {
            b.storeUint(0, WORD_BITS);
        }
        b.storeUint(0, WORD_BITS - 1);
    }
    return b.endCell();
}

/// The node with `child` as its child `c` and three EMPTY children (nothing FULL).
fun nodeWithOnly(c: int, child: cell): cell {
    val empty = emptyMarker();
    return beginCell()
        .storeUint(0, MASK_BITS)
        .storeRef((c == 0) ? child : empty)
        .storeRef((c == 1) ? child : empty)
        .storeRef((c == 2) ? child : empty)
        .storeRef((c == 3) ? child : empty)
        .endCell();
}

/// Whether the rebuilt subtree `subtree` is FULL, ONE or OTHER (opens the cell).
@inline
fun rebuiltKind(subtree: cell): int {
    val bits = subtree.beginParse().remainingBitsCount();
    return (bits == 1) ? REBUILT_FULL : (bits == INDEX_BITS) ? REBUILT_ONE : REBUILT_OTHER;
}

/// Sets the positions `mask` of the word holding index `index` in `subtree`, whose children cover
/// 2^shift numbers each (a leaf when shift < LEAF_SHIFT); null if one of them is taken already.
/// Walks down to the leaf (or the ONE) and back up in loops, rebuilding each cell on the path
/// once; a node whose children end up FULL is FULL, and one whose children end up FULL but a ONE is
/// that ONE.
fun takeInLeaf(subtree: cell, shift: int, index: int, mask: int): cell? {
    // down through nodes, keeping them, to a leaf, a ONE, FULL or EMPTY. An EMPTY subtree inside
    // the round is built at once below; one that reaches past the last ticket opens as a node of
    // untaken children (FULL past the last ticket)
    var path: array<slice> = [];
    var level = shift;
    var s = subtree.beginParse();
    var descending = true;
    var direct = false;
    while (descending) {
        while ((level >= LEAF_SHIFT) & (s.remainingRefsCount() == NODE_REFS)) {
            path.push(s);
            s = s.preloadRefAt((index >> level) & 3).beginParse();
            level -= 2;
        }
        descending = false;
        if (s.remainingBitsCount() == 0) {
            val span = (level >= LEAF_SHIFT) ? (4 << level) : LEAF_NUMBERS;
            if ((index & ~(span - 1)) + span <= mapSize) {
                direct = true;
            } else if (level >= LEAF_SHIFT) {
                s = untakenNode(index, level);
                descending = true;
            }
        }
    }
    val k = (index >> WORD_SHIFT) & 3;
    var child = fullMarker();
    var kind = REBUILT_FULL;
    if (direct) {
        // nothing was taken here: a leaf with these numbers only, under a node for each level up to
        // the EMPTY subtree's, each with three EMPTY children
        child = leafWithOnly(k, mask);
        var l = LEAF_SHIFT;
        while (l <= level) {
            child = nodeWithOnly((index >> l) & 3, child);
            l += 2;
        }
        kind = REBUILT_OTHER;
        return ascend(
            mutate path,
            level,
            shift,
            index,
            child,
            kind,
        );
    }
    // a leaf (or an EMPTY one past the last ticket), FULL, or a ONE
    val size = s.remainingBitsCount();
    if (size == 1) {
        return null;
    }
    val leafStart = index & ~LEAF_MASK;
    if (size == INDEX_BITS) {
        // a ONE: only its number can be taken
        val offset = s.preloadUint(INDEX_BITS) - (index & ~WORD_MASK);
        if (!((offset >= 0) & (offset < WORD_BITS)) || (mask != positionBit(offset & WORD_MASK))) {
            return null;
        }
    } else if (size == LEAF_DATA_BITS) {
        val word = leafWord(s, k);
        if ((word & mask) != 0) {
            return null;
        }
        val free = ALL_TAKEN ^ (word | mask);
        kind = REBUILT_OTHER;
        if ((free & (free - 1)) == 0) {
            // one free number or none left in this word: the leaf is still a leaf if two free
            // numbers or more are left in it in all, else the ONE of the one left (a range purchase
            // can take all remaining free numbers in the leaf at once, turning it FULL, handled below)
            val f0 = (k == 0) ? free : ALL_TAKEN ^ leafWord(s, 0);
            val f1 = (k == 1) ? free : ALL_TAKEN ^ leafWord(s, 1);
            val f2 = (k == 2) ? free : ALL_TAKEN ^ leafWord(s, 2);
            val f3 = (k == 3) ? free : ALL_TAKEN ^ leafWord(s, 3);
            val any = f0 | f1 | f2 | f3;
            // a comparison is -1 or 0
            val words = -(((f0 != 0) as int) + ((f1 != 0) as int) + ((f2 != 0) as int) +
                ((f3 != 0) as int));
            if (words == 0) {
                kind = REBUILT_FULL;
            } else if ((words == 1) & ((any & (any - 1)) == 0)) {
                val w = (f0 != 0) ? 0 : (f1 != 0) ? 1 : (f2 != 0) ? 2 : 3;
                child = oneOf(leafStart + (w << WORD_SHIFT) + WORD_BITS - bitWidth(any));
                kind = REBUILT_ONE;
            }
        }
        if (kind == REBUILT_OTHER) {
            // still a leaf: only this word new
            child = leafWithWord(s, k, word | mask);
        }
    } else {
        // an EMPTY leaf: nothing taken but past the last ticket
        val w0 = untakenWord(leafStart);
        val w1 = untakenWord(leafStart + WORD_BITS);
        val w2 = untakenWord(leafStart + 2 * WORD_BITS);
        val w3 = untakenWord(leafStart + 3 * WORD_BITS);
        val word = (k == 0) ? w0 : (k == 1) ? w1 : (k == 2) ? w2 : w3;
        if ((word & mask) != 0) {
            return null;
        }
        child = leafOf(
            (k == 0) ? w0 | mask : w0,
            (k == 1) ? w1 | mask : w1,
            (k == 2) ? w2 | mask : w2,
            (k == 3) ? w3 | mask : w3,
            leafStart,
        );
        kind = rebuiltKind(child);
    }
    return ascend(
        mutate path,
        level,
        shift,
        index,
        child,
        kind,
    );
}

/// Back up from `level` to `shift` through the nodes `path` (the deepest last), each with its new
/// child: `child`, of kind `kind`, on the way down to index `index`. While the child is FULL or a
/// ONE, the node may become FULL or a ONE too (the same rule as nodeOf): a node with one free
/// number is that number's ONE.
@inline
fun ascend(
    mutate path: array<slice>,
    fromLevel: int,
    shift: int,
    index: int,
    newChild: cell,
    newKind: int,
): cell {
    var level = fromLevel;
    var child = newChild;
    var kind = newKind;
    while ((kind != REBUILT_OTHER) & (level < shift)) {
        level += 2;
        val node = path.pop();
        val c = (index >> level) & 3;
        val mask = node.preloadUint(MASK_BITS);
        val bit = 1 << c;
        if (kind == REBUILT_ONE) {
            // a ONE whose three siblings are FULL: the node is that ONE, `child` as it is; else
            // the node keeps its mask (the child was not FULL before either) with the ONE in it
            if ((mask | bit) != ALL_CHILDREN) {
                child = replaceChild(node, c, child);
                kind = REBUILT_OTHER;
            }
        } else {
            val fullMask = mask | bit;
            if (fullMask == ALL_CHILDREN) {
                // every child FULL: the node is FULL, `child` (FULL) as it is
            } else if (countChildren(fullMask) != 3) {
                // two children or more are not FULL
                child = replaceChildAndMask(node, c, child, fullMask);
                kind = REBUILT_OTHER;
            } else {
                // the new child is FULL, one sibling is not: the node is a ONE if that sibling
                // holds a single free number
                val o = bitWidth(ALL_CHILDREN ^ fullMask) - 1;
                val single = singleFree(
                    node.preloadRefAt(o),
                    (index & ~((4 << level) - 1)) + (o << level),
                );
                if (single != null) {
                    child = single;
                    kind = REBUILT_ONE;
                } else {
                    child = replaceChildAndMask(node, c, child, fullMask);
                    kind = REBUILT_OTHER;
                }
            }
        }
    }
    while (level < shift) {
        level += 2;
        child = replaceChild(path.pop(), (index >> level) & 3, child);
    }
    return child;
}

/// Sets every position in lo..hi-1 (all in `subtree`) in `subtree`, whose children cover 2^shift
/// numbers each: a child entirely inside the interval becomes FULL without being opened, so only
/// the cells on the paths to its two ends are rebuilt. Checks the gas cap at every subtree it
/// rebuilds; abandoned (mapAbandoned), its result is not a map.
fun fillRange(subtree: cell, shift: int, lo: int, hi: int): cell {
    // abandoned at the gas cap: the caller drops what this returns
    if (overGasCap()) {
        return subtree;
    }
    var s = subtree.beginParse();
    val kind = kindOf(s);
    if (kind == KIND_FULL) {
        return subtree;
    }
    if (kind == KIND_ONE) {
        val one = s.preloadUint(INDEX_BITS);
        return ((one >= lo) & (one < hi)) ? fullMarker() : subtree;
    }
    if (shift < LEAF_SHIFT) {
        // a leaf, or an EMPTY one: the interval's positions in each of its words
        val leafStart = lo & ~LEAF_MASK;
        var words: array<int> = [];
        var k = 0;
        while (k < 4) {
            val wordStart = leafStart + (k << WORD_SHIFT);
            var word = (kind == KIND_LEAF) ? leafWord(s, k) : untakenWord(wordStart);
            val q1 = max(lo - wordStart, 0);
            val q2 = min(hi - wordStart, WORD_BITS);
            if (q1 < q2) {
                word |= positionRun(q1, q2);
            }
            words.push(word);
            k += 1;
        }
        return leafOf(words.get(0), words.get(1), words.get(2), words.get(3), leafStart);
    }
    if (kind == KIND_EMPTY) {
        s = untakenNode(lo, shift);
    }
    val start = (lo >> (shift + 2)) << (shift + 2);
    var children: array<cell> = [
        s.preloadRefAt(0),
        s.preloadRefAt(1),
        s.preloadRefAt(2),
        s.preloadRefAt(3),
    ];
    var c = (lo - start) >> shift;
    val last = (hi - 1 - start) >> shift;
    while (c <= last) {
        val childStart = start + (c << shift);
        val childEnd = childStart + (1 << shift);
        var child = fullMarker();
        if ((lo > childStart) | (hi < childEnd)) {
            child = fillRange(children.get(c), shift - 2, max(lo, childStart), min(hi, childEnd));
        }
        children.set(child, c);
        c += 1;
    }
    return nodeOf(
        children.get(0),
        children.get(1),
        children.get(2),
        children.get(3),
        start,
        shift,
    );
}

// The state of a collectFree walk, kept in globals rather than passed down and returned up the
// recursion: fewer values on the stack make every level cheaper.
/// The walk takes numbers before this index only.
global walkStop: int

/// How many free numbers the walk still has to find.
global walkNeed: int

/// The numbers found so far (1-based), in order.
global walkPicked: array<int>

/// Appends to walkPicked the free numbers at index `from` or after it, and before `end`, of the
/// subtree `s` that is not a node, of `bits` bits (a leaf, a ONE, EMPTY or FULL), up to walkNeed of
/// them, lowest first. A leaf is read a run of taken and free numbers at a time, the gas cap checked
/// per run.
fun pickFrom(s: slice, bits: int, from: int, end: int) {
    var need = walkNeed;
    var picked = walkPicked;
    if (bits == INDEX_BITS) {
        val one = s.preloadUint(INDEX_BITS);
        if ((need > 0) & (one >= from) & (one < end)) {
            picked.push(one + 1);
            need -= 1;
        }
    } else if (bits == KIND_EMPTY) {
        val take = min(need, min(end, mapSize) - from);
        var number = from + 1;
        repeat (take) {
            picked.push(number);
            number += 1;
        }
        need -= take;
    } else if (bits == LEAF_DATA_BITS) {
        // runs of taken and free positions, read off the leaf's bits from `from`'s
        val leafStart = from & ~LEAF_MASK;
        val dataEnd = min(end, leafStart + LEAF_DATA_BITS);
        var data = s.after(from - leafStart);
        var at = from;
        while ((need > 0) & (at < dataEnd)) {
            if (overGasCap()) {
                need = 0;
            }
            at += data.loadOnes();
            val free = max(min(min(data.loadZeroes(), dataEnd - at), need), 0);
            var number = at + 1;
            repeat (free) {
                picked.push(number);
                number += 1;
            }
            need -= free;
            at = number - 1;
        }
        // the last number is the ref's
        if ((need > 0) & (end > leafStart + LEAF_DATA_BITS) & (s.remainingRefsCount() == 0)) {
            picked.push(leafStart + LEAF_NUMBERS);
            need -= 1;
        }
    }
    walkNeed = need;
    walkPicked = picked;
}

/// The children of the node `s` (its children covering 2^level numbers each) at index `at`'s or
/// after it that are not FULL, as bits.
@inline
fun childrenToVisit(s: slice, at: int, level: int): int {
    return (ALL_CHILDREN ^ s.preloadUint(MASK_BITS)) &
        (ALL_CHILDREN ^ ((1 << ((at >> level) & 3)) - 1));
}

/// Appends to walkPicked the free numbers at index `from` or after it, and before walkStop, of the
/// subtree `subtree` (its slice; its children cover 2^shift numbers each), lowest first, until
/// walkNeed of them are found. Reads only: skips FULL children by the mask, reads the free numbers
/// of a leaf, a ONE or an EMPTY subtree without descending into it, goes down a node with one child
/// to visit in a loop, and recurses only where the walk branches. The gas cap is checked once per
/// child visited where the walk branches (and per run in a leaf): between two checks the walk goes
/// down at most one chain of nodes, which the map's height bounds.
fun collectFree(subtree: slice, shift: int, from: int): void {
    var s = subtree;
    var level = shift;
    var at = from;
    var toVisit = (s.remainingRefsCount() == NODE_REFS) ? childrenToVisit(s, at, level) : 0;
    // down while there is one child to visit
    while ((toVisit != 0) & ((toVisit & (toVisit - 1)) == 0)) {
        val c = bitWidth(toVisit) - 1;
        val childStart = (((at >> (level + 2)) << 2) + c) << level;
        if (childStart >= walkStop) {
            return;
        }
        at = max(at, childStart);
        s = s.preloadRefAt(c).beginParse();
        level -= 2;
        toVisit = (s.remainingRefsCount() == NODE_REFS) ? childrenToVisit(s, at, level) : 0;
    }
    if (s.remainingRefsCount() != NODE_REFS) {
        pickFrom(
            s,
            s.remainingBitsCount(),
            at,
            min(((at >> (level + 2)) + 1) << (level + 2), walkStop),
        );
        return;
    }
    val start = (at >> (level + 2)) << (level + 2);
    while ((toVisit != 0) & (walkNeed > 0)) {
        if (getGasConsumedAtTheMoment() > mapGasCap) {
            mapAbandoned = true;
            walkNeed = 0;
            return;
        }
        val lowest = toVisit & -toVisit;
        toVisit ^= lowest;
        val c = bitWidth(lowest) - 1;
        val childStart = start + (c << level);
        if (childStart >= walkStop) {
            return;
        }
        val child = s.preloadRefAt(c).beginParse();
        if (child.remainingRefsCount() == NODE_REFS) {
            collectFree(child, level - 2, max(at, childStart));
        } else {
            val bits = child.remainingBitsCount();
            if (bits == INDEX_BITS) {
                // a ONE: its number lies inside the child; `at` may be past it in the first one
                val one = child.preloadUint(INDEX_BITS);
                if ((one >= at) & (one < walkStop)) {
                    walkPicked.push(one + 1);
                    walkNeed -= 1;
                }
            } else {
                pickFrom(
                    child,
                    bits,
                    max(at, childStart),
                    min(childStart + (1 << level), walkStop),
                );
            }
        }
    }
}

// ---------------------------------------------------------------------------------------------
// The map
// ---------------------------------------------------------------------------------------------

/// The runtime view of a round's ticket map: its size and the stored root.
struct TicketMap {
    ticketCount: int
    root: cell
    /// The transaction's gas (GASCONSUMED) above which explicit lists and any-free abandon their
    /// work: they then refuse, the map unchanged, and set mapAbandoned. A range is bounded by its two
    /// words and has no cap.
    gasCap: int = NO_GAS_CAP
}

/// The map of a round of `ticketCount` tickets with nothing taken.
fun TicketMap.create(ticketCount: int): TicketMap {
    return { ticketCount, root: emptyMarker() };
}

/// The word of 256 numbers holding index `index`, read from the root down: its first number in
/// its most significant bit, a bit set when the number is taken or past the last ticket.
fun TicketMap.wordAt(self, index: int): int {
    mapSize = self.ticketCount;
    var s = self.root.beginParse();
    var kind = kindOf(s);
    var shift = rootShift(self.ticketCount);
    while ((kind == KIND_NODE) & (shift >= LEAF_SHIFT)) {
        s = s.preloadRefAt((index >> shift) & 3).beginParse();
        kind = kindOf(s);
        shift -= 2;
    }
    return wordOf(s, kind, index);
}

/// Whether `number` is taken; a number outside 1..ticketCount reads as taken (it cannot be bought).
fun TicketMap.isTaken(self, number: int): bool {
    if ((number < 1) | (number > self.ticketCount)) {
        return true;
    }
    val index = number - 1;
    return (self.wordAt(index) & positionBit(index & WORD_MASK)) != 0;
}

/// Chunk `index` of the map: numbers index * 256 + 1 .. index * 256 + 256 as a uint256, the first
/// in its most significant bit, a bit set when the number is taken or past the last ticket. All set
/// for a chunk past the end.
fun TicketMap.chunk(self, index: int): int {
    val start = index << WORD_SHIFT;
    if ((index < 0) | (start >= self.ticketCount)) {
        return ALL_TAKEN;
    }
    return self.wordAt(start);
}

/// How many levels of nodes an explicit list opens at the top of the map, at most: the 4^2 = 16
/// subtrees below them take the list's numbers one by one, and the opened nodes are rebuilt once.
/// Two, not three: a list's gas must stay within a budget linear in its count at every count, and
/// opening a third level (21 nodes instead of 5) costs more at once than the budget grows by the
/// numbers it would save on (the explicit bound).
const OPEN_LEVELS = 2

/// Takes every number of `numbers` (1-based, in any order), or none: false, the map unchanged, if
/// the list is empty, a number is outside 1..ticketCount, appears twice or is taken.
///
/// One number goes down from the root (takeInLeaf). Several share the top of the map: its first
/// levels (one for 2..4 numbers, OPEN_LEVELS from 5) are opened once into the array of the subtrees
/// below them, each number is taken in its subtree, and only the top nodes above a changed subtree
/// are rebuilt, once.
fun TicketMap.takeExplicit(mutate self, numbers: array<int>): bool {
    mapAbandoned = false;
    mapGasCap = self.gasCap;
    val count = numbers.size();
    if (count == 0) {
        return false;
    }
    val ticketCount = self.ticketCount;
    mapSize = ticketCount;
    val shift = rootShift(ticketCount);
    if (count == 1) {
        val number = numbers.get(0);
        if ((number < 1) | (number > ticketCount)) {
            return false;
        }
        val index = number - 1;
        val root = takeInLeaf(self.root, shift, index, positionBit(index & WORD_MASK));
        if (root == null) {
            return false;
        }
        self.root = root;
        return true;
    }
    // open the top, about log4(count) levels (fewer numbers share fewer nodes): levels[l] holds the
    // 4^l subtrees at depth l, levels[0] the root
    val open = min(min(OPEN_LEVELS, (bitWidth(count - 1) + 1) / 2), (shift - LEAF_SHIFT) / 2 + 1);
    var levels: array<array<cell>> = [[self.root]];
    var depth = 0;
    while (depth < open) {
        if (overGasCap()) {
            return false;
        }
        val above = levels.get(depth);
        val childShift = shift - 2 * depth;
        var below: array<cell> = [];
        var j = 0;
        while (j < above.size()) {
            val children = childrenOf(above.get(j), j << (childShift + 2), childShift);
            below.push(children.get(0));
            below.push(children.get(1));
            below.push(children.get(2));
            below.push(children.get(3));
            j += 1;
        }
        levels.push(below);
        depth += 1;
    }
    // each number in its subtree, which covers 2^(subShift + 2) numbers
    val subShift = shift - 2 * open;
    var subtrees = levels.get(open);
    var touched = 0;
    var k = 0;
    while (k < count) {
        val number = numbers.get(k);
        if ((number < 1) | (number > ticketCount)) {
            return false;
        }
        if (overGasCap()) {
            return false;
        }
        val index = number - 1;
        val at = index >> (subShift + 2);
        // a number taken before, by this list too, refuses the whole list
        val taken = takeInLeaf(subtrees.get(at), subShift, index, positionBit(index & WORD_MASK));
        if (taken == null) {
            return false;
        }
        subtrees.set(taken, at);
        touched |= 1 << at;
        k += 1;
    }
    // back up: a node above changed subtrees is rebuilt, the others kept
    while (depth > 0) {
        depth -= 1;
        var above = levels.get(depth);
        val childShift = shift - 2 * depth;
        var aboveTouched = 0;
        var j = 0;
        while (j < above.size()) {
            if (((touched >> (4 * j)) & ALL_CHILDREN) != 0) {
                if (overGasCap()) {
                    return false;
                }
                above.set(
                    nodeOf(
                        subtrees.get(4 * j),
                        subtrees.get(4 * j + 1),
                        subtrees.get(4 * j + 2),
                        subtrees.get(4 * j + 3),
                        j << (childShift + 2),
                        childShift,
                    ),
                    j,
                );
                aboveTouched |= 1 << j;
            }
            j += 1;
        }
        subtrees = above;
        touched = aboveTouched;
    }
    self.root = subtrees.get(0);
    return true;
}

/// Takes the `count` numbers from..from + count - 1, or none: false, the map unchanged, if count is
/// not positive, the range leaves 1..ticketCount or any of its numbers is taken.
fun TicketMap.takeRange(mutate self, from: int, count: int): bool {
    mapAbandoned = false;
    if ((count < 1) | (from < 1) | (from + count - 1 > self.ticketCount)) {
        return false;
    }
    mapSize = self.ticketCount;
    val shift = rootShift(self.ticketCount);
    var root = self.root;
    // word by word: the part of the range in each
    var lo = from - 1;
    val hi = lo + count;
    while (lo < hi) {
        val q = lo & WORD_MASK;
        val width = min(hi - lo, WORD_BITS - q);
        val taken = takeInLeaf(root, shift, lo, positionRun(q, q + width));
        if (taken == null) {
            return false;
        }
        root = taken;
        lo += width;
    }
    self.root = root;
    return true;
}

/// Takes `count` free numbers: the first free ones at or after position seed % ticketCount, wrapping
/// around past the last number. `sold` is how many numbers are taken. Returns the numbers in the
/// order taken, or null, the map unchanged, if count is not positive or more than are free.
///
/// Two steps: a walk that only reads finds the numbers, from the seed's position to the last one
/// found (collectFree); every number between is then taken, so the whole interval is set at once
/// (fillRange), which rebuilds only the paths to its two ends.
fun TicketMap.takeAnyFree(mutate self, count: int, seed: int, sold: int): array<int>? {
    mapAbandoned = false;
    mapGasCap = self.gasCap;
    val ticketCount = self.ticketCount;
    if ((count < 1) | (count > ticketCount - sold)) {
        return null;
    }
    mapSize = ticketCount;
    val shift = rootShift(ticketCount);
    val from = seed % ticketCount;
    walkNeed = count;
    walkPicked = [];
    walkStop = ticketCount;
    collectFree(self.root.beginParse(), shift, from);
    // what is past the end comes from the start
    val tail = count - walkNeed;
    if (walkNeed > 0) {
        walkStop = from;
        collectFree(self.root.beginParse(), shift, 0);
    }
    // abandoned at the gas cap, or `sold` said enough were free and the map disagrees: nothing
    // changes
    if (mapAbandoned | (walkNeed > 0)) {
        return null;
    }
    val picked = walkPicked;
    var root = self.root;
    if (tail > 0) {
        root = fillRange(root, shift, from, picked.get(tail - 1));
    }
    if (tail < count) {
        root = fillRange(root, shift, 0, picked.get(count - 1));
    }
    if (mapAbandoned) {
        return null;
    }
    self.root = root;
    return picked;
}
