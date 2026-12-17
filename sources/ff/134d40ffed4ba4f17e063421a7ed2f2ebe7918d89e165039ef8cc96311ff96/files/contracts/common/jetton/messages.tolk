// Shared TEP-74 messages; forward payloads use the standard Either representation.

struct (0b0) PayloadInline {
    value: RemainingBitsAndRefs
}

struct (0b1) PayloadInRef {
    value: Cell<RemainingBitsAndRefs>
}

type ForwardPayload = PayloadInline | PayloadInRef

// The escrow's jetton wallet reports an incoming transfer.
struct (0x7362d09c) JettonTransferNotification {
    queryId: uint64
    jettonAmount: coins
    transferInitiator: address?
    @abi.clientType(ForwardPayload)
    forwardPayload: RemainingBitsAndRefs
}

// Request a payment, fee transfer or refund from the escrow's jetton wallet.
struct (0x0f8a7ea5) JettonTransfer {
    queryId: uint64
    jettonAmount: coins
    transferRecipient: address
    sendExcessesTo: address?
    customPayload: cell? = null
    forwardTonAmount: coins = grams("0")
    forwardPayload: RemainingBitsAndRefs
}

// A TON excess notification is not proof of a specific payout: another transfer can
// reuse its query ID, and the message identifies neither amount nor source.
struct (0xd53276db) JettonExcesses {
    queryId: uint64
}
