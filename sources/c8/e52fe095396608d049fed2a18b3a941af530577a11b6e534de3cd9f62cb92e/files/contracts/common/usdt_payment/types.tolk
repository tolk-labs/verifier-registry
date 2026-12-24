import "@contracts/common/offer/enums"

const MAX_USDT_CONTRIBUTION_TERMS_BITS = 16_384
const MAX_USDT_CONTRIBUTION_TERMS_CELLS = 64

enum UsdtPayoutLeg: uint1 {
    Recipient = 0
    MarketplaceFee = 1
}

// One token transfer funds both the recipient and marketplace portions.
struct UsdtContributionTerms {
    escrow: address
    contributor: address
    offerExecutionNumber: uint32
    side: OfferSide
    nonce: uint64
    amount: coins
    marketplaceFee: coins
    execution: cell? = null
}

struct UsdtPayoutPlan {
    reserveOwner: address
    recipient: address
    feeTreasury: address
}

// Keep the full execution commitment out of each holding deployment envelope.
struct UsdtPayoutDetails {
    contributionHash: uint256
    recipient: address
    refundOwner: address
    amount: coins
    leg: UsdtPayoutLeg
    attempt: uint64
}

struct UsdtPayoutTerms {
    reserveOwner: address
    escrow: address
    intake: address
    details: Cell<UsdtPayoutDetails>
}

struct UsdtPayoutSelections {
    recipient: uint64? = null
    marketplaceFee: uint64? = null
}

fun UsdtContributionTerms.validate(self) {
    assert (self.amount > 0 && self.marketplaceFee <= self.amount) throw 1101;
    val (_, bits, _) = self.toCell().calculateSizeStrict(MAX_USDT_CONTRIBUTION_TERMS_CELLS);
    assert (bits <= MAX_USDT_CONTRIBUTION_TERMS_BITS) throw 1101;
}

fun UsdtContributionTerms.payoutCount(self): int {
    return (self.amount > self.marketplaceFee ? 1 : 0) + (self.marketplaceFee > 0 ? 1 : 0);
}

fun UsdtContributionTerms.confirmationMask(self): int {
    return (self.amount > self.marketplaceFee ? 1 : 0) + (self.marketplaceFee > 0 ? 2 : 0);
}

fun UsdtContributionTerms.hasSelectedPayouts(self, selections: UsdtPayoutSelections): bool {
    return (self.amount == self.marketplaceFee || selections.recipient != null) &&
        (self.marketplaceFee == 0 || selections.marketplaceFee != null);
}

fun UsdtContributionTerms.legAmount(self, leg: UsdtPayoutLeg): coins {
    return leg == UsdtPayoutLeg.Recipient ? self.amount - self.marketplaceFee : self.marketplaceFee;
}

fun UsdtPayoutPlan.beneficiary(self, leg: UsdtPayoutLeg): address {
    return leg == UsdtPayoutLeg.Recipient ? self.recipient : self.feeTreasury;
}

fun UsdtPayoutSelections.forLeg(self, leg: UsdtPayoutLeg): uint64? {
    return leg == UsdtPayoutLeg.Recipient ? self.recipient : self.marketplaceFee;
}

fun UsdtPayoutTerms.nativeChangeRecipient(self, sponsor: address): address {
    return sponsor == self.escrow ? self.reserveOwner : sponsor;
}
