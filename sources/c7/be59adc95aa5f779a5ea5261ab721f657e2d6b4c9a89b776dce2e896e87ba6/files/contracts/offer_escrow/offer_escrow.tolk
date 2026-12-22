import "@stdlib/gas-payments"
import "@stdlib/reflection"
import "@contracts/escrow_deployment_factory/enums"
import "@contracts/escrow_deployment_factory/messages"
import "@contracts/usdt_deposit_vault/constants"
import "@contracts/usdt_deposit_vault/enums"
import "@contracts/usdt_deposit_vault/messages"
import "@contracts/usdt_deposit_vault/storage"
import "@contracts/common/comments/constants"
import "@contracts/common/comments/messages"
import "@contracts/common/comments/refund_reason"
import "@contracts/common/gas/constants"
import "@contracts/common/gas/costs"
import "@contracts/common/jetton/messages"
import "@contracts/common/jetton/transfers"
import "@contracts/common/maker_cancellation/authorization"
import "@contracts/common/nft/admission_recovery"
import "@contracts/common/nft/constants"
import "@contracts/common/nft/deliveries"
import "@contracts/common/nft/deposits"
import "@contracts/common/nft/enums"
import "@contracts/common/nft/manifest"
import "@contracts/common/nft/messages"
import "@contracts/common/nft/recovery_messages"
import "@contracts/common/nft/transfers"
import "@contracts/common/offer/deposits"
import "@contracts/common/offer/enums"
import "@contracts/common/offer/execution_commitment"
import "@contracts/common/offer/factory_admission"
import "@contracts/common/offer/messages"
import "@contracts/common/offer/native_admission"
import "@contracts/common/offer/surplus"
import "@contracts/common/offer/terms"
import "@contracts/common/offer/wallets"
import "@contracts/common/ton/transfers"
import "@contracts/common/usdt/constants"
import "@contracts/common/usdt/deposits"
import "@contracts/common/usdt/messages"
import "@contracts/common/usdt/network_constants"
import "@contracts/common/usdt/wallet"
import "constants"
import "enums"
import "messages"
import "storage"

contract OfferEscrow {
    author: "Gettran"
    version: "1.0.0"
    description: "Bilateral Offer escrow: concrete NFT sets and the money leg are committed by StateInit; no certificate can alter settlement"
    storage: OfferEscrowStorage
    incomingMessages: EscrowTransportMessage
    incomingExternal: AllowedExternalMessage
}

type AllowedExternalMessage =
    | TriggerExactOfferExpiry
    | TriggerExactExpiredExecutionRelease
    | TriggerSettlementResume
    | TriggerNftDeliveryRetry
    | RelayMakerCancellation

fun onExternalMessage(inMsgBody: slice) {
    val msg = lazy AllowedExternalMessage.fromSlice(inMsgBody);
    match (msg) {
        RelayMakerCancellation => {
            val storage = lazy OfferEscrowStorage.load();
            assertMayCancelStatus(storage.status);
            assertMakerCancellationForTerms(storage.terms, msg.signature, msg.signed);

            assertExternalTransitionReserve(
                storage.terms,
                storage.deposits,
                storage.automaticRecoveryBudget,
                storage.executionAttempt,
                storage.status,
                false,
            );
            acceptExternalMessage();
            closeExternallyVerifiedOffer(OfferEscrowStatus.Cancelled);
        }
        TriggerExactOfferExpiry => {
            val storage = lazy OfferEscrowStorage.load();
            storage.assertMayExternallyExpire(msg.offerId, msg.expiresAt);

            assertExternalTransitionReserve(
                storage.terms,
                storage.deposits,
                storage.automaticRecoveryBudget,
                storage.executionAttempt,
                storage.status,
                false,
            );
            acceptExternalMessage();
            closeExternallyVerifiedOffer(OfferEscrowStatus.Expired);
        }
        TriggerExactExpiredExecutionRelease => {
            val storage = lazy OfferEscrowStorage.load();
            storage.assertMayExternallyReleaseExecution(
                msg.offerId,
                msg.offerExecutionNumber,
            );

            assertExternalTransitionReserve(
                storage.terms,
                storage.deposits,
                storage.automaticRecoveryBudget,
                storage.executionAttempt,
                storage.status,
                false,
            );
            acceptExternalMessage();
            releaseCurrentExecutionAttempt(OfferEscrowStorage.load());
        }
        TriggerSettlementResume => {
            val storage = lazy OfferEscrowStorage.load();
            storage.assertMayExternallyResumeSettlement(
                msg.offerId,
                msg.payoutQueryId,
                msg.vault,
            );

            acceptExternalMessage();
            resumeSettlementFromReserve(OfferEscrowStorage.load(), msg.vault);
        }
        TriggerNftDeliveryRetry => {
            val storage = lazy OfferEscrowStorage.load();
            storage.assertMayExternallyRetryNftDelivery(
                msg.offerId,
                msg.nft,
                msg.deliveryQueryId,
            );

            acceptExternalMessage();
            retryNftDeliveryFromReserve(OfferEscrowStorage.load(), msg.nft);
        }
        else => {
            throw OfferEscrowErrors.InvalidMessage;
        }
    }
}

// The inner dispatch excludes the envelope, so forwarding cannot nest.
type EscrowTransportMessage = AllowedMessage | FactoryEscrowCall

type AllowedMessage =
    | NativeBuyContinuation
    | NftOwnershipAssigned
    | NftReportStaticData
    | JettonTransferNotification
    | JettonExcesses
    | UsdtDepositReceived
    | UsdtDepositAssigned
    | UsdtHoldingFunded
    | ResolveUsdtDeposit
    | ResolveUsdtHolding
    | PrepareUsdtPayment
    | StartOfferExecution
    | DepositOfferPayment
    | BuyOffer
    | ReleaseOfferExecutionAttempt
    | ExpireOffer
    | ResumeSettlement
    | Cancel
    | DepositEscrowReserve
    | ClaimEscrowSurplus
    | DepositSideFee
    | ConfirmNftDelivery
    | RetryNftDelivery
    | ProveNftRefund
    | RecoverNftAdmission
    | RecoverUnexpectedNft
    | TextComment

fun onInternalMessage(in: InMessage) {
    val call = admitEscrowInternalCall(in.senderAddress, in.body);
    // Only participant commands may use the factory's original-caller identity.
    // Contract notifications must always authenticate their immediate sender.
    if (call.fromFactory) {
        val op = call.body.preloadUint(32);
        assert (
            op == reflect.serializationPrefixOf<DepositEscrowReserve>().0 ||
            op == reflect.serializationPrefixOf<StartOfferExecution>().0 ||
            op == reflect.serializationPrefixOf<BuyOffer>().0 ||
            op == reflect.serializationPrefixOf<DepositOfferPayment>().0 ||
            op == reflect.serializationPrefixOf<PrepareUsdtPayment>().0 ||
            op == reflect.serializationPrefixOf<DepositSideFee>().0 ||
            op == reflect.serializationPrefixOf<ExpireOffer>().0 ||
            op == reflect.serializationPrefixOf<Cancel>().0 ||
            op == reflect.serializationPrefixOf<ReleaseOfferExecutionAttempt>().0 ||
            op == reflect.serializationPrefixOf<ResumeSettlement>().0 ||
            op == reflect.serializationPrefixOf<ResolveUsdtDeposit>().0 ||
            op == reflect.serializationPrefixOf<ResolveUsdtHolding>().0 ||
            op == reflect.serializationPrefixOf<ClaimEscrowSurplus>().0 ||
            op == reflect.serializationPrefixOf<ConfirmNftDelivery>().0 ||
            op == reflect.serializationPrefixOf<RetryNftDelivery>().0 ||
            op == reflect.serializationPrefixOf<ProveNftRefund>().0 ||
            op == reflect.serializationPrefixOf<RecoverNftAdmission>().0 ||
            op == reflect.serializationPrefixOf<RecoverUnexpectedNft>().0
        ) throw EscrowFactoryErrors.UnsupportedOperation;
    }

    val msg = lazy AllowedMessage.fromSlice(call.body);

    match (msg) {
        NativeBuyContinuation => {
            assert (call.sender == contract.getAddress()) throw NativeAdmissionErrors.NotSelf;
            val storage = OfferEscrowStorage.load();
            if (
                storage.status != OfferEscrowStatus.CollectingTaker ||
                storage.offerExecutionNumber != msg.executionNumber
            ) {
                returnNativeAdmissionAdvance(
                    msg.fundingOwner,
                    max(0, contract.getOriginalBalance() - in.valueCoins),
                );
                return;
            }
            settleIfReady(storage);
        }
        NftOwnershipAssigned => {
            applyItemDeposit(
                call.sender,
                msg.previousOwner,
                msg.forwardPayload,
                msg.queryId,
                in.valueCoins,
            );
        }
        NftReportStaticData => {
            finishNftDeliveryFence(call.sender, msg.queryId, in.valueCoins);
        }
        JettonTransferNotification => {
            applyUsdtDepositNotification(call.sender, msg);
        }
        JettonExcesses => {
            // Only a tracked NFT refund can consume this receipt; USDT excesses prove no payout.
            confirmNftTransfer(call.sender, msg.queryId, in.valueCoins);
        }
        UsdtDepositReceived => {
            applyUsdtDeposit(call.sender, msg.terms);
        }
        UsdtDepositAssigned => {
            confirmUsdtDeposit(call.sender, msg.terms, msg.beneficiary, msg.holdingAttempt);
        }
        UsdtHoldingFunded => {
            selectFundedUsdtHolding(call.sender, in.valueCoins, msg.terms, msg.attempt);
        }
        PrepareUsdtPayment => {
            // Paying the full side fee commits the execution. Without it, vault terms only record
            // the binding; the first USDT receipt establishes exclusivity.
            if (msg.execution != null && msg.sideFeeAmount > 0) {
                val executionAttempt = StartOfferExecution.fromCell(msg.execution);
                assert (
                    executionAttempt.paymentAmount == 0 && executionAttempt.sideFeeAmount == 0
                ) throw OfferEscrowErrors.InvalidTerms;
                OfferEscrowStorage.load().assertExecutionStartsWithCommitment(0, msg.sideFeeAmount);
                startOfferExecution(
                    call.sender,
                    executionAttempt.offerExecutionNumber,
                    executionAttempt.allowedContributorWallets,
                    executionAttempt.takerNftManifest,
                    executionAttempt.takerReceivingWallet,
                    executionAttempt.validUntil,
                );
            }
            if (msg.sideFeeAmount > 0) {
                assert (
                    depositSideFee(
                        call.sender,
                        msg.sideFeeAmount,
                        msg.offerExecutionNumber,
                    )
                ) throw OfferEscrowErrors.InvalidTerms;
            }
            val storage = OfferEscrowStorage.load();
            assert (!storage.isClosed()) throw OfferEscrowErrors.AlreadyClosed;
            assert (
                storage.status == OfferEscrowStatus.CollectingMaker ||
                storage.status == OfferEscrowStatus.Open ||
                storage.status == OfferEscrowStatus.CollectingTaker
            ) throw OfferEscrowErrors.SettlementInProgress;
            val payment = storage.terms.load().payment;
            assert (payment != null) throw OfferEscrowErrors.InvalidTerms;
            assert (
                payment.load().payer != OfferSide.Taker ||
                !storage.terms.load().parties.load().isMakerWallet(call.sender)
            ) throw OfferEscrowErrors.InvalidContributorSet;
            assert (
                msg.offerExecutionNumber ==
                (payment.load().payer == OfferSide.Maker
                    ? (0 as uint32)
                    : storage.offerExecutionNumber)
            ) throw OfferEscrowErrors.ExecutionAttemptMoved;
            assert (in.valueCoins >= msg.sideFeeAmount) throw OfferEscrowErrors.NotEnoughValue;
            prepareUsdtPayment(
                call.sender,
                in.valueCoins - msg.sideFeeAmount,
                payment.load(),
                msg,
            );
            var fundedStorage = OfferEscrowStorage.load();
            if (payment.load().payer == OfferSide.Maker) {
                val vaultCount = (msg.principal > 0 ? 1 : 0) + (msg.marketplaceFee > 0 ? 1 : 0);
                fundedStorage.recordMakerReservePayer(
                    call.sender,
                    max(
                        0,
                        in.valueCoins - msg.sideFeeAmount -
                            USDT_DEPOSIT_PREPARE_VALUE * vaultCount -
                            USDT_DEPOSIT_PREPARATION_OVERHEAD,
                    ),
                );
                fundedStorage.save();
            }
        }
        ResolveUsdtDeposit => {
            resolveUsdtDeposit(in.valueCoins, msg.terms);
        }
        ResolveUsdtHolding => {
            val storage = OfferEscrowStorage.load();
            val deposit = msg.terms.load();
            resolveUnselectedUsdtHolding(
                storage.deposits.load().usdt,
                msg.terms,
                msg.attempt,
                storage.isClosed() ||
                    (deposit.side == OfferSide.Taker && deposit.offerExecutionNumber <
                        storage.offerExecutionNumber),
                storage.paymentRefundReason(),
                in.valueCoins,
            );
        }
        StartOfferExecution => {
            assert (
                in.valueCoins >= msg.paymentAmount + msg.sideFeeAmount
            ) throw OfferEscrowErrors.NotEnoughValue;
            OfferEscrowStorage
                .load()
                .assertExecutionStartsWithCommitment(
                    msg.paymentAmount,
                    msg.sideFeeAmount,
                );
            startOfferExecution(
                call.sender,
                msg.offerExecutionNumber,
                msg.allowedContributorWallets,
                msg.takerNftManifest,
                msg.takerReceivingWallet,
                msg.validUntil,
            );
            if (msg.sideFeeAmount > 0) {
                assert (
                    depositSideFee(
                        call.sender,
                        msg.sideFeeAmount,
                        msg.offerExecutionNumber,
                    )
                ) throw OfferEscrowErrors.InvalidTerms;
            }
            if (msg.paymentAmount > 0) {
                assert (
                    applyTonDeposit(
                        call.sender,
                        msg.paymentAmount,
                        msg.offerExecutionNumber,
                        msg.paymentAmount,
                    )
                ) throw OfferEscrowErrors.InvalidTerms;
            }
        }
        DepositOfferPayment => {
            assert (
                msg.paymentAmount + msg.sideFeeAmount > 0 &&
                in.valueCoins >= msg.paymentAmount + msg.sideFeeAmount
            ) throw OfferEscrowErrors.NotEnoughValue;
            if (msg.sideFeeAmount > 0 && msg.paymentAmount > 0) {
                assert (
                    depositSideFee(
                        call.sender,
                        msg.sideFeeAmount,
                        msg.offerExecutionNumber,
                        in.valueCoins - msg.paymentAmount - msg.sideFeeAmount,
                    )
                ) throw OfferEscrowErrors.InvalidTerms;
                assert (
                    applyTonDeposit(
                        call.sender,
                        msg.paymentAmount,
                        msg.offerExecutionNumber,
                        msg.paymentAmount,
                        in.valueCoins - msg.paymentAmount - msg.sideFeeAmount,
                    )
                ) throw OfferEscrowErrors.InvalidTerms;
            } else if (msg.sideFeeAmount > 0) {
                depositSideFee(
                    call.sender,
                    msg.sideFeeAmount,
                    msg.offerExecutionNumber,
                    in.valueCoins - msg.paymentAmount - msg.sideFeeAmount,
                );
            } else {
                applyTonDeposit(
                    call.sender,
                    msg.paymentAmount,
                    msg.offerExecutionNumber,
                    msg.paymentAmount,
                    in.valueCoins - msg.paymentAmount - msg.sideFeeAmount,
                );
            }
        }
        BuyOffer => {
            buyWithTon(
                call.sender,
                in.valueCoins,
                msg.offerExecutionNumber,
                msg.paymentAmount,
                msg.allowedContributorWallets,
                msg.takerReceivingWallet,
            );
        }
        ReleaseOfferExecutionAttempt => {
            releaseOfferExecutionAttempt(call.sender, msg.offerExecutionNumber);
        }
        ExpireOffer => {
            expireOffer();
        }
        ResumeSettlement => {
            resumeSettlement(in.valueCoins);
        }
        Cancel => {
            cancelOffer(call.sender);
        }
        DepositSideFee => {
            depositSideFee(
                call.sender,
                in.valueCoins,
                msg.offerExecutionNumber,
                max(0, in.valueCoins - OfferEscrowStorage.load().terms.load().makerTonFee),
            );
        }
        ClaimEscrowSurplus => {
            // Check funding before decoding the full storage state.
            assert (
                in.valueCoins >= requiredEscrowSurplusClaimValue()
            ) throw EscrowSurplusClaimErrors.NotEnoughValue;
            val storage = OfferEscrowStorage.load();
            assert (storage.mayClaimSurplus()) throw OfferEscrowErrors.NotClosed;
            claimEscrowSurplus(
                call.sender,
                in.valueCoins,
                storage.reserveChangeRecipient(),
                closedEscrowStorageReserve(storage) + storage.automaticRecoveryBudget,
            );
        }
        DepositEscrowReserve => {
            depositEscrowReserve(call.sender, in.valueCoins);
        }
        ConfirmNftDelivery => {
            confirmNftDeliveryReceipt(call.sender, msg.nft);
        }
        RecoverNftAdmission => {
            recoverTakerAdmission(
                call.sender,
                in.valueCoins,
                msg.nft,
                msg.recipient,
                msg.proof,
                msg.offerExecutionNumber,
            );
        }
        ProveNftRefund => {
            proveNftRefund(msg.nft, msg.recipient, msg.proof);
            retryNftDelivery(call.sender, in.valueCoins, msg.nft);
        }
        RetryNftDelivery => {
            retryNftDelivery(call.sender, in.valueCoins, msg.nft);
        }
        RecoverUnexpectedNft => {
            recoverUnexpectedNft(
                call.sender,
                in.valueCoins,
                msg.recoveryId,
                msg.nft,
                msg.recipient,
            );
        }
        TextComment => {
            if (isCancelComment(msg.text)) {
                cancelOffer(call.sender);
            } else {
                acceptSaleWithTonTransfer(call.sender, in.valueCoins);
            }
        }
        else => {
            assert (call.body.isEmpty()) throw OfferEscrowErrors.InvalidMessage;
            acceptSaleWithTonTransfer(call.sender, in.valueCoins);
        }
    }
}

