import "@contracts/common/nft/manifest"
import "@contracts/common/offer/wallets"
import "constants"
import "storage"

struct CertifiedExecutionCertificateDetails {
    contributorWallets: OfferWallets
    takerSettlementWallet: address
    nftManifest: NftManifestCommitment = { root: 0, itemCount: 0 }
    delivery: Cell<DeliveryCommitment>?
    // Binds participant/Telegram recipients agreed before payment without adding fake items.
    executionAgreementId: uint128? = null
    // The signed fee applies to the selected lot and cannot exceed terms.takerTonFee.
    takerTonFee: coins
}

// The signature covers the entire cell hash. Details hold the bounded maps so the root
// fits in one cell regardless of lot size.
struct CertifiedExecutionCertificate {
    domain: uint32
    schemaVersion: uint8
    escrow: address
    offerId: uint128
    offerExecutionNumber: uint32
    validUntil: uint32
    requirementCommitment: uint256
    details: Cell<CertifiedExecutionCertificateDetails>
}

struct (0x41434346) StartCertifiedOfferExecution {
    queryId: uint64
    signature: bits512
    signed: cell
    // The certificate commits the terms; the escrow checks actual deposits against those terms.
    paymentAmount: coins = 0
    sideFeeAmount: coins = 0
}

struct (0x464e4446) DepositCertifiedOfferPayment {
    queryId: uint64
    offerExecutionNumber: uint32
    paymentAmount: coins
    sideFeeAmount: coins = 0
}

struct (0x42555946) BuyCertifiedOffer {
    // "BUYF": binds the certificate and accepts the full TON payment atomically.
    queryId: uint64
    paymentAmount: coins
    signature: bits512
    signed: cell
}

struct CertifiedSettlementApprovalAuthorization {
    domain: uint32
    schemaVersion: uint8
    escrow: address
    offerId: uint128
    offerExecutionNumber: uint32
    issuedAt: uint32
    validUntil: uint32
    evidence: Cell<CertifiedSettlementApprovalEvidence>
}

struct CertifiedSettlementApprovalEvidence {
    certificateHash: uint256
    makerDeliveryCommitment: uint256?
    takerDeliveryCommitment: uint256?
}

struct CertifiedExecutionRejectionAuthorization {
    domain: uint32
    schemaVersion: uint8
    escrow: address
    offerId: uint128
    offerExecutionNumber: uint32
    certificateHash: uint256
    issuedAt: uint32
    validUntil: uint32
}

// A separate signature domain prevents an execution rejection from authorizing offer closure.
// The authorization applies only to the current execution attempt.
struct CertifiedExecutionRejectionAndCloseAuthorization {
    domain: uint32
    schemaVersion: uint8
    escrow: address
    offerId: uint128
    offerExecutionNumber: uint32
    certificateHash: uint256
    issuedAt: uint32
    validUntil: uint32
}

struct CertifiedCustodiedCancellationAuthorization {
    domain: uint32
    schemaVersion: uint8
    escrow: address
    offerId: uint128
    issuedAt: uint32
    validUntil: uint32
}

// The certifier authorizes the decision. The caller funds delivery and cannot change its terms.
struct (0x41554150) ApplyCertifiedSettlementApproval {
    queryId: uint64
    signature: bits512
    signed: Cell<CertifiedSettlementApprovalAuthorization>
}

struct (0x4155524a) ApplyCertifiedExecutionRejection {
    queryId: uint64
    signature: bits512
    signed: Cell<CertifiedExecutionRejectionAuthorization>
}

struct (0x41555243) ApplyCertifiedExecutionRejectionAndClose {
    queryId: uint64
    signature: bits512
    signed: Cell<CertifiedExecutionRejectionAndCloseAuthorization>
}

struct (0x524c4346) ReleaseCertifiedOfferExecutionAttempt {
    queryId: uint64
    offerExecutionNumber: uint32
}

struct (0x45585046) ExpireCertifiedOffer {
    queryId: uint64
}

struct (0x52534d46) ResumeCertifiedSettlement {
    queryId: uint64
}

// External triggers have separate opcodes because internal sender authority and attached
// funding do not apply to reserve-funded calls.
struct (0x58455846) TriggerCertifiedOfferExpiry {
    offerId: uint128
    expiresAt: uint32
}

struct (0x58524c46) TriggerCertifiedExpiredExecutionRelease {
    offerId: uint128
    offerExecutionNumber: uint32
}

struct (0x58415046) RelayCertifiedSettlementApproval {
    signature: bits512
    signed: Cell<CertifiedSettlementApprovalAuthorization>
}

struct (0x58524a46) RelayCertifiedExecutionRejection {
    signature: bits512
    signed: Cell<CertifiedExecutionRejectionAuthorization>
}

struct (0x58524a43) RelayCertifiedExecutionRejectionAndClose {
    signature: bits512
    signed: Cell<CertifiedExecutionRejectionAndCloseAuthorization>
}

struct (0x58434346) RelayCertifiedCustodiedCancellation {
    signature: bits512
    signed: Cell<CertifiedCustodiedCancellationAuthorization>
}

fun hasCertifiedExecutionDomain(signed: cell): bool {
    var body = signed.beginParse();
    if (body.remainingBitsCount() < 32 + 8) {
        return false;
    }
    return body.loadUint(32) == CERTIFIED_EXECUTION_DOMAIN &&
        body.loadUint(8) == CERTIFIED_EXECUTION_SCHEMA_VERSION;
}
