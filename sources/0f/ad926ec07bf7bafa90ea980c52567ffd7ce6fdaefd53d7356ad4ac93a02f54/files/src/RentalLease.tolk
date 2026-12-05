import "shared/errors"
import "shared/helpers"
import "shared/messages"
import "shared/standard-messages"
import "shared/storage"

contract RentalLease {
    description: "Single rental custody account returning NFT to its immutable vault"
    storage: LeaseStored
    storageAtDeployment: LeaseInit
    incomingMessages: LeaseMessages
}

struct LeaseOutbox {
    nftValue: coins? = null
    protected: coins = P_RESERVE
    reserved: bool = false
    refundTo: address? = null
}

fun LeaseOutbox.reserve(mutate self) {
    if (!self.reserved) {
        reserveGramsOnBalance(P_RESERVE, RESERVE_MODE_EXACT_AMOUNT);
        self.reserved = true;
    }
}

fun LeaseState.identity(self): LeaseIdentity {
    return self.boot.load().identity.load();
}

fun LeaseState.matches(self, sequence: uint64, identityHash: uint256) {
    assert (
        self.identity().sequence == sequence && self.boot.load().identity.hash() == identityHash
    ) throw ProtocolErrors.InvalidIdentity;
}

fun LeaseState.terminal(self): bool {
    return self.phase == LeasePhase.Aborting || self.phase == LeasePhase.Returning ||
        self.phase == LeasePhase.Closed;
}

fun LeaseState.canReleaseSurplus(self): bool {
    return self.pendingQuery == 0 &&
        (self.phase == LeasePhase.Closed ||
            (self.decision == LeaseDecision.Unknown &&
                blockchain.now() >= self.identity().emergencyReturnAt()));
}

fun LeaseState.canClose(self): bool {
    return self.phase == LeasePhase.Closed && self.pendingQuery == 0 && self.reportAcknowledged;
}

fun closeLease(renter: address) {
    val refund = createMessage({
        dest: renter,
        value: 0,
        bounce: BounceMode.NoBounce,
        body: paymentComment("Rent closed".literalSlice()),
    });
    // SAFETY: Delete only after confirmed return and no pending NFT operation.
    refund.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_DESTROY | SEND_MODE_IGNORE_ERRORS);
}

fun LeaseState.newQuery(mutate self, kind: int) {
    val operation = max(self.operation + 1, blockchain.logicalTime());
    assert (operation < (1 << 56)) throw ProtocolErrors.InvalidState;
    self.operation = operation as uint56;
    self.pendingQuery = (kind << 56) | self.operation;
}

