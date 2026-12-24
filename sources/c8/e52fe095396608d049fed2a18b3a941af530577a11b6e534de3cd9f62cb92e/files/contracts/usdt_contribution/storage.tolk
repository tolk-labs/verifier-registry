import "@contracts/common/comments/messages"
import "@contracts/common/usdt_payment/types"

enum UsdtContributionStatus: uint2 {
    Collecting = 0
    Deposited = 1
    Committed = 2
    Refunded = 3
}

struct UsdtContributionAllocation {
    attempt: uint64
    dispatched: bool = false
}

struct UsdtContributionDecision {
    plan: Cell<UsdtPayoutPlan>? = null
    allocations: map<UsdtPayoutLeg, UsdtContributionAllocation> = []
    selections: Cell<UsdtPayoutSelections>? = null
    refundComment: Cell<TextComment>? = null
}

struct UsdtContributionStorage {
    terms: Cell<UsdtContributionTerms>
    status: UsdtContributionStatus = UsdtContributionStatus.Collecting
    notifiedAmount: coins = 0
    decision: Cell<UsdtContributionDecision>
}

fun UsdtContributionStorage.load(): UsdtContributionStorage {
    return UsdtContributionStorage.fromCell(contract.getData());
}

fun UsdtContributionStorage.save(self) {
    contract.setData(self.toCell());
}

fun UsdtContributionStorage.payoutPlan(self): Cell<UsdtPayoutPlan>? {
    return self.decision.load().plan;
}

fun UsdtContributionStorage.payoutSelections(self): Cell<UsdtPayoutSelections>? {
    return self.decision.load().selections;
}

fun UsdtContributionStorage.refundReason(self): Cell<TextComment>? {
    return self.decision.load().refundComment;
}

fun UsdtContributionStorage.setCommitment(
    mutate self,
    plan: Cell<UsdtPayoutPlan>,
    selections: Cell<UsdtPayoutSelections>,
) {
    var decision = self.decision.load();
    decision.plan = plan;
    decision.selections = selections;
    self.decision = decision.toCell();
}

fun UsdtContributionStorage.setRefundReason(mutate self, comment: Cell<TextComment>) {
    var decision = self.decision.load();
    decision.refundComment = comment;
    self.decision = decision.toCell();
}

fun UsdtContributionStorage.allocations(self): map<UsdtPayoutLeg, UsdtContributionAllocation> {
    return self.decision.load().allocations;
}

fun UsdtContributionStorage.setAllocation(
    mutate self,
    leg: UsdtPayoutLeg,
    allocation: UsdtContributionAllocation,
) {
    var decision = self.decision.load();
    decision.allocations.set(leg, allocation);
    self.decision = decision.toCell();
}
