import "@contracts/common/comments/messages"
import "@contracts/common/gas/costs"
import "@contracts/common/jetton/messages"
import "@contracts/common/usdt/wallet"
import "@contracts/common/usdt_payment/budgets"
import "@contracts/common/usdt_payment/intake_bounces"
import "@contracts/common/usdt_payment/messages"
import "@contracts/common/usdt_payment/native_budget"
import "@contracts/common/usdt_payment/types"
import "address"
import "errors"
import "storage"

type ContributionMessage =
    | PrepareUsdtContribution
    | ProbeUsdtContribution
    | ReportUsdtContribution
    | CommitUsdtContribution
    | RefundUsdtContribution
    | WithdrawUsdtContributionRefund
    | UsdtPayoutHoldingReady
    | JettonTransferNotification
    | JettonExcesses
    | RecordUsdtPayoutSelections
    | UsdtPayoutHoldingUnavailable

contract UsdtContribution {
    author: "Gettran"
    version: "1.1.0"
    description: "One attributable full-price USDT contribution with committed payout legs"
    storage: UsdtContributionStorage
    incomingMessages: ContributionMessage
}

fun onInternalMessage(in: InMessage) {
    if (in.body.isEmpty()) {
        return;
    }
    var storage = UsdtContributionStorage.load();
    val terms = storage.terms.load();
    terms.validate();
    val msg = lazy ContributionMessage.fromSlice(in.body);
    match (msg) {
        PrepareUsdtContribution => {
            assert (
                msg.terms.hash() == storage.terms.hash()
            ) throw UsdtContributionErrors.InvalidTerms;
            assert (in.senderAddress == terms.escrow) throw UsdtContributionErrors.Unauthorized;
            protectUsdtCallBudget(in.valueCoins);
            returnUsdtCallChange(msg.refundTo, terms.escrow);
        }
        JettonTransferNotification => {
            assert (
                in.senderAddress == deriveUsdtWalletFor(contract.getAddress())
            ) throw UsdtContributionErrors.InvalidReceipt;
            val initiator = msg.transferInitiator;
            assert (initiator != null) throw UsdtContributionErrors.InvalidReceipt;
            val selfProbe = initiator == contract.getAddress();
            assert (
                initiator == terms.contributor || selfProbe
            ) throw UsdtContributionErrors.InvalidReceipt;
            var budgetOwner = terms.contributor;
            if (selfProbe) {
                var payload = msg.forwardPayload;
                assert (payload.loadUint(1) == 1) throw UsdtContributionErrors.InvalidReceipt;
                budgetOwner = UsdtCustodyProbeFunding.fromCell(payload.loadRef()).sponsor;
            }
            protectUsdtCallBudget(in.valueCoins);
            if (storage.status == UsdtContributionStatus.Collecting && !selfProbe) {
                storage.notifiedAmount += msg.jettonAmount;
                storage.save();
            }
            if (
                storage.status == UsdtContributionStatus.Collecting &&
                (selfProbe
                    ? msg.jettonAmount >= terms.amount
                    : storage.notifiedAmount >= terms.amount)
            ) {
                storage.status = UsdtContributionStatus.Deposited;
                storage.save();
                reportContribution(storage, budgetOwner);
            } else {
                // Partial and excess token balances remain owned by this contributor;
                // a notification alone never credits the same obligation twice.
                returnUsdtCallChange(budgetOwner, terms.escrow);
            }
        }
        ProbeUsdtContribution => {
            assert (
                storage.status == UsdtContributionStatus.Collecting
            ) throw UsdtContributionErrors.InvalidState;
            sendContributionTokens(
                contract.getAddress(),
                terms.amount,
                in.senderAddress,
                in.valueCoins,
                grams("0.03"),
                beginCell()
                    .storeBool(true)
                    .storeRef(
                        UsdtCustodyProbeFunding { sponsor: in.senderAddress }.toCell(),
                    )
                    .toSlice(),
            );
        }
        ReportUsdtContribution => {
            protectUsdtCallBudget(in.valueCoins);
            if (storage.status == UsdtContributionStatus.Deposited) {
                reportContribution(storage, in.senderAddress);
            } else if (storage.status == UsdtContributionStatus.Committed) {
                val resolutionRequest = createMessage({
                    bounce: BounceMode.RichBounce,
                    dest: terms.escrow,
                    value: grams("0"),
                    body: UsdtContributionResolutionRequested {
                        terms: storage.terms,
                        budgetOwner: in.senderAddress,
                    },
                });
                // SAFETY: The pre-message intake balance is reserved; only this report advance reaches the escrow.
                resolutionRequest.send(SEND_MODE_CARRY_ALL_BALANCE);
            } else {
                returnUsdtCallChange(in.senderAddress, terms.escrow);
            }
        }
        CommitUsdtContribution => {
            assert (
                msg.terms.hash() == storage.terms.hash()
            ) throw UsdtContributionErrors.InvalidTerms;
            assert (in.senderAddress == terms.escrow) throw UsdtContributionErrors.Unauthorized;
            assert (
                storage.status != UsdtContributionStatus.Refunded
            ) throw UsdtContributionErrors.InvalidState;
            if (storage.payoutPlan() != null) {
                assert (
                    storage.payoutPlan()!.hash() == msg.plan.hash()
                ) throw UsdtContributionErrors.InvalidTerms;
            }
            storage.status = UsdtContributionStatus.Committed;
            // The immutable escrow restores its durable winner after owner recreation.
            // Once known, a selected leg cannot be replaced by a later command.
            if (storage.payoutSelections() != null) {
                val before = storage.payoutSelections()!.load();
                val after = msg.selections.load();
                assert (
                    (before.recipient == null ||
                        (after.recipient != null && before.recipient == after.recipient)) &&
                    (before.marketplaceFee == null ||
                        (after.marketplaceFee != null &&
                            before.marketplaceFee == after.marketplaceFee))
                ) throw UsdtContributionErrors.InvalidTerms;
            }
            storage.setCommitment(msg.plan, msg.selections);
            protectUsdtCallBudget(in.valueCoins);
            val legCount = terms.payoutCount();
            val advance = usdtPayoutAssignmentAdvance();
            assert (
                in.valueCoins >= advance * legCount + usdtContributionCommitOverhead(legCount)
            ) throw UsdtContributionErrors.InvalidState;
            val sponsor = msg.budgetOwner ?? terms.escrow;
            if (terms.amount > terms.marketplaceFee) {
                beginPayoutLeg(mutate storage, UsdtPayoutLeg.Recipient, sponsor, advance);
            }
            if (terms.marketplaceFee > 0) {
                beginPayoutLeg(mutate storage, UsdtPayoutLeg.MarketplaceFee, sponsor, advance);
            }
            storage.save();
            returnUsdtCallChange(sponsor, terms.escrow);
        }
        UsdtPayoutHoldingReady => {
            assert (
                storage.status == UsdtContributionStatus.Committed && storage.payoutPlan() != null
            ) throw UsdtContributionErrors.InvalidState;
            val payout = usdtPayoutTerms(
                storage.terms,
                storage.payoutPlan()!,
                contract.getAddress(),
                msg.leg,
                msg.attempt,
            );
            assert (
                in.senderAddress == usdtPayoutInit(payout).calculateAddress()
            ) throw UsdtContributionErrors.InvalidReceipt;
            val allocation = storage.allocations().get(msg.leg);
            assert (allocation.isFound) throw UsdtContributionErrors.InvalidState;
            var current = allocation.loadValue();
            if (
                current.attempt != msg.attempt || current.dispatched ||
                storage.payoutSelections()!.load().forLeg(msg.leg) != null
            ) {
                protectUsdtCallBudget(in.valueCoins);
                returnUsdtCallChange(msg.budgetOwner, terms.escrow);
                return;
            }
            current.dispatched = true;
            storage.setAllocation(msg.leg, current);
            storage.save();
            // The canonical holding echoes this operation's payer. Preparing or
            // recovering an allocation cannot spend another participant's old advance.
            sendContributionTokens(
                in.senderAddress,
                payout.load().details.load().amount,
                payout.load().nativeChangeRecipient(msg.budgetOwner),
                in.valueCoins,
                usdtPayoutForwardValue(in.valueCoins),
                beginCell()
                    .storeBool(true)
                    .storeRef(
                        UsdtCustodyProbeFunding { sponsor: msg.budgetOwner }.toCell(),
                    )
                    .toSlice(),
            );
        }
        UsdtPayoutHoldingUnavailable => {
            assert (
                storage.status == UsdtContributionStatus.Committed
            ) throw UsdtContributionErrors.InvalidState;
            val payout = usdtPayoutTerms(
                storage.terms,
                storage.payoutPlan()!,
                contract.getAddress(),
                msg.leg,
                msg.attempt,
            );
            assert (
                in.senderAddress == usdtPayoutInit(payout).calculateAddress()
            ) throw UsdtContributionErrors.InvalidReceipt;
            protectUsdtCallBudget(in.valueCoins);
            val current = storage.allocations().get(msg.leg);
            if (
                !current.isFound || current.loadValue().attempt != msg.attempt ||
                storage.payoutSelections()!.load().forLeg(msg.leg) != null
            ) {
                returnUsdtCallChange(msg.budgetOwner, terms.escrow);
                return;
            }
            // A failed probe does not prove that the earlier transfer cannot arrive.
            // A fresh holding is safe because the escrow durably selects one winner.
            val attempt = blockchain.logicalTime() as uint64;
            storage.setAllocation(msg.leg, UsdtContributionAllocation { attempt });
            storage.save();
            val nextPayout = usdtPayoutTerms(
                storage.terms,
                storage.payoutPlan()!,
                contract.getAddress(),
                msg.leg,
                attempt,
            );
            val preparation = createMessage({
                bounce: BounceMode.RichBounce,
                dest: usdtPayoutInit(nextPayout),
                value: grams("0"),
                body: PrepareUsdtPayoutHolding {
                    terms: nextPayout,
                    budgetOwner: msg.budgetOwner,
                },
            });
            // SAFETY: The pre-message intake balance is reserved; only the failed probe advance funds this fresh attempt.
            preparation.send(
                SEND_MODE_CARRY_ALL_BALANCE,
            );
        }
        RecordUsdtPayoutSelections => {
            assert (
                msg.terms.hash() == storage.terms.hash()
            ) throw UsdtContributionErrors.InvalidTerms;
            assert (in.senderAddress == terms.escrow) throw UsdtContributionErrors.Unauthorized;
            assert (
                storage.status != UsdtContributionStatus.Refunded
            ) throw UsdtContributionErrors.InvalidState;
            if (storage.payoutPlan() != null) {
                assert (
                    storage.payoutPlan()!.hash() == msg.plan.hash()
                ) throw UsdtContributionErrors.InvalidTerms;
            }
            if (storage.payoutSelections() != null) {
                val before = storage.payoutSelections()!.load();
                val after = msg.selections.load();
                assert (
                    (before.recipient == null ||
                        (after.recipient != null && before.recipient == after.recipient)) &&
                    (before.marketplaceFee == null ||
                        (after.marketplaceFee != null &&
                            before.marketplaceFee == after.marketplaceFee))
                ) throw UsdtContributionErrors.InvalidTerms;
            }
            storage.status = UsdtContributionStatus.Committed;
            storage.setCommitment(msg.plan, msg.selections);
            storage.save();
            protectUsdtCallBudget(in.valueCoins);
            returnUsdtCallChange(msg.budgetOwner, terms.escrow);
        }
        RefundUsdtContribution => {
            assert (
                msg.terms.hash() == storage.terms.hash()
            ) throw UsdtContributionErrors.InvalidTerms;
            assert (in.senderAddress == terms.escrow) throw UsdtContributionErrors.Unauthorized;
            assert (
                storage.status != UsdtContributionStatus.Committed
            ) throw UsdtContributionErrors.InvalidState;
            storage.status = UsdtContributionStatus.Refunded;
            storage.setRefundReason(msg.comment);
            storage.save();
            sendContributionTokens(
                terms.contributor,
                terms.amount,
                msg.budgetOwner ?? terms.escrow,
                in.valueCoins,
                1,
                msg.comment.forwardPayload(),
            );
        }
        WithdrawUsdtContributionRefund => {
            val selected = storage.payoutSelections();
            val fullySelected = selected != null && terms.hasSelectedPayouts(selected.load());
            assert (
                storage.status == UsdtContributionStatus.Refunded ||
                (storage.status == UsdtContributionStatus.Committed && fullySelected)
            ) throw UsdtContributionErrors.InvalidState;
            assert (msg.amount > 0) throw UsdtContributionErrors.InvalidTerms;
            val comment = storage.status == UsdtContributionStatus.Refunded
                ? storage.refundReason()!
                : TextComment {
                    text: "@gettran: Refund (surplus contribution)".literalSlice(),
                }.toCell();
            sendContributionTokens(
                terms.contributor,
                msg.amount,
                in.senderAddress,
                in.valueCoins,
                1,
                comment.forwardPayload(),
            );
        }
        JettonExcesses => {
            protectUsdtCallBudget(in.valueCoins);
            returnUsdtCallChange(terms.contributor, terms.escrow);
        }
    }
}

