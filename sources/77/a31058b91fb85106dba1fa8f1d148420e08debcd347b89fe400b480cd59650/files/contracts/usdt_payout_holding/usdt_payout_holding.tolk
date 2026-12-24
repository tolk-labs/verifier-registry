import "@contracts/common/comments/constants"
import "@contracts/common/comments/messages"
import "@contracts/common/gas/costs"
import "@contracts/common/jetton/constants"
import "@contracts/common/jetton/messages"
import "@contracts/common/usdt/network_constants"
import "@contracts/common/usdt/wallet"
import "@contracts/common/usdt_payment/budgets"
import "@contracts/common/usdt_payment/messages"
import "@contracts/common/usdt_payment/native_budget"
import "@contracts/common/usdt_payment/types"
import "errors"
import "storage"

type PayoutMessage =
    | PrepareUsdtPayoutHolding
    | SelectUsdtPayoutHolding
    | RefundUnselectedUsdtHolding
    | WithdrawUsdtPayoutHolding
    | ProbeUsdtPayoutHolding
    | ReportUsdtPayoutHolding
    | JettonTransferNotification
    | JettonExcesses
    | RestoreUsdtPayoutSelection

contract UsdtPayoutHolding {
    author: "Gettran"
    version: "1.1.0"
    description: "One durably selected USDT payout with separately sponsored native calls"
    storage: UsdtPayoutHoldingStorage
    incomingMessages: PayoutMessage
}

