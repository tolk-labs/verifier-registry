// Each key commits an NFT. The refund recipient is fixed before transfer; the depositor
// is set only by an authenticated TEP-62 ownership_assigned. A lost notification must not
// lose the only authorized refund destination.
struct ItemDeposit {
    refundRecipient: address?
    depositor: address?
}

type ItemDeposits = map<address, ItemDeposit>

type ItemRefundRecipients = map<address, address>

fun pendingItemDeposit(refundRecipient: address? = null): ItemDeposit {
    return { refundRecipient, depositor: null };
}

fun ItemDeposit.isDeposited(self): bool {
    return self.depositor != null;
}

fun ItemDeposit.acceptsDepositor(self, depositor: address): bool {
    return !self.isDeposited() && self.refundRecipient != null && self.refundRecipient == depositor;
}

fun ItemDeposits.refundRecipientsAreAllowedBy(
    self,
    allowed: map<address, bool>,
    allowUnset: bool,
): bool {
    var entry = self.findFirst();
    while (entry.isFound) {
        val recipient = entry.loadValue().refundRecipient;
        if (
            (recipient == null && !allowUnset) ||
            (recipient != null &&
                (recipient.getWorkchain() != BASECHAIN || !allowed.exists(recipient)))
        ) {
            return false;
        }
        entry = self.iterateNext(entry);
    }
    return true;
}

// Collect bounded lot progress in one pass. Repeated scans of the same map would
// consume the maximum lot's payment budget.
struct BoundedDepositProgress {
    isWithinLimit: bool
    isComplete: bool
    promisedCount: int
    depositedCount: int
}

fun ItemDeposits.progressWithin(self, cap: int): BoundedDepositProgress {
    var promisedCount = 0;
    var depositedCount = 0;
    var entry = self.findFirst();
    while (entry.isFound) {
        promisedCount += 1;
        if (promisedCount > cap) {
            return {
                isWithinLimit: false,
                isComplete: false,
                promisedCount,
                depositedCount,
            };
        }
        if (entry.loadValue().isDeposited()) {
            depositedCount += 1;
        }
        entry = self.iterateNext(entry);
    }

    return {
        isWithinLimit: true,
        isComplete: depositedCount == promisedCount,
        promisedCount,
        depositedCount,
    };
}
