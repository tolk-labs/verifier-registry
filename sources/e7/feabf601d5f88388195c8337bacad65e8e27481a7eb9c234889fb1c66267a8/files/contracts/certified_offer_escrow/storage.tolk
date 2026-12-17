import "@contracts/common/gas/constants"
import "@contracts/common/gas/costs"
import "@contracts/common/nft/constants"
import "@contracts/common/nft/deposits"
import "@contracts/common/nft/manifest"
import "@contracts/common/nft/transfers"
import "@contracts/common/offer/deposits"
import "@contracts/common/offer/enums"
import "@contracts/common/offer/terms"
import "@contracts/common/offer/wallets"
import "@contracts/common/usdt/network_constants"
import "enums"

struct DeliveryCommitment {
    itemCount: uint16
    hash: uint256
}

// The certifier cannot replace the fixed taker NFTs listed here. Its commitment only
// selects the remaining items supplied through criteria or provider delivery.
struct CertifiedOfferPolicy {
    fixedTakerItems: ItemDeposits = []
    makerDelivery: Cell<DeliveryCommitment>?
    takerRequirementCommitment: uint256
    finalizationPolicy: FinalizationPolicy = FinalizationPolicy.Revocable
    custodiedCancellationByCertifier: bool = false
}

struct CertifiedOfferTerms {
    offerId: uint128
    makerItemCount: uint16
    takerItemCount: uint16
    parties: Cell<OfferEscrowParties>
    payment: Cell<PaymentTerms>?
    makerTonFee: coins
    // Maximum participant fee; the signed execution fixes the actual fee.
    takerTonFee: coins = grams("0")
    policy: Cell<CertifiedOfferPolicy>
    config: Cell<EscrowConfig>
}

// These obligations are immutable after all contributions are authenticated. Network prices
// are read at execution time.
struct CertifiedApprovalAdmission {
    offerId: uint128
    number: uint32
    certificateHash: uint256
    evidenceHash: uint256
    nativeObligations: coins
    nftCount: uint16
    isUsdt: bool
    usdtCount: uint8
    usdtTermsBits: uint32
    usdtTermsCells: uint32
}

struct CertifiedExecutionAttemptDetails {
    approvalAdmission: Cell<CertifiedApprovalAdmission>? = null
    nftManifest: NftManifestCommitment = { root: 0, itemCount: 0 }
    contributorWallets: OfferWallets
    takerReceivingWallet: address
    items: ItemDeposits = []
    delivery: Cell<DeliveryCommitment>?
    executionAgreementId: uint128? = null
    // The signed fee applies to the selected lot and cannot exceed terms.takerTonFee.
    takerTonFee: coins
}

struct CertifiedOfferExecutionAttempt {
    feePayer: address? = null
    excessRecipient: address? = null
    number: uint32
    certificateHash: uint256
    validUntil: uint32
    confirmedContributorWallets: OfferWallets
    deposits: PaymentDeposits
    details: Cell<CertifiedExecutionAttemptDetails>
}

struct CertifiedOfferEscrowStorage {
    status: CertifiedOfferEscrowStatus
    expiresAt: uint32
    executionAttemptTtl: uint32
    deposits: Cell<OfferEscrowDeposits>
    offerExecutionNumber: uint32
    payoutQueryId: uint64
    closedAt: uint32 = 0
    lastUnexpectedNftRecoveryId: uint64 = 0
    automaticRecoveryBudget: coins = grams("0")
    certifierPublicKey: uint256
    terms: Cell<CertifiedOfferTerms>
    makerItems: ItemDeposits = []
    executionAttempt: Cell<CertifiedOfferExecutionAttempt>?
    reserveRefundRecipient: address? = null
}

// Share root decoding across entrypoints; child cells remain typed references.
@noinline
fun CertifiedOfferEscrowStorage.load(): CertifiedOfferEscrowStorage {
    return CertifiedOfferEscrowStorage.fromCell(contract.getData());
}

// Ordinary NFT notifications have a fixed compute allowance. Inlining lets the
// compiler skip root fields unused by this receipt, while other paths share load().
@inline
fun CertifiedOfferEscrowStorage.loadForNftNotification(): CertifiedOfferEscrowStorage {
    return CertifiedOfferEscrowStorage.fromCell(contract.getData());
}

// A shared root serializer keeps code and StateInit within the wallet BoC limit
// without changing the storage layout.
@noinline
fun CertifiedOfferEscrowStorage.save(self) {
    contract.setData(self.toCell());
}

@inline
fun CertifiedOfferEscrowStorage.isClosed(self): bool {
    return self.status.isClosed();
}

@inline
fun CertifiedOfferEscrowStatus.isClosed(self): bool {
    return self == CertifiedOfferEscrowStatus.Settled ||
        self == CertifiedOfferEscrowStatus.Cancelled ||
        self == CertifiedOfferEscrowStatus.Expired;
}

