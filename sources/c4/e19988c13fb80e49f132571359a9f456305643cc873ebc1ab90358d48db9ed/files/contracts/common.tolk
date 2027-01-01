// Shared structs/helpers for the Sekeh jetton (TEP-74). Logic follows ton-blockchain/jetton-contract (jetton-2.0),
// minus mint / burn / admin / content-change.

const ERR_NOT_FROM_OWNER = 705
const ERR_NOT_ENOUGH_BALANCE = 706
const ERR_INVALID_WALLET = 707
const ERR_INVALID_PAYLOAD = 708
const ERR_NOT_ENOUGH_TON = 709
const ERR_WRONG_WORKCHAIN = 333

const MIN_TONS_FOR_STORAGE = ton("0.01")
const JETTON_WALLET_GAS_CONSUMPTION = ton("0.015")

type ForwardPayloadRemainder = RemainingBitsAndRefs

struct (0x0f8a7ea5) AskToTransfer {
    queryId: uint64
    jettonAmount: coins
    transferRecipient: address
    sendExcessesTo: address?
    customPayload: cell?
    forwardTonAmount: coins
    forwardPayload: ForwardPayloadRemainder
}

struct (0x7362d09c) TransferNotificationForRecipient {
    queryId: uint64
    jettonAmount: coins
    transferInitiator: address?
    forwardPayload: ForwardPayloadRemainder
}

struct (0x178d4519) InternalTransferStep {
    queryId: uint64
    jettonAmount: coins
    transferInitiator: address?
    sendExcessesTo: address?
    forwardTonAmount: coins
    forwardPayload: ForwardPayloadRemainder
}

struct (0xd53276db) ReturnExcessesBack {
    queryId: uint64
}

struct WalletStorage {
    jettonBalance: coins
    ownerAddress: address
    minterAddress: address
}

fun WalletStorage.load() { return WalletStorage.fromCell(contract.getData()) }
fun WalletStorage.save(self) { contract.setData(self.toCell()) }

fun calcDeployedJettonWallet(ownerAddress: address, minterAddress: address, jettonWalletCode: cell): AutoDeployAddress {
    val emptyWalletStorage: WalletStorage = { jettonBalance: 0, ownerAddress, minterAddress };
    return { stateInit: { code: jettonWalletCode, data: emptyWalletStorage.toCell() } }
}