fun termsAreValid(storage: OfferEscrowStorage, progress: OfferItemProgress): bool {
    val terms = lazy storage.terms.load();
    val parties = lazy terms.parties.load();
    val paymentCell = terms.payment;
    var makerHasConsideration = terms.makerItemCount > 0;
    var takerHasConsideration = terms.takerItemCount > 0;
    var paymentShapeIsValid = true;
    if (paymentCell != null) {
        val payment = lazy paymentCell.load();
        makerHasConsideration = makerHasConsideration || payment.payer == OfferSide.Maker;
        takerHasConsideration = takerHasConsideration || payment.payer == OfferSide.Taker;
        val hasSwapFee = terms.makerTonFee > 0 || terms.takerTonFee > 0;
        paymentShapeIsValid = payment.amount > 0 && payment.marketplaceFee < payment.amount &&
            (!hasSwapFee || (terms.makerItemCount > 0 && terms.takerItemCount > 0));
    }

    val makerWalletsAreValid = parties.makerWallets.isValid(false) &&
        parties.makerReceivingWallet.getWorkchain() == BASECHAIN;
    val addresseeWalletsAreValid = parties.addresseeWallets.isValid(true) &&
        parties.hasIndependentTakerWallets(parties.addresseeWallets);
    val makerCancellation = parties.makerCancellation;
    val makerCancellationIsValid = makerCancellation == null ||
        makerCancellation.load().isValidFor(parties.makerWallets);

    val items = lazy storage.items.load();

    return progress.isValid && makerHasConsideration && takerHasConsideration &&
        paymentShapeIsValid &&
        storage.executionAttemptTtl > 0 &&
        storage.executionAttemptTtl <= MAX_EXECUTION_ATTEMPT_TTL &&
        makerWalletsAreValid &&
        addresseeWalletsAreValid &&
        items.maker.refundRecipientsAreAllowedBy(parties.makerWallets, false) &&
        items.taker.refundRecipientsAreAllowedBy(parties.addresseeWallets, true) &&
        makerCancellationIsValid;
}

// The NFT has already changed owner when its notification arrives. Return a rejected
// deposit instead of throwing and leaving the item stranded.
fun applyItemDeposit(
    item: address,
    depositor: address,
    forwardPayload: slice,
    queryId: uint64,
    msgValue: coins,
) {
    var storage = lazy OfferEscrowStorage.load();
    val terms = lazy storage.terms.load();
    if (storage.deposits.load().nftDeliveries.exists(item)) {
        val delivery = storage.deposits.load().nftDeliveries.get(item).loadValue();
        if (delivery.isAdmissionProbe()) {
            applyNftAdmissionReceipt(mutate storage, item, depositor, queryId, msgValue);
            return;
        }
        if (delivery.recipient == depositor) {
            // A late ownership_assigned proves that escrow owns the item now. Return it using the
            // notification's own value even if an earlier no-notification recovery is unresolved.
            returnStrayNftWithComment(item, depositor, delivery.comment);
        }
        return;
    }

    var items = storage.items.load();

    if (storage.status == OfferEscrowStatus.CollectingMaker) {
        if (depositor == contract.getAddress()) {
            return;
        }
        val makerSlot = items.maker.get(item);
        if (
            makerSlot.isFound && makerSlot.loadValue().isDeposited() &&
            makerSlot.loadValue().refundRecipient != null &&
            makerSlot.loadValue().refundRecipient! == depositor
        ) {
            return;
        }
        val parties = lazy terms.parties.load();
        if (
            blockchain.now() >= storage.expiresAt || !parties.makerWallets.exists(depositor) ||
            !makerSlot.isFound ||
            !makerSlot.loadValue().acceptsDepositor(depositor)
        ) {
            returnStrayNft(item, depositor, storage.itemRefundReason());
            return;
        }

        var makerDeposit = makerSlot.loadValue();
        makerDeposit.depositor = depositor;
        items.maker.set(item, makerDeposit);
        storage.deposits.recordNftDeposit(OfferSide.Maker);
        val progress = storage.itemProgress(items);
        if (!storage.areTermsValidated && !termsAreValid(storage, progress)) {
            returnStrayNft(item, depositor, storage.itemRefundReason());
            return;
        }
        if (!storage.areTermsValidated) {
            items.takerTemplate = items.taker;
        }
        storage.areTermsValidated = true;
        storage.items = items.toCell();

        storage.save();
        if (progress.isMakerComplete) {
            scheduleSettlementResume(
                blockchain.logicalTime() as uint64,
                true,
                paymentUsdtVaultCount(terms.payment, 0),
            );
        }
        return;
    }

    val payload = readNftExecutionProof(forwardPayload);
    if (
        payload == null ||
        !tryStartOfferExecutionFromNftCommitment(
            item,

            depositor,
            payload.execution,
            payload.proof,
        )
    ) {
        if (payload == null) {
            if (depositor == contract.getAddress()) {
                return;
            }
            val knownMaker = items.maker.get(item);
            if (
                knownMaker.isFound && knownMaker.loadValue().isDeposited() &&
                knownMaker.loadValue().refundRecipient != null &&
                knownMaker.loadValue().refundRecipient! == depositor
            ) {
                return;
            }
        }
        returnStrayNft(item, depositor, storage.itemRefundReason());
        return;
    }
    storage = OfferEscrowStorage.load();
    if (storage.status != OfferEscrowStatus.CollectingTaker || storage.executionAttempt == null) {
        returnStrayNft(item, depositor, storage.itemRefundReason());
        return;
    }
    items = storage.items.load();
    val slot = items.taker.get(item);
    // Commitment admission already checked the immutable slot, absence, and expiry
    // in this transaction; reuse that fact within the ordinary 50k receipt budget.
    var deposit = slot.loadValue();
    deposit.refundRecipient = depositor;
    deposit.depositor = depositor;
    items.taker.set(item, deposit);
    storage.items = items.toCell();
    storage.deposits.recordNftDeposit(OfferSide.Taker);
    storage.save();
    if (storage.deposits.load().itemProgress().takerNftDeposited == terms.takerItemCount) {
        scheduleSettlementResume(
            blockchain.logicalTime() as uint64,
            true,
            paymentUsdtVaultCount(terms.payment, 0),
        );
    }
}

fun tryStartOfferExecutionFromNftCommitment(
    item: address,
    sender: address,
    executionCell: cell,
    proof: Cell<NftManifestProof>,
): bool {
    try {
        val execution = StartOfferExecution.fromCell(executionCell);
        assert (
            execution.paymentAmount == 0 && execution.sideFeeAmount == 0
        ) throw OfferEscrowErrors.InvalidTerms;
        var storage = OfferEscrowStorage.load();
        val slot = storage.items.load().taker.get(item);
        assert (
            slot.isFound && !slot.loadValue().isDeposited()
        ) throw OfferEscrowErrors.InvalidTerms;
        val refund = slot.loadValue().refundRecipient;
        assert (refund == null || refund == sender) throw OfferEscrowErrors.InvalidContributorSet;
        assert (
            execution.takerNftManifest.proves(item, sender, proof)
        ) throw OfferEscrowErrors.InvalidTerms;
        val executionHash = executionCell.beginParse().skipBits(96).toCell().hash();
        val knownHash = storage.deposits.load().itemProgress().exactExecutionHash;
        if (storage.status == OfferEscrowStatus.CollectingTaker && knownHash != null) {
            assert (knownHash == executionHash) throw OfferEscrowErrors.InvalidContributorSet;
            var attempt = storage.executionAttempt!.load();
            assert (
                blockchain.now() < attempt.validUntil &&
                attempt.allowedContributorWallets.exists(sender)
            ) throw OfferEscrowErrors.InvalidContributorSet;
            if (!attempt.confirmedContributorWallets.exists(sender)) {
                attempt.confirmedContributorWallets.set(sender, true);
                storage.executionAttempt = attempt.toCell();
                storage.save();
            }
            return true;
        }
        startOfferExecution(
            sender,
            execution.offerExecutionNumber,
            execution.allowedContributorWallets,
            execution.takerNftManifest,
            execution.takerReceivingWallet,
            execution.validUntil,
        );
        return true;
    } catch (_, _) {
        return false;
    }
}

fun tryStartOfferExecutionFromUsdtCommitment(sender: address, executionCell: cell): bool {
    try {
        val execution = StartOfferExecution.fromCell(executionCell);
        assert (
            execution.paymentAmount == 0 && execution.sideFeeAmount == 0
        ) throw OfferEscrowErrors.InvalidTerms;
        startOfferExecution(
            sender,
            execution.offerExecutionNumber,
            execution.allowedContributorWallets,
            execution.takerNftManifest,
            execution.takerReceivingWallet,
            execution.validUntil,
        );
        return true;
    } catch (_, _) {
        return false;
    }
}

fun OfferEscrowStorage.assertExecutionStartsWithCommitment(
    self,
    paymentAmount: coins,
    sideFeeAmount: coins,
) {
    if (self.status == OfferEscrowStatus.CollectingTaker) {
        return;
    }
    val terms = lazy self.terms.load();
    val paymentCell = terms.payment;
    var hasFullNativePayment = false;
    if (paymentCell != null) {
        val payment = lazy paymentCell.load();
        hasFullNativePayment = payment.asset == PaymentAsset.Ton &&
            payment.payer == OfferSide.Taker &&
            paymentAmount == payment.amount;
    }
    val hasFullSideFee = terms.takerTonFee > 0 && sideFeeAmount == terms.takerTonFee;
    assert (hasFullNativePayment || hasFullSideFee) throw OfferEscrowErrors.NotEnoughValue;
}

