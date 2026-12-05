import "@stdlib/gas-payments"
import "errors"
import "standard-messages"
import "storage"

const P_RESERVE = grams("0.05")
const P_START_TIMEOUT = 120
const P_PROTOCOL_VERSION = 1
const P_RECOVERY_MINIMUM = grams("0.1")
const P_PROTOCOL_FEE_BPS = 200

fun protocolFee(price: coins): coins {
    return mulDivFloor(price, P_PROTOCOL_FEE_BPS, P_BPS_SCALE) as coins;
}

fun VaultMoney.liabilities(self): coins {
    return self.lockedRent + self.ownerDue + self.totalRefunds;
}

fun forwardingBudget(): coins {
    return calculateForwardFee(BASECHAIN, 2048, 8);
}

fun executionBudget(gasUnits: int, sends: int = 1): coins {
    return 2 * calculateGasFee(BASECHAIN, gasUnits) + sends * forwardingBudget() + grams("0.001");
}

fun protocolFeeRelayBudget(): coins {
    return executionBudget(8000, 2);
}

fun roundBudget(value: coins): coins {
    val step = grams("0.01");
    val remainder = value % step;
    return (remainder == 0 ? value : value + step - remainder) as coins;
}

fun messageValue(): coins {
    return max(grams("0.01"), executionBudget(60000, 2)) as coins;
}

fun nftForwardValue(): coins {
    return max(grams("0.01"), executionBudget(45000)) as coins;
}

fun nftProbeValue(): coins {
    return max(grams("0.01"), executionBudget(40000, 2)) as coins;
}

fun nftValue(): coins {
    return nftForwardValue() + max(grams("0.01"), executionBudget(20000, 2)) as coins;
}

fun recoveryNftValue(): coins {
    return nftValue() + P_RESERVE;
}

fun queryValue(): coins {
    return max(
        grams("0.03"),
        nftProbeValue() + 2 * messageValue() + executionBudget(30000, 3),
    ) as coins;
}

fun vaultSeedValue(): coins {
    return max(grams("0.065"), P_RESERVE + messageValue() + executionBudget(25000)) as coins;
}

fun leaseSeedValue(): coins {
    return vaultSeedValue();
}

fun abortSeedValue(): coins {
    return max(grams("0.04"), nftValue() + messageValue() + executionBudget(30000, 2)) as coins;
}

fun startValue(): coins {
    return max(abortSeedValue(), nftValue() + 2 * messageValue()) + executionBudget(40000) +
        protocolFeeRelayBudget() +
        forwardingBudget() as coins;
}

fun leaseRestoreValue(): coins {
    return max(
        emergencyBudget(),
        max(
            grams("0.1"),
            P_RESERVE + recoveryNftValue() + messageValue() + executionBudget(45000, 2),
        ),
    ) as coins;
}

fun deploymentForwarding(code: cell, secondary: cell? = null): coins {
    val payload = secondary == null
        ? code
        : beginCell().storeRef(code).storeRef(secondary).endCell();
    val (cells, bits, _) = payload.calculateSizeStrict(8192);
    return calculateForwardFee(BASECHAIN, bits + 4096, cells + 16);
}

fun createBudget(config: FactoryConfig): coins {
    return roundBudget(
        max(
            grams("0.1"),
            vaultSeedValue() + messageValue() + executionBudget(50000, 2) +
                deploymentForwarding(config.vaultCode, config.leaseCode),
        ) as coins,
    );
}

fun rentBudget(leaseCode: cell): coins {
    return roundBudget(
        max(
            grams("0.15"),
            leaseSeedValue() + startValue() + executionBudget(65000, 2) +
                deploymentForwarding(leaseCode),
        ) as coins,
    );
}

fun restoreBudget(leaseCode: cell): coins {
    return roundBudget(
        max(
            grams("0.14"),
            leaseRestoreValue() + messageValue() + executionBudget(55000, 2) +
                deploymentForwarding(leaseCode),
        ) as coins,
    );
}

fun recoveryBudget(config: FactoryConfig): coins {
    return roundBudget(
        max(
            grams("0.25"),
            vaultSeedValue() + leaseRestoreValue() + 2 * messageValue() +
                executionBudget(70000, 4) +
                deploymentForwarding(config.vaultCode, config.leaseCode) +
                deploymentForwarding(config.leaseCode),
        ) as coins,
    );
}

fun statusBudget(): coins {
    return roundBudget(max(grams("0.02"), messageValue() + executionBudget(40000, 2)) as coins);
}

