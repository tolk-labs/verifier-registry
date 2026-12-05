import "@stdlib/gas-payments"
import "shared/errors"
import "shared/helpers"
import "shared/messages"
import "shared/standard-messages"
import "shared/storage"

contract RentalVault {
    description: "Permanent NFT vault with independent rental accounts and optional auto relisting"
    storage: VaultStored
    storageAtDeployment: VaultInit
    incomingMessages: VaultMessages
}

struct VaultOutbox {
    reserved: bool = false
    reservedAmount: coins = 0
    protected: coins = P_RESERVE
    refundTo: address? = null
}

fun VaultMoney.requirePayoutCoverage(self, budget: coins) {
    assert (
        contract.getOriginalBalance() >= self.liabilities() + P_RESERVE + budget
    ) throw ProtocolErrors.InsufficientCoverage;
}

fun VaultOutbox.reserve(mutate self, money: VaultMoney) {
    if (!self.reserved) {
        self.reservedAmount = money.liabilities() + P_RESERVE;
        reserveGramsOnBalance(self.reservedAmount, RESERVE_MODE_EXACT_AMOUNT);
        self.reserved = true;
    }
}

fun VaultOutbox.refundIncoming(mutate self, value: coins, recipient: address, adjustment: int = 0) {
    self.protected = protectedOperationalBalance(value, adjustment);
    self.refundTo = recipient;
}