fun beginPayoutLeg(
    mutate storage: UsdtContributionStorage,
    leg: UsdtPayoutLeg,
    sponsor: address,
    advance: coins,
) {
    val selected = storage.payoutSelections()!.load().forLeg(leg);
    val current = storage.allocations().get(leg);
    if (selected == null && current.isFound && current.loadValue().dispatched) {
        // Retry through the escrow's durable decision; never issue a second debit
        // to an already dispatched allocation merely because its receipt is late.
        val allocation = current.loadValue();
        val payout = usdtPayoutTerms(
            storage.terms,
            storage.payoutPlan()!,
            contract.getAddress(),
            leg,
            allocation.attempt,
        );
        val custodyProbe = createMessage({
            bounce: BounceMode.RichBounce,
            dest: usdtPayoutInit(payout),
            value: advance,
            body: ProbeUsdtPayoutHolding {
                terms: payout,
                refundTo: sponsor,
            },
        });
        custodyProbe.send(SEND_MODE_PAY_FEES_SEPARATELY);
        return;
    }
    val attempt = selected == null
        ? (current.isFound ? current.loadValue().attempt : (blockchain.logicalTime() as uint64))
        : selected;
    storage.setAllocation(
        leg,
        UsdtContributionAllocation {
            attempt,
            dispatched: selected != null,
        },
    );
    val payout = usdtPayoutTerms(
        storage.terms,
        storage.payoutPlan()!,
        contract.getAddress(),
        leg,
        attempt,
    );
    val preparation = createMessage({
        bounce: BounceMode.RichBounce,
        dest: usdtPayoutInit(payout),
        value: advance,
        body: selected != null
            ? ReportUsdtPayoutHolding {
                terms: payout,
                refundTo: sponsor,
            }.toCell() as cell
            : PrepareUsdtPayoutHolding {
                terms: payout,
                budgetOwner: sponsor,
            }.toCell() as cell,
    });
    preparation.send(SEND_MODE_PAY_FEES_SEPARATELY);
}