fun openIfMakerReady(mutate storage: OfferEscrowStorage, availableBalance: coins? = null): bool {
    if (
        storage.status != OfferEscrowStatus.CollectingMaker ||
        !storage.deposits.load().nftDeliveries.isEmpty()
    ) {
        return false;
    }

    val terms = lazy storage.terms.load();
    var items = storage.items.load();
    val progress = storage.itemProgress(items);
    val justValidated = !storage.areTermsValidated;
    if (justValidated) {
        if (!termsAreValid(storage, progress)) {
            return false;
        }
        items.takerTemplate = items.taker;
        storage.items = items.toCell();
        storage.areTermsValidated = true;
    }
    val paymentCell = terms.payment;
    var makerPaymentReady = true;
    if (paymentCell != null) {
        val payment = lazy paymentCell.load();
        makerPaymentReady = payment.payer != OfferSide.Maker ||
            storage.deposits.load().maker.total == payment.amount;
    }
    if (
        blockchain.now() < storage.expiresAt && progress.isMakerComplete && makerPaymentReady &&
        (terms.makerTonFee == 0 || storage.deposits.load().makerFeePayer != null) &&
        (availableBalance == null ? contract.getOriginalBalance() : availableBalance) >=
        storage.requiredSettlementBalance(false)
    ) {
        storage.status = OfferEscrowStatus.Open;
        return true;
    }
    return justValidated;
}

fun startOfferExecution(
    sender: address,
    expectedNumber: uint32,
    allowedContributorWallets: OfferWallets,
    takerNftManifest: NftManifestCommitment,
    takerReceivingWallet: address,
    admissionValidUntil: uint32,
) {
    var storage = lazy OfferEscrowStorage.load();
    val terms = lazy storage.terms.load();
    val parties = lazy terms.parties.load();
    assert (
        storage.status == OfferEscrowStatus.Open ||
        storage.status == OfferEscrowStatus.CollectingTaker
    ) throw OfferEscrowErrors.NotOpen;
    assert (storage.areTermsValidated) throw OfferEscrowErrors.InvalidTerms;
    assert (blockchain.now() < storage.expiresAt) throw OfferEscrowErrors.OfferExpired;
    assert (
        expectedNumber == storage.offerExecutionNumber
    ) throw OfferEscrowErrors.ExecutionAttemptMoved;
    assert (
        takerNftManifest.isValid() && takerNftManifest.itemCount == terms.takerItemCount
    ) throw OfferEscrowErrors.InvalidTerms;
    assert (
        parties.acceptsContributorWallets(allowedContributorWallets) &&
        !parties.isMakerWallet(takerReceivingWallet) &&
        allowedContributorWallets.exists(sender) &&
        takerReceivingWallet.getWorkchain() == BASECHAIN
    ) throw OfferEscrowErrors.InvalidContributorSet;
    val hash = StartOfferExecution {
        queryId: 0,
        offerExecutionNumber: expectedNumber,
        validUntil: admissionValidUntil,
        allowedContributorWallets,
        takerNftManifest,
        takerReceivingWallet,
    }
    .toCell()
    .beginParse()
    .skipBits(96)
    .toCell()
    .hash();
    if (storage.status == OfferEscrowStatus.Open) {
        assert (
            admissionValidUntil > blockchain.now() &&
            admissionValidUntil <=
            min(blockchain.now() + storage.executionAttemptTtl, storage.expiresAt)
        ) throw OfferEscrowErrors.OfferExpired;
        assert (
            storage.deposits.load().nftDeliveries.isEmpty()
        ) throw OfferEscrowErrors.NftDeliveryPending;
        var deposits = storage.deposits.load();
        var progress = deposits.itemProgress();
        progress.exactExecutionHash = hash;
        deposits.nftProgress = progress.toCell();
        storage.deposits = deposits.toCell();
        storage.bindTaker(
            takerReceivingWallet,
            sender,
            allowedContributorWallets,
            { total: 0, contributions: [] },
            takerNftManifest,
        );
        storage.save();
        return;
    }
    val attemptCell = storage.executionAttempt;
    assert (attemptCell != null) throw OfferEscrowErrors.NotOpen;
    var attempt = attemptCell.load();
    assert (blockchain.now() < attempt.validUntil) throw OfferEscrowErrors.OfferExpired;
    val knownHash = storage.deposits.load().itemProgress().exactExecutionHash;
    assert (knownHash != null && knownHash == hash) throw OfferEscrowErrors.InvalidContributorSet;
    if (!attempt.confirmedContributorWallets.exists(sender)) {
        attempt.confirmedContributorWallets.set(sender, true);
        storage.executionAttempt = attempt.toCell();
        storage.save();
    }
    settleIfReady(storage);
}

// Admission binds the recipient and credits the full principal atomically. A funded
// self-message starts settlement after unused buyer advance has been returned.
fun OfferEscrowStorage.nativeBuyValue(self, previousBalance: coins): coins {
    val terms = lazy self.terms.load();
    val paymentCell = terms.payment;
    if (
        self.status != OfferEscrowStatus.Open || !self.areTermsValidated ||
        blockchain.now() >= self.expiresAt ||
        paymentCell == null ||
        terms.takerItemCount != 0 ||
        terms.takerTonFee != 0 ||
        !self.deposits.load().nftDeliveries.isEmpty()
    ) {
        return 0;
    }
    val payment = lazy paymentCell.load();
    if (payment.asset != PaymentAsset.Ton || payment.payer != OfferSide.Taker) {
        return 0;
    }
    val continuation = nativeBuyContinuationValue(self.totalItemCount(), terms.parties);
    // Principal remains an unpaid liability. It cannot cover a missing maker reserve.
    if (previousBalance + payment.amount < self.requiredSettlementBalance(true) + continuation) {
        return 0;
    }
    return payment.amount + nativeBuyAdmissionAdvance(self.totalItemCount(), terms.parties);
}

fun buyWithTon(
    sender: address,
    msgValue: coins,
    offerExecutionNumber: uint32,
    amount: coins,
    allowedContributorWallets: OfferWallets,
    takerReceivingWallet: address,
) {
    val initial = OfferEscrowStorage.load();
    val previousBalance = max(0, contract.getOriginalBalance() - msgValue) as coins;
    val requiredValue = initial.nativeBuyValue(previousBalance);
    val terms = lazy initial.terms.load();
    val paymentCell = terms.payment;
    assert (paymentCell != null) throw OfferEscrowErrors.InvalidTerms;
    val payment = lazy paymentCell.load();
    assert (
        requiredValue > 0 && msgValue >= requiredValue && amount == payment.amount &&
        offerExecutionNumber == initial.offerExecutionNumber
    ) throw OfferEscrowErrors.NotEnoughValue;

    startOfferExecution(
        sender,
        offerExecutionNumber,
        allowedContributorWallets,
        { root: 0, itemCount: 0 },
        takerReceivingWallet,
        min(blockchain.now() + initial.executionAttemptTtl, initial.expiresAt) as uint32,
    );
    assert (
        recordTonDeposit(sender, msgValue, offerExecutionNumber, amount)
    ) throw OfferEscrowErrors.InvalidTerms;
    val accepted = OfferEscrowStorage.load();
    assert (
        accepted.status == OfferEscrowStatus.CollectingTaker &&
        accepted.executionAttempt!.load().deposits.total == amount
    ) throw OfferEscrowErrors.InvalidTerms;

    val continuation = nativeBuyContinuationValue(initial.totalItemCount(), terms.parties);
    sendNativeBuyContinuation(offerExecutionNumber, initial.reserveChangeRecipient(), continuation);
    returnNativeAdmissionAdvance(sender, previousBalance + amount - continuation);
}

// A single-wallet, money-only taker is authenticated by its payment transaction.
// Multi-wallet and NFT takers still use StartOfferExecution.
fun OfferEscrowStorage.bindTaker(
    mutate self,
    takerReceivingWallet: address,
    firstConfirmedWallet: address,
    allowedContributorWallets: OfferWallets,
    deposits: PaymentDeposits,
    nftManifest: NftManifestCommitment = { root: 0, itemCount: 0 },
) {
    val executionAttemptEnd = blockchain.now() + self.executionAttemptTtl;

    self.status = OfferEscrowStatus.CollectingTaker;
    self.executionAttempt = OfferExecutionAttempt {
        nftManifest,
        number: self.offerExecutionNumber,
        allowedContributorWallets,
        confirmedContributorWallets: singleOfferWallet(firstConfirmedWallet),
        takerReceivingWallet,
        validUntil: (executionAttemptEnd < self.expiresAt
            ? executionAttemptEnd
            : self.expiresAt) as uint32,
        deposits,
    }.toCell();
}

fun OfferEscrowStorage.itemRefundReason(self): RefundReason {
    val reason = self.paymentRefundReason();
    return reason == RefundReason.OfferUnavailable ? RefundReason.InvalidItem : reason;
}

fun OfferEscrowStorage.paymentRefundReason(self): RefundReason {
    if (self.status == OfferEscrowStatus.Cancelled) {
        return RefundReason.OfferCancelled;
    }
    if (self.status == OfferEscrowStatus.Settled) {
        return RefundReason.OfferUnavailable;
    }
    if (self.status == OfferEscrowStatus.Expired || blockchain.now() >= self.expiresAt) {
        return RefundReason.OfferExpired;
    }
    val execution = self.executionAttempt;
    if (
        (self.status == OfferEscrowStatus.CollectingTaker) && execution != null &&
        blockchain.now() >= execution.load().validUntil
    ) {
        return RefundReason.ExecutionExpired;
    }
    return RefundReason.OfferUnavailable;
}

fun applyTonDeposit(
    sender: address,
    msgValue: coins,
    offerExecutionNumber: uint32,
    amount: coins,
    reserveValue: coins = 0,
): bool {
    val accepted = recordTonDeposit(sender, msgValue, offerExecutionNumber, amount, reserveValue);
    if (accepted) {
        val storage = OfferEscrowStorage.load();
        settleIfReady(storage);
    }
    return accepted;
}

fun recordTonDeposit(
    sender: address,
    msgValue: coins,
    offerExecutionNumber: uint32,
    amount: coins,
    reserveValue: coins = 0,
): bool {
    var storage = lazy OfferEscrowStorage.load();
    val terms = lazy storage.terms.load();
    val parties = lazy terms.parties.load();
    val paymentCell = terms.payment;
    if (paymentCell == null) {
        refundTon(sender, storage.paymentRefundReason().comment());
        return false;
    }
    val payment = lazy paymentCell.load();
    if (payment.asset != PaymentAsset.Ton) {
        refundTon(sender, RefundReason.InvalidAsset.comment());
        return false;
    }
    if (amount <= 0) {
        refundTon(sender, RefundReason.InvalidPayment.comment());
        return false;
    }
    if (msgValue < amount) {
        refundTon(sender, RefundReason.AmountTooLow.comment());
        return false;
    }

    if (
        storage.status == OfferEscrowStatus.CollectingMaker && payment.payer == OfferSide.Maker &&
        blockchain.now() <
        storage.expiresAt &&
        parties.makerWallets.exists(sender) &&
        offerExecutionNumber == storage.offerExecutionNumber &&
        storage.deposits.load().maker.total + amount <= payment.amount
    ) {
        storage.deposits.addMakerTonDeposit(sender, amount);
        storage.recordMakerReservePayer(sender, reserveValue);
        openIfMakerReady(mutate storage);
        storage.save();
        return true;
    }

    if (
        storage.status == OfferEscrowStatus.Open && payment.payer == OfferSide.Taker &&
        storage.areTermsValidated &&
        terms.takerItemCount == 0 &&
        offerExecutionNumber == storage.offerExecutionNumber &&
        blockchain.now() <
        storage.expiresAt &&
        parties.addresseeWallets.allows(sender) &&
        !parties.isMakerWallet(sender) &&
        amount <= payment.amount
    ) {
        var contributions: MoneyContributions = [];
        contributions.add(sender, amount);
        storage.bindTaker(
            sender,
            sender,
            parties.addresseeWallets.isEmpty()
                ? singleOfferWallet(sender)
                : parties.addresseeWallets,
            { total: amount, contributions },
        );
        storage.save();
        return true;
    }

    val executionAttemptCell = storage.executionAttempt;
    if (
        storage.status == OfferEscrowStatus.CollectingTaker && payment.payer == OfferSide.Taker &&
        executionAttemptCell != null
    ) {
        var executionAttempt = executionAttemptCell.load();
        if (
            executionAttempt.number == offerExecutionNumber &&
            executionAttempt.confirmedContributorWallets.exists(sender) &&
            blockchain.now() <
            executionAttempt.validUntil &&
            executionAttempt.deposits.total + amount <= payment.amount
        ) {
            executionAttempt.deposits.total += amount;
            executionAttempt.deposits.contributions.add(sender, amount);
            storage.executionAttempt = executionAttempt.toCell();
            storage.save();
            return true;
        }
    }

    refundTon(sender, storage.paymentRefundReason().comment());
    return false;
}

// Plain TON payments and structured deposits record the same taker identity.
// The final self-message must not replace the real payer with the escrow address.
fun acceptSaleWithTonTransfer(sender: address, msgValue: coins) {
    val storage = lazy OfferEscrowStorage.load();
    val terms = lazy storage.terms.load();
    val paymentCell = terms.payment;
    if (paymentCell == null) {
        refundTon(sender, storage.paymentRefundReason().comment());
        return;
    }
    val payment = lazy paymentCell.load();
    val parties = lazy terms.parties.load();

    val requiredBalance = storage.requiredSettlementBalance(true);

    if (
        storage.status != OfferEscrowStatus.Open || !storage.areTermsValidated ||
        payment.asset != PaymentAsset.Ton ||
        payment.payer != OfferSide.Taker ||
        terms.takerItemCount != 0 ||
        blockchain.now() >= storage.expiresAt ||
        !parties.addresseeWallets.allows(sender) ||
        parties.isMakerWallet(sender) ||
        msgValue <
        payment.amount ||
        contract.getOriginalBalance() <
        requiredBalance
    ) {
        var reason = storage.paymentRefundReason();
        if (reason == RefundReason.OfferUnavailable) {
            if (payment.asset != PaymentAsset.Ton) {
                reason = RefundReason.InvalidAsset;
            } else if (msgValue < payment.amount) {
                reason = RefundReason.AmountTooLow;
            }
        }
        refundTon(sender, reason.comment());
        return;
    }

    buyWithTon(
        sender,
        msgValue,
        storage.offerExecutionNumber,
        payment.amount,
        parties.addresseeWallets.isEmpty() ? singleOfferWallet(sender) : parties.addresseeWallets,
        sender,
    );
}

