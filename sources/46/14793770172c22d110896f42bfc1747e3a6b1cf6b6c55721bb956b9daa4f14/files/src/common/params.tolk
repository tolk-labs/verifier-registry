// Copyright (c) 2026 Lotton (lotton.io).
// Licensed under the Lotton Source-Available Audit License 1.0 (see LICENSE).
// Lotton parameters, verbatim from the Global Constraints. Every contract reads them from here.
// Amounts are integers in base units: USDT has 6 decimals, LOTTON has 9.

// Partner reward rates in basis points of the external base E, level 1 = direct referrer.
const RATE_BP_L1 = 500
const RATE_BP_L2 = 30
const RATE_BP_L3 = 20
const RATE_BP_L4 = 10
const RATE_BP_L5 = 10
const RATE_BP_L6 = 10
const RATE_BP_L7 = 5
const RATE_BP_L8 = 5
const RATE_BP_L9 = 5
const RATE_BP_L10 = 5
const PARTNER_LEVELS = 10
// Sum of the ten level rates.
const PARTNER_BP = 600
const CASHBACK_BP = 100
// Partner levels + cashback.
const BUDGET_BP = 700
const BP_DENOM = 10000

/// Partner rate of `level` (1..10) in basis points; 0 for any other level.
fun rateBp(level: int): int {
    return match (level) {
        1 => RATE_BP_L1,
        2 => RATE_BP_L2,
        3 => RATE_BP_L3,
        4 => RATE_BP_L4,
        5 => RATE_BP_L5,
        6 => RATE_BP_L6,
        7 => RATE_BP_L7,
        8 => RATE_BP_L8,
        9 => RATE_BP_L9,
        10 => RATE_BP_L10,
        else => 0,
    };
}

// 1 USDT unit of external base mints 1000 LOTTON units to the buyer.
const LOTTON_PER_USDT_UNIT = 1000
// Minted to the treasury exactly once: 10,000,000 LOTTON.
const INITIAL_MINT = 10_000_000 * 1_000_000_000

// Prize reserve after k tickets = floor(PRIZE_NUM * price * k / PRIZE_DEN).
const PRIZE_NUM = 10
const PRIZE_DEN = 13

// Limits. USDT withdrawal minimum is 10 USDT; LOTTON claims have no minimum.
const MIN_WITHDRAW_USDT = 10_000_000
// Explicit number list, per purchase.
const MAX_EXPLICIT = 50
// Range and any-free, per purchase.
const MAX_PER_PURCHASE = 100
// Tickets in a round at most (2^22): the ticket bitmap stays well within an account's storage
// limit and a purchase within the gas limit. Ticket numbers and counts are uint32.
const MAX_TICKET_COUNT = 4_194_304

// Timing, in seconds. The draw targets the drand quicknet 3-second slot at or just before
// sell-out + DRAW_DELAY (598-600 s); the fallback draw is allowed FALLBACK_DELAY (180 days) after
// the scheduled drand time; a new round version activates after VERSION_TIMELOCK (30 days); a payout
// can be retried once per PAYOUT_RETRY_INTERVAL.
const DRAW_DELAY = 600
const FALLBACK_DELAY = 15_552_000
const VERSION_TIMELOCK = 2_592_000
const PAYOUT_RETRY_INTERVAL = 600

/// Round versions the Factory ever holds, version 1 included: ProposeVersion succeeds at most 31
/// times. The Vault stores every round code from the moment it is proposed, and an account holds at
/// most max_acc_state_cells cells (config 43: 65 536); a Vault near that limit aborts every
/// transaction that grows its state. At the code caps 32 versions keep the Vault and the Factory near a
/// third of the limit and leave the rest for the Vault's own growth. A permanent limit.
const MAX_VERSIONS = 32

// drand quicknet: round 1 is emitted at DRAND_GENESIS, one round every DRAND_PERIOD seconds.
const DRAND_GENESIS = 1692803367
const DRAND_PERIOD = 3
