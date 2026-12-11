import "@stdlib/gas-payments"

const JETTON21_WORKCHAIN = BASECHAIN
const JETTON21_SHARD_DEPTH = 8

enum Jetton21Errors {
    BalanceError = 47
    NotEnoughGas = 48
    InvalidMessage = 49
    InvalidOp = 72
    NotOwner = 73
    NotValidWallet = 74
    WrongWorkchain = 333
}

struct Jetton21WalletStorage {
    jettonBalance: coins
    ownerAddress: address
    minterAddress: address
}

struct Jetton21WalletDataReply {
    jettonBalance: coins
    ownerAddress: address
    minterAddress: address
    jettonWalletCode: cell
}

fun Jetton21WalletStorage.load(): Jetton21WalletStorage {
    return Jetton21WalletStorage.fromCell(contract.getData());
}

fun Jetton21WalletStorage.save(self) {
    contract.setData(self.toCell());
}

fun jetton21WalletDeployment(
    ownerAddress: address,
    minterAddress: address,
    jettonWalletCode: cell,
): AutoDeployAddress {
    return AutoDeployAddress {
        workchain: JETTON21_WORKCHAIN,
        stateInit: ContractState {
            code: jettonWalletCode,
            data: Jetton21WalletStorage {
                jettonBalance: 0,
                ownerAddress,
                minterAddress,
            }.toCell(),
        },
        toShard: AddressShardingOptions {
            fixedPrefixLength: JETTON21_SHARD_DEPTH,
            closeTo: ownerAddress,
        },
    };
}

fun jetton21WalletAddress(
    ownerAddress: address,
    minterAddress: address,
    jettonWalletCode: cell,
): address {
    return jetton21WalletDeployment(
        ownerAddress,
        minterAddress,
        jettonWalletCode,
    ).calculateAddress();
}

// Full compiled code + maximum data, not a three-cell library-reference wallet.
// Exact post-build size checks pin these bounds; no runtime storage enumeration.
const JETTON21_STORAGE_SIZE_MAX_WALLET_BITS = 16384
const JETTON21_STORAGE_SIZE_MAX_WALLET_CELLS = 32
const JETTON21_STORAGE_SIZE_INIT_STATE_WALLET_BITS = 16384
const JETTON21_STORAGE_SIZE_INIT_STATE_WALLET_CELLS = 32
const JETTON21_MESSAGE_SIZE_BURN_NOTIFICATION_BITS = 754
const JETTON21_MESSAGE_SIZE_BURN_NOTIFICATION_CELLS = 1
const JETTON21_MIN_STORAGE_DURATION = 5 * 365 * 24 * 3600
// Conservative LOCAL prototype bounds; exact route calibration remains open.
const JETTON21_GAS_TRANSFER = 20000
const JETTON21_GAS_RECEIVE = 30000
const JETTON21_GAS_BURN_REQUEST = 4254
const JETTON21_GAS_BURN_NOTIFICATION = 4071

fun jetton21PrecompiledGasConsumption(): int?
    asm "GETPRECOMPILEDGAS"

fun jetton21WalletMinStorageFee(): coins {
    return calculateStorageFee(
        JETTON21_WORKCHAIN,
        JETTON21_MIN_STORAGE_DURATION,
        JETTON21_STORAGE_SIZE_MAX_WALLET_BITS,
        JETTON21_STORAGE_SIZE_MAX_WALLET_CELLS,
    );
}

fun jetton21ForwardInitStateOverhead(): coins {
    return calculateForwardFeeWithoutLumpPrice(
        JETTON21_WORKCHAIN,
        JETTON21_STORAGE_SIZE_INIT_STATE_WALLET_BITS,
        JETTON21_STORAGE_SIZE_INIT_STATE_WALLET_CELLS,
    );
}

// Fund the reject -> rich bounce -> token return route, not only owner compute.
// The value is charged to the incoming transfer, never to prior wallet balance.
fun jetton21NotificationSafetyValue(): coins {
    return calculateGasFee(JETTON21_WORKCHAIN, 160000) +
        calculateForwardFee(JETTON21_WORKCHAIN, 30000, 80) * 3 +
        jetton21ForwardInitStateOverhead();
}

fun jetton21EffectiveForwardAmount(requested: int): int {
    return requested == 0 ? 0 : max(requested, jetton21NotificationSafetyValue());
}

fun jetton21MinimalTransferAmount(forwardTonAmount: int, forwardFee: int): int {
    val effectiveForward = jetton21EffectiveForwardAmount(forwardTonAmount);
    val forwardCount = effectiveForward != 0 ? 2 : 1;
    val precompiled = jetton21PrecompiledGasConsumption();
    val transferGas = precompiled == null ? JETTON21_GAS_TRANSFER : precompiled;
    val receiveGas = precompiled == null ? JETTON21_GAS_RECEIVE : precompiled;
    return effectiveForward + forwardCount * forwardFee + jetton21ForwardInitStateOverhead() +
        calculateGasFee(JETTON21_WORKCHAIN, transferGas) +
        calculateGasFee(JETTON21_WORKCHAIN, receiveGas) +
        jetton21WalletMinStorageFee();
}

fun jetton21AssertTransferGas(messageValue: int, forwardTonAmount: int, forwardFee: int) {
    assert (
        messageValue > jetton21MinimalTransferAmount(forwardTonAmount, forwardFee)
    ) throw Jetton21Errors.NotEnoughGas;
}

fun jetton21MinimalBurnAmount(): coins {
    val precompiled = jetton21PrecompiledGasConsumption();
    val burnGas = precompiled == null ? JETTON21_GAS_BURN_REQUEST : precompiled;
    return calculateForwardFee(
        JETTON21_WORKCHAIN,
        JETTON21_MESSAGE_SIZE_BURN_NOTIFICATION_BITS,
        JETTON21_MESSAGE_SIZE_BURN_NOTIFICATION_CELLS,
    ) +
        calculateGasFee(JETTON21_WORKCHAIN, burnGas) +
        calculateGasFee(JETTON21_WORKCHAIN, JETTON21_GAS_BURN_NOTIFICATION);
}

fun jetton21AssertBurnGas(messageValue: int) {
    assert (messageValue > jetton21MinimalBurnAmount()) throw Jetton21Errors.NotEnoughGas;
}

fun assertJettonEitherPayload(payload: slice) {
    var tail = payload;
    if (tail.loadMaybeRef() != null) {
        tail.assertEnd();
    }
}