fun onInternalMessage(in: InMessage) {
    if (in.body.isEmpty()) {
        return;
    }
    var storage = UsdtPayoutHoldingStorage.load();
    val terms = storage.terms.load();
    val details = terms.details.load();
    assert (details.amount > 0) throw UsdtPayoutErrors.InvalidTerms;
    val msg = lazy PayoutMessage.fromSlice(in.body);
    match (msg) {
        PrepareUsdtPayoutHolding => {
            assert (msg.terms.hash() == storage.terms.hash()) throw UsdtPayoutErrors.InvalidTerms;
            assert (in.senderAddress == terms.intake) throw UsdtPayoutErrors.Unauthorized;
            protectUsdtCallBudget(in.valueCoins);
            val readiness = createMessage({
                bounce: BounceMode.RichBounce,
                dest: terms.intake,
                value: grams("0"),
                body: UsdtPayoutHoldingReady {
                    leg: details.leg,
                    attempt: details.attempt,
                    budgetOwner: msg.budgetOwner,
                },
            });
            // SAFETY: Retained holding storage is reserved; only this preparation advance returns to the intake.
            readiness.send(SEND_MODE_CARRY_ALL_BALANCE);
        }
        JettonTransferNotification => {
            assert (
                in.senderAddress == deriveUsdtWalletFor(contract.getAddress())
            ) throw UsdtPayoutErrors.InvalidReceipt;
            assert (msg.jettonAmount == details.amount) throw UsdtPayoutErrors.InvalidReceipt;
            val initiator = msg.transferInitiator;
            assert (initiator != null) throw UsdtPayoutErrors.InvalidReceipt;
            val selfProbe = initiator == contract.getAddress();
            assert (initiator == terms.intake || selfProbe) throw UsdtPayoutErrors.InvalidReceipt;
            protectUsdtCallBudget(in.valueCoins);
            // Both permitted initiators are canonical contracts. The token wallet's
            // initiator authenticates the sponsor tag; arbitrary transfer payloads do not.
            var payload = msg.forwardPayload;
            assert (payload.loadUint(1) == 1) throw UsdtPayoutErrors.InvalidReceipt;
            val budgetOwner = UsdtCustodyProbeFunding.fromCell(payload.loadRef()).sponsor;
            if (storage.status == UsdtPayoutStatus.Collecting) {
                storage.status = UsdtPayoutStatus.Funded;
                storage.save();
            }
            if (storage.status == UsdtPayoutStatus.Funded) {
                reportFundedHolding(storage.terms, budgetOwner);
            } else {
                returnUsdtCallChange(budgetOwner, terms.escrow);
            }
        }
        SelectUsdtPayoutHolding => {
            assert (msg.terms.hash() == storage.terms.hash()) throw UsdtPayoutErrors.InvalidTerms;
            assert (in.senderAddress == terms.escrow) throw UsdtPayoutErrors.Unauthorized;
            assert (
                storage.status == UsdtPayoutStatus.Funded ||
                storage.status == UsdtPayoutStatus.Selected
            ) throw UsdtPayoutErrors.InvalidState;
            selectFundedHolding(mutate storage, msg.budgetOwner ?? terms.escrow, in.valueCoins);
        }

        RefundUnselectedUsdtHolding => {
            assert (msg.terms.hash() == storage.terms.hash()) throw UsdtPayoutErrors.InvalidTerms;
            assert (in.senderAddress == terms.escrow) throw UsdtPayoutErrors.Unauthorized;
            assert (
                storage.status != UsdtPayoutStatus.Selected
            ) throw UsdtPayoutErrors.InvalidState;
            storage.status = UsdtPayoutStatus.Refunded;
            storage.refundComment = msg.comment;
            val sponsor = msg.budgetOwner ?? terms.escrow;
            val queryId = prepareHoldingTokenBudget(storage, in.valueCoins);
            sendHoldingTokens(
                details.refundOwner,
                details.amount,
                queryId,
                sponsor,
                msg.comment,
            );
        }
        WithdrawUsdtPayoutHolding => {
            assert (
                storage.status == UsdtPayoutStatus.Selected ||
                storage.status == UsdtPayoutStatus.Refunded
            ) throw UsdtPayoutErrors.InvalidState;
            val queryId = prepareHoldingTokenBudget(
                storage,
                in.valueCoins,
            );
            // This wallet contains one fixed beneficiary's tokens only. A partial
            // recovered balance must remain withdrawable without changing that owner.
            val amount = msg.amount ?? details.amount;
            assert (amount > 0) throw UsdtPayoutErrors.InvalidTerms;
            sendHoldingTokens(
                storage.status == UsdtPayoutStatus.Selected
                    ? details.recipient
                    : details.refundOwner,
                amount,
                queryId,
                in.senderAddress,
                storage.status == UsdtPayoutStatus.Selected
                    ? TextComment {
                        text: details.leg == UsdtPayoutLeg.Recipient
                            ? SETTLEMENT_PAYMENT_COMMENT
                            : MARKETPLACE_FEE_COMMENT,
                    }.toCell()
                    : storage.refundComment!,
            );
        }
        ProbeUsdtPayoutHolding => {
            assert (msg.terms.hash() == storage.terms.hash()) throw UsdtPayoutErrors.InvalidTerms;
            val sponsor = payoutCallSponsor(in.senderAddress, msg.refundTo, terms);
            if (storage.status != UsdtPayoutStatus.Collecting) {
                protectUsdtCallBudget(in.valueCoins);
                reportHoldingDecision(storage, sponsor);
                return;
            }
            val queryId = blockchain.logicalTime() as uint64;
            storage.save();
            protectUsdtCallBudget(in.valueCoins);
            val custodyProbe = createMessage({
                bounce: BounceMode.RichBounce,
                dest: deriveUsdtWalletFor(contract.getAddress()),
                value: grams("0"),
                body: JettonTransfer {
                    queryId,
                    jettonAmount: details.amount,
                    transferRecipient: contract.getAddress(),
                    sendExcessesTo: sponsor,
                    forwardTonAmount: grams("0.03"),
                    forwardPayload: beginCell()
                        .storeBool(true)
                        .storeRef(
                            UsdtCustodyProbeFunding { sponsor }.toCell(),
                        )
                        .toSlice(),
                },
            });
            // SAFETY: The pre-message holding balance is reserved; only this sponsor funds its authenticated self-probe.
            custodyProbe.send(SEND_MODE_CARRY_ALL_BALANCE);
        }
        RestoreUsdtPayoutSelection => {
            assert (msg.terms.hash() == storage.terms.hash()) throw UsdtPayoutErrors.InvalidTerms;
            assert (in.senderAddress == terms.escrow) throw UsdtPayoutErrors.Unauthorized;
            assert (
                storage.status != UsdtPayoutStatus.Refunded
            ) throw UsdtPayoutErrors.InvalidState;
            if (storage.status == UsdtPayoutStatus.Funded) {
                // The first selection has not issued a token request yet. Resolving
                // it early must retain that automatic payment, not just its receipt.
                selectFundedHolding(mutate storage, msg.budgetOwner ?? terms.escrow, in.valueCoins);
                return;
            }
            protectUsdtCallBudget(in.valueCoins);
            storage.status = UsdtPayoutStatus.Selected;
            storage.save();
            val selectionReceipt = createMessage({
                bounce: BounceMode.RichBounce,
                dest: terms.escrow,
                value: grams("0"),
                body: UsdtPayoutHoldingSelected {
                    terms: storage.terms,
                    budgetOwner: msg.budgetOwner ?? terms.escrow,
                },
            });
            // SAFETY: Retained holding funding is reserved; only the restoration advance reaches the escrow.
            selectionReceipt.send(SEND_MODE_CARRY_ALL_BALANCE);
        }
        ReportUsdtPayoutHolding => {
            assert (msg.terms.hash() == storage.terms.hash()) throw UsdtPayoutErrors.InvalidTerms;
            val sponsor = payoutCallSponsor(in.senderAddress, msg.refundTo, terms);
            protectUsdtCallBudget(in.valueCoins);
            reportHoldingDecision(storage, sponsor);
        }
        JettonExcesses => {
            // No inference about token delivery; only this incoming native value is returned.
            protectUsdtCallBudget(in.valueCoins);
            returnUsdtCallChange(terms.escrow, terms.escrow);
        }
    }
}

