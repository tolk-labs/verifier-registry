const NATIVE_SETTLEMENT_LANE_BANK = 0
const NATIVE_SETTLEMENT_LANE_RESERVE = 1

const NATIVE_SETTLEMENT_UNSENT = 0
const NATIVE_SETTLEMENT_PENDING = 1
const NATIVE_SETTLEMENT_ACKED = 2
const NATIVE_SETTLEMENT_RETRYABLE = 3

/// Created by Game and echoed by the authenticated receipt holder.
struct NativeSettlementDelivery {
    attemptId: uint64
    refundAddress: address
}

struct (0x42444550) BankDeposit {
    queryId: uint64
    amountRaw: coins
    delivery: Cell<NativeSettlementDelivery>? = null
}

struct (0x52444550) ReserveDeposit {
    settlementId: uint64
    amountRaw: coins
    delivery: Cell<NativeSettlementDelivery>? = null
}

struct (0x4E534143) NativeSettlementAck {
    settlementId: uint64
    lane: uint8
    amountRaw: coins
    delivery: Cell<NativeSettlementDelivery>? = null
}

/// Authenticated Game request to replay an ACK for a principal already proven
/// accepted in the recipient's fixed-size settlement receipt ledger.
struct (0x5253414B) RetryNativeSettlementAck {
    settlementId: uint64
    lane: uint8
    delivery: Cell<NativeSettlementDelivery>? = null
}
