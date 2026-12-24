// Settlement reserve estimates use current network gas and forwarding prices.

import "@stdlib/gas-payments"
import "@contracts/common/nft/constants"
import "@contracts/common/usdt/constants"
import "@contracts/common/usdt/network_constants"
import "@contracts/common/usdt_payment/budgets"
import "constants"
import "types"

fun usdtRecoveryStorageReserve(): coins {
    val accountCells = beginCell()
        .storeRef(contract.getCode())
        .storeRef(contract.getData())
        .endCell();
    val (cells, bits, _) = accountCells.calculateSizeStrict(USDT_STORAGE_SIZE_LIMIT);
    return usdtRecoveryStorageReserveForSize(cells, bits);
}

// Immutable code bounds are release-owned and checked against the compiled code.
// Counting code and data separately may overcount shared cells, never undercount.
fun usdtRecoveryStorageReserveWithCodeBound(codeCells: int, codeBits: int): coins {
    val (dataCells, dataBits, _) = contract.getData().calculateSizeStrict(USDT_STORAGE_SIZE_LIMIT);
    return usdtRecoveryStorageReserveForSize(1 + codeCells + dataCells, codeBits + dataBits);
}

fun usdtRecoveryStorageReserveForSize(cells: int, bits: int): coins {
    // Include account metadata and a buffer for the last beneficiary/status update.
    return grams("0.01") +
        calculateStorageFee(
            BASECHAIN,
            USDT_RECOVERY_RETENTION_SECONDS,
            bits + 1024,
            cells + 8,
        );
}

fun computeCost(gasUnits: GasUnits): coins {
    return calculateGasFee(BASECHAIN, gasUnits.value) as coins;
}

fun forwardCost(outgoingMessages: int): coins {
    val oneMessage = calculateForwardFee(
        BASECHAIN,
        OUTGOING_MESSAGE_BITS,
        OUTGOING_MESSAGE_CELLS,
    );
    return (oneMessage * outgoingMessages) as coins;
}

fun executionCost(gasUnits: GasUnits, outgoingMessages: int): coins {
    return (computeCost(gasUnits) + forwardCost(outgoingMessages)) as coins;
}

// Settlement budgets cover NFT transfers, payment legs, fees and change. Unused
// funding returns to the recorded reserve payer.
fun escrowSettlementFees(itemCount: int): coins {
    return executionCost(
        GAS_ESCROW_SETTLEMENT.add(GAS_PER_ESCROW_ITEM.multiplyBy(itemCount)),
        itemCount + 4,
    );
}

// Initial settlement already funds the first vault assignment. This separate reserve funds exactly
// one automatic retry per vault; later retries remain caller-funded internal messages.
// A multi-vault allocation also covers at most MAX_USDT_DEPOSITS-1 nanoton from summing
// individually rounded fees; the one-record retry itself needs no aggregate cushion.
@inline
fun automaticUsdtSettlementRetryReserve(
    depositCount: int,
    usdtTermsBits: int,
    usdtTermsCells: int,
): coins {
    if (depositCount <= 0) {
        return grams("0");
    }
    return (depositCount *
        (usdtAssignmentReservePerPayout() + executionCost(GAS_ESCROW_SETTLEMENT, 1) +
            AUTOMATIC_USDT_RETRY_OVERHEAD) +
        usdtStateInitForwardingExtra(depositCount, usdtTermsBits, usdtTermsCells) +
        (depositCount > 1 ? MAX_USDT_DEPOSITS - 1 : 0)) as coins;
}

fun requiredUsdtAssignmentResumeValue(
    ledgerCount: int,
    retryableCount: int,
    termsBits: int,
    termsCells: int,
): coins {
    if (retryableCount == 0) {
        return 0;
    }
    // Both ledger scans visit completed records too. Each assignment carries its vault StateInit.
    return (usdtAssignmentReservePerPayout() * retryableCount +
        executionCost(GasUnits { value: 100_000 + 23_000 * ledgerCount }, retryableCount) +
        usdtStateInitForwardingExtra(retryableCount, termsBits, termsCells)) as coins;
}

// The ordinary envelope is already priced by forwardCost. Charge only additional vault code,
// StateInit and immutable terms, with one nanoton per message for independent rounding.
@inline
fun usdtStateInitForwardingExtra(messageCount: int, termsBits: int, termsCells: int): coins {
    if (messageCount <= 0) {
        return grams("0");
    }
    return calculateForwardFeeWithoutLumpPrice(
        BASECHAIN,
        (USDT_CONTRIBUTION_MESSAGE_BASE_BITS - OUTGOING_MESSAGE_BITS) * messageCount + termsBits,
        (USDT_CONTRIBUTION_MESSAGE_BASE_CELLS - OUTGOING_MESSAGE_CELLS) * messageCount + termsCells,
    ) +
        messageCount;
}

