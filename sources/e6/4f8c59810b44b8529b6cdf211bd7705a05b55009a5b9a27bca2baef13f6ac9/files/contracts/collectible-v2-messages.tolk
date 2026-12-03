import "collectible-messages"

// New opcode: legacy requests without a proof can never create a V2 order.
struct (0x4f545631) CreateCollectibleOrderV2 {
    queryId: uint64
    nonce: uint64
    request: Cell<CollectibleOrderRequest>
    proof: Cell<TelegramItemProof>
}

struct TelegramItemProof {
    collection: address
    index: uint256
    itemCode: cell
}

// maker or pending buyer -> V2 order, only while a fill or cancel is pending (C-04 / B-1 / B-2).
// The order asks the item to transfer it to the order itself. Only the current owner can make the
// item answer with excesses, so a matching receipt proves the order still holds the item and the
// pending fill/cancel did not happen. No clock, no timeout: recovery is by proof only.
struct (0x4f545632) ProbeCollectibleV2 {
    queryId: uint64
}
