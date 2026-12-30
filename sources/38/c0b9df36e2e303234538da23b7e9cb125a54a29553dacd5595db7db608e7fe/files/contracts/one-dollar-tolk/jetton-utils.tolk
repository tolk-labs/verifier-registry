import "fees-management"
import "storage"

fun calcDeployedJettonWallet(ownerAddress: address, minterAddress: address, jettonWalletCode: cell): AutoDeployAddress {
    val emptyWalletStorage: WalletStorage = {
        isLocked: false,
        jettonBalance: 0,
        ownerAddress,
        minterAddress,
        frozenAmount: 0,
        frozenUntil: 0,
    };

    return {
        workchain: MY_WORKCHAIN,
        stateInit: {
            code: jettonWalletCode,
            data: emptyWalletStorage.toCell()
        }
    }
}

fun calcAddressOfJettonWallet(ownerAddress: address, minterAddress: address, jettonWalletCode: cell) {
    return calcDeployedJettonWallet(ownerAddress, minterAddress, jettonWalletCode).calculateAddress()
}
