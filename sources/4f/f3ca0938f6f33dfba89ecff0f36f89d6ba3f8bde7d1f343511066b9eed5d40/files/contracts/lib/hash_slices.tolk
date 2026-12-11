/// SHA-256 over the concatenation of three byte-aligned slices. TVM HASHEXT is
/// required when a canonical preimage is larger than one cell.
///
/// # Safety
/// Callers must pass byte-aligned slices. The fixed SHA-256 opcode consumes the
/// three stack values and returns exactly one 256-bit digest.
fun sha256ThreeSlices(a: slice, b: slice, c: slice): uint256
    asm "3 PUSHINT HASHEXT_SHA256"
