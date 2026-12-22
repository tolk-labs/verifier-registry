import "@contracts/common/gas/costs"
import "@contracts/common/gas/types"
import "@contracts/common/offer/terms"
import "@contracts/common/offer/wallets"

enum NativeAdmissionErrors {
    FundingUnavailable = 4601
    NotSelf = 4602
}

// Only the escrow creates this callback. Its captured owner survives cancellation,
// an expired execution and a later buyer replacing a custody reserve.
struct (0x4e424352) NativeBuyContinuation {
    executionNumber: uint32
    fundingOwner: address
}

fun nativeAdmissionWalletCount(wallets: OfferWallets): int {
    var count = 0;
    var entry = wallets.findFirst();
    while (entry.isFound) {
        count += 1;
        assert (count <= 16) throw NativeAdmissionErrors.FundingUnavailable;
        entry = wallets.iterateNext(entry);
    }
    return count;
}

fun nativeAdmissionGas(itemCount: int, parties: Cell<OfferEscrowParties>): GasUnits {
    assert (itemCount >= 0 && itemCount <= 100) throw NativeAdmissionErrors.FundingUnavailable;
    val committedParties = parties.load();
    val knownWallets = nativeAdmissionWalletCount(committedParties.makerWallets) +
        nativeAdmissionWalletCount(committedParties.addresseeWallets);
    return GasUnits { value: 110_000 + 6_000 * itemCount + 4_000 * (knownWallets + 16) };
}

fun nativeBuyContinuationValue(itemCount: int, parties: Cell<OfferEscrowParties>): coins {
    return executionCost(nativeAdmissionGas(itemCount, parties), 1);
}

fun nativeBuyAdmissionAdvance(itemCount: int, parties: Cell<OfferEscrowParties>): coins {
    // These are allowances, not charged fees. The action phase deducts actual costs
    // before returning the remainder, including a possible previous-owner refund.
    return executionCost(nativeAdmissionGas(itemCount, parties), 3) + 1;
}

fun sendNativeBuyContinuation(
    executionNumber: uint32,
    fundingOwner: address,
    value: coins,
) {
    val continuation = createMessage({
        bounce: BounceMode.NoBounce,
        dest: contract.getAddress(),
        value,
        body: NativeBuyContinuation { executionNumber, fundingOwner },
    });
    continuation.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun returnNativeAdmissionAdvance(buyer: address, protectedBalance: coins) {
    reserveGramsOnBalance(
        protectedBalance,
        RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL,
    );
    val refund = createMessage({
        bounce: BounceMode.NoBounce,
        dest: buyer,
        value: grams("0"),
    });
    // SAFETY: All earlier sends have fixed values. The exact reserve protects the
    // previous balance and principal; the buyer receives only the remaining advance.
    refund.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}
