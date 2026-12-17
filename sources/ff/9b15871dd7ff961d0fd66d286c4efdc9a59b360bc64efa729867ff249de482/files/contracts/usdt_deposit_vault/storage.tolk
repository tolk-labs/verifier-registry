import "@contracts/common/comments/messages"
import "@contracts/common/offer/enums"
import "enums"

struct UsdtDepositTerms {
    escrow: address
    contributor: address
    offerExecutionNumber: uint32
    side: OfferSide
    purpose: UsdtDepositPurpose
    nonce: uint64
    amount: coins
    // A taker vault address commits its execution binding. Only a USDT receipt claims the
    // execution; preparing a vault alone does not reserve the offer.
    execution: cell? = null
}

struct UsdtDepositVaultStorage {
    terms: Cell<UsdtDepositTerms>
    status: UsdtDepositStatus = UsdtDepositStatus.Collecting
    beneficiary: address? = null
    refundComment: Cell<TextComment>? = null
    // A holding has the same runtime, but a distinct immutable StateInit. The parent is derived
    // from the default main-vault StateInit and these same terms.
    holdingAttempt: uint64? = null
    allocation: Cell<UsdtPrincipalAllocation>? = null
    selectedAttempt: uint64? = null
}

struct UsdtPrincipalAllocation {
    attempt: uint64
    dispatched: bool = false
}

fun UsdtDepositVaultStorage.load(): UsdtDepositVaultStorage {
    return UsdtDepositVaultStorage.fromCell(contract.getData());
}

fun UsdtDepositVaultStorage.save(self) {
    contract.setData(self.toCell());
}
