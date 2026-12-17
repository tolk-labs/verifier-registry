import "@contracts/common/comments/messages"
import "enums"

struct NftDelivery {
    recipient: address
    comment: Cell<TextComment>? = null
    queryId: uint64
    sponsor: address? = null
    hasReceipt: bool = false
    automaticAttempts: uint8 = 0
    // Store the allocated amount, not the current retry price: network tariffs may change.
    automaticReserve: coins = 0
    status: NftDeliveryStatus = NftDeliveryStatus.Pending
}

type NftDeliveries = map<address, NftDelivery>

// The global budget is the sum of individual allocations. Reconstructed or unexpected
// deliveries with no allocation cannot release another NFT's funds.
enum NftDeliveryReserveErrors {
    AllocationMismatch = 4601
}

fun NftDelivery.releaseAutomaticReserve(mutate self, mutate total: coins) {
    assert (total >= self.automaticReserve) throw NftDeliveryReserveErrors.AllocationMismatch;
    total -= self.automaticReserve;
    self.automaticReserve = 0;
}

fun NftDelivery.consumeAutomaticReserve(mutate self, mutate total: coins, amount: coins) {
    assert (
        amount > 0 && self.automaticReserve >= amount && total >= amount
    ) throw NftDeliveryReserveErrors.AllocationMismatch;
    self.automaticReserve -= amount;
    total -= amount;
}
