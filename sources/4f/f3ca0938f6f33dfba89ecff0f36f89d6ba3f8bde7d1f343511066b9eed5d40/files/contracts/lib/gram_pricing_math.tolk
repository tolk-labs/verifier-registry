tolk 1.4.2

const GRAM_TICKET_CAPACITY = 1 << 32
const GRAM_COINS_MAX = (1 << 120) - 1
const GRAM_UINT128_MAX = (1 << 128) - 1

fun ceilDivPositive(numerator: int, denominator: int, errorCode: int): int {
    assert (numerator >= 0 && denominator > 0) throw errorCode;
    if (numerator == 0) {
        return 0;
    }
    return 1 + ((numerator - 1) / denominator);
}

fun decimalScale(decimals: int, errorCode: int): int {
    assert (decimals >= 0 && decimals <= 18) throw errorCode;
    var scale = 1;
    repeat (decimals) {
        scale *= 10;
    }
    return scale;
}

fun targetGramFloor(
    targetUsdMicros: int,
    gramReserveRaw: int,
    stableReserveRaw: int,
    stablecoinDecimals: int,
    errorCode: int,
): int {
    assert (gramReserveRaw > 0 && stableReserveRaw > 0) throw errorCode;
    return (targetUsdMicros * gramReserveRaw * decimalScale(stablecoinDecimals, errorCode)) /
        (stableReserveRaw * 1000000);
}

fun targetTicketGram(
    targetUsdMicros: int,
    gramReserveRaw: int,
    stableReserveRaw: int,
    stablecoinDecimals: int,
    errorCode: int,
): int {
    assert (gramReserveRaw > 0 && stableReserveRaw > 0) throw errorCode;
    val unrounded = ceilDivPositive(
        targetUsdMicros * gramReserveRaw * decimalScale(stablecoinDecimals, errorCode),
        stableReserveRaw * 1000000,
        errorCode,
    );
    return ceilDivPositive(unrounded, 10, errorCode) * 10;
}

fun validateFullTicketCapacity(ticketPriceRaw: int, errorCode: int): void {
    assert (ticketPriceRaw > 0 && ticketPriceRaw <= GRAM_COINS_MAX) throw errorCode;
    assert (ticketPriceRaw * GRAM_TICKET_CAPACITY <= GRAM_COINS_MAX) throw errorCode;
    assert (ticketPriceRaw * GRAM_TICKET_CAPACITY <= GRAM_UINT128_MAX) throw errorCode;
    val increment = ticketPriceRaw / 5;
    assert (ticketPriceRaw % 5 == 0 && increment > 0) throw errorCode;
}
