const JETTON_RETRY_BURN = 0
const JETTON_RETRY_RETURN = 1

struct JettonRetryVoucherStorage {
    bankAddress: address
    kind: uint1
    requestId: uint64
    owner: address
    amountRaw: uint128
    active: bool
}

struct (0x41525459) ActivateJettonRetry {
    queryId: uint64
}

struct (0x45525459) ExecuteJettonRetry {}

struct (0x41555452) AuthorizedJettonRetry {
    kind: uint1
    requestId: uint64
    owner: address
    amountRaw: uint128
}

/// Bank-only context carried through the otherwise standard internal transfer.
/// A bounced receiver-wallet delivery lets the Bank wallet authenticate and
/// reconstruct the exact one-shot return retry capability.
struct (0x52544358) JettonReturnContext {
    owner: address
}

/// A rejected notification has no Bank-assigned redemption ID yet. Never
/// interpret the original client queryId as an existing retry capability.
struct (0x524e4358) JettonRejectedNotificationReturnContext {
    owner: address
}

/// Only the derived Bank-wallet may report this. Bank assigns a fresh internal
/// ID; clientQueryId is correlation metadata and is deliberately not identity.
struct (0x524e464c) JettonRejectedNotificationReturnFailed {
    clientQueryId: uint64
    amountRaw: coins
    owner: address
}
