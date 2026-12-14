// Copyright (c) 2026 Lotton (lotton.io).
// Licensed under the Lotton Source-Available Audit License 1.0 (see LICENSE).

// Lotton money and drand-time arithmetic. Pure functions; every result is rounded down.
import "params"

// ---------------------------------------------------------------------------------------------
// Prize reserve
// ---------------------------------------------------------------------------------------------

/// Prize reserve held once `sold` tickets are sold: floor(10 * price * sold / 13).
fun prizeReserveAt(price: coins, sold: int): coins {
    return mulDivFloor(PRIZE_NUM * price, sold, PRIZE_DEN);
}

/// Prize share of a purchase of `m` tickets after `soldBefore` were sold. Cumulative, so the shares
/// of all purchases add up to exactly prizeReserveAt(price, count) = prize.
fun prizeShare(price: coins, soldBefore: int, m: int): coins {
    return prizeReserveAt(price, soldBefore + m) - prizeReserveAt(price, soldBefore);
}

/// A round can be opened only if selling every ticket funds the prize exactly:
/// 10 * price * count == 13 * prize, with 1..MAX_TICKET_COUNT tickets at a non-zero price.
fun isValidRound(prize: coins, price: coins, count: int): bool {
    return price > 0 && count > 0 && count <= MAX_TICKET_COUNT &&
        PRIZE_NUM * price * count == PRIZE_DEN * prize;
}

// ---------------------------------------------------------------------------------------------
// Rewards on an external base E (USDT units)
// ---------------------------------------------------------------------------------------------

/// USDT credited at rate `bp`: floor(base * bp / 10000).
fun usdtCredit(base: coins, bp: int): coins {
    return mulDivFloor(base, bp, BP_DENOM);
}

/// LOTTON credited at rate `bp`: floor(base * 1000 * bp / 10000) = floor(base * bp / 10).
fun lottonCredit(base: coins, bp: int): coins {
    return mulDivFloor(base * LOTTON_PER_USDT_UNIT, bp, BP_DENOM);
}

/// LOTTON minted to the buyer: base * 1000.
fun buyerLotton(base: coins): coins {
    return base * LOTTON_PER_USDT_UNIT;
}

/// LOTTON minted to back the ten partner levels: base * 60 (exact).
/// buyerLotton + partnerLottonBudget = base * 1060, the whole mint of a purchase.
fun partnerLottonBudget(base: coins): coins {
    return lottonCredit(base, PARTNER_BP);
}

/// USDT reserved for partner levels and cashback: floor(base * 700 / 10000).
/// The rounded-down credits never add up to more; the rest goes to the owners' free share.
fun usdtBudget(base: coins): coins {
    return usdtCredit(base, BUDGET_BP);
}

// ---------------------------------------------------------------------------------------------
// drand quicknet time
// ---------------------------------------------------------------------------------------------

/// The latest drand round emitted at or before `unixTime` (valid for unixTime >= DRAND_GENESIS).
fun drandRoundAt(unixTime: int): int {
    return (unixTime - DRAND_GENESIS) / DRAND_PERIOD + 1;
}

/// Unix time at which drand emits `round` (round 1 = DRAND_GENESIS).
fun drandTimeOf(round: int): int {
    return DRAND_GENESIS + (round - 1) * DRAND_PERIOD;
}
