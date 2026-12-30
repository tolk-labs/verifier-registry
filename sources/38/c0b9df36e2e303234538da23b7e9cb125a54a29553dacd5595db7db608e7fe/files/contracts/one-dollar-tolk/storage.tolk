struct WalletStorage {
    isLocked: bool // a locked holder cannot send; receiving always works
    jettonBalance: coins
    ownerAddress: address // the token holder, not the admin
    minterAddress: address
    frozenAmount: coins   // the holder must keep at least this much until frozenUntil
    frozenUntil: uint32   // unix time in seconds
}

// The freeze ends by itself: nobody has to send anything.
fun WalletStorage.activeFrozenAmount(self): coins {
    return blockchain.now() < self.frozenUntil ? self.frozenAmount : 0;
}

struct MinterStorage {
    totalSupply: coins
    adminAddress: address?      // null after renounce_admin
    nextAdminAddress: address?  // proposed new owner, not confirmed yet
    supplyRecipient: address    // gets the whole initial supply; the only wallet that can be burned from
    isSupplyMinted: bool
    jettonWalletCode: cell
    metadataUri: string
}

fun MinterStorage.load() {
    return MinterStorage.fromCell(contract.getData())
}

fun MinterStorage.save(self) {
    contract.setData(self.toCell())
}

fun WalletStorage.load() {
    return WalletStorage.fromCell(contract.getData())
}

fun WalletStorage.save(self) {
    contract.setData(self.toCell())
}
