enum Err {
    Forbidden = 100         // sender is not allowed to do this
    WrongStatus = 101       // action is not allowed in the current status
    NotFixedPrice = 102     // ChangePrice on an auction
    NotAuction = 103        // Finalize on a fixed-price sale
    InvalidPrice = 104      // zero price in ChangePrice
    PriceTooLow = 105       // quote / bid below the current price or minimum bid
    InsufficientValue = 106 // attached GRAM does not cover the payment and gas
    AuctionEnded = 107      // bid after the deadline
    AuctionNotEnded = 108   // Finalize before the deadline
    HasBids = 109           // cancel of an auction with a leader
    WrongCurrency = 110     // payment in another currency (GRAM, or jettons of another wallet)
    WrongWorkchain = 111    // NFT recipient or initiator outside the basechain: NFT items refuse such transfers
    LowBuffer = 113         // external Finalize: the buffer does not cover the settlement
    InvalidSignature = 114  // DeployJettonListing: bad signature, another contract or another jetton master
    JettonWalletAlreadySet = 115
    CancelTooEarly = 116    // cancel in Waiting before WAITING_CANCEL_DELAY after the deploy
    RescueTooEarly = 117    // Rescue* before RESCUE_DELAY after Sold / Cancelled
    InvalidMessage = 0xFFFF
}

// Compute and forward fees of one transaction of the contract.
const TX_GAS: coins = grams("0.02")
// Attached to an NFT transfer.
const NFT_TRANSFER_VALUE: coins = grams("0.02")
// Attached to every jetton transfer from the contract's wallet.
const JETTON_TRANSFER_VALUE: coins = grams("0.04")

// Kept from the auction leader to pay the settlement; the unused part is returned.
const GRAM_BID_DEPOSIT: coins = TX_GAS + NFT_TRANSFER_VALUE
const JETTON_BID_DEPOSIT: coins = TX_GAS + NFT_TRANSFER_VALUE + 3 * JETTON_TRANSFER_VALUE
// Required on top of any payment.
const GRAM_SETTLE_GAS: coins = GRAM_BID_DEPOSIT + TX_GAS
const JETTON_SETTLE_GAS: coins = JETTON_BID_DEPOSIT + TX_GAS
const CANCEL_GAS: coins = TX_GAS + NFT_TRANSFER_VALUE

// GRAM: if an obligation cannot be sent, nothing is sent, the state is rolled back and the payment bounces.
const SEND_MODE_PAY_FEES_OR_BOUNCE = SEND_MODE_PAY_FEES_SEPARATELY + SEND_MODE_BOUNCE_ON_ACTION_FAIL
const SEND_MODE_CARRY_ALL_OR_BOUNCE = SEND_MODE_CARRY_ALL_BALANCE + SEND_MODE_BOUNCE_ON_ACTION_FAIL
const RESERVE_MODE_EXACT_OR_BOUNCE = RESERVE_MODE_EXACT_AMOUNT + RESERVE_MODE_BOUNCE_ON_ACTION_FAIL

// Jetton: a payment cannot bounce, so a leg that cannot be sent is skipped and the deal is still recorded.
const SEND_MODE_PAY_FEES_OR_SKIP = SEND_MODE_PAY_FEES_SEPARATELY + SEND_MODE_IGNORE_ERRORS
const SEND_MODE_CARRY_ALL_OR_SKIP = SEND_MODE_CARRY_ALL_BALANCE + SEND_MODE_IGNORE_ERRORS

// Seconds after the deploy before a contract without the NFT can be cancelled.
const WAITING_CANCEL_DELAY: int = 600

// Seconds after the close before DeliverNft and Rescue* are allowed.
const RESCUE_DELAY: int = 3600

const BPS_DENOMINATOR: int = 10000
