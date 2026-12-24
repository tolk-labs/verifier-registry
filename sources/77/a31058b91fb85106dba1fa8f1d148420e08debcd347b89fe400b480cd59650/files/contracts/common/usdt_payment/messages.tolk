import "@contracts/common/comments/messages"
import "types"

struct (0x55435050) PrepareUsdtContribution {
    terms: Cell<UsdtContributionTerms>
    refundTo: address
}

struct (0x55435052) ProbeUsdtContribution {}

struct (0x55435250) ReportUsdtContribution {}

struct (0x55435243) UsdtContributionReceived {
    terms: Cell<UsdtContributionTerms>
    budgetOwner: address
}

struct (0x5543434d) CommitUsdtContribution {
    terms: Cell<UsdtContributionTerms>
    plan: Cell<UsdtPayoutPlan>
    selections: Cell<UsdtPayoutSelections>
    budgetOwner: address? = null
}

struct (0x55435246) RefundUsdtContribution {
    terms: Cell<UsdtContributionTerms>
    comment: Cell<TextComment>
    budgetOwner: address? = null
}

struct (0x55435048) PrepareUsdtPayoutHolding {
    terms: Cell<UsdtPayoutTerms>
    budgetOwner: address
}

struct (0x55434852) UsdtPayoutHoldingReady {
    leg: UsdtPayoutLeg
    attempt: uint64
    budgetOwner: address
}

struct (0x55434846) UsdtPayoutHoldingFunded {
    terms: Cell<UsdtPayoutTerms>
    budgetOwner: address
}

struct (0x5543534c) SelectUsdtPayoutHolding {
    terms: Cell<UsdtPayoutTerms>
    budgetOwner: address? = null
}

struct (0x55435344) UsdtPayoutHoldingSelected {
    terms: Cell<UsdtPayoutTerms>
    budgetOwner: address
}

struct (0x55435552) RefundUnselectedUsdtHolding {
    terms: Cell<UsdtPayoutTerms>
    comment: Cell<TextComment>
    budgetOwner: address? = null
}

struct (0x55435744) WithdrawUsdtPayoutHolding {
    amount: coins? = null
}

struct (0x55434850) ProbeUsdtPayoutHolding {
    terms: Cell<UsdtPayoutTerms>
    refundTo: address? = null
}

struct (0x55434851) ReportUsdtPayoutHolding {
    terms: Cell<UsdtPayoutTerms>
    refundTo: address? = null
}

// Only a self-transfer initiated by this owner can carry a trusted probe sponsor.
struct (0x55435042) UsdtCustodyProbeFunding {
    sponsor: address
}

struct (0x55435352) RestoreUsdtPayoutSelection {
    terms: Cell<UsdtPayoutTerms>
    budgetOwner: address? = null
}

struct (0x55434352) UsdtContributionResolutionRequested {
    terms: Cell<UsdtContributionTerms>
    budgetOwner: address
}

struct (0x55435257) WithdrawUsdtContributionRefund {
    amount: coins
}

struct (0x55434252) ReturnUsdtNativeBudget {}

struct (0x55434353) RecordUsdtPayoutSelections {
    terms: Cell<UsdtContributionTerms>
    plan: Cell<UsdtPayoutPlan>
    selections: Cell<UsdtPayoutSelections>
    budgetOwner: address
}

struct (0x55434855) UsdtPayoutHoldingUnavailable {
    leg: UsdtPayoutLeg
    attempt: uint64
    budgetOwner: address
}

struct (0x55434853) UsdtPayoutResolutionRequested {
    terms: Cell<UsdtPayoutTerms>
    budgetOwner: address
}

struct (0x55445253) ResolveUsdtContribution {
    terms: Cell<UsdtContributionTerms>
}

struct (0x55485253) ResolveUsdtPayout {
    contribution: Cell<UsdtContributionTerms>
    terms: Cell<UsdtPayoutTerms>
}