fun applyUsdtDepositNotification(wallet: address, notification: JettonTransferNotification) {
    val payer = notification.transferInitiator;
    assert (payer != null) throw OfferEscrowErrors.InvalidMessage;
    refundJettonViaSender(wallet, payer, notification.jettonAmount);
}

fun applyUsdtDeposit(sender: address, depositCell: Cell<UsdtDepositTerms>) {
    authenticateUsdtDeposit(sender, depositCell);
    val deposit = depositCell.load();
    var storage = OfferEscrowStorage.load();
    var deposits = storage.deposits.load().usdt;
    if (deposits.entries.exists(sender)) {
        return;
    }
    val terms = storage.terms.load();
    val paymentCell = terms.payment;
    if (paymentCell == null || blockchain.now() >= storage.expiresAt) {
        return;
    }
    val payment = paymentCell.load();
    if (payment.asset != PaymentAsset.Usdt || !deposits.canAccept(deposit, payment)) {
        return;
    }
    val parties = terms.parties.load();
    if (
        storage.status == OfferEscrowStatus.CollectingMaker && payment.payer == OfferSide.Maker &&
        deposit.offerExecutionNumber == 0 &&
        parties.makerWallets.exists(deposit.contributor)
    ) {
        deposits.add(depositCell);
        storage.deposits.applyMakerUsdtDeposits(deposits);
        openIfMakerReady(mutate storage);
        storage.save();
        return;
    }
    if (
        storage.status == OfferEscrowStatus.Open &&
        deposit.offerExecutionNumber == storage.offerExecutionNumber &&
        payment.payer == OfferSide.Taker &&
        terms.takerItemCount == 0 &&
        storage.areTermsValidated &&
        parties.addresseeWallets.allows(deposit.contributor) &&
        !parties.isMakerWallet(deposit.contributor)
    ) {
        val isFullPrincipal = deposit.purpose == UsdtDepositPurpose.Principal &&
            deposit.amount == payment.amount - payment.marketplaceFee;
        if (deposit.execution != null && isFullPrincipal) {
            if (
                !tryStartOfferExecutionFromUsdtCommitment(
                    deposit.contributor,
                    deposit.execution,
                )
            ) {
                return;
            }
            storage = OfferEscrowStorage.load();
        } else if (deposit.execution == null && isFullPrincipal) {
            storage.bindTaker(
                deposit.contributor,
                deposit.contributor,
                parties.addresseeWallets.isEmpty()
                    ? singleOfferWallet(deposit.contributor)
                    : parties.addresseeWallets,
                { total: 0, contributions: [] },
            );
        } else {
            return;
        }
    }
    val executionAttemptCell = storage.executionAttempt;
    if (
        storage.status != OfferEscrowStatus.CollectingTaker || payment.payer != OfferSide.Taker ||
        executionAttemptCell == null
    ) {
        return;
    }
    var executionAttempt = executionAttemptCell.load();
    if (
        deposit.offerExecutionNumber != executionAttempt.number ||
        blockchain.now() >= executionAttempt.validUntil ||
        !executionAttempt.confirmedContributorWallets.exists(deposit.contributor)
    ) {
        return;
    }
    deposits.add(depositCell);
    storage.deposits.setUsdtDeposits(deposits);
    executionAttempt.deposits.total = deposits.principal + deposits.fee;
    storage.executionAttempt = executionAttempt.toCell();
    storage.save();
    settleIfReady(storage);
}

fun depositSideFee(
    sender: address,
    msgValue: coins,
    offerExecutionNumber: uint32,
    reserveValue: coins = 0,
): bool {
    var storage = OfferEscrowStorage.load();
    val terms = lazy storage.terms.load();
    val parties = lazy terms.parties.load();
    if (
        storage.status == OfferEscrowStatus.CollectingMaker && blockchain.now() <
        storage.expiresAt &&
        offerExecutionNumber == storage.offerExecutionNumber &&
        parties.makerWallets.exists(sender) &&
        terms.makerTonFee > 0 &&
        storage.deposits.load().makerFeePayer == null &&
        msgValue >= terms.makerTonFee
    ) {
        var deposits = storage.deposits.load();
        deposits.makerFeePayer = sender;
        storage.recordMakerReservePayer(sender, reserveValue);
        storage.deposits = deposits.toCell();
        storage.save();
        openIfMakerReady(mutate storage);
        storage.save();
        return true;
    }

    val executionAttemptCell = storage.executionAttempt;
    if (storage.status == OfferEscrowStatus.CollectingTaker && executionAttemptCell != null) {
        var executionAttempt = executionAttemptCell.load();
        if (
            blockchain.now() < storage.expiresAt && blockchain.now() <
            executionAttempt.validUntil &&
            executionAttempt.number == offerExecutionNumber &&
            executionAttempt.confirmedContributorWallets.exists(sender) &&
            terms.takerTonFee > 0 &&
            executionAttempt.feePayer == null &&
            msgValue >= terms.takerTonFee
        ) {
            executionAttempt.feePayer = sender;
            storage.executionAttempt = executionAttempt.toCell();
            storage.save();
            settleIfReady(storage);
            return true;
        }
    }
    refundTon(sender, storage.paymentRefundReason().comment());
    return false;
}

@noinline
fun OfferEscrowStorage.recordMakerReservePayer(
    mutate self,
    sender: address,
    reserveValue: coins,
): bool {
    if (
        self.reserveRefundRecipient != null || reserveValue <= 0 ||
        (self.status != OfferEscrowStatus.CollectingMaker && self.status != OfferEscrowStatus.Open)
    ) {
        return false;
    }
    val terms = self.terms.load();
    if (!terms.parties.load().makerWallets.exists(sender)) {
        return false;
    }
    val payment = terms.payment;

    val makerPrincipal = payment != null && payment.load().payer == OfferSide.Maker &&
        payment.load().asset == PaymentAsset.Ton
        ? payment.load().amount
        : (0 as coins);
    val requiredReserve = self.requiredExecutionBalance(false) + MIN_TONS_FOR_STORAGE -
        makerPrincipal -
        terms.makerTonFee;
    // Deployment nudges and NFT forwarding value cannot claim another payer's reserve.
    if (reserveValue >= requiredReserve) {
        self.reserveRefundRecipient = sender;
        return true;
    }
    return false;
}

fun OfferEscrowStorage.reserveChangeRecipient(self): address {
    return self.reserveRefundRecipient == null
        ? self.terms.load().parties.load().makerReceivingWallet
        : self.reserveRefundRecipient;
}

fun depositEscrowReserve(sender: address, reserveValue: coins) {
    var storage = lazy OfferEscrowStorage.load();
    if (storage.isClosed()) {
        if (sender == contract.getAddress()) {
            return;
        }
        refundTon(sender, GAS_REFUND_COMMENT);
        return;
    }
    if (storage.recordMakerReservePayer(sender, reserveValue)) {
        storage.save();
    }
    if (storage.status == OfferEscrowStatus.CollectingMaker) {
        // Initial funding pays for lot validation before inexpensive NFT notifications arrive.
        // Missing NFTs or principal still keep the escrow in CollectingMaker.
        if (openIfMakerReady(mutate storage)) {
            storage.save();
        }
        return;
    }
    settleIfReady(storage);
}

fun settleIfReady(storage: OfferEscrowStorage) {
    if (storage.status != OfferEscrowStatus.CollectingTaker || !storage.areTermsValidated) {
        return;
    }
    val executionAttemptCell = storage.executionAttempt;
    if (executionAttemptCell == null) {
        return;
    }

    val executionAttempt = lazy executionAttemptCell.load();
    if (blockchain.now() >= executionAttempt.validUntil || blockchain.now() >= storage.expiresAt) {
        return;
    }
    val terms = lazy storage.terms.load();
    val items = lazy storage.items.load();
    val progress = storage.itemProgress(items);
    val paymentCell = terms.payment;
    var takerPaymentReady = true;
    if (paymentCell != null) {
        val payment = lazy paymentCell.load();
        takerPaymentReady = payment.payer != OfferSide.Taker ||
            executionAttempt.deposits.total == payment.amount;
    }
    if (
        !progress.isValid || !progress.isTakerComplete || !takerPaymentReady ||
        (terms.takerTonFee > 0 && executionAttempt.feePayer == null)
    ) {
        return;
    }
    if (contract.getOriginalBalance() < storage.requiredSettlementBalance(true)) {
        return;
    }

    finishSettlement(storage);
}

fun executionAttemptReceivingWallet(storage: OfferEscrowStorage): address {
    val executionAttempt = storage.executionAttempt;
    assert (executionAttempt != null) throw OfferEscrowErrors.InvalidTerms;
    return executionAttempt.load().takerReceivingWallet;
}

@noinline
fun paymentRecipient(
    parties: OfferEscrowParties,
    payment: PaymentTerms,
    takerReceivingWallet: address,
): address {
    return payment.payer == OfferSide.Maker ? takerReceivingWallet : parties.makerReceivingWallet;
}

fun currentPaymentRecipient(storage: OfferEscrowStorage, payment: PaymentTerms): address {
    val terms = lazy storage.terms.load();
    val parties = lazy terms.parties.load();
    return paymentRecipient(parties, payment, executionAttemptReceivingWallet(storage));
}

fun startUsdtPayout(mutate storage: OfferEscrowStorage) {
    val terms = storage.terms.load();
    val payment = terms.payment!.load();
    var deposits = storage.deposits.load().usdt;
    assert (
        deposits.count > 0 && deposits.principal == payment.amount - payment.marketplaceFee &&
        deposits.fee == payment.marketplaceFee
    ) throw OfferEscrowErrors.InvalidTerms;

    storage.status = OfferEscrowStatus.AwaitingPayoutConfirmation;
    storage.payoutQueryId = ((storage.offerExecutionNumber as uint64) << 32) + 1;
    storage.automaticRecoveryBudget = automaticUsdtSettlementRetryReserve(
        deposits.count,
        deposits.termsPayloadBits,
        deposits.termsPayloadCells,
    );
    deposits.assignRetryable(
        currentPaymentRecipient(storage, payment),
        terms.config.load().feeTreasury,
        true,
    );
    storage.deposits.setUsdtDeposits(deposits);
    storage.save();
}

fun selectFundedUsdtHolding(
    sender: address,
    msgValue: coins,
    depositCell: Cell<UsdtDepositTerms>,
    attempt: uint64,
) {
    authenticateUsdtHolding(sender, depositCell, attempt);
    var storage = OfferEscrowStorage.load();
    val deposit = depositCell.load();
    val isCommitting = storage.status == OfferEscrowStatus.AwaitingPayoutConfirmation ||
        storage.status == OfferEscrowStatus.PayoutConfirmed ||
        storage.status == OfferEscrowStatus.Settled;

    reserveGramsOnBalance(
        max(0, contract.getOriginalBalance() - msgValue),
        RESERVE_MODE_EXACT_AMOUNT,
    );
    if (!isCommitting) {
        assert (
            storage.isClosed() ||
            (deposit.side == OfferSide.Taker && deposit.offerExecutionNumber <
                storage.offerExecutionNumber)
        ) throw UsdtDepositVaultErrors.DecisionPending;
        refundUsdtHolding(depositCell, attempt, storage.paymentRefundReason(), msgValue);
        return;
    }
    var deposits = storage.deposits.load().usdt;
    val isSelected = deposits.selectHolding(sender, depositCell, attempt);
    storage.deposits.setUsdtDeposits(deposits);
    // Persist the winner before any child can become beneficiary-owned. A lost parent, receipt,
    // or assignment message can only restore this same winner, never select a second principal.
    storage.save();
    if (!isSelected) {
        refundUsdtHolding(depositCell, attempt, RefundReason.InvalidPayment, msgValue);
        return;
    }
    val terms = storage.terms.load();
    val payment = terms.payment!.load();
    selectUsdtHolding(
        depositCell,
        attempt,
        usdtDepositBeneficiary(
            deposit,
            currentPaymentRecipient(storage, payment),
            terms.config.load().feeTreasury,
        ),
        msgValue,
    );
}

fun confirmUsdtDeposit(
    sender: address,
    depositCell: Cell<UsdtDepositTerms>,
    beneficiary: address,
    holdingAttempt: uint64,
) {
    authenticateUsdtHolding(sender, depositCell, holdingAttempt);
    var storage = OfferEscrowStorage.load();
    if (
        storage.status == OfferEscrowStatus.PayoutConfirmed ||
        storage.status == OfferEscrowStatus.Settled
    ) {
        return;
    }
    assert (
        storage.status == OfferEscrowStatus.AwaitingPayoutConfirmation
    ) throw OfferEscrowErrors.WrongPayoutConfirmation;
    val terms = storage.terms.load();
    val payment = terms.payment!.load();
    assert (
        beneficiary ==
        usdtDepositBeneficiary(
            depositCell.load(),
            currentPaymentRecipient(storage, payment),
            terms.config.load().feeTreasury,
        )
    ) throw OfferEscrowErrors.WrongPayoutConfirmation;
    var deposits = storage.deposits.load().usdt;
    deposits.confirmAssignment(sender, depositCell, holdingAttempt);
    storage.deposits.setUsdtDeposits(deposits);
    if (deposits.assignedCount == deposits.count) {
        storage.status = OfferEscrowStatus.PayoutConfirmed;
        // All selected holdings have acknowledged assignment. Final settlement returns
        // unused TON to the reserve payer.
        storage.automaticRecoveryBudget = 0;
    }
    storage.save();
    if (storage.status == OfferEscrowStatus.PayoutConfirmed) {
        scheduleSettlementResume(storage.payoutQueryId);
    }
}

