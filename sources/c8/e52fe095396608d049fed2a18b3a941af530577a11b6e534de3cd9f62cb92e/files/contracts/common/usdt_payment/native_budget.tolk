import "@stdlib/gas-payments"
import "@contracts/common/comments/constants"
import "@contracts/common/comments/messages"
import "@contracts/common/gas/costs"
import "@contracts/common/usdt_payment/budgets"
import "messages"

enum UsdtNativeFundingErrors {
    InsufficientPayoutBudget = 1137
}

// Only this receipt's advance can finance token forwarding. Retained balances,
// compute already consumed and the bounded remaining send tail stay protected.
fun usdtPayoutForwardValue(incoming: coins): coins {
    val protected = max(usdtRecoveryStorageReserve(), contract.getOriginalBalance() - incoming);
    val gas = calculateGasFee(BASECHAIN, getGasConsumedAtTheMoment() + 8_000);
    val available = contract.getOriginalBalance() - protected - gas;
    val walletOverhead = usdtPayoutWalletOverhead();
    assert (available > walletOverhead) throw UsdtNativeFundingErrors.InsufficientPayoutBudget;
    return (available - walletOverhead) as coins;
}

// Protect the entire balance preceding this message, including somebody else's
// retained storage funding. Only this call's advance can finance its actions.
fun protectUsdtCallBudget(incoming: coins) {
    reserveGramsOnBalance(
        max(usdtRecoveryStorageReserve(), contract.getOriginalBalance() - incoming),
        RESERVE_MODE_EXACT_AMOUNT,
    );
}

fun returnUsdtCallChange(recipient: address, escrow: address? = null) {
    if (escrow != null && recipient == escrow) {
        val budgetReturn = createMessage({
            bounce: BounceMode.NoBounce,
            dest: recipient,
            value: grams("0"),
            body: ReturnUsdtNativeBudget {},
        });
        // SAFETY: The caller reserved its pre-message balance; only the current escrow-owned advance is returned.
        budgetReturn.send(SEND_MODE_CARRY_ALL_BALANCE);
        return;
    }
    val refund = createMessage({
        bounce: BounceMode.NoBounce,
        dest: recipient,
        value: grams("0"),
        body: UnsafeBodyNoRef { forceInline: TextComment { text: GAS_REFUND_COMMENT } },
    });
    // SAFETY: The caller reserved its pre-message balance; only the current advance returns to its original payer.
    refund.send(SEND_MODE_CARRY_ALL_BALANCE);
}
