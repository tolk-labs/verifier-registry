// Telegram collectible OTC orders: one indivisible TEP-62 item per isolated escrow.
const COLLECTIBLE_STATUS_UNINIT = 0
const COLLECTIBLE_STATUS_AWAITING_DEPOSIT = 2
const COLLECTIBLE_STATUS_ACTIVE = 3
const COLLECTIBLE_STATUS_FILL_PENDING = 4
const COLLECTIBLE_STATUS_CLOSED = 5
const COLLECTIBLE_STATUS_CANCEL_PENDING = 6

const COLLECTIBLE_ORDER_STORAGE_RESERVE = 50000000 // 0.05 GRAM rent
const COLLECTIBLE_NFT_TRANSFER_VALUE = 150000000   // 0.15 GRAM; the item returns excesses as the receipt
const COLLECTIBLE_FILL_GAS = 300000000             // 0.30 GRAM on top of price + buyer fee
const COLLECTIBLE_CANCEL_GAS = 250000000           // 0.25 GRAM
const COLLECTIBLE_DEPOSIT_FORWARD = 120000000      // 0.12 GRAM ownership notification to the order
const COLLECTIBLE_DEPOSIT_TOTAL = 250000000        // site attaches 0.25 GRAM to the item transfer
const COLLECTIBLE_DEPOSIT_RETURN_VALUE = 200000000 // enough to return a wrong configured-item deposit
const COLLECTIBLE_CREATE_VALUE = 200000000         // 0.20 GRAM; no jetton wallet lookup is needed
const COLLECTIBLE_MIN_ORDER_PRICE = 1000000000     // 1 GRAM
const COLLECTIBLE_LAUNCH_CAP = 10000000000000      // 10,000 GRAM

const QK_NFT_FILL = 11
const QK_NFT_CANCEL = 12
const QK_NFT_RETURN = 13
const QK_NFT_SWEEP = 14
const QK_NFT_PROBE = 15  // V2 only: order self-transfer proving it still owns the item
