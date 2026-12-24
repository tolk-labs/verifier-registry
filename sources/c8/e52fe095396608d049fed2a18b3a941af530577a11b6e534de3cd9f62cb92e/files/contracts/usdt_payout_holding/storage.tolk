import "@contracts/common/comments/messages"
import "@contracts/common/usdt_payment/types"

enum UsdtPayoutStatus: uint2 {
    Collecting = 0
    Funded = 1
    Selected = 2
    Refunded = 3
}

struct UsdtPayoutHoldingStorage {
    terms: Cell<UsdtPayoutTerms>
    status: UsdtPayoutStatus = UsdtPayoutStatus.Collecting
    refundComment: Cell<TextComment>? = null
}

fun UsdtPayoutHoldingStorage.load(): UsdtPayoutHoldingStorage {
    return UsdtPayoutHoldingStorage.fromCell(contract.getData());
}

fun UsdtPayoutHoldingStorage.save(self) {
    contract.setData(self.toCell());
}