fun retryBudget(leaseCode: cell, starting: bool): coins {
    if (!starting) {
        return statusBudget();
    }
    return roundBudget(
        max(
            grams("0.12"),
            max(leaseSeedValue(), leaseRestoreValue()) + nftValue() + executionBudget(55000, 2) +
                deploymentForwarding(leaseCode),
        ) as coins,
    );
}

fun finishBudget(): coins {
    return roundBudget(
        max(
            grams("0.06"),
            nftValue() + messageValue() + queryValue() + executionBudget(35000, 2),
        ) as coins,
    );
}

fun reconcileBudget(phase: LeasePhase): coins {
    if (phase == LeasePhase.Closed) {
        return roundBudget(
            max(
                P_RECOVERY_MINIMUM,
                nftProbeValue() + recoveryNftValue() + executionBudget(45000, 2),
            ) as coins,
        );
    }
    if (phase == LeasePhase.Returning || phase == LeasePhase.Aborting) {
        return finishBudget();
    }
    return statusBudget();
}

fun withdrawBudget(): coins {
    return roundBudget(max(grams("0.02"), nftProbeValue() + executionBudget(40000, 2)) as coins);
}

fun vaultProbeBudget(returning: bool = false): coins {
    val followup = returning ? messageValue() + executionBudget(20000) : 0 as coins;
    return roundBudget(
        max(grams("0.02"), nftProbeValue() + executionBudget(40000, 2) + followup) as coins,
    );
}

fun accountingBudget(): coins {
    return roundBudget(max(grams("0.01"), executionBudget(25000, 2)) as coins);
}

fun emergencyBudget(withoutJournal: bool = false): coins {
    if (withoutJournal) {
        return roundBudget(
            max(P_RECOVERY_MINIMUM, recoveryNftValue() + executionBudget(35000, 2)) as coins,
        );
    }
    return roundBudget(
        max(
            P_RECOVERY_MINIMUM,
            recoveryNftValue() + messageValue() + queryValue() + executionBudget(35000, 2),
        ) as coins,
    );
}

fun leaseReserve(): coins {
    return P_RESERVE + recoveryNftValue() + queryValue();
}

const P_SECONDS_PER_DAY = 86400
const P_MAX_RENTAL_DAYS = 0xffffffff / P_SECONDS_PER_DAY
const P_BPS_SCALE = 10000
const P_MAX_DISCOUNT_BPS = 9000
const P_MAX_COINS = (1 << 120) - 1

fun DiscountSchedule.tier(self, index: int): DiscountTier {
    return match (index) {
        0 => self.first,
        1 => self.second,
        else => self.third,
    };
}

fun ListingPolicy.quotePrice(self, days: int): coins {
    assert (days >= self.minDays && days <= self.maxDays) throw ProtocolErrors.InvalidTerms;
    var discount = 0;
    var index = 0;
    repeat (self.discounts.count) {
        val tier = self.discounts.tier(index);
        if (days >= tier.fromDays) {
            discount = tier.discountBps;
        }
        index += 1;
    }
    val price = mulDivFloor(self.pricePerDay * days, P_BPS_SCALE - discount, P_BPS_SCALE);
    assert (price > 0 && price <= P_MAX_COINS) throw ProtocolErrors.InvalidTerms;
    return price as coins;
}

fun ListingPolicy.validate(self) {
    assert (
        self.pricePerDay > 0 && self.minDays >= 1 && self.minDays <= self.maxDays &&
        self.maxDays <= P_MAX_RENTAL_DAYS &&
        self.pricePerDay <= P_MAX_COINS / self.maxDays &&
        self.discounts.count <= 3
    ) throw ProtocolErrors.InvalidTerms;
    var previousDays = 0;
    var previousDiscount = -1;
    var index = 0;
    repeat (3) {
        val tier = self.discounts.tier(index);
        if (index < self.discounts.count) {
            assert (
                tier.fromDays >= self.minDays && tier.fromDays <= self.maxDays &&
                tier.fromDays > previousDays &&
                tier.discountBps > previousDiscount &&
                tier.discountBps <= P_MAX_DISCOUNT_BPS
            ) throw ProtocolErrors.InvalidTerms;
            assert (
                mulDivFloor(
                    self.pricePerDay * tier.fromDays,
                    P_BPS_SCALE - tier.discountBps,
                    P_BPS_SCALE,
                ) >
                0
            ) throw ProtocolErrors.InvalidTerms;
            previousDays = tier.fromDays;
            previousDiscount = tier.discountBps;
        } else {
            assert (tier.fromDays == 0 && tier.discountBps == 0) throw ProtocolErrors.InvalidTerms;
        }
        index += 1;
    }
}

