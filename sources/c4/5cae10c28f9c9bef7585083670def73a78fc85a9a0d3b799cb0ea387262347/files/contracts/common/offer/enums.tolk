// StateInit fixes the sole payment leg as TON or the pinned Tether USDT asset.
enum PaymentAsset: uint8 {
    Ton = 0
    Usdt = 1
}

enum OfferSide: uint8 {
    Maker = 0
    Taker = 1
}
