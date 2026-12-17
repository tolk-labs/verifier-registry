import "constants"

// A small bounded address set is cheaper and easier to audit than membership proofs.
// Values must be true so each logical set has a canonical StateInit representation.
type OfferWallets = map<address, bool>

// Track principal by source wallet so partial multi-wallet payments return to the
// contributors who actually funded them.
type MoneyContributions = map<address, coins>

fun OfferWallets.isValid(self, allowEmpty: bool): bool {
    var count = 0;
    var entry = self.findFirst();
    while (entry.isFound) {
        count += 1;
        if (
            count > MAX_OFFER_ESCROW_WALLETS || !entry.loadValue() ||
            entry.getKey().getWorkchain() != BASECHAIN
        ) {
            return false;
        }
        entry = self.iterateNext(entry);
    }
    return allowEmpty || count > 0;
}

fun OfferWallets.allows(self, wallet: address): bool {
    return self.isEmpty() || self.exists(wallet);
}

fun singleOfferWallet(wallet: address): OfferWallets {
    var wallets: OfferWallets = [];
    wallets.set(wallet, true);
    return wallets;
}

fun MoneyContributions.add(mutate self, source: address, amount: coins) {
    val current = self.get(source);
    self.set(source, current.isFound ? current.loadValue() + amount : amount);
}

fun MoneyContributions.addAll(mutate self, other: MoneyContributions) {
    if (self.isEmpty()) {
        self = other;
        return;
    }
    var contribution = other.findFirst();
    while (contribution.isFound) {
        self.add(contribution.getKey(), contribution.loadValue());
        contribution = other.iterateNext(contribution);
    }
}