fun vaultId(identity: VaultIdentity): uint256 {
    return VaultKey {
        owner: identity.owner,
        nft: identity.nft,
        nonce: identity.nonce,
    }
    .toCell()
    .hash();
}

fun vaultDeployment(boot: VaultInit, code: cell): AutoDeployAddress {
    return { workchain: BASECHAIN, stateInit: { code, data: boot.toCell() } };
}

fun leaseDeployment(identity: Cell<LeaseIdentity>, code: cell): AutoDeployAddress {
    return { workchain: BASECHAIN, stateInit: { code, data: LeaseInit { identity }.toCell() } };
}

fun LeaseIdentity.emergencyReturnAt(self): uint32 {
    val duration = self.quote.load().duration;
    assert (
        self.startDeadline > 0 && duration > 0 && self.startDeadline + duration <= 0xffffffff
    ) throw ProtocolErrors.InvalidTerms;
    return (self.startDeadline + duration) as uint32;
}

fun paymentComment(text: slice): UnsafeBodyNoRef<PaymentComment> {
    // Current comments fit inline without StateInit.
    return { forceInline: PaymentComment { text } };
}

fun nativeCredit(destination: address, amount: coins, text: slice) {
    val creditTransfer = createMessage({
        dest: destination,
        value: amount,
        bounce: BounceMode.NoBounce,
        body: paymentComment(text),
    });
    creditTransfer.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun refundRejectedPayment(sender: address, incomingValue: coins) {
    val priorBalance = max(0, contract.getOriginalBalance() - incomingValue) as coins;
    reserveGramsOnBalance(priorBalance, RESERVE_MODE_EXACT_AMOUNT);
    val refund = createMessage({
        dest: sender,
        value: 0,
        bounce: BounceMode.NoBounce,
        body: paymentComment("Rent payment rejected".literalSlice()),
    });
    refund.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun protocolNftBody(
    queryId: uint64,
    destination: address,
    response: address,
    forward: coins,
    payload: NftPayload,
): NftTransfer {
    return {
        queryId,
        newOwner: destination,
        responseDestination: response,
        customPayload: null,
        forwardAmount: forward,
        forwardPayload: payload,
    };
}

fun sendProtocolNft(
    nft: address,
    queryId: uint64,
    destination: address,
    forward: coins,
    payload: NftPayload,
    value: coins? = null,
) {
    val transfer = createMessage({
        dest: nft,
        value: value == null ? nftValue() : value,
        bounce: BounceMode.Only256BitsOfBody,
        body: protocolNftBody(queryId, destination, contract.getAddress(), forward, payload),
    });
    transfer.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun emptyProtocolPayload(): NftPayload {
    return InlineNftPayload { value: createEmptySlice() };
}

fun VaultRuntime.newProbe(mutate self, kind: ProbeKind, sequence: uint64): uint64 {
    self.operation += 1;
    val queryId = ((kind as int) << 56) | self.operation;
    self.probe = VaultProbe { kind, queryId, sequence }.toCell();
    return queryId;
}

fun VaultRuntime.storeCycle(mutate self, cycle: VaultCycle) {
    val sequence = cycle.identity.load().sequence;
    self.receipts.set(sequence, cycle.toCell());
    if (self.current != null && self.current.load().identity.load().sequence == sequence) {
        self.current = cycle.toCell();
    }
}

fun requireBudget(value: coins, required: coins) {
    assert (value >= required) throw ProtocolErrors.InsufficientBudget;
}

fun protectedOperationalBalance(incomingValue: coins, adjustment: int = 0): coins {
    return max(P_RESERVE, contract.getOriginalBalance() - incomingValue + adjustment) as coins;
}

fun refundSurplus(destination: address) {
    val refund = createMessage({
        dest: destination,
        value: 0,
        bounce: BounceMode.NoBounce,
        body: paymentComment("Rent change".literalSlice()),
    });
    // SAFETY: Reserve liabilities and prior funds before refunding.
    refund.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
}

fun protectRefundRemainder(protected: coins, alreadyReserved: coins) {
    val extra = max(0, protected - alreadyReserved) as coins;
    if (extra > 0) {
        reserveGramsOnBalance(extra, RESERVE_MODE_AT_MOST);
    }
}
