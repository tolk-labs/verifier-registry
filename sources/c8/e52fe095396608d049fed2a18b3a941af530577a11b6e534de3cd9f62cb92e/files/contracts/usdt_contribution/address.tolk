import "@gen/UsdtPayoutHolding.code"
import "@contracts/usdt_payout_holding/storage"
import "@contracts/common/usdt_payment/types"
import "storage"

fun usdtContributionInitWithCode(
    code: cell,
    terms: Cell<UsdtContributionTerms>,
): AutoDeployAddress {
    return {
        stateInit: {
            code,
            data: UsdtContributionStorage {
                terms,
                decision: UsdtContributionDecision {}.toCell(),
            }.toCell(),
        },
    };
}

@noinline
fun usdtPayoutTerms(
    terms: Cell<UsdtContributionTerms>,
    plan: Cell<UsdtPayoutPlan>,
    intake: address,
    leg: UsdtPayoutLeg,
    attempt: uint64,
): Cell<UsdtPayoutTerms> {
    val contribution = terms.load();
    val participants = plan.load();
    return UsdtPayoutTerms {
        reserveOwner: participants.reserveOwner,
        escrow: contribution.escrow,
        intake,
        details: UsdtPayoutDetails {
            contributionHash: terms.hash(),
            recipient: participants.beneficiary(leg),
            refundOwner: contribution.contributor,
            amount: contribution.legAmount(leg),
            leg,
            attempt,
        }.toCell(),
    }.toCell();
}

fun usdtPayoutInit(terms: Cell<UsdtPayoutTerms>): AutoDeployAddress {
    return {
        stateInit: {
            code: usdtPayoutHoldingCompiledCode(),
            data: UsdtPayoutHoldingStorage { terms }.toCell(),
        },
    };
}