@inline
fun CertifiedOfferEscrowStorage.maximumOnchainItemCount(self): int {
    return maximumOnchainItemCountFromParts(self.terms, self.executionAttempt);
}

@noinline
fun maximumOnchainItemCountFromParts(
    termsCell: Cell<CertifiedOfferTerms>,
    attempt: Cell<CertifiedOfferExecutionAttempt>?,
): int {
    val terms = lazy termsCell.load();
    val makerOnchainItems = terms.makerItemCount -
        deliveryCountFromCommitment(terms.policy.load().makerDelivery);
    return makerOnchainItems +
        (attempt == null
            ? terms.takerItemCount as int
            : terms.takerItemCount -
                deliveryCountFromCommitment(attempt.load().details.load().delivery));
}

// Reserve estimates use the lot cap until the accepted execution fixes the exact amount.
@noinline
fun CertifiedOfferEscrowStorage.executionTakerTonFee(self): coins {
    val attempt = self.executionAttempt;
    return attempt == null
        ? self.terms.load().takerTonFee
        : attempt.load().details.load().takerTonFee;
}

@noinline
fun CertifiedOfferEscrowStorage.requiredSettlementBalance(self, includeTakerPayment: bool): coins {
    val payment = self.terms.load().payment;

    val hasJettonMessages = payment != null && payment.load().asset == PaymentAsset.Usdt &&
        (payment.load().marketplaceFee > 0 || self.deposits.load().usdt.count > 0);

    val storageReserve = hasJettonMessages ? usdtRecoveryStorageReserve() : MIN_TONS_FOR_STORAGE;
    return self.requiredExecutionBalance(includeTakerPayment) + storageReserve;
}

@noinline
fun CertifiedOfferEscrowStorage.requiredExecutionBalance(self, includeTakerPayment: bool): coins {
    val terms = lazy self.terms.load();
    val paymentCell = terms.payment;
    var makerTon = grams("0") as coins;
    var takerTon = grams("0") as coins;
    var jettonMessages = 0;
    if (paymentCell != null) {
        val payment = lazy paymentCell.load();
        makerTon = payment.asset == PaymentAsset.Ton && payment.payer == OfferSide.Maker
            ? payment.amount
            : (grams("0") as coins);
        takerTon = includeTakerPayment && payment.asset == PaymentAsset.Ton &&
            payment.payer == OfferSide.Taker
            ? payment.amount
            : (grams("0") as coins);
        jettonMessages = payment.asset == PaymentAsset.Usdt
            ? max(self.deposits.load().usdt.count, payment.marketplaceFee > 0 ? 2 : 1)
            : 0;
    }

    val maximumOnchainItems = self.maximumOnchainItemCount();
    return (makerTon + takerTon + terms.makerTonFee +
        (includeTakerPayment ? self.executionTakerTonFee() : (grams("0") as coins)) +
        NFT_TRANSFER_VALUE * maximumOnchainItems +
        automaticNftDeliveryRetryReserve(maximumOnchainItems) +
        USDT_DEPOSIT_ASSIGN_VALUE * jettonMessages +
        // Initial assignment and automatic retry each carry a complete vault StateInit.
        (jettonMessages > 0
            ? forwardCost(jettonMessages) +
                usdtStateInitForwardingExtra(
                    jettonMessages,
                    self.deposits.load().usdt.termsPayloadBits,
                    self.deposits.load().usdt.termsPayloadCells,
                )
            : (0 as coins)) +
        automaticUsdtSettlementRetryReserve(
            jettonMessages,
            self.deposits.load().usdt.termsPayloadBits,
            self.deposits.load().usdt.termsPayloadCells,
        ) +
        nftHandoverValue(self.maximumOnchainItemCount()) +
        nftReadinessValue(maximumOnchainItems, jettonMessages) +
        nftSettlementResumeValue(jettonMessages) +
        (jettonMessages > 0
            ? usdtFinalizationValue(self.maximumOnchainItemCount())
            : (0 as coins)) +
        escrowSettlementFees(maximumOnchainItems)) as coins;
}

fun CertifiedOfferEscrowStorage.requiredUsdtSettlementFinalizationBalance(self): coins {
    val terms = lazy self.terms.load();

    return (terms.makerTonFee + self.executionTakerTonFee() +
        usdtFinalizationValue(self.maximumOnchainItemCount()) +
        usdtRecoveryStorageReserve()) as coins;
}

fun deliveryCountFromCommitment(commitment: Cell<DeliveryCommitment>?): int {
    return commitment == null ? 0 : commitment.load().itemCount as int;
}

// Retry allocations do not exist before handover; its funding is not claimable surplus.
fun CertifiedOfferEscrowStorage.mayClaimSurplus(self): bool {
    return self.isClosed() ||
        (self.status == CertifiedOfferEscrowStatus.AwaitingNftDelivery &&
            self.deposits.load().nftSettlementStartedLt != 0);
}
