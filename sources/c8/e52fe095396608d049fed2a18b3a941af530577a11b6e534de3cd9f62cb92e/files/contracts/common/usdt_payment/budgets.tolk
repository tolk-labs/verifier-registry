import "@stdlib/gas-payments"
import "@contracts/common/usdt/constants"
import "@contracts/common/usdt/network_constants"

const USDT_COMMIT_GAS_UNITS = 80_000
const USDT_COMMIT_DECISION_BITS = 3072
const USDT_COMMIT_DECISION_CELLS = 16
// Mainnet uses an exotic wallet library reference; the test-token profile embeds
// full wallet code. Maximum-state tests measure both profiles independently.
const USDT_HOLDING_STORAGE_BITS = USDT_NETWORK_HOLDING_STORAGE_BITS
const USDT_HOLDING_STORAGE_CELLS = USDT_NETWORK_HOLDING_STORAGE_CELLS
const USDT_WALLET_STORAGE_BITS = USDT_NETWORK_WALLET_STORAGE_BITS
const USDT_WALLET_STORAGE_CELLS = USDT_NETWORK_WALLET_STORAGE_CELLS
const USDT_PAYOUT_PATH_GAS_UNITS = 600_000
const USDT_PAYOUT_RECEIPT_GAS_UNITS = 300_000
// Contribution code plus fixed StateInit/message fields; immutable terms are
// priced separately by their measured footprint in the parent ledger.
const USDT_CONTRIBUTION_MESSAGE_BASE_BITS = 81_920
const USDT_CONTRIBUTION_MESSAGE_BASE_CELLS = 160

// Price the complete holding lifecycle, including retained recovery balances.
// The gas bound covers preparation, custody forwarding, selection, the two
// escrow callbacks and the token-wallet requests. Retries have a separate budget.
fun usdtPayoutAssignmentAdvance(): coins {
    return grams("0.02") +
        calculateStorageFee(
            BASECHAIN,
            USDT_RECOVERY_RETENTION_SECONDS,
            USDT_HOLDING_STORAGE_BITS,
            USDT_HOLDING_STORAGE_CELLS,
        ) +
        calculateStorageFee(
            BASECHAIN,
            USDT_RECOVERY_RETENTION_SECONDS,
            USDT_WALLET_STORAGE_BITS,
            USDT_WALLET_STORAGE_CELLS,
        ) +
        calculateGasFee(BASECHAIN, USDT_PAYOUT_PATH_GAS_UNITS) +
        4 * calculateForwardFee(BASECHAIN, USDT_HOLDING_STORAGE_BITS, USDT_HOLDING_STORAGE_CELLS);
}

// Leave this allowance outside forward_ton_amount for the source/destination
// Tether wallets. The rest of the current advance follows custody to the holding.
fun usdtPayoutWalletOverhead(): coins {
    return grams("0.01") +
        calculateStorageFee(
            BASECHAIN,
            USDT_RECOVERY_RETENTION_SECONDS,
            USDT_WALLET_STORAGE_BITS,
            USDT_WALLET_STORAGE_CELLS,
        ) +
        calculateGasFee(BASECHAIN, 100_000) +
        4 * calculateForwardFee(BASECHAIN, 8192, 16);
}

// Price the parent acknowledgement at the current gas/forward tariff. This
// receipt confirms entitlement; actual token delivery still needs wallet proof.
fun usdtPayoutReceiptValue(): coins {
    return calculateGasFee(BASECHAIN, USDT_PAYOUT_RECEIPT_GAS_UNITS) +
        2 * calculateForwardFee(BASECHAIN, 4096, 8);
}

// Committing a contribution prepares each holding using PAY_FEES_SEPARATELY.
// The intake therefore needs its own compute/forward/storage allowance in
// addition to the amounts attached to those messages. A fixed callback advance
// is not sufficient when forwarding or gas prices rise.
fun usdtContributionCommitOverhead(payoutCount: int): coins {
    if (payoutCount == 0) {
        return 0;
    }
    return calculateGasFee(BASECHAIN, USDT_COMMIT_GAS_UNITS) +
        payoutCount *
            calculateForwardFee(
                BASECHAIN,
                USDT_HOLDING_STORAGE_BITS + 4096,
                USDT_HOLDING_STORAGE_CELLS + 8,
            ) +
        calculateStorageFee(
            BASECHAIN,
            USDT_RECOVERY_RETENTION_SECONDS,
            USDT_COMMIT_DECISION_BITS,
            USDT_COMMIT_DECISION_CELLS,
        ) +
        calculateForwardFee(BASECHAIN, 4096, 8) +
        payoutCount +
        1;
}

// A per-leg upper bound also covers a fee-only or principal-only contribution.
// The actual command prices its shared intake overhead only once.
fun usdtAssignmentReservePerPayout(): coins {
    return usdtPayoutAssignmentAdvance() + usdtContributionCommitOverhead(1);
}
