import "storage"

// Standard outgoing messages (NFT / Jetton)

struct (0x5fcc3d14) NftTransfer {
    queryId: uint64
    newOwner: address
    responseDestination: address
    customPayload: cell? = null
    forwardAmount: coins = 0 as coins
    forwardPayload: cell? = null // Maybe ^Cell
}

// The same bits as NftTransfer without payloads and forward, cheaper to build.
struct (0x5fcc3d14) NftTransferNoForward {
    queryId: uint64
    newOwner: address
    responseDestination: address
    noPayloadsNoForward: uint6 = 0 // customPayload: 1 bit, forwardAmount: 4 bits, forwardPayload: 1 bit
}

struct (0x0f8a7ea5) JettonTransfer<TPayload = cell> {
    queryId: uint64
    amount: coins
    destination: address
    responseDestination: address
    customPayload: cell? = null
    forwardTonAmount: coins = 0 as coins
    forwardPayload: TPayload? = null
}

struct (0xd53276db) Excesses {
    queryId: uint64
}

// Standard incoming messages (NFT / Jetton)

struct (0x05138d91) OwnershipAssigned {
    queryId: uint64
    prevOwner: address
    forwardPayload: RemainingBitsAndRefs
}

struct (0x7362d09c) JettonTransferNotification {
    queryId: uint64
    amount: coins
    sender: address
    forwardPayload: RemainingBitsAndRefs
}

// Listing incoming messages

// The deploy body of a GRAM contract; in Waiting it also tops up the buffer.
struct (0x4e4c0001) DeployGramListing {
    queryId: uint64
}

// Signed by config.publicKey; the opcode separates the signature domain.
struct (0x4e4c0030) JettonWalletPayload {
    listingAddress: address // == contract.getAddress(): the signature cannot be reused for another contract
    jettonMaster: address
    jettonWallet: address   // the contract's wallet for jettonMaster
}

struct (0x4e4c0002) DeployJettonListing {
    signature: bits512
    payload: Cell<JettonWalletPayload>
}

// Fixed price: buy for `recipient`. Auction: buyout only (expectedPrice >= maxBid).
// GRAM: the message body. Jetton: the forward_payload of transfer_notification.
struct (0x4e4c0003) Buy {
    queryId: uint64
    expectedPrice: coins
    recipient: address
}

// GRAM auction bid of exactly `amount` from the sender; amount >= maxBid is the buyout.
struct (0x4e4c0004) PlaceBid {
    queryId: uint64
    amount: coins
}

struct (0x4e4c0005) Finalize {
    queryId: uint64
}

struct (0x4e4c0006) CancelListing {
    queryId: uint64
}

struct JettonCurrency {
    master: address
    wallet: address
}

struct (0x4e4c0007) ChangePrice {
    queryId: uint64
    price: coins
    currency: Cell<JettonCurrency>? // null = GRAM
}

// Text comment (op 0): an op-0 payment, or the command "cancel" / "finish". Never a deploy body.
struct (0x00000000) TextComment {
    text: RemainingBitsAndRefs
}

// Anyone, RESCUE_DELAY after Sold / Cancelled: sends the listed NFT to the buyer (Sold) or the owner (Cancelled).
struct (0x4e4c0008) DeliverNft {
    queryId: uint64
}

// Anyone, any status: the contract replies to the sender with its status (ListingOpen / ListingSold /
// ListingCancelled), paid by the rest of the request's value.
struct (0x4e4c0009) GetStatus {
    queryId: uint64
}

// Rescue*: market only, RESCUE_DELAY after Sold / Cancelled, paid by the value of the message.

// The listed NFT always goes to the buyer (Sold) or the owner (Cancelled); `to` is used only for a foreign NFT.
struct (0x4e4c0040) RescueNft {
    queryId: uint64
    nft: address
    to: address
}

// Jettons of any of the contract's wallets, without a forward (the recipient gets no transfer_notification).
struct (0x4e4c0041) RescueJetton {
    queryId: uint64
    wallet: address
    amount: coins
    to: address
}

// The whole GRAM balance, with an empty body.
struct (0x4e4c0042) RescueGram {
    queryId: uint64
    to: address
}

type ListingMessage =
    | DeployGramListing
    | DeployJettonListing
    | OwnershipAssigned
    | JettonTransferNotification
    | Buy
    | PlaceBid
    | Finalize
    | CancelListing
    | ChangePrice
    | DeliverNft
    | GetStatus
    | RescueNft
    | RescueJetton
    | RescueGram
    | Excesses
    | TextComment

// External messages (every check runs before acceptExternalMessage)
type ListingExternalMessage = Finalize

// Listing outgoing messages

struct (0x4e4c0020) Outbid {
    queryId: uint64
}

// The forward_payload of the transfer that returns a refused Jetton payment. exitCode: an Err value or a TVM exit code.
struct (0x4e4c0021) JettonRefund {
    exitCode: uint16
}

// Replies to GetStatus, one per kind of status.

// Waiting or Active.
struct (0x4e4c0012) ListingOpen {
    queryId: uint64
    status: ListingStatus
    minBid: coins   // fixed: the price; auction: the minimum next bid
    maxBid: coins   // fixed: == minBid; auction: the buyout price, 0 = no buyout
    endTime: uint32 // 0 = no deadline yet
    // the master and the contract's wallet, null = GRAM (or a Jetton contract in Waiting before DeployJettonListing)
    currency: Cell<JettonCurrency>?
}

struct (0x4e4c0010) ListingSold {
    queryId: uint64
    buyer: address                  // the NFT recipient
    amount: coins                   // the deal amount
    profit: coins                   // what the owner got: the deal minus the fees, in the deal currency
    closedAt: uint32
    currency: Cell<JettonCurrency>? // deal currency: the master and the contract's wallet, null = GRAM
}

struct (0x4e4c0011) ListingCancelled {
    queryId: uint64
    closedAt: uint32
}