fun reportContribution(storage: UsdtContributionStorage, budgetOwner: address) {
    val receipt = createMessage({
        bounce: BounceMode.RichBounce,
        dest: storage.terms.load().escrow,
        value: grams("0"),
        body: UsdtContributionReceived {
            terms: storage.terms,
            budgetOwner,
        },
    });
    // SAFETY: The caller reserved the pre-message intake balance; this receipt forwards only the current advance.
    receipt.send(SEND_MODE_CARRY_ALL_BALANCE);
}

fun sendContributionTokens(
    recipient: address,
    amount: coins,
    sponsor: address,
    incoming: coins,
    forward: coins,
    payload: slice,
) {
    protectUsdtCallBudget(incoming);
    val transfer = createMessage({
        bounce: BounceMode.RichBounce,
        dest: deriveUsdtWalletFor(contract.getAddress()),
        value: grams("0"),
        body: JettonTransfer {
            queryId: blockchain.logicalTime() as uint64,
            jettonAmount: amount,
            transferRecipient: recipient,
            sendExcessesTo: sponsor,
            forwardTonAmount: forward,
            forwardPayload: payload,
        },
    });
    // SAFETY: The caller reserved retained intake funding; the current sponsor alone funds this token request.
    transfer.send(SEND_MODE_CARRY_ALL_BALANCE);
}

