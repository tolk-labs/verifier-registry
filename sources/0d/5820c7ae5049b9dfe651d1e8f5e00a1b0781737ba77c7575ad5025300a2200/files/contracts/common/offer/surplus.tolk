import "@contracts/common/gas/costs"
import "@contracts/common/gas/types"
import "@contracts/common/nft/deliveries"
import "@contracts/common/ton/transfers"

enum EscrowSurplusClaimErrors {
    NotBeneficiary = 4501
    NotEnoughValue = 4502
    NoClaimableSurplus = 4503
}

// The caller funds the entire bounded claim, including USDT storage sizing. Unused
// funding returns to the beneficiary; protected recovery funds cannot subsidize it.
const GAS_ESCROW_SURPLUS_CLAIM = GasUnits { value: 120_000 }

fun requiredEscrowSurplusClaimValue(): coins {
    return executionCost(GAS_ESCROW_SURPLUS_CLAIM, 1);
}

fun claimEscrowSurplus(
    sender: address,
    msgValue: coins,
    beneficiary: address,
    protectedBalance: coins,
) {
    assert (sender == beneficiary) throw EscrowSurplusClaimErrors.NotBeneficiary;
    val required = requiredEscrowSurplusClaimValue();
    assert (msgValue >= required) throw EscrowSurplusClaimErrors.NotEnoughValue;
    // Exclude the new advance from existing surplus. Small balances remain withdrawable;
    // the client must show the cost rather than enforce a threshold that locks funds.
    val previousSurplus = claimableEscrowSurplus(protectedBalance, msgValue);
    assert (previousSurplus > 0) throw EscrowSurplusClaimErrors.NoClaimableSurplus;
    returnChange(beneficiary, protectedBalance);
}

struct EscrowSurplusClaimInfo {
    beneficiary: address
    available: coins
    minimumMessageValue: coins
}

fun claimableEscrowSurplus(protectedBalance: coins, msgValue: coins = 0): coins {
    return max(0, contract.getOriginalBalance() - msgValue - protectedBalance) as coins;
}

// Check closure before expensive USDT storage sizing so intermediate NFT acknowledgements
// can avoid that work.
fun mayReturnEscrowChange(isClosed: bool, deliveries: NftDeliveries): bool {
    return !isClosed || deliveries.isEmpty();
}
