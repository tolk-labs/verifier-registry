// This is an advance, not a fee. The escrow receives unused call funding and
// preserves its existing rules for returning excess to the actual participant.
const ESCROW_FACTORY_CALL_GAS = 200_000
// After measuring consumed gas, only fixed-size arithmetic, reserve and send remain.
const ESCROW_FACTORY_SEND_TAIL_GAS = 2_000

const FACTORY_ESCROW_CALL_OP = 0x45464341

// Bound storage growth and registration work below account/message limits.
const ESCROW_FACTORY_MAX_CODE_CELLS = 4096
// At most 4096 new-code cells plus 3000 recount cells are traversed at publication.
// A failed quiet recount retains the conservative bound; it never blocks old codes.
const ESCROW_FACTORY_CATALOG_RECOUNT_CELLS = 3000
const ESCROW_FACTORY_MAX_CATALOG_CELLS = 60_000
const ESCROW_FACTORY_MAX_CATALOG_BITS = 32_000_000
const ESCROW_FACTORY_PUBLISH_GAS = 800_000
