import "@contracts/common/nft/deliveries"
import "@contracts/common/usdt/deposits"
import "enums"
import "terms"
import "wallets"

// Deposit ledgers share one root ref, leaving room for terms, NFT deposits
// and execution even when all four dictionaries are populated.
struct NftDepositProgress {
    makerNftDeposited: uint16 = 0
    takerNftDeposited: uint16 = 0
    fixedTakerItemCount: uint16 = 0
    fixedTakerNftDeposited: uint16 = 0
    areMakerTermsValidated: bool = false
    exactExecutionHash: uint256? = null
}

struct OfferEscrowDeposits {
    // Earliest LT to include when proving NFT transfers for the current settlement.
    nftSettlementStartedLt: uint64 = 0
    nftProgress: Cell<NftDepositProgress>? = null
    // A recorded payer also proves that the side fee has been paid.
    makerFeePayer: address? = null
    maker: PaymentDeposits = { total: 0, contributions: [] }
    nftDeliveries: NftDeliveries = []
    usdt: UsdtDeposits = {}
}

fun Cell<OfferEscrowDeposits>.addMakerTonDeposit(mutate self, source: address, amount: coins) {
    var escrowDeposits = self.load();
    escrowDeposits.maker.total += amount;
    escrowDeposits.maker.contributions.add(source, amount);
    self = escrowDeposits.toCell();
}

fun Cell<OfferEscrowDeposits>.setUsdtDeposits(mutate self, usdtDeposits: UsdtDeposits) {
    var escrowDeposits = self.load();
    escrowDeposits.usdt = usdtDeposits;
    self = escrowDeposits.toCell();
}

fun Cell<OfferEscrowDeposits>.applyMakerUsdtDeposits(mutate self, usdtDeposits: UsdtDeposits) {
    var escrowDeposits = self.load();
    escrowDeposits.usdt = usdtDeposits;
    escrowDeposits.maker.total = usdtDeposits.principal + usdtDeposits.fee;
    self = escrowDeposits.toCell();
}

fun Cell<OfferEscrowDeposits>.recordNftDeposit(mutate self, side: OfferSide) {
    var deposits = self.load();
    var progress = deposits.itemProgress();
    if (side == OfferSide.Maker) {
        progress.makerNftDeposited += 1;
    } else {
        progress.takerNftDeposited += 1;
    }
    deposits.nftProgress = progress.toCell();
    self = deposits.toCell();
}

fun OfferEscrowDeposits.itemProgress(self): NftDepositProgress {
    return self.nftProgress == null ? NftDepositProgress {} : self.nftProgress.load();
}
