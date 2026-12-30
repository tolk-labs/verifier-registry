import "@stdlib/gas-payments"
import "errors"
import "jetton-utils"
import "fees-management"
import "storage"
import "messages"

contract OneDollarWallet {
    incomingMessages: AllowedMessageToWallet
    storage: WalletStorage
}

type AllowedMessageToWallet =
    | AskToTransfer
    | InternalTransferStep
    | AskToBurn
    | LockWallet
    | UnlockWallet
    | FreezeTokens
    | TopUpTons

type BounceOpToHandle = InternalTransferStep | BurnNotificationForMinter

// A transfer or burn failed on the other side: give the tokens back.
fun onBouncedMessage(in: InMessageBounced) {
    in.bouncedBody.skipBouncedPrefix();

    val msg = lazy BounceOpToHandle.fromSlice(in.bouncedBody);
    val restoreAmount = match (msg) {
        InternalTransferStep => msg.jettonAmount,
        BurnNotificationForMinter => msg.jettonAmount,
    };

    var storage = lazy WalletStorage.load();
    storage.jettonBalance += restoreAmount;
    storage.save();
}

fun onInternalMessage(in: InMessage) {
    val msg = lazy AllowedMessageToWallet.fromSlice(in.body);

    match (msg) {
        AskToTransfer => {
            assert (msg.transferRecipient.getWorkchain() == MY_WORKCHAIN) throw ERROR_WRONG_WORKCHAIN;

            var storage = lazy WalletStorage.load();
            assert (!storage.isLocked) throw ERROR_CONTRACT_LOCKED;
            assert (in.senderAddress == storage.ownerAddress) throw ERROR_NOT_OWNER;
            assert (storage.jettonBalance >= msg.jettonAmount) throw ERROR_BALANCE_ERROR;
            assert (storage.jettonBalance - msg.jettonAmount >= storage.activeFrozenAmount()) throw ERROR_TOKENS_FROZEN;
            msg.forwardPayload.checkIsCorrectTLBEither();
            checkAmountIsEnoughToTransfer(in.valueCoins, msg.forwardTonAmount, in.originalForwardFee);

            storage.jettonBalance -= msg.jettonAmount;
            storage.save();

            val deployMsg = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                dest: calcDeployedJettonWallet(msg.transferRecipient, storage.minterAddress, contract.getCode()),
                value: 0,
                body: InternalTransferStep {
                    queryId: msg.queryId,
                    jettonAmount: msg.jettonAmount,
                    transferInitiator: storage.ownerAddress,
                    sendExcessesTo: msg.sendExcessesTo,
                    forwardTonAmount: msg.forwardTonAmount,
                    forwardPayload: msg.forwardPayload,
                }
            });
            deployMsg.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }

        InternalTransferStep => {
            var storage = lazy WalletStorage.load();
            if (in.senderAddress != storage.minterAddress) {
                assert (msg.transferInitiator != null) throw ERROR_NOT_VALID_WALLET;
                assert (in.senderAddress == calcAddressOfJettonWallet(msg.transferInitiator, storage.minterAddress, contract.getCode())) throw ERROR_NOT_VALID_WALLET;
            }
            storage.jettonBalance += msg.jettonAmount;
            storage.save();

            if (msg.forwardTonAmount != 0) {
                val notifyOwnerMsg = createMessage({
                    bounce: BounceMode.NoBounce,
                    dest: storage.ownerAddress,
                    value: msg.forwardTonAmount,
                    body: TransferNotificationForRecipient {
                        queryId: msg.queryId,
                        jettonAmount: msg.jettonAmount,
                        transferInitiator: msg.transferInitiator,
                        forwardPayload: msg.forwardPayload,
                    }
                });
                notifyOwnerMsg.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            }

            if (msg.sendExcessesTo != null) {
                val toLeaveOnBalance = contract.getOriginalBalance() - in.valueCoins + contract.getStorageDuePayment();
                reserveToncoinsOnBalance(max(toLeaveOnBalance, calculateJettonWalletMinStorageFee()), RESERVE_MODE_AT_MOST);

                val excessesMsg = createMessage({
                    bounce: BounceMode.NoBounce,
                    dest: msg.sendExcessesTo,
                    value: 0,
                    body: ReturnExcessesBack {
                        queryId: msg.queryId
                    }
                });
                excessesMsg.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
            }
        }

        // Only the minter can burn, and it only sends this to the supply recipient's wallet.
        // It has already checked the attached TON.
        AskToBurn => {
            var storage = lazy WalletStorage.load();
            assert (in.senderAddress == storage.minterAddress) throw ERROR_NOT_OWNER;
            assert (storage.jettonBalance >= msg.jettonAmount) throw ERROR_BALANCE_ERROR;

            storage.jettonBalance -= msg.jettonAmount;
            storage.save();

            val notifyMinterMsg = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                dest: storage.minterAddress,
                value: 0,
                body: BurnNotificationForMinter {
                    queryId: msg.queryId,
                    jettonAmount: msg.jettonAmount,
                    burnInitiator: storage.ownerAddress,
                    sendExcessesTo: msg.sendExcessesTo,
                }
            });
            notifyMinterMsg.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }

        LockWallet => {
            var storage = lazy WalletStorage.load();
            assert (in.senderAddress == storage.minterAddress) throw ERROR_NOT_VALID_WALLET;
            storage.isLocked = true;
            storage.save();
        }

        UnlockWallet => {
            var storage = lazy WalletStorage.load();
            assert (in.senderAddress == storage.minterAddress) throw ERROR_NOT_VALID_WALLET;
            storage.isLocked = false;
            storage.save();
        }

        FreezeTokens => {
            var storage = lazy WalletStorage.load();
            assert (in.senderAddress == storage.minterAddress) throw ERROR_NOT_VALID_WALLET;
            storage.frozenAmount = msg.terms.amount;
            storage.frozenUntil = msg.terms.lockUntil;
            storage.save();
        }

        TopUpTons => {
            // just accept TON
        }

        else => throw ERROR_WRONG_OP
    }
}

struct JettonWalletDataReply {
    jettonBalance: coins
    ownerAddress: address
    minterAddress: address
    jettonWalletCode: cell
}

get fun get_wallet_data(): JettonWalletDataReply {
    val storage = lazy WalletStorage.load();
    return {
        jettonBalance: storage.jettonBalance,
        ownerAddress: storage.ownerAddress,
        minterAddress: storage.minterAddress,
        jettonWalletCode: contract.getCode(),
    }
}

get fun is_locked(): bool {
    val storage = lazy WalletStorage.load();
    return storage.isLocked;
}

struct FreezeReply {
    frozenAmount: coins // 0 once the freeze has ended
    frozenUntil: int
}

get fun get_freeze(): FreezeReply {
    val storage = lazy WalletStorage.load();
    return {
        frozenAmount: storage.activeFrozenAmount(),
        frozenUntil: storage.frozenUntil,
    };
}
