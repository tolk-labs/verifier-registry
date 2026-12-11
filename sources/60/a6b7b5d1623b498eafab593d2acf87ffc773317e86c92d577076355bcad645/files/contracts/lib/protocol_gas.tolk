import "@stdlib/gas-payments"

/// Immutable resource ceilings, priced at execution time from ConfigParam 20/21
/// and 24/25. Raw values in genesis remain conservative floors; these helpers
/// prevent a later network fee increase from making an immutable route unusable.
const PROTOCOL_MESSAGE_BITS_UPPER_BOUND = 65535
const PROTOCOL_MESSAGE_CELLS_UPPER_BOUND = 255
const PROTOCOL_MAX_GAS_UNITS = 1000000
const PROTOCOL_MAX_MESSAGE_HOPS = 8
const PROTOCOL_PRICING_QUERY_RAW_FLOOR = 50000000
const PROTOCOL_PRICING_CALLBACK_RAW_FLOOR = 50000000
// Deep reward frontier + up to three reward appends in EpochActivated.
// All seven Game shapes benchmarked below 520k; retain at least 25% margin.
const PROTOCOL_PRICING_CALLBACK_GAS_UNITS = 650000
const PROTOCOL_PRICING_RESERVE_RAW_FLOOR = 50000000
// Game's GrantKeeperReward value and Reserve's receiver minimum must use
// identical fee-indexed ceilings; different hop counts fail at higher fees.
const PROTOCOL_KEEPER_GRANT_GAS_UNITS = 600000
const PROTOCOL_KEEPER_GRANT_MESSAGE_HOPS = 3

fun protocolDynamicBudget(
    rawFloor: coins,
    gasUnits: int,
    messageHops: int,
): coins {
    assert (
        gasUnits > 0 && gasUnits <= PROTOCOL_MAX_GAS_UNITS && messageHops > 0 &&
        messageHops <= PROTOCOL_MAX_MESSAGE_HOPS
    ) throw 0xFFFF;
    val dynamic = calculateGasFee(BASECHAIN, gasUnits) +
        calculateForwardFee(
            BASECHAIN,
            PROTOCOL_MESSAGE_BITS_UPPER_BOUND,
            PROTOCOL_MESSAGE_CELLS_UPPER_BOUND,
        ) *
            messageHops;
    return (dynamic > rawFloor ? dynamic : rawFloor) as coins;
}

fun protocolCallerBudget(rawFloor: coins, gasUnits: int): coins {
    return protocolDynamicBudget(rawFloor, gasUnits, 1);
}

fun protocolPricingPoolQueryValue(): coins {
    return protocolDynamicBudget(PROTOCOL_PRICING_QUERY_RAW_FLOOR, 300000, 2);
}

fun protocolPricingCallbackValue(): coins {
    return protocolDynamicBudget(PROTOCOL_PRICING_CALLBACK_RAW_FLOOR, PROTOCOL_PRICING_CALLBACK_GAS_UNITS, 2);
}

fun protocolPricingOperationalReserve(): coins {
    return protocolDynamicBudget(PROTOCOL_PRICING_RESERVE_RAW_FLOOR, 500000, 4);
}

fun protocolPricingRequestValue(rawFloor: coins): coins {
    val indexed = protocolCallerBudget(10000000, 300000) + protocolPricingPoolQueryValue() +
        protocolPricingCallbackValue();
    return (indexed > rawFloor ? indexed : rawFloor) as coins;
}
