import "constants"

// An op-0 wallet comment. Case-insensitive "cancel" lets the maker recover collateral
// without the marketplace UI; outgoing comments identify transfers in the recipient's wallet.
struct (0x00000000) TextComment {
    text: RemainingBitsAndRefs
}

fun isCancelComment(text: slice): bool {
    if (text.remainingBitsCount() != 48 || text.remainingRefsCount() != 0) {
        return false;
    }
    var expected = CANCEL_COMMENT;
    repeat (6) {
        if ((text.loadUint(8) | 32) != expected.loadUint(8)) {
            return false;
        }
    }
    return true;
}

// A referenced comment keeps a transfer with two addresses within one body cell.
fun Cell<TextComment>.forwardPayload(self): slice {
    return beginCell().storeBool(true).storeRef(self).toSlice();
}
