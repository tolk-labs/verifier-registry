// CM-02/E2: FROZEN Classic vNext Controller storage codecs. Source-only extraction.
// Preserve every field/order/tag and existing load/save semantics; NO schema migration.
import "YekaClassicTypes"

struct ClassicSaleProposal {
    action: uint8
    collection: address
    allowed: bool
    maxItems: uint64
    validUntil: uint64
    approvalsMask: uint8
    approvalsCount: uint8
    executed: bool
}

struct ClassicSaleGovernance {
    admin1: address
    admin2: address
    admin3: address
    proposals: map<uint64, ClassicSaleProposal>
}

struct ClassicSaleSettlement {
    creator: address
    projectWallet: address
    creatorShare: coins
    creatorOwed: coins
    projectOwed: coins
    content: string
}

struct ClassicSaleRecord {
    buyer: address
    collection: address
    price: coins
    itemIndex: uint64
    source: uint8
    editionId: uint64
    state: uint8
    ackMask: uint8
    failedMask: uint8
    creatorRetries: uint8
    buyerRetries: uint8
    ecosystemRetries: uint8
    binding: Cell<ClassicEditionBinding>
    settlement: Cell<ClassicSaleSettlement>
}

struct ClassicBid {
    binding: Cell<ClassicEditionBinding>
    bidId: uint64
    bidder: address
    amount: coins
    itemIndex: uint64
    validUntil: uint64
}

struct ClassicMarketRegistry {
    allowedCollections: map<address, bool>
    collectionCreators: map<address, address>
    bestBids: map<address, ClassicBid>
}

struct ClassicSaleRegistry {
    approvedCreators: map<address, bool>
    activeCollectionSales: map<address, uint64>
    sales: map<uint64, ClassicSaleRecord>
    market: Cell<ClassicMarketRegistry>
}

// Mainnet candidate v1: independent layout; never reinterpret deployed Testnet data.
// Upgrade settings are a separate typed cell, not intermingled with sales or bids.
struct ClassicControllerUpgradeState {
    authority: address
    codeVersion: uint32
    schemaVersion: uint32
    lastProposalId: uint64
    unresolvedSales: uint64
}

struct (0x59435303) UpgradeableClassicSaleStorage {
    jettonMaster: address
    ecosystemAddress: address
    projectTreasury: address
    nextEditionId: uint64
    governance: Cell<ClassicSaleGovernance>
    registry: Cell<ClassicSaleRegistry>
    upgrade: Cell<ClassicControllerUpgradeState>
}

fun UpgradeableClassicSaleStorage.load(): UpgradeableClassicSaleStorage {
    return UpgradeableClassicSaleStorage.fromCell(contract.getData());
}

fun UpgradeableClassicSaleStorage.save(self) {
    contract.setData(self.toCell());
}