fun resolveUsdtDeposit(msgValue: coins, depositCell: Cell<UsdtDepositTerms>) {
    val deposit = depositCell.load();
    assert (
        deposit.escrow == contract.getAddress() && deposit.amount > 0
    ) throw UsdtDepositVaultErrors.InvalidTerms;
    assert (msgValue >= USDT_DEPOSIT_RESOLVE_VALUE) throw OfferEscrowErrors.NotEnoughValue;
    reserveGramsOnBalance(
        max(0, contract.getOriginalBalance() - msgValue),
        RESERVE_MODE_EXACT_AMOUNT,
    );
    val storage = OfferEscrowStorage.load();
    val deposits = storage.deposits.load().usdt;
    val isRecorded = deposits.entries.exists(usdtDepositInit(depositCell).calculateAddress());
    val isCommitting = storage.status == OfferEscrowStatus.AwaitingPayoutConfirmation ||
        storage.status == OfferEscrowStatus.PayoutConfirmed ||
        storage.status == OfferEscrowStatus.Settled;
    if (isCommitting && isRecorded) {
        val terms = storage.terms.load();
        val payment = terms.payment!.load();
        restoreUsdtDepositAssignment(
            depositCell,
            usdtDepositBeneficiary(
                deposit,
                currentPaymentRecipient(storage, payment),
                terms.config.load().feeTreasury,
            ),
            deposits
                .entries
                .get(usdtDepositInit(depositCell).calculateAddress())
                .loadValue()
                .selectedAttempt,
            msgValue - grams("0.03"),
        );
        return;
    }
    // A future/current unrecorded deposit may still be accepted. Returning it now
    // would race that receipt. An old executionAttempt or terminal decision cannot revive it.
    assert (
        storage.isClosed() || isCommitting ||
        (deposit.side == OfferSide.Taker && deposit.offerExecutionNumber <
            storage.offerExecutionNumber)
    ) throw UsdtDepositVaultErrors.DecisionPending;
    refundUsdtDeposit(
        depositCell,
        TextComment { text: storage.paymentRefundReason().comment() }.toCell(),
    );
}

