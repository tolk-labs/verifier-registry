// The initial storage is derived from these terms by `ListingStorage.initial`.
struct InitialTerms {
    minBid: coins          // fixed: price; auction: minimum first bid
    maxBid: coins          // fixed: == minBid; auction: buyout price, 0 = no buyout
    jettonMaster: address? // initial currency, null = GRAM
}

struct AuctionParams {
    minStepPercent: uint5 // 1..31
    duration: uint21      // seconds, > 0; the width caps it at ~24.3 days
    extendTime: uint16    // seconds; the width caps it at ~18.2 hours
    delayedStart: bool    // the clock starts with the first accepted bid
}

struct ListingMarket {
    mpAddress: address?      // cancels like the owner; Rescue* in terminal statuses; null = no market rights
    mpFeeAddress: address
    mpFeeBps: uint16
    royaltyAddress: address? // null only with royaltyBps == 0
    royaltyBps: uint16
}

// Immutable, part of StateInit.
struct ListingConfig {
    owner: address
    nft: address
    publicKey: uint256 // signs the contract's Jetton wallet in DeployJettonListing
    salt: uint64
    market: Cell<ListingMarket>
    initialState: Cell<InitialTerms>
}

enum ListingStatus: uint2 {
    Waiting = 0
    Active = 1
    Sold = 2
    Cancelled = 3
}

struct Leader {
    bidder: address
    bid: coins
    bidAt: uint32
}

struct ListingStorage {
    config: Cell<ListingConfig>   // immutable
    status: ListingStatus
    closedAt: uint32              // when Sold / Cancelled was reached; 0 before that
    deployedAt: uint32            // set by the first processed message; 0 in the canonical initial state
    startedAt: uint32             // 0 = clock not started
    endTime: uint32               // 0 = no deadline
    jettonMaster: address?        // current currency, null = GRAM
    jettonWallet: address?        // the contract's wallet for jettonMaster
    leader: Cell<Leader>?         // auction leader; after a sale — the buyer and the deal amount
    minBid: coins                 // fixed: current price; auction: minimum next bid
    maxBid: coins
    auction: Cell<AuctionParams>? // immutable, part of StateInit like the config; null = fixed price
}

fun ListingStorage.load(): ListingStorage {
    return ListingStorage.fromCell(contract.getData());
}

fun ListingStorage.save(self) {
    contract.setData(self.toCell());
}

// The canonical initial data of a contract.
fun ListingStorage.initial(config: Cell<ListingConfig>, auction: Cell<AuctionParams>?): ListingStorage {
    val terms = config.load().initialState.load();
    return {
        config,
        auction,
        status: ListingStatus.Waiting,
        deployedAt: 0,
        minBid: terms.minBid,
        maxBid: terms.maxBid,
        startedAt: 0,
        endTime: 0,
        closedAt: 0,
        jettonMaster: terms.jettonMaster,
        jettonWallet: null,
        leader: null,
    };
}

// Address of the contract deployed with `code` and the canonical initial data of `config` and `auction`.
fun calcListingAddress(code: cell, config: Cell<ListingConfig>, auction: Cell<AuctionParams>?): address {
    val data = ListingStorage.initial(config, auction).toCell();
    return AutoDeployAddress { stateInit: ContractState { code, data } }.calculateAddress();
}
