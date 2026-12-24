import "@stdlib/reflection"
import "@contracts/usdt_contribution/address"
import "@contracts/usdt_contribution/errors"
import "messages"
import "types"

type BouncedUsdtPayoutPreparation =
    | PrepareUsdtPayoutHolding
    | ProbeUsdtPayoutHolding
    | ReportUsdtPayoutHolding

fun bouncedUsdtIntakeCommandOwner(
    sender: address,
    original: slice,
    contribution: Cell<UsdtContributionTerms>,
): address? {
    if (original.remainingBitsCount() < 32) {
        return null;
    }
    val opcode = original.preloadUint(32);
    if (
        opcode != reflect.serializationPrefixOf<PrepareUsdtPayoutHolding>().0 &&
        opcode != reflect.serializationPrefixOf<ProbeUsdtPayoutHolding>().0 &&
        opcode != reflect.serializationPrefixOf<ReportUsdtPayoutHolding>().0
    ) {
        return null;
    }
    val command = lazy BouncedUsdtPayoutPreparation.fromSlice(original);
    var terms: Cell<UsdtPayoutTerms>? = null;
    var owner: address? = null;
    match (command) {
        PrepareUsdtPayoutHolding => {
            terms = command.terms;
            owner = command.budgetOwner;
        }
        ProbeUsdtPayoutHolding => {
            terms = command.terms;
            owner = command.refundTo ?? contract.getAddress();
        }
        ReportUsdtPayoutHolding => {
            terms = command.terms;
            owner = command.refundTo ?? contract.getAddress();
        }
    }
    val proof = terms.load();
    assert (
        proof.intake == contract.getAddress() && proof.escrow == contribution.load().escrow &&
        proof.details.load().contributionHash == contribution.hash() &&
        usdtPayoutInit(terms).calculateAddress() == sender
    ) throw UsdtContributionErrors.InvalidReceipt;
    return owner;
}