fun scheduleSettlementResume(
    queryId: uint64,
    readiness: bool = false,
    expectedVaultCount: int = 0,
) {
    val storage = lazy OfferEscrowStorage.load();
    // Finalization retains vault history for evidence but does not repeat assignments.
    var vaultCount = storage.status == OfferEscrowStatus.PayoutConfirmed
        ? 0
        : storage.deposits.load().usdt.count as int;
    if (readiness) {
        vaultCount = max(vaultCount, expectedVaultCount);
    }
    val resume = createMessage({
        bounce: BounceMode.NoBounce,
        dest: contract.getAddress(),

        value: readiness
            ? nftReadinessValue(storage.totalItemCount(), vaultCount)
            : storage.status == OfferEscrowStatus.PayoutConfirmed
                ? usdtFinalizationValue(storage.totalItemCount())
                : nftSettlementResumeValue(vaultCount),

        body: ResumeSettlement { queryId },
    });
    resume.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun finishSettlement(original: OfferEscrowStorage) {
    finishSettlementTo(original, executionAttemptReceivingWallet(original));
}

fun finishSettlementTo(original: OfferEscrowStorage, takerReceivingWallet: address) {
    var storage = original;
    val terms = lazy storage.terms.load();
    val parties = lazy terms.parties.load();
    val paymentCell = terms.payment;
    val deposits = storage.deposits.load();

    if (
        storage.status != OfferEscrowStatus.AwaitingNftDelivery &&
        storage.status != OfferEscrowStatus.PayoutConfirmed
    ) {
        storage.status = OfferEscrowStatus.AwaitingNftDelivery;
        storage.settledTakerWallet = takerReceivingWallet;
        storage.save();
        scheduleNftHandover(storage.totalItemCount());
        return;
    }
    assert (deposits.nftDeliveries.isEmpty()) throw OfferEscrowErrors.NftDeliveryPending;
    storage.status = OfferEscrowStatus.Settled;
    storage.closedAt = blockchain.now();
    storage.save();

    var treasuryAmount = (terms.makerTonFee + terms.takerTonFee) as coins;
    if (paymentCell != null) {
        val payment = lazy paymentCell.load();
        if (payment.asset == PaymentAsset.Ton) {
            sendCoins(
                paymentRecipient(parties, payment, takerReceivingWallet),
                payment.amount - payment.marketplaceFee,
                SETTLEMENT_PAYMENT_COMMENT,
            );
            treasuryAmount += payment.marketplaceFee;
        }
    }
    if (treasuryAmount > 0) {
        val config = lazy terms.config.load();
        sendCoins(
            config.feeTreasury,
            treasuryAmount,
            MARKETPLACE_FEE_COMMENT,
        );
    }
    returnRecoveryChange(storage);
    commitContractDataAndActions();
}

// Storage already fixes the recipient and amount, so anyone may fund continuation
// without gaining control over either payout parameter.
fun resumeSettlement(msgValue: coins) {
    var storage = OfferEscrowStorage.load();
    if (storage.status == OfferEscrowStatus.CollectingMaker) {
        openIfMakerReady(mutate storage);
        storage.save();
        return;
    }
    if (storage.status == OfferEscrowStatus.CollectingTaker) {
        settleIfReady(storage);
        return;
    }
    if (storage.status == OfferEscrowStatus.AwaitingNftDelivery) {
        if (storage.deposits.load().nftSettlementStartedLt == 0) {
            stageNftHandover(storage);
            return;
        }
        assert (
            storage.deposits.load().nftDeliveries.isEmpty()
        ) throw OfferEscrowErrors.NftDeliveryPending;
        finalizeDeliveredNftSettlement(storage);
        return;
    }
    if (storage.status == OfferEscrowStatus.PayoutConfirmed) {
        finishSettlement(storage);
        return;
    }
    assert (
        storage.status == OfferEscrowStatus.AwaitingPayoutConfirmation
    ) throw OfferEscrowErrors.SettlementNotResumable;
    var deposits = storage.deposits.load().usdt;
    val requiredValue = deposits.requiredAssignmentResumeValue();
    assert (requiredValue > 0) throw OfferEscrowErrors.SettlementNotResumable;
    assert (msgValue >= requiredValue) throw OfferEscrowErrors.NotEnoughValue;
    reserveGramsOnBalance(
        max(0, contract.getOriginalBalance() - msgValue),
        RESERVE_MODE_EXACT_AMOUNT,
    );
    val terms = storage.terms.load();
    val payment = terms.payment!.load();
    deposits.assignRetryable(
        currentPaymentRecipient(storage, payment),
        terms.config.load().feeTreasury,
        false,
    );
    storage.deposits.setUsdtDeposits(deposits);
    storage.save();
}

@inline
fun OfferEscrowStorage.assertMayExternallyResumeSettlement(
    self,
    expectedOfferId: uint128,
    expectedPayoutQueryId: uint64,
    vault: address,
) {
    assert (
        self.terms.load().offerId == expectedOfferId && self.payoutQueryId == expectedPayoutQueryId
    ) throw OfferEscrowErrors.InvalidTerms;
    val deposit = self.deposits.load().usdt.entries.get(vault);
    assert (deposit.isFound) throw OfferEscrowErrors.InvalidTerms;
    if (self.status == OfferEscrowStatus.PayoutConfirmed) {
        assertExternalTransitionReserve(
            self.terms,
            self.deposits,
            self.automaticRecoveryBudget,
            self.executionAttempt,
            self.status,
            false,
        );
        return;
    }
    assert (
        self.status == OfferEscrowStatus.AwaitingPayoutConfirmation
    ) throw OfferEscrowErrors.SettlementNotResumable;
    val record = deposit.loadValue();
    assert (record.isRetryable(true)) throw OfferEscrowErrors.AutomaticRecoveryUnavailable;
    assert (
        self.automaticRecoveryBudget >=
        automaticUsdtSettlementRetryReserve(
            1,
            record.termsPayloadBits,
            record.termsPayloadCells,
        ) &&
        contract.getOriginalBalance() >= self.automaticRecoveryBudget + self.externalPaidTonFees()
    ) throw OfferEscrowErrors.AutomaticRecoveryUnavailable;
}

fun resumeSettlementFromReserve(original: OfferEscrowStorage, vault: address) {
    var storage = original;
    if (storage.status == OfferEscrowStatus.PayoutConfirmed) {
        finishSettlement(storage);
        return;
    }
    val retriedDeposit = storage.deposits.load().usdt.entries.get(vault).loadValue();
    val retryBudget = automaticUsdtSettlementRetryReserve(
        1,
        retriedDeposit.termsPayloadBits,
        retriedDeposit.termsPayloadCells,
    );
    reserveGramsOnBalance(
        max(0, contract.getOriginalBalance() - storage.automaticRecoveryBudget),
        RESERVE_MODE_EXACT_AMOUNT,
    );
    storage.automaticRecoveryBudget -= retryBudget;
    val terms = storage.terms.load();
    val payment = terms.payment!.load();
    var deposits = storage.deposits.load().usdt;
    deposits.assignOne(
        vault,
        currentPaymentRecipient(storage, payment),
        terms.config.load().feeTreasury,
        true,
    );
    storage.deposits.setUsdtDeposits(deposits);
    storage.save();
}

fun releaseOfferExecutionAttempt(sender: address, expectedNumber: uint32) {
    val storage = lazy OfferEscrowStorage.load();
    assert (storage.status == OfferEscrowStatus.CollectingTaker) throw OfferEscrowErrors.NotOpen;
    assert (
        expectedNumber == storage.offerExecutionNumber
    ) throw OfferEscrowErrors.ExecutionAttemptMoved;
    assert (blockchain.now() < storage.expiresAt) throw OfferEscrowErrors.OfferExpired;

    val executionAttemptCell = storage.executionAttempt;
    assert (executionAttemptCell != null) throw OfferEscrowErrors.NotOpen;
    val executionAttempt = lazy executionAttemptCell.load();
    if (blockchain.now() < executionAttempt.validUntil) {
        assert (
            executionAttempt.confirmedContributorWallets.exists(sender)
        ) throw OfferEscrowErrors.NotAllowedToRelease;
    }
    assert (
        storage.offerExecutionNumber < 0xFFFFFFFF
    ) throw OfferEscrowErrors.OfferExecutionNumberExhausted;

    releaseCurrentExecutionAttempt(storage);
}

fun OfferEscrowStorage.assertMayExternallyReleaseExecution(
    self,
    expectedOfferId: uint128,
    expectedNumber: uint32,
) {
    assert (self.terms.load().offerId == expectedOfferId) throw OfferEscrowErrors.InvalidTerms;
    assert (self.status == OfferEscrowStatus.CollectingTaker) throw OfferEscrowErrors.NotOpen;
    assert (
        expectedNumber == self.offerExecutionNumber
    ) throw OfferEscrowErrors.ExecutionAttemptMoved;
    assert (blockchain.now() < self.expiresAt) throw OfferEscrowErrors.OfferExpired;
    assert (
        self.offerExecutionNumber < 0xFFFFFFFF
    ) throw OfferEscrowErrors.OfferExecutionNumberExhausted;
    val executionAttempt = self.executionAttempt;
    assert (executionAttempt != null) throw OfferEscrowErrors.NotOpen;
    assert (
        blockchain.now() >= executionAttempt.load().validUntil
    ) throw OfferEscrowErrors.NotAllowedToRelease;
}

fun releaseCurrentExecutionAttempt(original: OfferEscrowStorage) {
    var storage = original;
    val executionAttemptCell = storage.executionAttempt;
    // Both entrypoints establish an execution attempt before reaching this transition.
    assert (executionAttemptCell != null) throw OfferEscrowErrors.NotOpen;
    val executionAttempt = lazy executionAttemptCell.load();

    assert (
        storage.deposits.load().nftDeliveries.isEmpty()
    ) throw OfferEscrowErrors.NftDeliveryPending;

    val releasedStorage = storage;
    var items = storage.items.load();
    var deposits = storage.deposits.load();
    deposits.nftDeliveries.returnDeposits(items.taker, RefundReason.ExecutionExpired);
    var progress = deposits.itemProgress();
    progress.takerNftDeposited = 0;
    progress.exactExecutionHash = null;
    deposits.nftProgress = progress.toCell();
    items.taker = items.takerTemplate;
    storage.deposits = deposits.toCell();
    storage.items = items.toCell();
    storage.status = OfferEscrowStatus.Open;
    storage.offerExecutionNumber += 1;
    storage.executionAttempt = null;
    val payment = storage.terms.load().payment;
    if (payment != null && payment.load().payer == OfferSide.Taker) {
        storage.deposits.setUsdtDeposits(UsdtDeposits {});
    }
    storage.save();
    var nativeRefunds: MoneyContributions = [];
    collectExecutionAttemptMoneyRefunds(
        releasedStorage.terms,
        deposits.usdt,
        executionAttempt,
        mutate nativeRefunds,
        RefundReason.ExecutionExpired,
    );
    refundNativeContributions(nativeRefunds, RefundReason.ExecutionExpired);
}

fun collectExecutionAttemptMoneyRefunds(
    termsCell: Cell<OfferEscrowTerms>,
    usdtDeposits: UsdtDeposits,
    executionAttempt: OfferExecutionAttempt,
    mutate nativeRefunds: MoneyContributions,
    reason: RefundReason,
) {
    val terms = lazy termsCell.load();
    val paymentCell = terms.payment;
    if (paymentCell != null) {
        val payment = lazy paymentCell.load();
        if (payment.payer == OfferSide.Taker && executionAttempt.deposits.total > 0) {
            if (payment.asset == PaymentAsset.Usdt) {
                usdtDeposits.refund(reason);
            } else {
                nativeRefunds.addAll(executionAttempt.deposits.contributions);
            }
        }
    }
    if (executionAttempt.feePayer != null && terms.takerTonFee > 0) {
        nativeRefunds.add(executionAttempt.feePayer, terms.takerTonFee);
    }
}

fun cancelOffer(sender: address) {
    val storage = lazy OfferEscrowStorage.load();
    val terms = lazy storage.terms.load();
    val parties = lazy terms.parties.load();
    assert (parties.makerWallets.exists(sender)) throw OfferEscrowErrors.NotMaker;
    storage.assertMayCancel();
    closeOffer(storage, OfferEscrowStatus.Cancelled);
}

@inline
fun OfferEscrowStorage.assertMakerCancellation(
    self,
    signature: bits512,
    signed: Cell<TonConnectMakerCancellation>,
) {
    assertMakerCancellationForTerms(self.terms, signature, signed);
}

@inline
fun assertMakerCancellationForTerms(
    termsCell: Cell<OfferEscrowTerms>,
    signature: bits512,
    signed: Cell<TonConnectMakerCancellation>,
) {
    val terms = lazy termsCell.load();
    val parties = lazy terms.parties.load();
    val policy = parties.makerCancellation;
    assert (policy != null) throw OfferEscrowErrors.MakerCancellationUnavailable;
    assert (
        policy.load().accepts(signature, signed, terms.offerId)
    ) throw OfferEscrowErrors.InvalidMakerCancellation;
}

@inline
fun OfferEscrowStorage.assertMayCancel(self) {
    assertMayCancelStatus(self.status);
}

@inline
fun assertMayCancelStatus(status: OfferEscrowStatus) {
    assert (!status.isClosed()) throw OfferEscrowErrors.AlreadyClosed;
    assert (
        status != OfferEscrowStatus.AwaitingNftDelivery &&
        status != OfferEscrowStatus.AwaitingPayoutConfirmation &&
        status != OfferEscrowStatus.PayoutFailed &&
        status != OfferEscrowStatus.PayoutConfirmed
    ) throw OfferEscrowErrors.SettlementInProgress;
}

fun expireOffer() {
    val storage = lazy OfferEscrowStorage.load();
    storage.assertMayExpire();
    closeOffer(storage, OfferEscrowStatus.Expired);
}

fun OfferEscrowStorage.assertMayExpire(self) {
    assert (!self.isClosed()) throw OfferEscrowErrors.AlreadyClosed;
    assert (blockchain.now() >= self.expiresAt) throw OfferEscrowErrors.OfferNotExpired;
    assert (
        self.status != OfferEscrowStatus.AwaitingNftDelivery &&
        self.status != OfferEscrowStatus.AwaitingPayoutConfirmation &&
        self.status != OfferEscrowStatus.PayoutFailed &&
        self.status != OfferEscrowStatus.PayoutConfirmed
    ) throw OfferEscrowErrors.SettlementInProgress;
}

fun OfferEscrowStorage.assertMayExternallyExpire(
    self,
    expectedOfferId: uint128,
    expectedExpiresAt: uint32,
) {
    assert (
        self.terms.load().offerId == expectedOfferId && self.expiresAt == expectedExpiresAt
    ) throw OfferEscrowErrors.InvalidTerms;
    self.assertMayExpire();
}

fun closeOffer(original: OfferEscrowStorage, closedAs: OfferEscrowStatus) {
    var storage = original;
    val reason = closedAs == OfferEscrowStatus.Expired
        ? RefundReason.OfferExpired
        : RefundReason.OfferCancelled;
    val terms = lazy storage.terms.load();
    val items = lazy storage.items.load();
    val paymentCell = terms.payment;
    val executionAttempt = storage.executionAttempt;
    var deposits = storage.deposits.load();

    val preserveAdmissionProbes = !deposits.nftDeliveries.isEmpty();
    storage.status = closedAs;
    storage.closedAt = blockchain.now();
    val deliveryCount = deposits
        .nftDeliveries
        .returnEachToItsDepositor(items.maker, reason, preserveAdmissionProbes) +
        deposits
            .nftDeliveries
            .returnEachToItsDepositor(items.taker, reason, preserveAdmissionProbes);
    storage.automaticRecoveryBudget = automaticNftDeliveryRetryReserve(
        deliveryCount,
    );
    storage.deposits = deposits.toCell();
    storage.save();

    var nativeRefunds: MoneyContributions = [];
    val makerFeePayer = deposits.makerFeePayer;
    if (makerFeePayer != null && terms.makerTonFee > 0) {
        nativeRefunds.add(makerFeePayer, terms.makerTonFee);
    }
    if (paymentCell != null) {
        val payment = lazy paymentCell.load();
        if (payment.payer == OfferSide.Maker && deposits.maker.total > 0) {
            if (payment.asset == PaymentAsset.Usdt) {
                deposits.usdt.refund(reason);
            } else {
                nativeRefunds.addAll(deposits.maker.contributions);
            }
        }
    }
    if (executionAttempt != null) {
        collectExecutionAttemptMoneyRefunds(
            storage.terms,
            deposits.usdt,
            executionAttempt.load(),
            mutate nativeRefunds,
            reason,
        );
    }
    refundNativeContributions(nativeRefunds, reason);
    returnRecoveryChange(storage);
}

fun refundContributions(
    asset: PaymentAsset,
    contributions: MoneyContributions,
    reason: RefundReason,
) {
    if (asset == PaymentAsset.Ton) {
        refundNativeContributions(contributions, reason);
        return;
    }
    var contribution = contributions.findFirst();
    while (contribution.isFound) {
        val source = contribution.getKey();
        val amount = contribution.loadValue();
        sendJetton(
            deriveUsdtWalletFor(contract.getAddress()),
            source,
            amount,
            source,
            reason.comment(),
        );
        contribution = contributions.iterateNext(contribution);
    }
}

fun refundNativeContributions(contributions: MoneyContributions, reason: RefundReason) {
    val comment = reason.comment();
    var contribution = contributions.findFirst();
    while (contribution.isFound) {
        sendCoins(contribution.getKey(), contribution.loadValue(), comment);
        contribution = contributions.iterateNext(contribution);
    }
}

fun depositedBy(items: ItemDeposits, nft: address): address? {
    val entry = items.get(nft);
    if (!entry.isFound) {
        return null;
    }
    val deposit = entry.loadValue();
    return deposit.depositor != null ? deposit.depositor : deposit.refundRecipient;
}

@noinline
fun nftRecoveryRecipient(storage: OfferEscrowStorage, nft: address): address? {
    val items = lazy storage.items.load();
    val makerDepositor = depositedBy(items.maker, nft);
    if (makerDepositor != null) {
        if (!storage.isClosed()) {
            return null;
        }
        if (storage.status != OfferEscrowStatus.Settled) {
            return makerDepositor;
        }
        return storage.settledTakerWallet;
    }

    val takerDepositor = depositedBy(items.taker, nft);
    if (takerDepositor != null) {
        if (!storage.isClosed()) {
            return null;
        }
        val parties = lazy storage.terms.load().parties.load();
        return storage.status == OfferEscrowStatus.Settled
            ? parties.makerReceivingWallet
            : takerDepositor;
    }
    val refund = storage.deposits.load().nftDeliveries.get(nft);
    return refund.isFound ? refund.loadValue().recipient : null;
}

// Refunding an unrecorded NFT requires proof against the accepted root. The sponsor funds
// the ordinary retry; the execution manifest and contribution counts remain unchanged.
fun proveNftRefund(nft: address, recipient: address, proof: Cell<NftManifestProof>) {
    var storage = OfferEscrowStorage.load();
    assert (
        storage.isClosed() && storage.status != OfferEscrowStatus.Settled &&
        storage.executionAttempt != null
    ) throw OfferEscrowErrors.NotRecoverableNft;
    assert (
        !(storage.items.load().maker.exists(nft) || !storage.items.load().taker.exists(nft))
    ) throw OfferEscrowErrors.NotRecoverableNft;
    val manifest = storage.executionAttempt.load().nftManifest;
    assert (manifest.proves(nft, recipient, proof)) throw OfferEscrowErrors.NotRecoverableNft;
    var deposits = storage.deposits.load();
    val known = deposits.nftDeliveries.get(nft);
    if (known.isFound) {
        assert (known.loadValue().recipient == recipient) throw OfferEscrowErrors.NotRecoverableNft;
        return;
    }
    deposits
        .nftDeliveries
        .set(
            nft,
            NftDelivery {
                recipient,
                queryId: 0,
                status: NftDeliveryStatus.Failed,
                comment: TextComment { text: storage.paymentRefundReason().comment() }.toCell(),
            },
        );
    storage.deposits = deposits.toCell();
    storage.save();
}

// Caller-funded recovery of a known maker NFT whose intake notification was lost.
// A static-data response only drains the probe: only ownership_assigned records custody.
@noinline
fun tryMakerAdmissionRecovery(sender: address, msgValue: coins, nft: address): bool {
    var storage = OfferEscrowStorage.load();
    val maker = storage.items.load().maker;
    val slot = maker.get(nft);
    if (!slot.isFound) {
        return false;
    }
    val terms = lazy storage.terms.load();
    var deposits = storage.deposits.load();
    val existing = deposits.nftDeliveries.get(nft);
    val pendingProbe = existing.isFound && existing.loadValue().isAdmissionProbe();
    if (!pendingProbe && storage.status != OfferEscrowStatus.CollectingMaker) {
        if (
            storage.status == OfferEscrowStatus.Open && slot.loadValue().isDeposited() &&
            terms.parties.load().makerWallets.exists(sender)
        ) {
            reserveCallerOriginalBalance(msgValue);
            returnCallerChange(sender);
            return true;
        }
        return false;
    }
    assert (terms.parties.load().makerWallets.exists(sender)) throw OfferEscrowErrors.NotMaker;
    val vaults = paymentUsdtVaultCount(terms.payment, deposits.usdt.count);
    assert (
        msgValue >= requiredNftAdmissionRecoveryValue(storage.totalItemCount(), vaults)
    ) throw OfferEscrowErrors.NotEnoughValue;
    if (pendingProbe) {
        val pending = existing.loadValue();
        assert (
            pending.sponsor != null && pending.sponsor == sender
        ) throw OfferEscrowErrors.NotMaker;
        reserveCallerOriginalBalance(msgValue);
        returnCallerChange(sender);
        return true;
    }
    if (slot.loadValue().isDeposited()) {
        reserveCallerOriginalBalance(msgValue);
        returnCallerChange(sender);
        return true;
    }
    assert (
        blockchain.now() < storage.expiresAt && storage.areTermsValidated
    ) throw OfferEscrowErrors.InvalidTerms;
    val owner = slot.loadValue().refundRecipient;
    assert (
        owner != null && terms.parties.load().makerWallets.exists(owner)
    ) throw OfferEscrowErrors.NotRecoverableNft;
    assert (!existing.isFound) throw OfferEscrowErrors.NftDeliveryPending;
    val queryId = blockchain.logicalTime() as uint64;
    deposits
        .nftDeliveries
        .set(
            nft,
            {
                recipient: contract.getAddress(),
                queryId,
                sponsor: sender,
            },
        );
    storage.deposits = deposits.toCell();
    storage.save();
    sendFundedAdmissionProbe(
        nft,
        sender,
        msgValue,
        queryId,
        storage.totalItemCount(),
        vaults,
    );
    return true;
}

@noinline
fun applyNftAdmissionReceipt(
    mutate storage: OfferEscrowStorage,
    nft: address,
    previousOwner: address,
    queryId: uint64,
    msgValue: coins,
    creditTaker: bool = false,
) {
    var deposits = storage.deposits.load();
    var pending = deposits.nftDeliveries.get(nft).loadValue();
    val isMaker = storage.items.load().maker.exists(nft);
    var item = isMaker
        ? storage.items.load().maker.get(nft).loadValue()
        : storage.items.load().taker.get(nft).loadValue();
    val originalOwner = item.refundRecipient!;
    val selfProof = previousOwner == contract.getAddress() && queryId == pending.queryId;
    val originalReceipt = previousOwner == originalOwner;
    if (!selfProof && !originalReceipt) {
        return;
    }
    if (selfProof) {
        reserveCallerOriginalBalance(msgValue);
    }
    pending.hasReceipt = true;
    if (
        (isMaker || creditTaker) && blockchain.now() < storage.expiresAt && !item.isDeposited() &&
        (isMaker
            ? storage.status == OfferEscrowStatus.CollectingMaker
            : storage.status == OfferEscrowStatus.CollectingTaker &&
                storage.executionAttempt != null &&
                blockchain.now() <
                storage.executionAttempt!.load().validUntil)
    ) {
        item.depositor = originalOwner;
        var items = storage.items.load();
        if (isMaker) {
            items.maker.set(nft, item);
        } else {
            items.taker.set(nft, item);
        }
        storage.items = items.toCell();
        storage.deposits.recordNftDeposit(isMaker ? OfferSide.Maker : OfferSide.Taker);
        deposits = storage.deposits.load();
    }
    deposits.nftDeliveries.set(nft, pending);
    storage.deposits = deposits.toCell();
    storage.save();
    // Original ordinary NFT forward remains the maker's regular funding credit.
    if (selfProof) {
        returnCallerChange(pending.sponsor!);
    }
}

@noinline
fun finishNftAdmissionFence(nft: address, queryId: uint64, msgValue: coins): bool {
    var storage = OfferEscrowStorage.load();
    var deposits = storage.deposits.load();
    val existing = deposits.nftDeliveries.get(nft);
    if (
        !existing.isFound || queryId == 0 || existing.loadValue().queryId != queryId ||
        !existing.loadValue().isAdmissionProbe()
    ) {
        return false;
    }
    val pending = existing.loadValue();
    val isMaker = storage.items.load().maker.exists(nft);
    val owner = (isMaker
        ? storage.items.load().maker.get(nft).loadValue()
        : storage.items.load().taker.get(nft).loadValue()).refundRecipient!;
    val attemptExpired = !isMaker &&
        (storage.executionAttempt == null ||
            blockchain.now() >= storage.executionAttempt.load().validUntil);
    reserveCallerOriginalBalance(msgValue);
    if (
        !isMaker && pending.hasReceipt && !storage.isClosed() && !attemptExpired &&
        blockchain.now() <
        storage.expiresAt
    ) {
        applyNftAdmissionReceipt(
            mutate storage,
            nft,
            owner,
            pending.queryId,
            0,
            true,
        );
        deposits = storage.deposits.load();
    }
    deposits.nftDeliveries.delete(nft);
    storage.deposits = deposits.toCell();
    storage.save();
    if (pending.hasReceipt) {
        if (storage.isClosed() || blockchain.now() >= storage.expiresAt) {
            deposits
                .nftDeliveries
                .set(
                    nft,
                    {
                        recipient: owner,
                        queryId: blockchain.logicalTime() as uint64,
                        sponsor: pending.sponsor,
                    },
                );
            storage.deposits = deposits.toCell();
            storage.save();
            sendNft(nft, owner, contract.getAddress(), null);
        } else if (storage.status == OfferEscrowStatus.CollectingMaker) {
            openIfMakerReady(
                mutate storage,
                max(0, contract.getOriginalBalance() - msgValue) as coins,
            );
            storage.save();
        } else if (!attemptExpired && storage.status == OfferEscrowStatus.CollectingTaker) {
            if (deposits.nftDeliveries.isEmpty()) {
                scheduleSettlementResume(
                    blockchain.logicalTime() as uint64,
                    true,
                    paymentUsdtVaultCount(storage.terms.load().payment, 0),
                );
            }
        }
    }
    returnCallerChange(pending.sponsor!);
    return true;
}

// Refund authority comes only from the accepted execution manifest, never the funding wallet.
fun recoverTakerAdmission(
    sender: address,
    msgValue: coins,
    nft: address,
    recipient: address,
    proof: Cell<NftManifestProof>,
    expectedNumber: uint32,
) {
    var storage = OfferEscrowStorage.load();
    assert (
        storage.status == OfferEscrowStatus.CollectingTaker && storage.executionAttempt != null &&
        blockchain.now() <
        storage.expiresAt
    ) throw OfferEscrowErrors.NotOpen;
    val attempt = storage.executionAttempt!.load();
    assert (
        expectedNumber == storage.offerExecutionNumber && expectedNumber == attempt.number
    ) throw OfferEscrowErrors.ExecutionAttemptMoved;
    assert (
        blockchain.now() < attempt.validUntil && sender == recipient &&
        attempt.allowedContributorWallets.exists(sender)
    ) throw OfferEscrowErrors.InvalidContributorSet;
    assert (
        !storage.items.load().maker.exists(nft) && attempt.nftManifest.proves(nft, recipient, proof)
    ) throw OfferEscrowErrors.NotRecoverableNft;
    var deposits = storage.deposits.load();
    val vaults = paymentUsdtVaultCount(storage.terms.load().payment, deposits.usdt.count);
    assert (
        msgValue >= requiredNftAdmissionRecoveryValue(storage.totalItemCount(), vaults)
    ) throw OfferEscrowErrors.NotEnoughValue;
    val known = storage.items.load().taker.get(nft);
    var item = known.isFound
        ? known.loadValue()
        : ItemDeposit {
            refundRecipient: recipient,
            depositor: null,
        };
    assert (
        item.refundRecipient == null || item.refundRecipient == recipient
    ) throw OfferEscrowErrors.NotRecoverableNft;
    val existing = deposits.nftDeliveries.get(nft);
    if (existing.isFound) {
        val pending = existing.loadValue();
        assert (
            pending.isAdmissionProbe() && pending.sponsor != null && pending.sponsor == sender
        ) throw OfferEscrowErrors.NftDeliveryPending;
        reserveCallerOriginalBalance(msgValue);
        returnCallerChange(sender);
        return;
    }
    if (item.isDeposited()) {
        reserveCallerOriginalBalance(msgValue);
        returnCallerChange(sender);
        return;
    }
    item.refundRecipient = recipient;
    var items = storage.items.load();
    items.taker.set(nft, item);
    storage.items = items.toCell();
    val queryId = blockchain.logicalTime() as uint64;
    deposits
        .nftDeliveries
        .set(
            nft,
            {
                recipient: contract.getAddress(),
                queryId,
                sponsor: sender,
            },
        );
    storage.deposits = deposits.toCell();
    storage.save();
    sendFundedAdmissionProbe(
        nft,
        sender,
        msgValue,
        queryId,
        storage.totalItemCount(),
        vaults,
    );
}

get fun taker_nft_admission_recovery_value(): coins {
    val storage = OfferEscrowStorage.load();
    assert (
        storage.status == OfferEscrowStatus.CollectingTaker && storage.executionAttempt != null &&
        blockchain.now() <
        storage.expiresAt &&
        blockchain.now() <
        storage.executionAttempt!.load().validUntil
    ) throw OfferEscrowErrors.NotOpen;
    return requiredNftAdmissionRecoveryValue(
        storage.totalItemCount(),
        paymentUsdtVaultCount(storage.terms.load().payment, storage.deposits.load().usdt.count),
    );
}

get fun nft_admission_recovery_value(): coins {
    val storage = OfferEscrowStorage.load();
    assert (
        storage.status == OfferEscrowStatus.CollectingMaker && blockchain.now() <
        storage.expiresAt &&
        storage.areTermsValidated
    ) throw OfferEscrowErrors.InvalidTerms;
    return requiredNftAdmissionRecoveryValue(
        storage.totalItemCount(),
        paymentUsdtVaultCount(storage.terms.load().payment, storage.deposits.load().usdt.count),
    );
}

fun retryNftDelivery(sender: address, msgValue: coins, nft: address) {
    if (tryMakerAdmissionRecovery(sender, msgValue, nft)) {
        return;
    }
    var storage = lazy OfferEscrowStorage.load();
    var deposits = storage.deposits.load();
    val deliveryEntry = deposits.nftDeliveries.get(nft);
    var delivery: NftDelivery;
    if (deliveryEntry.isFound) {
        delivery = deliveryEntry.loadValue();
        assert (!delivery.isAdmissionProbe()) throw OfferEscrowErrors.NftDeliveryPending;
        if (delivery.hasReceipt) {
            assert (msgValue >= requiredNftRetryValue()) throw OfferEscrowErrors.NotEnoughValue;
            requestNftDeliveryFence(nft, delivery.queryId);
            return;
        }
        assert (
            delivery.status == NftDeliveryStatus.Failed
        ) throw OfferEscrowErrors.NftDeliveryPending;
    } else {
        // The delivery record is removed after confirmation, but its commitment remains.
        // Return an unnotified duplicate deposit only to the previously authorized address.
        val recipient = nftRecoveryRecipient(storage, nft);
        assert (recipient != null) throw OfferEscrowErrors.NotRecoverableNft;
        delivery = {
            recipient,
            queryId: 0,
            comment: storage.status == OfferEscrowStatus.Settled
                ? null
                : TextComment { text: storage.paymentRefundReason().comment() }.toCell(),
        };
    }
    assert (msgValue >= requiredNftRetryValue()) throw OfferEscrowErrors.NotEnoughValue;
    delivery.queryId = blockchain.logicalTime() as uint64;
    delivery.sponsor = sender;
    delivery.hasReceipt = false;
    delivery.status = NftDeliveryStatus.Pending;
    deposits.nftDeliveries.set(nft, delivery);
    storage.deposits = deposits.toCell();
    storage.save();
    sendFundedNftRetry(
        nft,
        delivery.recipient,
        sender,
        msgValue,
        contract.getAddress(),
        delivery.comment,
    );
}

fun OfferEscrowStorage.assertMayExternallyRetryNftDelivery(
    self,
    expectedOfferId: uint128,
    nft: address,
    expectedDeliveryQueryId: uint64,
) {
    assert (self.terms.load().offerId == expectedOfferId) throw OfferEscrowErrors.InvalidTerms;
    assert (
        self.isClosed() || self.status == OfferEscrowStatus.AwaitingNftDelivery
    ) throw OfferEscrowErrors.NotClosed;
    val deposits = lazy self.deposits.load();
    val delivery = deposits.nftDeliveries.get(nft);
    assert (delivery.isFound) throw OfferEscrowErrors.NotRecoverableNft;
    val pending = delivery.loadValue();
    assert (
        pending.queryId == expectedDeliveryQueryId && pending.status == NftDeliveryStatus.Failed &&
        !pending.hasReceipt &&
        pending.automaticAttempts <
        MAX_AUTOMATIC_NFT_DELIVERY_ATTEMPTS
    ) throw OfferEscrowErrors.AutomaticRecoveryUnavailable;
    val retryBudget = requiredNftRetryValue();
    var protectedNative = self.externalPaidTonFees();
    if (self.status == OfferEscrowStatus.AwaitingNftDelivery) {
        val terms = lazy self.terms.load();
        val paymentCell = terms.payment;
        if (paymentCell != null) {
            val payment = lazy paymentCell.load();
            if (payment.asset == PaymentAsset.Ton) {
                protectedNative += payment.amount;
            }
        }
    }
    assert (
        pending.automaticReserve >= retryBudget && self.automaticRecoveryBudget >= retryBudget &&
        contract.getOriginalBalance() >=
        self.automaticRecoveryBudget + protectedNative + MIN_TONS_FOR_STORAGE
    ) throw OfferEscrowErrors.AutomaticRecoveryUnavailable;
}

fun retryNftDeliveryFromReserve(original: OfferEscrowStorage, nft: address) {
    var storage = original;
    val retryBudget = requiredNftRetryValue();
    reserveGramsOnBalance(
        max(0, contract.getOriginalBalance() - storage.automaticRecoveryBudget),
        RESERVE_MODE_EXACT_AMOUNT,
    );
    var deposits = storage.deposits.load();
    var delivery = deposits.nftDeliveries.get(nft).loadValue();
    delivery.consumeAutomaticReserve(mutate storage.automaticRecoveryBudget, retryBudget);
    delivery.queryId = blockchain.logicalTime() as uint64;
    delivery.sponsor = null;
    delivery.hasReceipt = false;
    delivery.automaticAttempts += 1;
    delivery.status = NftDeliveryStatus.Pending;
    deposits.nftDeliveries.set(nft, delivery);
    storage.deposits = deposits.toCell();
    storage.save();
    sendNft(nft, delivery.recipient, contract.getAddress(), delivery.comment);
}

fun confirmNftTransfer(nft: address, queryId: uint64, msgValue: coins) {
    var storage = OfferEscrowStorage.load();
    var deposits = storage.deposits.load();
    val refund = deposits.nftDeliveries.get(nft);
    if (!refund.isFound || queryId == 0 || refund.loadValue().queryId != queryId) {
        return;
    }
    if (refund.loadValue().isAdmissionProbe()) {
        reserveCallerOriginalBalance(msgValue);
        returnCallerChange(refund.loadValue().sponsor!);
        return;
    }
    var pending = refund.loadValue();
    pending.hasReceipt = true;
    deposits.nftDeliveries.set(nft, pending);
    storage.deposits = deposits.toCell();
    storage.save();
    requestNftDeliveryFence(nft, queryId);
}

fun failNftDeliveryFence(nft: address, queryId: uint64, msgValue: coins) {
    if (finishNftAdmissionFence(nft, queryId, msgValue)) {
        return;
    }
    var storage = OfferEscrowStorage.load();
    var deposits = storage.deposits.load();
    val entry = deposits.nftDeliveries.get(nft);
    if (!entry.isFound || queryId == 0) {
        return;
    }
    var pending = entry.loadValue();
    if (pending.isAdmissionProbe() || pending.queryId != queryId || !pending.hasReceipt) {
        return;
    }
    // The transfer receipt remains valid; only automatic static-data confirmation
    // failed. Its existing recipient may now acknowledge this particular delivery.
    pending.status = NftDeliveryStatus.Failed;
    deposits.nftDeliveries.set(nft, pending);
    storage.deposits = deposits.toCell();
    storage.save();
    if (pending.sponsor != null) {
        refundTon(pending.sponsor, GAS_REFUND_COMMENT);
    }
}

fun finishNftDeliveryFence(nft: address, queryId: uint64, msgValue: coins) {
    if (finishNftAdmissionFence(nft, queryId, msgValue)) {
        return;
    }
    var storage = lazy OfferEscrowStorage.load();
    var deposits = storage.deposits.load();
    val refund = deposits.nftDeliveries.get(nft);
    if (!refund.isFound || queryId == 0 || refund.loadValue().queryId != queryId) {
        return;
    }
    var pending = refund.loadValue();
    if (pending.hasReceipt) {
        pending.releaseAutomaticReserve(mutate storage.automaticRecoveryBudget);
        deposits.nftDeliveries.delete(nft);
    } else {
        pending.queryId = 0;
        deposits.nftDeliveries.set(nft, pending);
    }
    storage.deposits = deposits.toCell();
    storage.save();

    if (pending.sponsor != null) {
        refundTon(pending.sponsor, GAS_REFUND_COMMENT);
    }
    if (finishDeliveredNftSettlement(storage)) {
        return;
    }
    if (pending.hasReceipt && storage.isClosed()) {
        returnRecoveryChange(storage);
    }
}

fun returnRecoveryChange(storage: OfferEscrowStorage) {
    if (storage.status == OfferEscrowStatus.AwaitingNftDelivery) {
        return;
    }
    if (!mayReturnEscrowChange(storage.isClosed(), storage.deposits.load().nftDeliveries)) {
        return;
    }
    returnChange(
        storage.reserveChangeRecipient(),
        closedEscrowStorageReserve(storage) + storage.automaticRecoveryBudget,
    );
}

fun finishDeliveredNftSettlement(storage: OfferEscrowStorage): bool {
    if (
        storage.status != OfferEscrowStatus.AwaitingNftDelivery ||
        !storage.deposits.load().nftDeliveries.isEmpty()
    ) {
        return false;
    }
    scheduleSettlementResume(blockchain.logicalTime() as uint64);
    return true;
}

fun finalizeDeliveredNftSettlement(storage: OfferEscrowStorage) {
    val payment = storage.terms.load().payment;
    if (payment != null && payment.load().asset == PaymentAsset.Usdt) {
        startUsdtPayout(mutate storage);
    } else {
        assert (storage.settledTakerWallet != null) throw OfferEscrowErrors.InvalidTerms;
        finishSettlementTo(storage, storage.settledTakerWallet);
    }
}

fun closedEscrowStorageReserve(storage: OfferEscrowStorage): coins {
    if (storage.status == OfferEscrowStatus.AwaitingNftDelivery) {
        val terms = lazy storage.terms.load();
        val payment = terms.payment;
        val usdt = storage.deposits.load().usdt;
        val nativeObligations = terms.makerTonFee + terms.takerTonFee +
            (payment != null && payment.load().asset == PaymentAsset.Ton
                ? payment.load().amount
                : (0 as coins));
        return pendingNftSettlementReserve(
            nativeObligations,
            usdt.count,
            usdt.termsPayloadBits,
            usdt.termsPayloadCells,
            storage.totalItemCount(),
        );
    }
    val terms = lazy storage.terms.load();
    val payment = terms.payment;
    return payment != null && payment.load().asset == PaymentAsset.Usdt
        ? usdtRecoveryStorageReserve()
        : MIN_TONS_FOR_STORAGE;
}

fun failNftDelivery(nft: address, queryId: uint64, msgValue: coins) {
    var storage = OfferEscrowStorage.load();
    var deposits = storage.deposits.load();
    val delivery = deposits.nftDeliveries.get(nft);
    if (!delivery.isFound || queryId == 0 || delivery.loadValue().queryId != queryId) {
        return;
    }
    var failed = delivery.loadValue();
    failed.hasReceipt = false;
    failed.status = NftDeliveryStatus.Failed;
    deposits.nftDeliveries.set(nft, failed);
    storage.deposits = deposits.toCell();
    storage.save();
    if (failed.isAdmissionProbe()) {
        reserveCallerOriginalBalance(msgValue);
        returnCallerChange(failed.sponsor!);
        return;
    }
    if (failed.sponsor != null) {
        refundTon(failed.sponsor, GAS_REFUND_COMMENT);
    } else if (failed.automaticAttempts > 0) {
        // The bounce restores unused transfer value. Retain every other NFT's retry budget
        // and return this completed attempt's surplus to the reserve payer.
        returnRecoveryChange(storage);
    }
}

fun confirmNftDeliveryReceipt(sender: address, nft: address) {
    var storage = OfferEscrowStorage.load();
    var deposits = storage.deposits.load();
    val refund = deposits.nftDeliveries.get(nft);
    assert (refund.isFound) throw OfferEscrowErrors.NotRecoverableNft;
    assert (sender == refund.loadValue().recipient) throw OfferEscrowErrors.NotNftDeliveryRecipient;
    assert (
        refund.loadValue().status == NftDeliveryStatus.Failed
    ) throw OfferEscrowErrors.NftDeliveryPending;
    var completed = refund.loadValue();
    completed.releaseAutomaticReserve(mutate storage.automaticRecoveryBudget);
    deposits.nftDeliveries.delete(nft);
    storage.deposits = deposits.toCell();
    storage.save();
    if (finishDeliveredNftSettlement(storage)) {
        return;
    }
    refundTon(sender, GAS_REFUND_COMMENT);
    if (storage.isClosed() && deposits.nftDeliveries.isEmpty()) {
        returnRecoveryChange(storage);
    }
}

fun recoverUnexpectedNft(
    sender: address,
    msgValue: coins,
    recoveryId: uint64,
    nft: address,
    recipient: address,
) {
    var storage = lazy OfferEscrowStorage.load();
    val config = lazy storage.terms.load().config.load();
    assert (
        sender == config.unexpectedNftRecoveryAuthority
    ) throw OfferEscrowErrors.NotUnexpectedNftRecoveryAuthority;
    assert (storage.isClosed()) throw OfferEscrowErrors.NotClosed;
    assert (
        storage.closedAt > 0 && blockchain.now() >= storage.closedAt + UNEXPECTED_NFT_RECOVERY_DELAY
    ) throw OfferEscrowErrors.UnexpectedNftRecoveryLocked;
    assert (
        recoveryId > storage.lastUnexpectedNftRecoveryId
    ) throw OfferEscrowErrors.RecoveryReplay;
    assert (msgValue >= requiredNftRetryValue()) throw OfferEscrowErrors.NotEnoughValue;

    val items = lazy storage.items.load();
    assert (
        !items.maker.exists(nft) && !items.taker.exists(nft) &&
        !storage.deposits.load().nftDeliveries.exists(nft)
    ) throw OfferEscrowErrors.NftAlreadyRecorded;

    var deposits = storage.deposits.load();
    deposits
        .nftDeliveries
        .set(
            nft,
            {
                recipient,
                comment: TextComment { text: NFT_RECOVERY_COMMENT }.toCell(),
                queryId: blockchain.logicalTime() as uint64,
                sponsor: sender,
            },
        );
    storage.deposits = deposits.toCell();
    storage.lastUnexpectedNftRecoveryId = recoveryId;
    storage.save();
    sendFundedNftRetry(
        nft,
        recipient,
        sender,
        msgValue,
        contract.getAddress(),
        TextComment { text: NFT_RECOVERY_COMMENT }.toCell(),
    );
}

fun onBouncedMessage(in: InMessageBounced) {
    val originalBody = bouncedOriginalBody(in.bouncedBody);
    if (originalBody == null) {
        return;
    }
    var body = originalBody;
    if (body.remainingBitsCount() < 32) {
        return;
    }
    val opcode = body.loadUint(32);
    if (opcode == ASSIGN_USDT_DEPOSIT_OP) {
        failUsdtDepositAssignment(in.senderAddress);
        return;
    }
    if (opcode == 0x2fcb26a2 && body.remainingBitsCount() >= 64) {
        failNftDeliveryFence(in.senderAddress, body.loadUint(64), in.valueCoins);
        return;
    }
    if (opcode != NFT_TRANSFER_OP || body.remainingBitsCount() < 64) {
        return;
    }
    val queryId = body.loadUint(64);
    val storage = OfferEscrowStorage.load();
    val refund = storage.deposits.load().nftDeliveries.get(in.senderAddress);
    if (!refund.isFound || queryId == 0 || refund.loadValue().queryId != queryId) {
        return;
    }
    failNftDelivery(in.senderAddress, queryId, in.valueCoins);
}

fun failUsdtDepositAssignment(vault: address) {
    var storage = OfferEscrowStorage.load();
    if (storage.status != OfferEscrowStatus.AwaitingPayoutConfirmation) {
        return;
    }
    var deposits = storage.deposits.load().usdt;
    deposits.failAssignment(vault);
    storage.deposits.setUsdtDeposits(deposits);
    storage.save();
}

get fun status(): OfferEscrowStatus {
    return OfferEscrowStorage.load().status;
}

get fun nft_deliveries(): NftDeliveries {
    return OfferEscrowStorage.load().deposits.load().nftDeliveries;
}

get fun nft_recovery_recipient(nft: address): address? {
    return nftRecoveryRecipient(OfferEscrowStorage.load(), nft);
}

get fun offer_id(): int {
    return OfferEscrowStorage.load().terms.load().offerId;
}

get fun offer_execution_number(): int {
    return OfferEscrowStorage.load().offerExecutionNumber;
}

get fun execution_attempt(): OfferExecutionAttempt? {
    val executionAttempt = OfferEscrowStorage.load().executionAttempt;
    return executionAttempt == null ? null : executionAttempt.load();
}

get fun items(): OfferEscrowItems {
    return OfferEscrowStorage.load().items.load();
}

get fun required_maker_balance(): coins {
    val storage = OfferEscrowStorage.load();
    val terms = lazy storage.terms.load();
    val payment = terms.payment;
    return storage.requiredSettlementBalance(false) +
        (payment != null && payment.load().asset == PaymentAsset.Ton &&
            payment.load().payer == OfferSide.Taker &&
            terms.takerItemCount == 0 &&
            terms.takerTonFee == 0
            ? nativeBuyContinuationValue(storage.totalItemCount(), terms.parties)
            : (0 as coins));
}

get fun native_buy_value(): coins {
    return OfferEscrowStorage.load().nativeBuyValue(contract.getOriginalBalance());
}

get fun usdt_wallet(): address {
    return deriveUsdtWalletFor(contract.getAddress());
}

get fun usdt_deposits(): UsdtDeposits {
    return OfferEscrowStorage.load().deposits.load().usdt;
}

get fun usdt_recovery_storage_reserve(): coins {
    return usdtRecoveryStorageReserve();
}

// Paid side fees are still obligations while USDT payout is pending, never automatic retry gas.
fun OfferEscrowStorage.externalPaidTonFees(self): coins {
    if (self.isClosed()) {
        return grams("0");
    }
    val terms = lazy self.terms.load();
    val deposits = lazy self.deposits.load();
    val makerFee = terms.makerTonFee == 0 || deposits.makerFeePayer == null
        ? (grams("0") as coins)
        : terms.makerTonFee;
    val attempt = self.executionAttempt;
    val takerFee = terms.takerTonFee == 0 || attempt == null || attempt.load().feePayer == null
        ? (grams("0") as coins)
        : terms.takerTonFee;
    return makerFee + takerFee;
}

// Conservative O(1) bound includes both returned and retained maker obligations. An underfunded
// partial lot uses the caller-funded internal path; no principal/fee pays for an external failure.
@inline
fun assertExternalTransitionReserve(
    termsCell: Cell<OfferEscrowTerms>,
    depositsCell: Cell<OfferEscrowDeposits>,
    automaticBudget: coins,
    executionAttemptCell: Cell<OfferExecutionAttempt>?,
    status: OfferEscrowStatus,
    assignsUsdt: bool,
) {
    val terms = lazy termsCell.load();
    val deposits = lazy depositsCell.load();
    val nftCount = (terms.makerItemCount + terms.takerItemCount) as int;
    var nativePrincipal = grams("0") as coins;
    val paymentCell = terms.payment;
    var paymentAsset = -1;
    if (paymentCell != null) {
        val payment = lazy paymentCell.load();
        paymentAsset = payment.asset as int;
    }
    if (paymentAsset == (PaymentAsset.Ton as int)) {
        nativePrincipal = deposits.maker.total;
    }
    val makerFee = terms.makerTonFee == 0 || deposits.makerFeePayer == null
        ? (grams("0") as coins)
        : terms.makerTonFee;
    var takerFee = grams("0") as coins;
    val attemptCell = executionAttemptCell;
    if (
        attemptCell != null && (paymentAsset == (PaymentAsset.Ton as int) || terms.takerTonFee > 0)
    ) {
        val attempt = lazy attemptCell.load();
        if (paymentAsset == (PaymentAsset.Ton as int)) {
            nativePrincipal += attempt.deposits.total;
        }
        takerFee = terms.takerTonFee == 0 || attempt.feePayer == null
            ? (grams("0") as coins)
            : terms.takerTonFee;
    }
    var required = grams("0") as coins;
    if (paymentAsset == (PaymentAsset.Usdt as int) && status != OfferEscrowStatus.PayoutConfirmed) {
        val usdt = deposits.usdt;
        required = requiredExternalEscrowBalance(
            nativePrincipal + makerFee + takerFee,
            automaticBudget,
            nftCount,
            usdt.count,
            assignsUsdt,
            usdt.termsPayloadBits,
            usdt.termsPayloadCells,
        );
    } else {
        // Literal zero keeps USDT payload decoding and fee accounting out of the native gas
        // credit path. The same canonical formula still prices every transition.
        required = requiredExternalEscrowBalance(
            nativePrincipal + makerFee + takerFee,
            automaticBudget,
            nftCount,
            0,
            assignsUsdt,
            0,
            0,
        );
    }
    assert (
        contract.getOriginalBalance() >= required
    ) throw OfferEscrowErrors.AutomaticRecoveryUnavailable;
}

// Keep the eager transition decode behind ACCEPT; automatic inlining would move its loads into
// the same validation scope and exhaust gas_credit on a signed maximal-lot cancellation.
@noinline
fun closeExternallyVerifiedOffer(closedAs: OfferEscrowStatus) {
    closeOffer(OfferEscrowStorage.load(), closedAs);
}

// minimumMessageValue is a refundable gas advance, not a fixed fee.
get fun surplus_claim(): EscrowSurplusClaimInfo {
    val storage = OfferEscrowStorage.load();
    return {
        beneficiary: storage.reserveChangeRecipient(),
        available: storage.mayClaimSurplus()
            ? claimableEscrowSurplus(
                closedEscrowStorageReserve(storage) + storage.automaticRecoveryBudget,
            )
            : 0,
        minimumMessageValue: requiredEscrowSurplusClaimValue(),
    };
}

// The shared reserve funds handover once; the last NFT notification does not fund the batch.
fun scheduleNftHandover(itemCount: int) {
    val handover = createMessage({
        bounce: BounceMode.NoBounce,
        dest: contract.getAddress(),
        value: nftHandoverValue(itemCount),
        body: ResumeSettlement { queryId: blockchain.logicalTime() as uint64 },
    });
    handover.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun stageNftHandover(original: OfferEscrowStorage) {
    var storage = original;
    val items = lazy storage.items.load();
    val parties = lazy storage.terms.load().parties.load();
    var deposits = storage.deposits.load();
    deposits.nftSettlementStartedLt = blockchain.logicalTime() as uint64;
    storage.automaticRecoveryBudget = automaticNftDeliveryRetryReserve(storage.totalItemCount());
    deposits.nftDeliveries.deliverDepositedTo(items.maker, storage.settledTakerWallet!);
    deposits.nftDeliveries.deliverDepositedTo(items.taker, parties.makerReceivingWallet);
    storage.deposits = deposits.toCell();
    storage.save();
}