fun selectFundedHolding(
    mutate storage: UsdtPayoutHoldingStorage,
    sponsor: address,
    incoming: coins,
) {
    val terms = storage.terms.load();
    val details = terms.details.load();
    val first = storage.status == UsdtPayoutStatus.Funded;
    storage.status = UsdtPayoutStatus.Selected;
    val queryId = prepareHoldingTokenBudget(storage, incoming);
    val selectionReceipt = createMessage({
        bounce: BounceMode.RichBounce,
        dest: terms.escrow,
        value: usdtPayoutReceiptValue(),
        body: UsdtPayoutHoldingSelected {
            terms: storage.terms,
            budgetOwner: sponsor,
        },
    });
    selectionReceipt.send(SEND_MODE_PAY_FEES_SEPARATELY);
    if (first) {
        sendHoldingTokens(
            details.recipient,
            details.amount,
            queryId,
            terms.nativeChangeRecipient(sponsor),
            TextComment {
                text: details.leg == UsdtPayoutLeg.Recipient
                    ? SETTLEMENT_PAYMENT_COMMENT
                    : MARKETPLACE_FEE_COMMENT,
            }.toCell(),
        );
    } else {
        returnUsdtCallChange(sponsor, terms.escrow);
    }
}

fun reportHoldingDecision(storage: UsdtPayoutHoldingStorage, sponsor: address) {
    val terms = storage.terms.load();
    if (storage.status == UsdtPayoutStatus.Funded) {
        reportFundedHolding(storage.terms, sponsor);
    } else if (storage.status == UsdtPayoutStatus.Selected) {
        val selectionReceipt = createMessage({
            bounce: BounceMode.RichBounce,
            dest: terms.escrow,
            value: usdtPayoutReceiptValue(),
            body: UsdtPayoutHoldingSelected {
                terms: storage.terms,
                budgetOwner: sponsor,
            },
        });
        selectionReceipt.send(SEND_MODE_PAY_FEES_SEPARATELY);
        returnUsdtCallChange(sponsor, terms.escrow);
    } else if (storage.status == UsdtPayoutStatus.Collecting) {
        // A recreated owner must obtain its durable entitlement from the escrow.
        // This request is not evidence that any tokens have arrived.
        val resolutionRequest = createMessage({
            bounce: BounceMode.RichBounce,
            dest: terms.escrow,
            value: grams("0"),
            body: UsdtPayoutResolutionRequested {
                terms: storage.terms,
                budgetOwner: sponsor,
            },
        });
        // SAFETY: The pre-message holding balance is reserved; only this report advance funds restoration.
        resolutionRequest.send(SEND_MODE_CARRY_ALL_BALANCE);
    } else {
        returnUsdtCallChange(sponsor, terms.escrow);
    }
}

fun reportFundedHolding(terms: Cell<UsdtPayoutTerms>, budgetOwner: address) {
    val receipt = createMessage({
        bounce: BounceMode.RichBounce,
        dest: terms.load().escrow,
        value: grams("0"),
        body: UsdtPayoutHoldingFunded { terms, budgetOwner },
    });
    // SAFETY: The caller reserved retained holding funding; only the current receipt advance is forwarded.
    receipt.send(SEND_MODE_CARRY_ALL_BALANCE);
}

fun prepareHoldingTokenBudget(
    storage: UsdtPayoutHoldingStorage,
    incoming: coins,
): uint64 {
    val queryId = blockchain.logicalTime() as uint64;
    storage.save();
    protectUsdtCallBudget(incoming);
    return queryId;
}

