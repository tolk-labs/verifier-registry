import "@contracts/common/maker_cancellation/authorization"
import "constants"
import "enums"
import "wallets"

struct OfferEscrowParties {
    makerWallets: OfferWallets
    // A destination only: membership in makerWallets is optional and grants no contributor rights.
    makerSettlementWallet: address
    addresseeWallets: OfferWallets
    makerCancellation: Cell<MakerCancellationPolicy>? = null
}

// Settlement addresses belong to the parties even when they do not contribute deposits.
// The contract can reject overlap between committed addresses, not off-chain user identities.
fun OfferEscrowParties.isMakerWallet(self, wallet: address): bool {
    return wallet == self.makerSettlementWallet || self.makerWallets.exists(wallet);
}

fun OfferEscrowParties.hasIndependentTakerWallets(self, wallets: OfferWallets): bool {
    var entry = wallets.findFirst();
    while (entry.isFound) {
        if (self.isMakerWallet(entry.getKey())) {
            return false;
        }
        entry = wallets.iterateNext(entry);
    }
    return true;
}

// Terms of the sole payment leg. Absence of PaymentTerms means an item-only swap.
struct PaymentTerms {
    asset: PaymentAsset
    payer: OfferSide
    amount: coins
    marketplaceFee: coins
}

// Readiness reserves future principal and fee vault obligations before their receipts arrive.
fun paymentUsdtVaultCount(payment: Cell<PaymentTerms>?, receivedCount: int): int {
    if (payment == null) {
        return 0;
    }
    val terms = lazy payment.load();
    return terms.asset == PaymentAsset.Usdt
        ? max(receivedCount, terms.marketplaceFee > 0 ? 2 : 1)
        : 0;
}

// Actual paid value and immutable source-wallet attribution for principal refunds.
struct PaymentDeposits {
    total: coins
    contributions: MoneyContributions
}

struct EscrowConfig {
    feeTreasury: address
    unexpectedNftRecoveryAuthority: address
}

// Immutable parties are already validated. One bounded pass checks contributor membership
// and separation; a nonempty recipient allowlist is already disjoint from maker wallets.
fun OfferEscrowParties.acceptsContributorWallets(self, wallets: OfferWallets): bool {
    var count = 0;
    val isAddressed = !self.addresseeWallets.isEmpty();
    var entry = wallets.findFirst();
    while (entry.isFound) {
        count += 1;
        val wallet = entry.getKey();
        if (
            count > MAX_OFFER_ESCROW_WALLETS || !entry.loadValue() ||
            wallet.getWorkchain() != BASECHAIN ||
            (isAddressed ? !self.addresseeWallets.exists(wallet) : self.isMakerWallet(wallet))
        ) {
            return false;
        }
        entry = wallets.iterateNext(entry);
    }
    return count > 0;
}
