// Private Sticker init. Opcode, owner and query stay in the rich-bounce root.
// Public TEP-62/64 interfaces remain unchanged.
struct (0x7953540A) ST01AtomicInit {
    ownerAddress: address
    mintQueryId: uint64
    rent: coins
    statusBudget: coins
    content: string
}

// Private status extends the existing mint acknowledgement prefix with the
// original payer, so a rich bounce can return its own residual value without
// looking at current NFT ownership or a history dictionary.
struct (0x7a4b9101) ST01AtomicAck {
    queryId: uint64
    leg: uint8
    itemIndex: uint64
    recipient: address
}

// User funds only their own pending request, via the existing Controller.
struct (0x79535408) ST01RecoverMint {
    templateId: uint32
    queryId: uint64
}

// Authenticated Controller -> Collection -> initialized Item. Never StateInit.
struct (0x79535409) ST01RecoverStatus {
    queryId: uint64
    itemIndex: uint64
    recipient: address
}

// Rich bounce can route even a late terminal receipt's own value.
struct (0xF9535404) ST01AtomicConfirmed {
    queryId: uint64
    itemIndex: uint64
    recipient: address
}

// Definitive failed init, with original payer for independent late-value refund.
struct (0xF9535405) ST01AtomicFailed {
    queryId: uint64
    itemIndex: uint64
    recipient: address
}