fun sendEnsureLease(
    cycle: VaultCycle,
    config: VaultConfig,
    money: VaultMoney,
    mutate outbox: VaultOutbox,
    abort: bool = false,
    recovering: bool = false,
) {
    outbox.reserve(money);
    val body: AbortLeaseStart | EnsureLease = abort
        ? AbortLeaseStart {
            sequence: cycle.identity.load().sequence,
            identityHash: cycle.identity.hash(),
        } as (AbortLeaseStart | EnsureLease)
        : EnsureLease {
            sequence: cycle.identity.load().sequence,
            identityHash: cycle.identity.hash(),
            startDeadline: cycle.startDeadline,
        } as (AbortLeaseStart | EnsureLease);
    val deploy = createMessage({
        dest: leaseDeployment(cycle.identity, config.leaseCode),
        value: abort ? (recovering ? leaseRestoreValue() : abortSeedValue()) : leaseSeedValue(),
        bounce: BounceMode.Only256BitsOfBody,
        body,
    });
    deploy.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun handoffNft(
    mutate runtime: VaultRuntime,
    cycle: VaultCycle,
    money: VaultMoney,
    mutate outbox: VaultOutbox,
) {
    runtime.operation += 1;
    outbox.reserve(money);
    sendProtocolNft(
        cycle.identity.load().nft,
        (4 << 56) | runtime.operation,
        cycle.lease,
        nftForwardValue(),
        RefNftPayload {
            value: HandoffContext {
                sequence: cycle.identity.load().sequence,
                identityHash: cycle.identity.hash(),
            }.toCell(),
        },
    );
}

fun queryLeaseReport(cycle: VaultCycle, money: VaultMoney, mutate outbox: VaultOutbox) {
    outbox.reserve(money);
    val query = createMessage({
        dest: cycle.lease,
        value: messageValue(),
        bounce: BounceMode.Only256BitsOfBody,
        body: QueryLeaseReport {
            sequence: cycle.identity.load().sequence,
            identityHash: cycle.identity.hash(),
        },
    });
    query.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun confirmLeaseReturn(cycle: VaultCycle, money: VaultMoney, mutate outbox: VaultOutbox) {
    outbox.reserve(money);
    val reply = createMessage({
        dest: cycle.lease,
        value: messageValue(),
        bounce: BounceMode.Only256BitsOfBody,
        body: ReturnConfirmed {
            sequence: cycle.identity.load().sequence,
            identityHash: cycle.identity.hash(),
        },
    });
    reply.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun finishVaultCycle(
    mutate runtime: VaultRuntime,
    cycle: VaultCycle,
    policy: ListingPolicy,
    money: VaultMoney,
    mutate outbox: VaultOutbox,
) {
    runtime.storeCycle(cycle);
    if (!(cycle.terminal && cycle.returned && cycle.accounted)) {
        return;
    }
    val sequence = cycle.identity.load().sequence;
    val closingCurrent = runtime.current != null &&
        runtime.current.load().identity.load().sequence == sequence;
    if (closingCurrent) {
        runtime.current = null;
        runtime.phase = policy.autoRelist ? VaultPhase.Ready : VaultPhase.Paused;
        if (runtime.probe != null && runtime.probe.load().sequence == sequence) {
            runtime.probe = null;
        }
    }
    if (closingCurrent) {
        outbox.protected = money.liabilities() + max(P_RESERVE, cycle.gasBaseline) as coins;
        outbox.refundTo = cycle.identity.load().parties.load().renter;
    }
    confirmLeaseReturn(cycle, money, mutate outbox);
}

fun sendVaultProbe(
    mutate runtime: VaultRuntime,
    identity: VaultIdentity,
    kind: ProbeKind,
    sequence: uint64,
    money: VaultMoney,
    mutate outbox: VaultOutbox,
) {
    val query = runtime.newProbe(kind, sequence);
    outbox.reserve(money);
    sendProtocolNft(
        identity.nft,
        query,
        contract.getAddress(),
        0,
        emptyProtocolPayload(),
        nftProbeValue(),
    );
}

fun sendVaultWithdrawal(
    runtime: VaultRuntime,
    identity: VaultIdentity,
    money: VaultMoney,
    mutate outbox: VaultOutbox,
) {
    outbox.reserve(money);
    val withdrawal = createMessage({
        dest: identity.nft,
        value: 0,
        bounce: BounceMode.Only256BitsOfBody,
        body: protocolNftBody(
            runtime.probe!.load().queryId,
            identity.owner,
            contract.getAddress(),
            0,
            emptyProtocolPayload(),
        ),
    });
    // SAFETY: Credits and storage remain reserved.
    withdrawal.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun validateRentPayment(
    body: slice,
    sender: address,
    value: coins,
    config: VaultConfig,
    identity: VaultIdentity,
    runtime: VaultRuntime,
    policy: ListingPolicy,
    money: VaultMoney,
): Cell<RentRequest>? {
    try {
        val message = Rent.fromSlice(body);
        val request = message.request.load();
        val quote = request.quote.load();
        if (
            !(request.vault == contract.getAddress() && request.networkId == config.networkId &&
                config.version == P_PROTOCOL_VERSION &&
                sender != identity.owner &&
                value >= quote.price + rentBudget(config.leaseCode) &&
                max(0, contract.getOriginalBalance() - value) >= money.liabilities() &&
                runtime.factoryConfirmed &&
                runtime.phase == VaultPhase.Ready &&
                runtime.current == null &&
                runtime.probe == null &&
                policy.revision == request.revision &&
                request.sequence == runtime.sequence + 1 &&
                quote.duration % P_SECONDS_PER_DAY == 0 &&
                quote.price == policy.quotePrice(quote.duration / P_SECONDS_PER_DAY) &&
                quote.proofKey != 0 &&
                !runtime.usedProofKeys.exists(quote.proofKey) &&
                blockchain.now() <= message.validUntil &&
                blockchain.now() + P_START_TIMEOUT + quote.duration <= 0xffffffff)
        ) {
            return null;
        }
        return message.request;
    } catch (_error) {
        return null;
    }
}

fun onInternalMessage(in: InMessage) {
    var state = VaultState.load();
    val boot = state.boot.load();
    val identity = boot.identity.load();
    val config = boot.config.load();
    var runtime = state.runtime.load();
    var policy = state.policy.load();
    var money = state.money.load();
    var outbox = VaultOutbox {};
    if (runtime.current != null) {
        var cycle = runtime.current.load();
        val survivingBaseline = max(
            P_RESERVE,
            contract.getOriginalBalance() - in.valueCoins - money.liabilities(),
        ) as coins;
        cycle.gasBaseline = min(cycle.gasBaseline, survivingBaseline) as coins;
        runtime.storeCycle(cycle);
        outbox.protected = money.liabilities() + max(P_RESERVE, cycle.gasBaseline) as coins;
    }
    if (in.body.isEmpty()) {
        state.save();
        return;
    }
    assert (in.body.remainingBitsCount() >= 32) throw ProtocolErrors.UnknownMessage;
    val msg = lazy VaultMessages.fromSlice(in.body);
    match (msg) {
        EnsureVault => {
            assert (
                in.senderAddress == identity.factory && msg.identityHash == state.boot.hash()
            ) throw ProtocolErrors.Unauthorized;
            if (runtime.factoryConfirmed) {
                outbox.refundIncoming(in.valueCoins, identity.owner);
            } else {
                outbox.refundTo = identity.owner;
                runtime.factoryConfirmed = true;
                if (msg.recovery) {
                    policy.autoRelist = false;
                    policy.revision = blockchain.logicalTime() as uint64;
                    runtime.phase = VaultPhase.Paused;
                    runtime.probe = null;
                    runtime.publishAfterProbe = false;
                }
            }
            outbox.reserve(money);
            val ready = createMessage({
                dest: identity.factory,
                value: messageValue(),
                bounce: BounceMode.Only256BitsOfBody,
                body: VaultReady {
                    queryId: msg.queryId,
                    vaultId: vaultId(identity),
                    identityHash: state.boot.hash(),
                },
            });
            ready.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }
        RecoverVaultFromProof => {
            outbox.refundIncoming(in.valueCoins, in.senderAddress);
            requireBudget(in.valueCoins, accountingBudget());
            assert (in.senderAddress == identity.owner) throw ProtocolErrors.Unauthorized;
            val (_, factoryHash) = identity.factory.getWorkchainAndHash();
            assert (
                msg.factoryStateInit.hash() == factoryHash
            ) throw ProtocolErrors.InvalidIdentity;
            val proof = msg.factoryStateInit.load();
            assert (proof.code != null && proof.data != null) throw ProtocolErrors.InvalidIdentity;
            val factoryConfig = FactoryStorage.fromCell(proof.data).config.load();
            assert (
                factoryConfig.networkId == config.networkId &&
                factoryConfig.version == config.version &&
                config.version == P_PROTOCOL_VERSION &&
                factoryConfig.leaseCode.hash() == config.leaseCode.hash() &&
                factoryConfig.protocolFeeRelay == config.protocolFeeRelay &&
                factoryConfig.vaultCode.hash() == contract.getCode().hash() &&
                vaultDeployment(boot, factoryConfig.vaultCode).calculateAddress() ==
                contract.getAddress()
            ) throw ProtocolErrors.InvalidIdentity;
            if (!runtime.factoryConfirmed) {
                policy.validate();
                assert (
                    runtime.current == null && money.liabilities() == 0 && money.refunds.isEmpty()
                ) throw ProtocolErrors.InvalidState;
                runtime.factoryConfirmed = true;
                runtime.phase = VaultPhase.Paused;
                runtime.probe = null;
                runtime.publishAfterProbe = false;
                policy.autoRelist = false;
                policy.revision = blockchain.logicalTime() as uint64;
            }
        }
        SetAutoRelist => {
            outbox.refundIncoming(in.valueCoins, in.senderAddress);
            assert (in.senderAddress == identity.owner) throw ProtocolErrors.Unauthorized;
            assert (policy.revision == msg.revision) throw ProtocolErrors.InvalidRevision;
            policy.revision += 1;
            policy.autoRelist = msg.enabled;
            if (runtime.current == null) {
                if (!msg.enabled) {
                    runtime.publishAfterProbe = false;
                }
                if (!msg.enabled && runtime.phase == VaultPhase.Ready) {
                    runtime.phase = VaultPhase.Paused;
                }
                if (msg.enabled && runtime.phase == VaultPhase.Paused) {
                    runtime.publishAfterProbe = runtime.probe != null;
                    if (runtime.probe == null) {
                        runtime.phase = VaultPhase.Ready;
                    }
                }
            }
        }
        PublishListing => {
            outbox.refundIncoming(in.valueCoins, in.senderAddress);
            assert (in.senderAddress == identity.owner) throw ProtocolErrors.Unauthorized;
            assert (policy.revision == msg.revision) throw ProtocolErrors.InvalidRevision;
            assert (
                runtime.phase == VaultPhase.Paused && runtime.current == null &&
                runtime.probe == null
            ) throw ProtocolErrors.InvalidState;
            policy.revision += 1;
            runtime.phase = VaultPhase.Ready;
            runtime.publishAfterProbe = false;
        }
        UpdateTerms => {
            outbox.refundIncoming(in.valueCoins, in.senderAddress);
            assert (in.senderAddress == identity.owner) throw ProtocolErrors.Unauthorized;
            assert (policy.revision == msg.revision) throw ProtocolErrors.InvalidRevision;
            val terms = ListingPolicy {
                pricePerDay: msg.pricePerDay,
                minDays: msg.minDays,
                maxDays: msg.maxDays,
                discounts: msg.discounts,
                autoRelist: policy.autoRelist,
                revision: policy.revision,
            };
            terms.validate();
            policy = terms;
            policy.revision += 1;
        }
        SetListing => {
            outbox.refundIncoming(in.valueCoins, in.senderAddress);
            assert (in.senderAddress == identity.owner) throw ProtocolErrors.Unauthorized;
            assert (policy.revision == msg.revision) throw ProtocolErrors.InvalidRevision;
            val terms = ListingPolicy {
                pricePerDay: msg.pricePerDay,
                minDays: msg.minDays,
                maxDays: msg.maxDays,
                discounts: msg.discounts,
                autoRelist: policy.autoRelist,
                revision: policy.revision,
            };
            terms.validate();
            if (msg.listed != null) {
                assert (
                    runtime.current == null && (!msg.listed || runtime.probe == null) &&
                    (runtime.phase == VaultPhase.Ready || runtime.phase == VaultPhase.Paused)
                ) throw ProtocolErrors.InvalidState;
                runtime.phase = msg.listed ? VaultPhase.Ready : VaultPhase.Paused;
                runtime.publishAfterProbe = false;
            }
            policy = terms;
            policy.autoRelist = msg.autoRelist;
            policy.revision += 1;
        }
        WithdrawNft => {
            outbox.refundIncoming(in.valueCoins, in.senderAddress);
            requireBudget(in.valueCoins, withdrawBudget());
            assert (in.senderAddress == identity.owner) throw ProtocolErrors.Unauthorized;
            assert (policy.revision == msg.revision) throw ProtocolErrors.InvalidRevision;
            assert (
                runtime.current == null &&
                (runtime.phase == VaultPhase.Ready || runtime.phase == VaultPhase.Paused)
            ) throw ProtocolErrors.InvalidState;
            policy.autoRelist = false;
            policy.revision += 1;
            runtime.phase = VaultPhase.Withdrawing;
            runtime.publishAfterProbe = false;
            runtime.newProbe(ProbeKind.Withdrawal, 0);
            sendVaultWithdrawal(runtime, identity, money, mutate outbox);
        }
        Rent => {
            val checkedRequest = validateRentPayment(
                in.body,
                in.senderAddress,
                in.valueCoins,
                config,
                identity,
                runtime,
                policy,
                money,
            );
            if (checkedRequest == null) {
                refundRejectedPayment(in.senderAddress, in.valueCoins);
                return;
            }
            val request = checkedRequest.load();
            val quote = request.quote.load();
            runtime.sequence += 1;
            runtime.usedProofKeys.set(quote.proofKey, true);
            val leaseIdentity = LeaseIdentity {
                vault: contract.getAddress(),
                nft: identity.nft,
                sequence: runtime.sequence,
                revision: policy.revision,
                startDeadline: blockchain.now() + P_START_TIMEOUT,
                parties: LeaseParties {
                    owner: identity.owner,
                    renter: in.senderAddress,
                }.toCell(),
                quote: request.quote,
            }.toCell();
            outbox.refundIncoming(in.valueCoins, in.senderAddress, quote.price);
            outbox.protected = max(
                outbox.protected,
                money.liabilities() + quote.price + P_RESERVE,
            ) as coins;
            outbox.protected += startValue();
            val cycle = VaultCycle {
                gasBaseline: max(
                    P_RESERVE,
                    contract.getOriginalBalance() - in.valueCoins - money.liabilities(),
                ) as coins,
                identity: leaseIdentity,
                lease: leaseDeployment(leaseIdentity, config.leaseCode).calculateAddress(),
                startDeadline: blockchain.now() + P_START_TIMEOUT,
            };
            runtime.current = cycle.toCell();
            runtime.receipts.set(runtime.sequence, cycle.toCell());
            runtime.phase = VaultPhase.Provisioning;
            money.lockedRent += quote.price;
            sendEnsureLease(cycle, config, money, mutate outbox);
        }
        LeaseReady => {
            val found = runtime.receipts.get(msg.sequence);
            assert (found.isFound) throw ProtocolErrors.UnknownRecord;
            var cycle = found.loadValue().load();
            assert (
                in.senderAddress == cycle.lease && msg.identityHash == cycle.identity.hash()
            ) throw ProtocolErrors.Unauthorized;
            if (
                runtime.current != null &&
                runtime.current.load().identity.load().sequence == msg.sequence &&
                cycle.decision == LeaseDecision.Unknown &&
                !cycle.handoffSent &&
                !cycle.abortRequested
            ) {
                if (blockchain.now() >= cycle.startDeadline) {
                    cycle.abortRequested = true;
                    sendEnsureLease(cycle, config, money, mutate outbox, true);
                } else {
                    cycle.handoffSent = true;
                    handoffNft(mutate runtime, cycle, money, mutate outbox);
                }
                runtime.storeCycle(cycle);
            }
        }
        LeaseReport => {
            val found = runtime.receipts.get(msg.sequence);
            assert (found.isFound) throw ProtocolErrors.UnknownRecord;
            var cycle = found.loadValue().load();
            assert (
                in.senderAddress == cycle.lease && msg.identityHash == cycle.identity.hash()
            ) throw ProtocolErrors.Unauthorized;
            if (msg.decision == LeaseDecision.Unknown) {
                assert (
                    !msg.terminal && msg.startedAt == 0 && msg.expiresAt == 0
                ) throw ProtocolErrors.InvalidState;
            } else {
                assert (
                    cycle.decision == LeaseDecision.Unknown || cycle.decision == msg.decision
                ) throw ProtocolErrors.ConflictingDecision;
                if (msg.decision == LeaseDecision.Activated) {
                    assert (
                        msg.startedAt > 0 && msg.startedAt < cycle.startDeadline &&
                        msg.expiresAt == msg.startedAt + cycle.identity.load().quote.load().duration
                    ) throw ProtocolErrors.InvalidTerms;
                    if (msg.terminal) {
                        assert (blockchain.now() >= msg.expiresAt) throw ProtocolErrors.NotExpired;
                    }
                } else {
                    assert (
                        msg.startedAt == 0 && msg.expiresAt == 0 && msg.terminal
                    ) throw ProtocolErrors.InvalidState;
                }
                if (cycle.decision != LeaseDecision.Unknown) {
                    assert (
                        cycle.startedAt == msg.startedAt && cycle.expiresAt == msg.expiresAt
                    ) throw ProtocolErrors.ConflictingDecision;
                }
                cycle.decision = msg.decision;
                cycle.startedAt = msg.startedAt;
                cycle.expiresAt = msg.expiresAt;
                cycle.terminal = cycle.terminal || msg.terminal;
                if (!cycle.accounted) {
                    assert (
                        runtime.current != null &&
                        runtime.current.load().identity.load().sequence == msg.sequence
                    ) throw ProtocolErrors.InvalidState;
                    val price = cycle.identity.load().quote.load().price;
                    assert (money.lockedRent >= price) throw ProtocolErrors.InvalidState;
                    money.lockedRent -= price;
                    if (msg.decision == LeaseDecision.Activated) {
                        val fee = protocolFee(price);
                        money.ownerDue += price - fee;
                        if (fee > 0) {
                            outbox.reserve(money);
                            val payment = createMessage({
                                dest: config.protocolFeeRelay,
                                value: fee + protocolFeeRelayBudget(),
                                bounce: BounceMode.Only256BitsOfBody,
                                body: ForwardProtocolFee {
                                    amount: fee,
                                    refundTo: cycle.identity.load().parties.load().renter,
                                },
                            });
                            payment.send(
                                SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL,
                            );
                        }
                    } else {
                        val renter = cycle.identity.load().parties.load().renter;
                        val credit = money.refunds.get(renter);
                        money
                            .refunds
                            .set(
                                renter,
                                (credit.isFound ? credit.loadValue() : (0 as coins)) + price,
                            );
                        money.totalRefunds += price;
                    }
                    cycle.accounted = true;
                }
                if (
                    runtime.current != null &&
                    runtime.current.load().identity.load().sequence == msg.sequence
                ) {
                    runtime.phase = cycle.terminal ? VaultPhase.Reconciling : VaultPhase.Active;
                }
                if (
                    cycle.terminal && cycle.returned && cycle.accounted &&
                    (runtime.current == null ||
                        runtime.current.load().identity.load().sequence != msg.sequence)
                ) {
                    outbox.protected = protectedOperationalBalance(in.valueCoins);
                    outbox.reserve(money);
                    protectRefundRemainder(outbox.protected, outbox.reservedAmount);
                    val confirmed = createMessage({
                        dest: cycle.lease,
                        value: 0,
                        bounce: BounceMode.Only256BitsOfBody,
                        body: ReturnConfirmed {
                            sequence: msg.sequence,
                            identityHash: msg.identityHash,
                        },
                    });
                    // SAFETY: Only the incoming payment funds this reply.
                    confirmed.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
                } else {
                    if (!cycle.terminal) {
                        outbox.reserve(money);
                        val accepted = createMessage({
                            dest: cycle.lease,
                            value: max(grams("0.01"), executionBudget(20000)) as coins,
                            bounce: BounceMode.Only256BitsOfBody,
                            body: ReportAccepted {
                                sequence: msg.sequence,
                                identityHash: msg.identityHash,
                            },
                        });
                        accepted.send(
                            SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL,
                        );
                    }
                    finishVaultCycle(mutate runtime, cycle, policy, money, mutate outbox);
                }
            }
        }
        NftOwnershipAssigned => {
            assert (in.senderAddress == identity.nft) throw ProtocolErrors.Unauthorized;
            if (msg.previousOwner == identity.owner) {
                outbox.refundIncoming(in.valueCoins, identity.owner);
                if (runtime.phase == VaultPhase.AwaitingDeposit && runtime.current == null) {
                    runtime.phase = VaultPhase.Ready;
                    runtime.probe = null;
                    runtime.publishAfterProbe = false;
                }
            } else {
                assert (msg.forwardPayload is RefNftPayload) throw ProtocolErrors.InvalidIdentity;
                val context = LeaseReturnContext.fromCell(msg.forwardPayload.value);
                val found = runtime.receipts.get(context.sequence);
                assert (found.isFound) throw ProtocolErrors.UnknownRecord;
                var cycle = found.loadValue().load();
                assert (
                    msg.previousOwner == cycle.lease &&
                    context.identityHash == cycle.identity.hash()
                ) throw ProtocolErrors.InvalidIdentity;
                cycle.returned = true;
                finishVaultCycle(mutate runtime, cycle, policy, money, mutate outbox);
            }
        }
        QueryReturnReceipt => {
            val found = runtime.receipts.get(msg.sequence);
            assert (found.isFound) throw ProtocolErrors.UnknownRecord;
            val cycle = found.loadValue().load();
            assert (
                in.senderAddress == cycle.lease && msg.identityHash == cycle.identity.hash()
            ) throw ProtocolErrors.Unauthorized;
            if (cycle.returned && cycle.accounted && cycle.terminal) {
                outbox.refundIncoming(in.valueCoins, cycle.identity.load().parties.load().renter);
                confirmLeaseReturn(cycle, money, mutate outbox);
            } else if (
                runtime.current != null &&
                runtime.current.load().identity.load().sequence == msg.sequence
            ) {
                if (cycle.terminal) {
                    requireBudget(in.valueCoins, queryValue());
                    sendVaultProbe(
                        mutate runtime,
                        identity,
                        ProbeKind.Return,
                        msg.sequence,
                        money,
                        mutate outbox,
                    );
                } else {
                    queryLeaseReport(cycle, money, mutate outbox);
                }
            }
        }
        RetryCycle => {
            outbox.refundIncoming(in.valueCoins, in.senderAddress);
            requireBudget(
                in.valueCoins,
                retryBudget(
                    config.leaseCode,
                    runtime.current == null ||
                        runtime.current.load().decision == LeaseDecision.Unknown,
                ),
            );
            assert (runtime.current != null) throw ProtocolErrors.InvalidState;
            var cycle = runtime.current.load();
            if (cycle.decision == LeaseDecision.Unknown) {
                if (blockchain.now() >= cycle.startDeadline) {
                    cycle.abortRequested = true;
                }
                sendEnsureLease(
                    cycle,
                    config,
                    money,
                    mutate outbox,
                    cycle.abortRequested,
                    true,
                );
                if (cycle.handoffSent && !cycle.abortRequested) {
                    handoffNft(mutate runtime, cycle, money, mutate outbox);
                }
                runtime.storeCycle(cycle);
            } else {
                queryLeaseReport(cycle, money, mutate outbox);
            }
        }
        RecoverVault => {
            outbox.refundIncoming(in.valueCoins, in.senderAddress);
            requireBudget(in.valueCoins, vaultProbeBudget(runtime.current != null));
            if (runtime.current != null) {
                val cycle = runtime.current.load();
                assert (cycle.terminal) throw ProtocolErrors.InvalidState;
                outbox.protected += messageValue() + executionBudget(20000);
                sendVaultProbe(
                    mutate runtime,
                    identity,
                    ProbeKind.Return,
                    cycle.identity.load().sequence,
                    money,
                    mutate outbox,
                );
            } else if (runtime.phase == VaultPhase.Withdrawing) {
                sendVaultWithdrawal(runtime, identity, money, mutate outbox);
            } else {
                assert (
                    runtime.phase == VaultPhase.AwaitingDeposit ||
                    runtime.phase == VaultPhase.Paused ||
                    runtime.phase == VaultPhase.Ready
                ) throw ProtocolErrors.InvalidState;
                sendVaultProbe(
                    mutate runtime,
                    identity,
                    ProbeKind.Deposit,
                    0,
                    money,
                    mutate outbox,
                );
            }
        }
        RecoverLease => {
            outbox.refundIncoming(in.valueCoins, in.senderAddress);
            outbox.protected += executionBudget(25000);
            requireBudget(in.valueCoins, restoreBudget(config.leaseCode));
            val found = runtime.receipts.get(msg.sequence);
            assert (found.isFound) throw ProtocolErrors.UnknownRecord;
            val cycle = found.loadValue().load();
            assert (
                cycle.accounted && cycle.decision != LeaseDecision.Unknown
            ) throw ProtocolErrors.InvalidState;
            outbox.reserve(money);
            val prepare = createMessage({
                dest: cycle.lease,
                value: messageValue(),
                bounce: BounceMode.NoBounce,
            });
            prepare.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            val restore = createMessage({
                dest: leaseDeployment(cycle.identity, config.leaseCode),
                value: leaseRestoreValue(),
                bounce: BounceMode.Only256BitsOfBody,
                body: RestoreLease {
                    sequence: msg.sequence,
                    identityHash: cycle.identity.hash(),
                    startDeadline: cycle.startDeadline,
                    decision: cycle.decision,
                    startedAt: cycle.startedAt,
                    expiresAt: cycle.expiresAt,
                    terminal: cycle.terminal,
                },
            });
            restore.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }
        NftExcesses => {
            assert (in.senderAddress == identity.nft) throw ProtocolErrors.Unauthorized;
            if (runtime.probe != null && runtime.probe.load().queryId == msg.queryId) {
                val probe = runtime.probe.load();
                runtime.probe = null;
                if (probe.kind == ProbeKind.Withdrawal && runtime.phase == VaultPhase.Withdrawing) {
                    runtime.phase = VaultPhase.AwaitingDeposit;
                    outbox.protected = P_RESERVE;
                    outbox.refundTo = identity.owner;
                } else if (probe.kind == ProbeKind.Deposit && runtime.current == null) {
                    if (
                        runtime.phase == VaultPhase.AwaitingDeposit ||
                        (runtime.phase == VaultPhase.Paused && runtime.publishAfterProbe)
                    ) {
                        runtime.phase = VaultPhase.Ready;
                        runtime.publishAfterProbe = false;
                    }
                } else if (probe.kind == ProbeKind.Return) {
                    val found = runtime.receipts.get(probe.sequence);
                    if (found.isFound) {
                        var cycle = found.loadValue().load();
                        if (cycle.terminal) {
                            cycle.returned = true;
                            finishVaultCycle(mutate runtime, cycle, policy, money, mutate outbox);
                        }
                    }
                }
            }
        }
        WithdrawProfit => {
            val budget = accountingBudget();
            requireBudget(in.valueCoins, budget);
            val amount = money.ownerDue;
            assert (amount > 0) throw ProtocolErrors.NothingDue;
            money.requirePayoutCoverage(budget);
            money.ownerDue = 0;
            outbox.refundIncoming(in.valueCoins, in.senderAddress, -amount);
            outbox.reserve(money);
            nativeCredit(identity.owner, amount, "Rent profit".literalSlice());
        }
        ClaimRefund => {
            val budget = accountingBudget();
            requireBudget(in.valueCoins, budget);
            val found = money.refunds.get(msg.beneficiary);
            val amount = found.isFound ? found.loadValue() : (0 as coins);
            assert (amount > 0) throw ProtocolErrors.NothingDue;
            money.requirePayoutCoverage(budget);
            money.refunds.delete(msg.beneficiary);
            money.totalRefunds -= amount;
            outbox.refundIncoming(in.valueCoins, in.senderAddress, -amount);
            outbox.reserve(money);
            nativeCredit(msg.beneficiary, amount, "Rent refund".literalSlice());
        }
        ClaimVaultSurplus => {
            assert (in.senderAddress == identity.owner) throw ProtocolErrors.Unauthorized;
            requireBudget(in.valueCoins, accountingBudget());
            assert (
                runtime.current == null && runtime.probe == null &&
                (runtime.phase == VaultPhase.AwaitingDeposit || runtime.phase == VaultPhase.Ready ||
                    runtime.phase == VaultPhase.Paused)
            ) throw ProtocolErrors.InvalidState;
            outbox.protected = P_RESERVE;
            outbox.refundTo = identity.owner;
        }
        else => {
            throw ProtocolErrors.UnknownMessage;
        }
    }
    if (outbox.refundTo != null) {
        outbox.reserve(money);
        protectRefundRemainder(outbox.protected, outbox.reservedAmount);
        refundSurplus(outbox.refundTo!);
    }
    state.policy = policy.toCell();
    state.runtime = runtime.toCell();
    state.money = money.toCell();
    state.save();
}

fun onBouncedMessage(in: InMessageBounced) {
    var state = VaultState.load();
    val boot = state.boot.load();
    if (in.senderAddress == boot.config.load().protocolFeeRelay) {
        in.bouncedBody.skipBouncedPrefix();
        if (in.bouncedBody.remainingBitsCount() < 36) {
            return;
        }
        val msg = lazy ForwardProtocolFee.fromSlice(in.bouncedBody);
        match (msg) {
            ForwardProtocolFee => {
                var money = state.money.load();
                val available = contract.getOriginalBalance() - money.liabilities() - P_RESERVE;
                val recovered = min(in.valueCoins, available) - calculateGasFee(BASECHAIN, 12000);
                // A failed fee transfer can only restore its recovered value to the owner.
                money.ownerDue += max(0, min(msg.amount, recovered)) as coins;
                state.money = money.toCell();
                state.save();
            }
            else => {}
        }
        return;
    }
    if (in.senderAddress != boot.identity.load().nft) {
        return;
    }
    var runtime = state.runtime.load();
    in.bouncedBody.skipBouncedPrefix();
    if (in.bouncedBody.remainingBitsCount() < 96) {
        return;
    }
    val msg = lazy ProtocolTransferBounce.fromSlice(in.bouncedBody);
    match (msg) {
        ProtocolTransferBounce => {
            if (
                runtime.probe != null && runtime.probe.load().queryId == msg.queryId &&
                runtime.probe.load().kind != ProbeKind.Withdrawal
            ) {
                runtime.probe = null;
                state.runtime = runtime.toCell();
                state.save();
            }
        }
        else => {}
    }
}

get fun vaultIdentity(): VaultIdentity {
    return VaultState.load().boot.load().identity.load();
}

get fun listingPolicy(): ListingPolicy {
    return VaultState.load().policy.load();
}

get fun vaultRuntime(): VaultRuntime {
    return VaultState.load().runtime.load();
}

get fun vaultMoney(): VaultMoney {
    return VaultState.load().money.load();
}

get fun protocolFeeInfo(): ProtocolFeeInfo {
    val state = VaultState.load();
    return { relay: state.boot.load().config.load().protocolFeeRelay, rateBps: P_PROTOCOL_FEE_BPS };
}

get fun cycleReceipt(sequence: uint64): VaultCycle? {
    val found = VaultState.load().runtime.load().receipts.get(sequence);
    return found.isFound ? found.loadValue().load() : null;
}

get fun rentalAddress(identity: Cell<LeaseIdentity>): address {
    return leaseDeployment(
        identity,
        VaultState.load().boot.load().config.load().leaseCode,
    ).calculateAddress();
}

get fun withdrawalProof(): WithdrawalProof {
    val s = VaultState.load();
    val runtime = s.runtime.load();
    val id = s.boot.load().identity.load();
    assert (
        runtime.phase == VaultPhase.Withdrawing && runtime.probe != null
    ) throw ProtocolErrors.InvalidState;
    return {
        nft: id.nft,
        value: nftProbeValue(),
        body: protocolNftBody(
            runtime.probe.load().queryId,
            id.owner,
            contract.getAddress(),
            0,
            emptyProtocolPayload(),
        ).toCell(),
    };
}

get fun quotePrice(days: uint16): coins {
    return VaultState.load().policy.load().quotePrice(days);
}

get fun minimumValue(opcode: uint32, days: uint16): coins {
    val state = VaultState.load();
    val config = state.boot.load().config.load();
    val runtime = state.runtime.load();
    val policy = state.policy.load();
    return match (opcode) {
        0x52560001 => 0 as coins,
        0x52560002 => 0 as coins,
        0x52560003 => 0 as coins,
        0x5256000d => 0 as coins,
        0x52560004 => withdrawBudget(),
        0x52560005 => policy.quotePrice(days == 0 ? policy.minDays : days) +
            rentBudget(config.leaseCode),
        0x52560006 => retryBudget(
            config.leaseCode,
            runtime.current == null || runtime.current.load().decision == LeaseDecision.Unknown,
        ),
        0x52560007 => vaultProbeBudget(runtime.current != null),
        0x5256000e => accountingBudget(),
        0x5256000f => accountingBudget(),
        0x5256000b => accountingBudget(),
        0x5256000c => accountingBudget(),
        0x5256000a => restoreBudget(config.leaseCode),
        else => throw ProtocolErrors.UnknownMessage,
    };
}
