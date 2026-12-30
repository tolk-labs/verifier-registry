import "@stdlib/gas-payments"
import "errors"

const MY_WORKCHAIN = BASECHAIN

// Every number below is measured from the compiled code and checked by tests/OneDollar.spec.ts.
// Any change to the wallet code changes them: run the tests, copy the new numbers, run again.

// Every wallet holds its full code, so these include the code size.
const STORAGE_SIZE_MaxWallet_bits         = 7523
const STORAGE_SIZE_MaxWallet_cells        = 18
const STORAGE_SIZE_InitStateWallet_bits   = 7421
const STORAGE_SIZE_InitStateWallet_cells  = 18

const MESSAGE_SIZE_BurnNotification_bits  = 754   // body = 32+64+124+(3+8+256)+(3+8+256)
const MESSAGE_SIZE_BurnNotification_cells = 1     // body always in ref

const MIN_STORAGE_DURATION = 5 * 365 * 24 * 3600  // 5 years

const GAS_CONSUMPTION_JettonTransfer    = 6238
const GAS_CONSUMPTION_JettonReceive     = 7440
const GAS_CONSUMPTION_BurnOrder         = 4408
const GAS_CONSUMPTION_BurnRequest       = 3886
const GAS_CONSUMPTION_BurnNotification  = 4095
const GAS_CONSUMPTION_Freeze            = 2231  // lock and unlock cost less

fun calculateJettonWalletMinStorageFee() {
    return calculateStorageFee(MY_WORKCHAIN, MIN_STORAGE_DURATION, STORAGE_SIZE_MaxWallet_bits, STORAGE_SIZE_MaxWallet_cells);
}

fun forwardInitStateOverhead() {
    return calculateForwardFeeWithoutLumpPrice(MY_WORKCHAIN, STORAGE_SIZE_InitStateWallet_bits, STORAGE_SIZE_InitStateWallet_cells);
}

fun checkAmountIsEnoughToTransfer(msgValue: int, forwardTonAmount: int, fwdFee: int) {
    val fwdCount = forwardTonAmount != 0 ? 2 : 1; // the second message (forward) is cheaper than the first

    assert (msgValue >
        forwardTonAmount +
        // 3 messages: wallet1 -> wallet2, wallet2 -> owner, wallet2 -> response
        // the last one is optional (it is ok if it fails)
        fwdCount * fwdFee +
        forwardInitStateOverhead() +
        calculateGasFee(MY_WORKCHAIN, GAS_CONSUMPTION_JettonTransfer) +
        calculateGasFee(MY_WORKCHAIN, GAS_CONSUMPTION_JettonReceive) +
        calculateJettonWalletMinStorageFee()
    ) throw ERROR_NOT_ENOUGH_GAS;
}

fun checkAmountIsEnoughToBurn(msgValue: int) {
    assert (msgValue >
        // 2 messages: minter -> wallet, wallet -> minter; the first is not larger than the second
        2 * calculateForwardFee(MY_WORKCHAIN, MESSAGE_SIZE_BurnNotification_bits, MESSAGE_SIZE_BurnNotification_cells) +
        calculateGasFee(MY_WORKCHAIN, GAS_CONSUMPTION_BurnOrder) +
        calculateGasFee(MY_WORKCHAIN, GAS_CONSUMPTION_BurnRequest) +
        calculateGasFee(MY_WORKCHAIN, GAS_CONSUMPTION_BurnNotification)
    ) throw ERROR_NOT_ENOUGH_GAS;
}

// For lock, unlock and freeze.
fun checkAmountIsEnoughToRestrict(msgValue: int) {
    assert (msgValue > calculateGasFee(MY_WORKCHAIN, GAS_CONSUMPTION_Freeze)) throw ERROR_NOT_ENOUGH_GAS;
}