fun LeaseState.report(self) {
    val id = self.identity();
    val report = createMessage({
        dest: id.vault,
        value: messageValue(),
        bounce: BounceMode.Only256BitsOfBody,
        body: LeaseReport {
            sequence: id.sequence,
            identityHash: self.boot.load().identity.hash(),
            decision: self.decision,
            startedAt: self.startedAt,
            expiresAt: self.expiresAt,
            terminal: self.terminal(),
        },
    });
    report.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun LeaseState.queryReturn(self) {
    val id = self.identity();
    val query = createMessage({
        dest: id.vault,
        value: queryValue(),
        bounce: BounceMode.Only256BitsOfBody,
        body: QueryReturnReceipt {
            sequence: id.sequence,
            identityHash: self.boot.load().identity.hash(),
        },
    });
    query.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun LeaseState.returnNft(mutate self, mutate outbox: LeaseOutbox) {
    val id = self.identity();
    if (outbox.refundTo != null && self.phase != LeasePhase.Closed) {
        outbox.protected += queryValue();
    }
    if (self.phase != LeasePhase.Closed) {
        self.phase = LeasePhase.Returning;
    }
    self.newQuery(2);
    outbox.reserve();
    sendProtocolNft(
        id.nft,
        self.pendingQuery,
        id.vault,
        nftForwardValue(),
        RefNftPayload {
            value: LeaseReturnContext {
                sequence: id.sequence,
                identityHash: self.boot.load().identity.hash(),
            }.toCell(),
        },
        outbox.nftValue,
    );
}

fun onInternalMessage(in: InMessage) {
    var state = LeaseState.load();
    val id = state.identity();
    var outbox = LeaseOutbox {};
    if (in.body.isEmpty()) {
        state.save();
        return;
    }
    assert (in.body.remainingBitsCount() >= 32) throw ProtocolErrors.UnknownMessage;
    val msg = lazy LeaseMessages.fromSlice(in.body);
    match (msg) {
        EnsureLease => {
            assert (in.senderAddress == id.vault) throw ProtocolErrors.Unauthorized;
            state.matches(msg.sequence, msg.identityHash);
            assert (msg.startDeadline > 0) throw ProtocolErrors.InvalidTerms;
            assert (msg.startDeadline == id.startDeadline) throw ProtocolErrors.InvalidIdentity;
            if (!state.initialized) {
                state.initialized = true;
                state.startDeadline = msg.startDeadline;
            } else if (state.decision != LeaseDecision.Aborted) {
                assert (
                    state.startDeadline == msg.startDeadline
                ) throw ProtocolErrors.InvalidIdentity;
            }
            val ready = createMessage({
                dest: id.vault,
                value: messageValue(),
                bounce: BounceMode.Only256BitsOfBody,
                body: LeaseReady {
                    sequence: id.sequence,
                    identityHash: state.boot.load().identity.hash(),
                },
            });
            ready.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            if (state.decision != LeaseDecision.Unknown) {
                state.report();
            }
        }
        NftOwnershipAssigned => {
            if (state.phase == LeasePhase.Closed) {
                outbox.nftValue = recoveryNftValue();
            }
            assert (
                in.senderAddress == id.nft && msg.previousOwner == id.vault
            ) throw ProtocolErrors.Unauthorized;
            assert (msg.forwardPayload is RefNftPayload) throw ProtocolErrors.InvalidIdentity;
            val context = HandoffContext.fromCell(msg.forwardPayload.value);
            state.matches(context.sequence, context.identityHash);
            if (
                state.decision == LeaseDecision.Aborted || state.phase == LeasePhase.Closed ||
                state.phase == LeasePhase.Returning
            ) {
                state.returnNft(mutate outbox);
            } else if (state.phase == LeasePhase.AwaitingNft) {
                assert (state.initialized) throw ProtocolErrors.InvalidState;
                if (blockchain.now() >= state.startDeadline) {
                    state.decision = LeaseDecision.Aborted;
                    state.phase = LeasePhase.Aborting;
                    state.returnNft(mutate outbox);
                    state.report();
                } else {
                    state.phase = LeasePhase.CheckingCustody;
                    state.newQuery(1);
                    outbox.reserve();
                    sendProtocolNft(
                        id.nft,
                        state.pendingQuery,
                        contract.getAddress(),
                        0,
                        emptyProtocolPayload(),
                        nftProbeValue(),
                    );
                }
            }
        }
        NftExcesses => {
            assert (in.senderAddress == id.nft) throw ProtocolErrors.Unauthorized;
            if (state.canReleaseSurplus() && !state.canClose()) {
                outbox.protected = leaseReserve();
                outbox.refundTo = id.parties.load().renter;
            }
            if (msg.queryId == state.pendingQuery && state.pendingQuery != 0) {
                if (state.phase == LeasePhase.CheckingCustody) {
                    if (blockchain.now() >= state.startDeadline) {
                        state.decision = LeaseDecision.Aborted;
                        state.phase = LeasePhase.Aborting;
                        state.returnNft(mutate outbox);
                    } else {
                        val duration = id.quote.load().duration;
                        assert (
                            duration > 0 && blockchain.now() + duration <= 0xffffffff
                        ) throw ProtocolErrors.InvalidTerms;
                        state.decision = LeaseDecision.Activated;
                        state.phase = LeasePhase.Active;
                        state.startedAt = blockchain.now();
                        state.expiresAt = blockchain.now() + duration;
                        state.pendingQuery = 0;
                    }
                    state.report();
                } else if (
                    state.phase == LeasePhase.Closed &&
                    ((state.pendingQuery >> 56) == 3 || (state.pendingQuery >> 56) == 1)
                ) {
                    outbox.nftValue = recoveryNftValue();
                    state.returnNft(mutate outbox);
                } else if (state.phase == LeasePhase.Closed) {
                    state.pendingQuery = 0;
                } else if (state.terminal()) {
                    state.pendingQuery = 0;
                }
            }
        }
        AbortLeaseStart => {
            assert (in.senderAddress == id.vault) throw ProtocolErrors.Unauthorized;
            state.matches(msg.sequence, msg.identityHash);
            if (state.decision == LeaseDecision.Unknown) {
                state.initialized = true;
                state.decision = LeaseDecision.Aborted;
                state.phase = LeasePhase.Aborting;
                state.returnNft(mutate outbox);
            }
            state.report();
        }
        QueryLeaseReport => {
            assert (in.senderAddress == id.vault) throw ProtocolErrors.Unauthorized;
            state.matches(msg.sequence, msg.identityHash);
            state.report();
        }
        RestoreLease => {
            outbox.nftValue = recoveryNftValue();
            assert (in.senderAddress == id.vault) throw ProtocolErrors.Unauthorized;
            state.matches(msg.sequence, msg.identityHash);
            assert (msg.startDeadline > 0) throw ProtocolErrors.InvalidTerms;
            assert (msg.startDeadline == id.startDeadline) throw ProtocolErrors.InvalidIdentity;
            if (msg.decision == LeaseDecision.Activated) {
                val duration = id.quote.load().duration;
                assert (
                    duration > 0 && msg.startedAt > 0 && msg.startedAt < msg.startDeadline &&
                    msg.startedAt + duration <= 0xffffffff &&
                    msg.expiresAt == msg.startedAt + duration
                ) throw ProtocolErrors.InvalidTerms;
                if (msg.terminal) {
                    assert (blockchain.now() >= msg.expiresAt) throw ProtocolErrors.NotExpired;
                }
            } else {
                assert (
                    msg.decision == LeaseDecision.Aborted && msg.startedAt == 0 &&
                    msg.expiresAt == 0 &&
                    msg.terminal
                ) throw ProtocolErrors.InvalidState;
            }
            assert (
                state.startDeadline == 0 || state.startDeadline == msg.startDeadline
            ) throw ProtocolErrors.InvalidIdentity;
            if (state.decision != LeaseDecision.Unknown) {
                assert (
                    state.decision == msg.decision && state.startedAt == msg.startedAt &&
                    state.expiresAt == msg.expiresAt
                ) throw ProtocolErrors.ConflictingDecision;
            }
            state.initialized = true;
            state.startDeadline = msg.startDeadline;
            state.decision = msg.decision;
            state.startedAt = msg.startedAt;
            state.expiresAt = msg.expiresAt;
            if (!state.terminal()) {
                state.phase = msg.decision == LeaseDecision.Activated
                    ? LeasePhase.Active
                    : LeasePhase.Aborting;
            }
            if (state.terminal() || msg.terminal || blockchain.now() >= state.expiresAt) {
                state.returnNft(mutate outbox);
            }
            state.report();
        }
        EmergencyReturnNft => {
            outbox.nftValue = recoveryNftValue();
            outbox.protected = protectedOperationalBalance(in.valueCoins);
            outbox.refundTo = in.senderAddress;
            outbox.reserve();
            requireBudget(in.valueCoins, emergencyBudget(state.decision == LeaseDecision.Unknown));
            assert (blockchain.now() >= id.emergencyReturnAt()) throw ProtocolErrors.NotExpired;
            if (state.decision != LeaseDecision.Unknown) {
                state.returnNft(mutate outbox);
                state.report();
            } else {
                outbox.reserve();
                sendProtocolNft(
                    id.nft,
                    0,
                    id.vault,
                    0,
                    emptyProtocolPayload(),
                    recoveryNftValue(),
                );
            }
        }
        ReportAccepted => {
            assert (in.senderAddress == id.vault) throw ProtocolErrors.Unauthorized;
            state.matches(msg.sequence, msg.identityHash);
            state.reportAcknowledged = true;
        }
        FinishLease => {
            outbox.protected = protectedOperationalBalance(in.valueCoins);
            outbox.refundTo = in.senderAddress;
            outbox.reserve();
            requireBudget(in.valueCoins, finishBudget());
            assert (state.decision == LeaseDecision.Activated) throw ProtocolErrors.InvalidState;
            assert (blockchain.now() >= state.expiresAt) throw ProtocolErrors.NotExpired;
            state.returnNft(mutate outbox);
            state.report();
        }
        ReconcileLease => {
            outbox.protected = protectedOperationalBalance(in.valueCoins);
            outbox.refundTo = in.senderAddress;
            outbox.reserve();
            requireBudget(in.valueCoins, reconcileBudget(state.phase));
            if (state.phase == LeasePhase.Closed) {
                outbox.protected += recoveryNftValue() + executionBudget(45000, 2) -
                    nftProbeValue();
                state.newQuery(3);
                outbox.reserve();
                sendProtocolNft(
                    id.nft,
                    state.pendingQuery,
                    contract.getAddress(),
                    0,
                    emptyProtocolPayload(),
                    nftProbeValue(),
                );
            } else if (state.terminal()) {
                state.report();
                state.returnNft(mutate outbox);
            } else {
                state.report();
            }
        }
        ReturnConfirmed => {
            assert (in.senderAddress == id.vault) throw ProtocolErrors.Unauthorized;
            state.matches(msg.sequence, msg.identityHash);
            assert (
                state.terminal() && state.decision != LeaseDecision.Unknown
            ) throw ProtocolErrors.InvalidState;
            state.phase = LeasePhase.Closed;
            state.reportAcknowledged = true;
        }
        ClaimLeaseSurplus => {
            requireBudget(in.valueCoins, accountingBudget());
            assert (state.canReleaseSurplus()) throw ProtocolErrors.InvalidState;
            if (!state.canClose()) {
                if (max(0, contract.getOriginalBalance() - in.valueCoins) <= leaseReserve()) {
                    refundRejectedPayment(in.senderAddress, in.valueCoins);
                    return;
                }
                outbox.protected = leaseReserve();
                outbox.refundTo = id.parties.load().renter;
            }
        }
        else => {
            throw ProtocolErrors.UnknownMessage;
        }
    }
    if (state.canClose()) {
        state.save();
        closeLease(id.parties.load().renter);
        return;
    }
    if (outbox.refundTo != null) {
        outbox.reserve();
        protectRefundRemainder(outbox.protected, P_RESERVE);
        refundSurplus(outbox.refundTo!);
    }
    state.save();
}

fun onBouncedMessage(in: InMessageBounced) {
    var state = LeaseState.load();
    val id = state.identity();
    if (in.senderAddress == id.vault && state.canReleaseSurplus()) {
        if (state.canClose()) {
            closeLease(id.parties.load().renter);
        } else {
            reserveGramsOnBalance(leaseReserve(), RESERVE_MODE_AT_MOST);
            refundSurplus(id.parties.load().renter);
        }
        return;
    }
    if (in.senderAddress != id.nft) {
        return;
    }
    in.bouncedBody.skipBouncedPrefix();
    if (in.bouncedBody.remainingBitsCount() < 96) {
        return;
    }
    val msg = lazy ProtocolTransferBounce.fromSlice(in.bouncedBody);
    match (msg) {
        ProtocolTransferBounce => {
            if (state.canReleaseSurplus()) {
                if (state.canClose()) {
                    closeLease(id.parties.load().renter);
                } else {
                    reserveGramsOnBalance(leaseReserve(), RESERVE_MODE_AT_MOST);
                    refundSurplus(id.parties.load().renter);
                }
                return;
            }
            if (msg.queryId != state.pendingQuery || state.pendingQuery == 0) {
                return;
            }
            state.pendingQuery = 0;
            if (state.phase == LeasePhase.CheckingCustody) {
                state.decision = LeaseDecision.Aborted;
                state.phase = LeasePhase.Aborting;
                state.report();
            } else if (state.terminal() && state.phase != LeasePhase.Closed) {
                state.queryReturn();
            }
            state.save();
            if (state.canClose()) {
                closeLease(id.parties.load().renter);
            }
        }
        else => {}
    }
}

get fun get_public_key(): uint256 {
    return LeaseState.load().identity().quote.load().proofKey;
}

get fun leaseIdentity(): LeaseIdentity {
    return LeaseState.load().identity();
}

get fun leaseState(): LeaseState {
    return LeaseState.load();
}

get fun minimumValue(opcode: uint32): coins {
    return match (opcode) {
        0x524c0005 => finishBudget(),
        0x524c0007 => reconcileBudget(LeaseState.load().phase),
        0x524c000b => emergencyBudget(LeaseState.load().decision == LeaseDecision.Unknown),
        0x524c000c => accountingBudget(),
        else => throw ProtocolErrors.UnknownMessage,
    };
}