fun sendHoldingTokens(
    recipient: address,
    amount: coins,
    queryId: uint64,
    sponsor: address,
    comment: Cell<TextComment>,
) {
    val transfer = createMessage({
        bounce: BounceMode.RichBounce,
        dest: deriveUsdtWalletFor(contract.getAddress()),
        value: grams("0"),
        body: JettonTransfer {
            queryId,
            jettonAmount: amount,
            transferRecipient: recipient,
            sendExcessesTo: sponsor,
            forwardTonAmount: JETTON_COMMENT_NOTIFY_VALUE,
            forwardPayload: comment.forwardPayload(),
        },
    });
    // SAFETY: The caller reserved retained holding funding; only the current sponsor funds the fixed beneficiary transfer.
    transfer.send(SEND_MODE_CARRY_ALL_BALANCE);
}

get fun payout_state(): UsdtPayoutHoldingStorage {
    return UsdtPayoutHoldingStorage.load();
}

get fun usdt_recovery_storage_reserve(): coins {
    return usdtRecoveryStorageReserve();
}

type BouncedPayoutEscrowReceipt =
    | UsdtPayoutHoldingFunded
    | UsdtPayoutHoldingSelected
    | UsdtPayoutResolutionRequested

type BouncedPayoutIntakeReceipt = UsdtPayoutHoldingReady | UsdtPayoutHoldingUnavailable

fun onBouncedMessage(in: InMessageBounced) {
    val storage = UsdtPayoutHoldingStorage.load();
    val terms = storage.terms.load();
    val details = terms.details.load();
    val bounced = lazy RichBounceBody.fromSlice(in.bouncedBody);
    var sponsor: address? = null;
    if (in.senderAddress == deriveUsdtWalletFor(contract.getAddress())) {
        val transfer = lazy JettonTransfer.fromCell(bounced.originalBody);
        sponsor = transfer.sendExcessesTo;
        if (sponsor != null && storage.status == UsdtPayoutStatus.Collecting) {
            protectUsdtCallBudget(in.valueCoins);
            val unavailableReceipt = createMessage({
                bounce: BounceMode.RichBounce,
                dest: terms.intake,
                value: grams("0"),
                body: UsdtPayoutHoldingUnavailable {
                    leg: details.leg,
                    attempt: details.attempt,
                    budgetOwner: sponsor,
                },
            });
            // SAFETY: Only this rejected probe budget returns to its intake; retained funding is reserved.
            unavailableReceipt.send(SEND_MODE_CARRY_ALL_BALANCE);
            return;
        }
    } else if (in.senderAddress == terms.escrow) {
        val receipt = lazy BouncedPayoutEscrowReceipt.fromCell(bounced.originalBody);
        match (receipt) {
            UsdtPayoutHoldingFunded => {
                assert (
                    receipt.terms.hash() == storage.terms.hash()
                ) throw UsdtPayoutErrors.InvalidTerms;
                sponsor = receipt.budgetOwner;
            }
            UsdtPayoutHoldingSelected => {
                assert (
                    receipt.terms.hash() == storage.terms.hash()
                ) throw UsdtPayoutErrors.InvalidTerms;
                sponsor = receipt.budgetOwner;
            }
            UsdtPayoutResolutionRequested => {
                assert (
                    receipt.terms.hash() == storage.terms.hash()
                ) throw UsdtPayoutErrors.InvalidTerms;
                sponsor = receipt.budgetOwner;
            }
        }
    } else if (in.senderAddress == terms.intake) {
        val receipt = lazy BouncedPayoutIntakeReceipt.fromCell(bounced.originalBody);
        match (receipt) {
            UsdtPayoutHoldingReady => {
                assert (
                    receipt.leg == details.leg && receipt.attempt == details.attempt
                ) throw UsdtPayoutErrors.InvalidTerms;
                sponsor = receipt.budgetOwner;
            }
            UsdtPayoutHoldingUnavailable => {
                assert (
                    receipt.leg == details.leg && receipt.attempt == details.attempt
                ) throw UsdtPayoutErrors.InvalidTerms;
                sponsor = receipt.budgetOwner;
            }
        }
    }
    if (sponsor != null) {
        // Keep the durable token beneficiary unchanged even when its receipt failed.
        protectUsdtCallBudget(in.valueCoins);
        returnUsdtCallChange(sponsor, terms.escrow);
    }
}

fun payoutCallSponsor(sender: address, requested: address?, terms: UsdtPayoutTerms): address {
    if (requested == null) {
        return sender;
    }
    assert (
        sender == terms.intake || sender == terms.escrow || sender == requested
    ) throw UsdtPayoutErrors.Unauthorized;
    return requested;
}
