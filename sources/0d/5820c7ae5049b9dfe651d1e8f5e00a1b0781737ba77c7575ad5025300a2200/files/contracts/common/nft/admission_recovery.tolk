import "@contracts/common/gas/constants"
import "@contracts/common/gas/costs"
import "@contracts/common/gas/types"
import "@contracts/common/ton/transfers"
import "constants"
import "deliveries"
import "messages"
import "transfers"

// Only cached immutable terms and one bounded dictionary entry are processed here.
// Initial validation of the whole lot remains the ordinary maker-funding operation.
const GAS_NFT_ADMISSION_RECOVERY = GasUnits { value: 120_000 }

@noinline
fun nftAdmissionReceiptValue(): coins {
    return executionCost(GAS_NFT_ADMISSION_RECOVERY, 1);
}

@noinline
fun nftAdmissionFenceValue(itemCount: int, vaultCount: int): coins {
    // Independent NFT get_static_data execution, bounded final callback, last-item
    // readiness, and a caller-funded return if the offer closes while probing.
    return NFT_TRANSFER_VALUE + executionCost(GAS_ESCROW_SETTLEMENT, 1) +
        executionCost(GAS_NFT_ADMISSION_RECOVERY, 2) +
        nftReadinessValue(itemCount, vaultCount);
}

@noinline
fun requiredNftAdmissionRecoveryValue(itemCount: int, vaultCount: int): coins {
    return NFT_TRANSFER_VALUE + nftAdmissionReceiptValue() +
        nftAdmissionFenceValue(itemCount, vaultCount) +
        executionCost(GAS_NFT_ADMISSION_RECOVERY, 3);
}

@noinline
fun NftDelivery.isAdmissionProbe(self): bool {
    return self.recipient == contract.getAddress() && self.automaticReserve == 0;
}

@noinline
fun sendAdmissionFence(nft: address, queryId: uint64, itemCount: int, vaultCount: int) {
    val fence = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        dest: nft,
        value: nftAdmissionFenceValue(itemCount, vaultCount),
        body: NftGetStaticData { queryId },
    });
    fence.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

@noinline
fun sendFundedAdmissionProbe(
    nft: address,
    sponsor: address,
    msgValue: coins,
    queryId: uint64,
    itemCount: int,
    vaultCount: int,
) {
    reserveCallerOriginalBalance(msgValue);
    sendNftWithPayload(
        nft,
        contract.getAddress(),
        contract.getAddress(),
        beginCell().storeBool(false).toSlice(),
        queryId,
        nftAdmissionReceiptValue(),
        NFT_TRANSFER_VALUE + nftAdmissionReceiptValue(),
    );
    // Same escrow->NFT FIFO orders this after the self-transfer. Its response is
    // ONLY an ordering fence: it never establishes ownership or admits an item.
    sendAdmissionFence(nft, queryId, itemCount, vaultCount);
    returnCallerChange(sponsor);
}
