tolk 1.4.2

struct (0x52505251) RequestReprice {
    queryId: uint64
    responseDeadline: uint64
    refundAddress: address
}

struct (0x45504348) EpochActivated {
    queryId: uint64
    epochId: uint64
    fallback: bool
    gramReserveRaw: coins
    stableReserveRaw: coins
    deliveryKeeper: address?
    deliveryAction: uint3
    delivery: Cell<EpochDeliveryContext>? = null
}

/// Authenticated Adapter-created context, echoed unchanged by Game.
/// Funds for concurrent attempts never share a mutable refund recipient.
struct EpochDeliveryContext {
    attemptId: uint64
    refundAddress: address
}

struct (0x4550414B) EpochAppliedAck {
    queryId: uint64
    epochId: uint64
    delivery: Cell<EpochDeliveryContext>? = null
    appliedFallback: bool = false
}
