struct DiscountTier {
    fromDays: uint16 = 0
    discountBps: uint16 = 0
}

struct DiscountSchedule {
    count: uint8 = 0
    first: DiscountTier = {}
    second: DiscountTier = {}
    third: DiscountTier = {}
}

struct ListingPolicy {
    pricePerDay: coins
    minDays: uint16
    maxDays: uint16
    discounts: DiscountSchedule = {}
    autoRelist: bool
    revision: uint64 = 0
}

struct FactoryConfig {
    refundAddress: address
    protocolFeeRelay: address
    networkId: int32
    version: uint32
    vaultCode: cell
    leaseCode: cell
}

struct VaultConfig {
    protocolFeeRelay: address
    networkId: int32
    version: uint32
    leaseCode: cell
}

struct ProtocolFeeRelayStorage {
    admin: address
    recipient: address
}

struct VaultIdentity {
    factory: address
    owner: address
    nft: address
    nonce: uint64
}

struct (0x00) VaultInit {
    identity: Cell<VaultIdentity>
    config: Cell<VaultConfig>
    policy: Cell<ListingPolicy>
}

struct VaultCreationRecord {
    boot: Cell<VaultInit>
    vault: address
    ready: bool = false
}

struct FactoryStorage {
    config: Cell<FactoryConfig>
    vaults: map<uint256, Cell<VaultCreationRecord>> = []
}

struct VaultKey {
    owner: address
    nft: address
    nonce: uint64
}

struct VaultRequest {
    networkId: int32
    factory: address
    nft: address
    nonce: uint64
    version: uint32
    policy: Cell<ListingPolicy>
}

struct LeaseQuote {
    price: coins
    duration: uint32
    proofKey: uint256
}

struct RentRequest {
    networkId: int32
    vault: address
    sequence: uint64
    revision: uint64
    quote: Cell<LeaseQuote>
}

struct LeaseParties {
    owner: address
    renter: address
}

struct LeaseIdentity {
    vault: address
    nft: address
    sequence: uint64
    revision: uint64
    startDeadline: uint32
    parties: Cell<LeaseParties>
    quote: Cell<LeaseQuote>
}

struct (0x00) LeaseInit {
    identity: Cell<LeaseIdentity>
}

enum VaultPhase: uint8 {
    AwaitingDeposit = 0
    Ready = 1
    Paused = 2
    Provisioning = 3
    Active = 4
    Reconciling = 5
    Withdrawing = 6
}

enum LeasePhase: uint8 {
    AwaitingNft = 0
    CheckingCustody = 1
    Active = 2
    Aborting = 3
    Returning = 4
    Closed = 5
}

enum LeaseDecision: uint8 {
    Unknown = 0
    Activated = 1
    Aborted = 2
}

struct VaultCycle {
    identity: Cell<LeaseIdentity>
    lease: address
    startDeadline: uint32
    handoffSent: bool = false
    abortRequested: bool = false
    decision: LeaseDecision = LeaseDecision.Unknown
    startedAt: uint32 = 0
    expiresAt: uint32 = 0
    terminal: bool = false
    returned: bool = false
    accounted: bool = false
    gasBaseline: coins = 0
}

enum ProbeKind: uint8 {
    Deposit = 1
    Return = 2
    Withdrawal = 3
}

struct VaultProbe {
    kind: ProbeKind
    queryId: uint64
    sequence: uint64
}

struct VaultRuntime {
    factoryConfirmed: bool = false
    phase: VaultPhase = VaultPhase.AwaitingDeposit
    sequence: uint64 = 0
    operation: uint56 = 0
    current: Cell<VaultCycle>? = null
    probe: Cell<VaultProbe>? = null
    receipts: map<uint64, Cell<VaultCycle>> = []
    usedProofKeys: map<uint256, bool> = []
    publishAfterProbe: bool = false
}

struct VaultMoney {
    lockedRent: coins = 0
    ownerDue: coins = 0
    totalRefunds: coins = 0
    refunds: map<address, coins> = []
}

struct ProtocolFeeInfo {
    relay: address
    rateBps: uint16
}

struct (0x01) VaultState {
    boot: Cell<VaultInit>
    policy: Cell<ListingPolicy>
    runtime: Cell<VaultRuntime>
    money: Cell<VaultMoney>
}

type VaultStored = VaultInit | VaultState

struct (0x01) LeaseState {
    boot: Cell<LeaseInit>
    phase: LeasePhase = LeasePhase.AwaitingNft
    initialized: bool = false
    startDeadline: uint32 = 0
    decision: LeaseDecision = LeaseDecision.Unknown
    startedAt: uint32 = 0
    expiresAt: uint32 = 0
    operation: uint56 = 0
    pendingQuery: uint64 = 0
    reportAcknowledged: bool = false
}

type LeaseStored = LeaseInit | LeaseState

struct WithdrawalProof {
    nft: address
    value: coins
    body: cell
}

fun FactoryStorage.load(): FactoryStorage {
    return FactoryStorage.fromCell(contract.getData());
}

fun FactoryStorage.save(self) {
    contract.setData(self.toCell());
}

fun VaultState.load(): VaultState {
    val s = VaultStored.fromCell(contract.getData());
    return match (s) {
        VaultInit => VaultState {
            boot: s.toCell(),
            policy: s.policy,
            runtime: VaultRuntime {}.toCell(),
            money: VaultMoney {}.toCell(),
        },
        VaultState => s,
    };
}

fun VaultState.save(self) {
    contract.setData(self.toCell());
}

fun LeaseState.load(): LeaseState {
    val s = LeaseStored.fromCell(contract.getData());
    return match (s) {
        LeaseInit => LeaseState { boot: s.toCell() },
        LeaseState => s,
    };
}

fun LeaseState.save(self) {
    contract.setData(self.toCell());
}