type BouncedContributionReceipt = UsdtContributionReceived | UsdtContributionResolutionRequested

fun onBouncedMessage(in: InMessageBounced) {
    val termsCell = UsdtContributionStorage.load().terms;
    val terms = termsCell.load();
    val bounced = lazy RichBounceBody.fromSlice(in.bouncedBody);
    var sponsor: address? = null;
    if (in.senderAddress == deriveUsdtWalletFor(contract.getAddress())) {
        val transfer = lazy JettonTransfer.fromCell(bounced.originalBody);
        sponsor = transfer.sendExcessesTo;
    } else if (in.senderAddress == terms.escrow) {
        val receipt = lazy BouncedContributionReceipt.fromCell(bounced.originalBody);
        match (receipt) {
            UsdtContributionReceived => {
                assert (
                    receipt.terms.hash() == termsCell.hash()
                ) throw UsdtContributionErrors.InvalidTerms;
                sponsor = receipt.budgetOwner;
            }
            UsdtContributionResolutionRequested => {
                assert (
                    receipt.terms.hash() == termsCell.hash()
                ) throw UsdtContributionErrors.InvalidTerms;
                sponsor = receipt.budgetOwner;
            }
        }
    }
    if (sponsor == null) {
        sponsor = bouncedUsdtIntakeCommandOwner(
            in.senderAddress,
            bounced.originalBody.beginParse(),
            termsCell,
        );
    }
    if (sponsor != null) {
        // A failed receipt does not undo the held tokens or establish delivery.
        protectUsdtCallBudget(in.valueCoins);
        returnUsdtCallChange(sponsor, terms.escrow);
    }
}

get fun contribution_state(): UsdtContributionStorage {
    return UsdtContributionStorage.load();
}

get fun usdt_recovery_storage_reserve(): coins {
    return usdtRecoveryStorageReserve();
}
