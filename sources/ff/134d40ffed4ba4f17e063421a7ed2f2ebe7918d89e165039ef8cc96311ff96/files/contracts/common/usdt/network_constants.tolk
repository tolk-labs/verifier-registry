// Testnet master Tether USDT profile.
const USDT_MASTER_RAW = "0:b1218a2c9963752fd066ccf7514a131665afecafb0171f070ec8bac81f2c769e"

// Code hash of the pinned USDT wallet epoch.
const USDT_WALLET_CODE_HASH = 0xbeb0683ebeb8927fe9fc8ec0a18bc7dd17899689825a121eab46c5a3a860d0ce

// TON budgets for the isolated USDT deposit lifecycle. These are spending allowances, not fees:
// each handler reserves recovery storage first and carries or returns the remaining value.
const USDT_DEPOSIT_PREPARE_VALUE = grams("0.05")
const USDT_DEPOSIT_ASSIGN_VALUE = grams("0.25")
const USDT_DEPOSIT_REFUND_VALUE = grams("0.06")
const USDT_DEPOSIT_RESOLVE_VALUE = grams("0.28")
const USDT_DEPOSIT_REPORT_VALUE = grams("0.02")
const USDT_HOLDING_FUND_FORWARD_VALUE = grams("0.15")
const USDT_HOLDING_ASSIGN_VALUE = grams("0.10")
