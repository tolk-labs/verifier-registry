import "standard-messages"
import "storage"

struct (0x52450001) ForwardProtocolFee {
    amount: coins
    refundTo: address
}

struct (0x52450002) SetProtocolFeeRecipient {
    recipient: address
}

type ProtocolFeeRelayMessages = ForwardProtocolFee | SetProtocolFeeRecipient

struct (0x52460001) CreateVault {
    queryId: uint64
    validUntil: uint32
    request: Cell<VaultRequest>
}

struct (0x52460002) RetryCreateVault {
    queryId: uint64
    vaultId: uint256
}

struct (0x52460003) EnsureVault {
    queryId: uint64
    identityHash: uint256
    recovery: bool
}

struct (0x52460004) VaultReady {
    queryId: uint64
    vaultId: uint256
    identityHash: uint256
}

struct (0x52460005) RecoverRentalNft {
    queryId: uint64
    vaultId: uint256
    identity: Cell<LeaseIdentity>
}

struct (0x52460006) ClaimFactorySurplus {
    queryId: uint64
}

struct (0x5256000c) ClaimVaultSurplus {
    queryId: uint64
}

struct (0x524c000c) ClaimLeaseSurplus {
    queryId: uint64
}

struct (0x52560001) SetAutoRelist {
    queryId: uint64
    revision: uint64
    enabled: bool
}

struct (0x52560002) PublishListing {
    queryId: uint64
    revision: uint64
}

struct (0x52560003) UpdateTerms {
    queryId: uint64
    revision: uint64
    pricePerDay: coins
    minDays: uint16
    maxDays: uint16
    discounts: DiscountSchedule
}

struct (0x5256000d) SetListing {
    queryId: uint64
    revision: uint64
    pricePerDay: coins
    minDays: uint16
    maxDays: uint16
    discounts: DiscountSchedule
    autoRelist: bool
    listed: bool?
}

struct (0x52560004) WithdrawNft {
    queryId: uint64
    revision: uint64
}

struct (0x52560005) Rent {
    queryId: uint64
    validUntil: uint32
    request: Cell<RentRequest>
}

struct (0x52560006) RetryCycle {
    queryId: uint64
}

struct (0x52560007) RecoverVault {
    queryId: uint64
}

struct (0x5256000e) WithdrawProfit {
    queryId: uint64
}

struct (0x5256000f) ClaimRefund {
    queryId: uint64
    beneficiary: address
}

struct (0x52560009) QueryReturnReceipt {
    sequence: uint64
    identityHash: uint256
}

struct (0x5256000a) RecoverLease {
    queryId: uint64
    sequence: uint64
}

struct (0x5256000b) RecoverVaultFromProof {
    queryId: uint64
    factoryStateInit: Cell<StateInit>
}

struct (0x524c0001) EnsureLease {
    sequence: uint64
    identityHash: uint256
    startDeadline: uint32
}

struct (0x524c0002) LeaseReady {
    sequence: uint64
    identityHash: uint256
}

struct (0x524c0003) LeaseReport {
    sequence: uint64
    identityHash: uint256
    decision: LeaseDecision
    startedAt: uint32
    expiresAt: uint32
    terminal: bool
}

struct (0x524c0004) ReportAccepted {
    sequence: uint64
    identityHash: uint256
}

struct (0x524c0005) FinishLease {
    queryId: uint64
}

struct (0x524c0006) AbortLeaseStart {
    sequence: uint64
    identityHash: uint256
}

struct (0x524c0007) ReconcileLease {
    queryId: uint64
}

struct (0x524c0008) ReturnConfirmed {
    sequence: uint64
    identityHash: uint256
}

struct (0x524c0009) QueryLeaseReport {
    sequence: uint64
    identityHash: uint256
}

struct (0x524c000a) RestoreLease {
    sequence: uint64
    identityHash: uint256
    startDeadline: uint32
    decision: LeaseDecision
    startedAt: uint32
    expiresAt: uint32
    terminal: bool
}

struct (0x524c000b) EmergencyReturnNft {
    queryId: uint64
}

struct (0x524e4801) HandoffContext {
    sequence: uint64
    identityHash: uint256
}

struct (0x524e5201) LeaseReturnContext {
    sequence: uint64
    identityHash: uint256
}

struct (0x5fcc3d14) ProtocolTransferBounce {
    queryId: uint64
    rest: RemainingBitsAndRefs
}

type FactoryMessages =
    | CreateVault
    | RetryCreateVault
    | VaultReady
    | RecoverRentalNft
    | ClaimFactorySurplus

type VaultMessages =
    | EnsureVault
    | SetAutoRelist
    | PublishListing
    | UpdateTerms
    | SetListing
    | WithdrawNft
    | Rent
    | RetryCycle
    | RecoverVault
    | RecoverLease
    | RecoverVaultFromProof
    | WithdrawProfit
    | ClaimRefund
    | QueryReturnReceipt
    | ClaimVaultSurplus
    | LeaseReady
    | LeaseReport
    | NftOwnershipAssigned
    | NftExcesses

type LeaseMessages =
    | EnsureLease
    | AbortLeaseStart
    | FinishLease
    | ReconcileLease
    | QueryLeaseReport
    | RestoreLease
    | EmergencyReturnNft
    | ClaimLeaseSurplus
    | ReportAccepted
    | ReturnConfirmed
    | NftOwnershipAssigned
    | NftExcesses
