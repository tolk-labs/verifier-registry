import "@stdlib/gas-payments"

// Sticker-only candidate: five years at current basechain storage prices.
// Bound verified against the maximum accepted metadata suffix and compiled Item.
const STICKER_ITEM_STORAGE_SECONDS = 157680000
const STICKER_ITEM_MAX_STORAGE_BITS = 10000
const STICKER_ITEM_MAX_STORAGE_CELLS = 24

fun stickerItemStorageReserve(): coins {
    return calculateStorageFee(
        BASECHAIN,
        STICKER_ITEM_STORAGE_SECONDS,
        STICKER_ITEM_MAX_STORAGE_BITS,
        STICKER_ITEM_MAX_STORAGE_CELLS,
    );
}