// External admission must stay within gas_credit: immutable item counts and stored ledger totals
// bound the work without walking attacker-sized dictionaries before ACCEPT.
@inline
fun requiredExternalEscrowBalance(
    nativeObligations: coins,
    protectedRecovery: coins,
    nftCount: int,
    usdtCount: int,
    assignsUsdt: bool,
    usdtTermsBits: int,
    usdtTermsCells: int,
    nativeRefundCount: int = 34,
): coins {
    // 100k includes the base transition plus 34 possible native refunds. Aggregate the initial
    // work and future retries before the two price lookups to stay inside external gas_credit.

    val gas = (nativeObligations > 0 ? 100_000 : 32_000) + 31_600 * nftCount + 100_000 +
        (assignsUsdt ? 150_000 + 1_000 * nftCount + 28_000 * usdtCount : 0) +
        (assignsUsdt ? 23_000 : 7_000) * usdtCount;
    val messageCount = 3 * nftCount + (assignsUsdt ? 2 : 1) * usdtCount + (assignsUsdt ? 2 : 1) +
        (nativeObligations > 0 ? nativeRefundCount + 2 : 2);
    val usdtValue = assignsUsdt ? usdtAssignmentReservePerPayout() : USDT_DEPOSIT_REFUND_VALUE;
    var forwarding = calculateForwardFee(BASECHAIN, OUTGOING_MESSAGE_BITS, OUTGOING_MESSAGE_CELLS) *
        messageCount;
    if (usdtCount > 0) {
        val usdtMessages = usdtCount;
        // The base fee already covers the root and the small envelope. Price the additional
        // StateInit payload in one lookup; one nanoton per message bounds individual rounding.
        forwarding += usdtStateInitForwardingExtra(
            usdtMessages,
            usdtTermsBits * (assignsUsdt ? 2 : 1),
            usdtTermsCells * (assignsUsdt ? 2 : 1),
        );
    }
    return (nativeObligations + protectedRecovery + MIN_TONS_FOR_STORAGE +
        NFT_TRANSFER_VALUE * nftCount +
        usdtValue * usdtCount +
        calculateGasFee(BASECHAIN, gas) +
        forwarding +
        (assignsUsdt && usdtCount > 1 ? MAX_USDT_DEPOSITS : 0)) as coins;
}

// The last NFT receipt only records delivery evidence. A separate continuation uses
// participant-funded gas for payment processing, including up to 32 vaults.
fun nftSettlementResumeGas(vaultCount: int): GasUnits {
    return GasUnits { value: (vaultCount == 0 ? 60_000 : 100_000) + 23_000 * vaultCount };
}

fun nftSettlementResumeValue(vaultCount: int): coins {
    return executionCost(nftSettlementResumeGas(vaultCount), 1);
}

// USDT finalization retains and sizes the full vault history. Native finalization
// skips that scan and uses a smaller budget.
fun usdtFinalizationValue(itemCount: int, contributionCount: int): coins {
    return executionCost(
        GasUnits { value: 150_000 + 1_000 * itemCount + 5_000 * contributionCount },
        1,
    );
}

// After handover, retain funding for payment transitions and vault assignment/retry.
// Intermediate receipts must not return that funding as surplus before USDT payout.
fun pendingNftSettlementReserve(
    nativeObligations: coins,
    usdtCount: int,
    termsBits: int,
    termsCells: int,
    itemCount: int,
    codeStorageBound: (int, int)? = null,
): coins {
    if (usdtCount == 0) {
        return nativeObligations + MIN_TONS_FOR_STORAGE + nftSettlementResumeValue(0);
    }
    val storageReserve = codeStorageBound == null
        ? usdtRecoveryStorageReserve()
        : usdtRecoveryStorageReserveWithCodeBound(codeStorageBound!.0, codeStorageBound!.1);
    return nativeObligations + storageReserve + nftSettlementResumeValue(usdtCount) +
        usdtFinalizationValue(itemCount, usdtCount) +
        usdtAssignmentReservePerPayout() * usdtCount +
        forwardCost(usdtCount) +
        usdtStateInitForwardingExtra(usdtCount, termsBits, termsCells);
}

fun nftHandoverGas(itemCount: int): GasUnits {
    return GasUnits { value: 50_000 + 8_000 * itemCount };
}

fun nftReadinessGas(itemCount: int): GasUnits {
    return GasUnits { value: 60_000 + 2_000 * itemCount };
}

fun nftHandoverValue(itemCount: int): coins {
    if (itemCount <= 0) {
        return 0;
    }
    return executionCost(nftHandoverGas(itemCount), 1);
}

fun nftReadinessValue(itemCount: int, vaultCount: int): coins {
    if (itemCount <= 0) {
        return 0;
    }
    // Readiness validates progress and schedules handover separately; its gas budget
    // must not include a second full-lot transfer batch.
    return max(
        executionCost(nftReadinessGas(itemCount), 1),
        nftSettlementResumeValue(vaultCount),
    ) as coins;
}

// Approval prepays the first native settlement path. Additional NFT attempts
// are caller-funded; aggregate gas before price lookups to preserve gas credit.
@noinline
fun nativeSettlementApprovalReserve(itemCount: int): coins {
    val settlementGas = GAS_ESCROW_SETTLEMENT.value + GAS_PER_ESCROW_ITEM.value * itemCount;
    val stagesGas = itemCount > 0
        ? nftHandoverGas(itemCount).value + nftReadinessGas(itemCount).value
        : 0;
    val gas = settlementGas + stagesGas + nftSettlementResumeGas(0).value;
    val messages = itemCount + 5 + (itemCount > 0 ? 2 : 0);
    return (MIN_TONS_FOR_STORAGE + NFT_TRANSFER_VALUE * itemCount +
        executionCost(GasUnits { value: gas }, messages)) as coins;
}
