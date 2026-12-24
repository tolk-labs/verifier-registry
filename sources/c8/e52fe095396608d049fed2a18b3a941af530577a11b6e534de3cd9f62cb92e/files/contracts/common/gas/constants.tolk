import "types"

// A closed escrow retains funds for late bounces and bounded automatic recovery.
// This is a retention policy, separate from compute-gas estimation.
const MIN_TONS_FOR_STORAGE = grams("0.01")

// Rounded up from measurements of both runtimes at the maximum lot size. Certified
// signature verification occurs during binding, outside final settlement.
const GAS_ESCROW_SETTLEMENT = GasUnits { value: 16_000 }

const GAS_PER_ESCROW_ITEM = GasUnits { value: 5_200 }

// NFT transfers reference a comment cell; forwarding fees exclude the message root cell.
const OUTGOING_MESSAGE_BITS = 2046

const OUTGOING_MESSAGE_CELLS = 2

// Full vault code, StateInit/data/terms and refund/assignment body travel in each USDT message.
// Both network profiles test the serialized envelope against these bounds after every rebuild.
const USDT_STATE_INIT_MESSAGE_BITS = 65_536
const USDT_STATE_INIT_MESSAGE_CELLS = 96

// A combined native payout checks the minimum against measured compute plus
// the bounded remaining send/commit tail. This is a funding guard, not a fee.
const NATIVE_COMBINED_SETTLEMENT_TAIL_GAS = 8_000
