/// TEP-74 message bodies used by the prize Bank and its standard jetton wallet.

struct (0x0F8A7EA5) JettonTransfer {
    queryId: uint64
    amountRaw: coins
    destination: address
    responseDestination: address?
    customPayload: cell?
    forwardTonAmountRaw: coins
    forwardPayload: RemainingBitsAndRefs
}

struct (0x7362D09C) JettonTransferNotification {
    queryId: uint64
    amountRaw: coins
    sender: address?
    forwardPayload: RemainingBitsAndRefs
}

struct (0x595F07BC) JettonBurn {
    queryId: uint64
    amountRaw: coins
    responseDestination: address?
    customPayload: cell?
}

struct (0x7BDD97DE) JettonBurnNotification {
    queryId: uint64
    amountRaw: coins
    sender: address
    responseDestination: address?
}

struct (0x178D4519) JettonInternalTransfer {
    queryId: uint64
    amountRaw: coins
    sender: address?
    responseDestination: address?
    forwardTonAmountRaw: coins
    forwardPayload: RemainingBitsAndRefs
}

struct (0xD53276DB) JettonExcesses {
    queryId: uint64
}

/// Protocol-local recovery request for a terminal `JettonExcesses` receipt.
/// The destination contract must request its own receipt and fund delivery.
struct (0x52584A32) RetryJettonExcesses {
    queryId: uint64
    responseDestination: address
}

struct (0xD372158C) JettonTopUp {}

struct (0x2C76B973) JettonRequestWalletAddress {
    queryId: uint64
    owner: address
    includeOwner: bool
}

struct (0xD1735400) JettonWalletAddressResponse {
    queryId: uint64
    wallet: address?
    owner: Cell<address>?
}

/// Jetton 2.1-compatible wallet extension used only after a downstream
/// operation has bounced and the wallet has restored the token balance.
/// The wallet owner authenticates the wallet address before acting on it.
struct (0x4A324641) JettonWalletOperationFailed {
    queryId: uint64
    kind: uint1
    amountRaw: coins
    owner: address
}
