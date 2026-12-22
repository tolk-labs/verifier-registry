struct (0x43414e43) Cancel {
    queryId: uint64
}

// Explicit funding body: an empty message to an exact sale is treated as full TON payment.
struct (0x45525356) DepositEscrowReserve {
    queryId: uint64
}

// External triggers never carry TON and never accept a beneficiary. Exact and certified escrows
// bind the request to their current Offer/payout state before accepting gas.
struct (0x58534d52) TriggerSettlementResume {
    // "XSMR"
    offerId: uint128
    payoutQueryId: uint64
    vault: address
}

// One contributor pays the side fee in full, separately from principal and gas reserve.
// Cancellation refunds that payer, not the recipient of the counterparty's assets.
struct (0x46464545) DepositSideFee {
    queryId: uint64
    offerExecutionNumber: uint32
}

// No recipient parameter: surplus belongs to the recorded reserve payer.
struct (0x434c5350) ClaimEscrowSurplus {
    queryId: uint64
}
