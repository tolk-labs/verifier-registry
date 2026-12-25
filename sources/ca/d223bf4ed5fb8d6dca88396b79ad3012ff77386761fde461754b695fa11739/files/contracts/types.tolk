// Returned by the `getGasConstants` getter (values in `const.tolk`). Every payment adds the storage fee on top.
struct GasConstants {
    gramSettleGas: coins    // any GRAM payment: value >= amount + gramSettleGas; op 0: amount = value - gramSettleGas
    jettonSettleGas: coins  // forward_ton_amount of any Jetton payment
    gramBidDeposit: coins   // kept from the GRAM auction leader until he is outbid or the auction is settled
    jettonBidDeposit: coins // the same for a Jetton auction (in GRAM)
    cancelGas: coins        // CancelListing / Finalize without bids
}

// The deal amount split by the market's fee and the royalty.
struct DealSplit {
    mpFee: coins
    royalty: coins
    net: coins // to the owner
}

struct Sale {
    isFinalize: bool         // Finalize with a leader: the leader's held funds pay the deal
    amount: coins            // deal amount S
    buyer: address           // NFT recipient
    initiator: address       // gets the change and the NFT-leg excess
    queryId: uint64
    jettonSurplus: coins = 0 // jettons paid above S, back to the initiator
}

enum PaymentKind {
    Any // op 0 / a Jetton payment without Buy: a purchase, a buyout or a bid, whatever the amount reaches
    Buy // a purchase or a buyout for `recipient` only, never a plain bid
    Bid // PlaceBid: auctions only
}

// A payment in either currency, normalized for processPayment.
struct Payment {
    kind: PaymentKind
    payer: address     // gets the change; the bidder of a bid
    recipient: address // NFT recipient of a purchase / buyout
    paid: coins        // actually paid towards the price (GRAM: excluding gas; Jetton: the notification amount)
    quote: coins       // the most the payer agreed to pay: Buy.expectedPrice / PlaceBid.amount, otherwise `paid`
    queryId: uint64
}

struct PaymentPlan {
    isBid: bool    // a new leading bid; otherwise a purchase or a buyout
    charged: coins // price, maxBid or the bid
}
