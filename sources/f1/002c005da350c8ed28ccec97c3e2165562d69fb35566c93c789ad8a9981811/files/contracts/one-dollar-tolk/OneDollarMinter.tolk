import "@stdlib/reflection"
import "errors"
import "jetton-utils"
import "fees-management"
import "storage"
import "messages"

contract OneDollarMinter {
    incomingMessages: AllowedMessageToMinter
    storage: MinterStorage
}

type AllowedMessageToMinter =
    | MintInitialSupply
    | BurnNotificationForMinter
    | RequestWalletAddress
    | Burn
    | CallTo
    | FreezeBatch
    | TransferOwnership
    | ConfirmNewOwner
    | RenounceAdmin
    | ChangeMinterMetadataUri
    | TopUpTons

const MINTER_RESERVE = ton("1") // kept for storage fees
const INITIAL_SUPPLY = 10000000 * 1000000000 // 10,000,000 tokens with 9 decimals

// The initial mint bounced, so no tokens exist: allow it to be repeated.
// Only MintInitialSupply sends InternalTransferStep. A bounced admin order (lock, freeze or burn) changes nothing here.
fun onBouncedMessage(in: InMessageBounced) {
    in.bouncedBody.skipBouncedPrefix();
    if (in.bouncedBody.preloadUint(32) == reflect.serializationPrefixOf<InternalTransferStep>().0) {
        var storage = lazy MinterStorage.load();
        storage.totalSupply = 0;
        storage.isSupplyMinted = false;
        storage.save();
    }
}

// After renounce_admin both addresses are null, so this always fails.
fun assertSenderIs(senderAddress: address, expected: address?) {
    assert (expected != null) throw ERROR_NOT_OWNER;
    assert (senderAddress == expected) throw ERROR_NOT_OWNER;
}

fun onInternalMessage(in: InMessage) {
    val msg = lazy AllowedMessageToMinter.fromSlice(in.body);

    match (msg) {
        // Works once. Anyone may send it (normally the deployer): the amount and the recipient are fixed.
        MintInitialSupply => {
            var storage = lazy MinterStorage.load();
            assert (!storage.isSupplyMinted) throw ERROR_ALREADY_MINTED;
            assert (storage.supplyRecipient.getWorkchain() == MY_WORKCHAIN) throw ERROR_WRONG_WORKCHAIN;
            // Without enough TON the message could fail and not even bounce, and the supply would be lost.
            checkAmountIsEnoughToTransfer(contract.getOriginalBalance() - MINTER_RESERVE, 0, in.originalForwardFee);

            storage.isSupplyMinted = true;
            storage.totalSupply = INITIAL_SUPPLY;
            storage.save();

            reserveToncoinsOnBalance(MINTER_RESERVE, RESERVE_MODE_EXACT_AMOUNT);
            val deployMsg = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                dest: calcDeployedJettonWallet(storage.supplyRecipient, contract.getAddress(), storage.jettonWalletCode),
                value: 0,
                body: InternalTransferStep {
                    queryId: msg.queryId,
                    jettonAmount: INITIAL_SUPPLY,
                    transferInitiator: null,
                    sendExcessesTo: in.senderAddress,
                    forwardTonAmount: 0,
                    forwardPayload: beginCell().storeBool(false).endCell().beginParse(),
                }
            });
            deployMsg.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }

        BurnNotificationForMinter => {
            var storage = lazy MinterStorage.load();
            assert (in.senderAddress == calcAddressOfJettonWallet(msg.burnInitiator, contract.getAddress(), storage.jettonWalletCode)) throw ERROR_NOT_VALID_WALLET;
            storage.totalSupply -= msg.jettonAmount;
            storage.save();

            if (msg.sendExcessesTo != null) {
                val excessesMsg = createMessage({
                    bounce: BounceMode.NoBounce,
                    dest: msg.sendExcessesTo,
                    value: 0,
                    body: ReturnExcessesBack {
                        queryId: msg.queryId
                    }
                });
                excessesMsg.send(SEND_MODE_IGNORE_ERRORS | SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
            }
        }

        RequestWalletAddress => {
            val ownerAddress: Cell<address>? = msg.includeOwnerAddress
                ? msg.ownerAddress.toCell()
                : null;

            var walletAddress: address? = null;
            if (msg.ownerAddress.getWorkchain() == MY_WORKCHAIN) {
                val storage = lazy MinterStorage.load();
                walletAddress = calcAddressOfJettonWallet(msg.ownerAddress, contract.getAddress(), storage.jettonWalletCode);
            }

            val respondMsg = createMessage({
                bounce: BounceMode.NoBounce,
                dest: in.senderAddress,
                value: 0,
                body: ResponseWalletAddress {
                    queryId: msg.queryId,
                    jettonWalletAddress: walletAddress,
                    ownerAddress: ownerAddress,
                }
            });
            respondMsg.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }

        // Only the supply recipient's wallet can be burned from, never another holder's.
        Burn => {
            val storage = lazy MinterStorage.load();
            assertSenderIs(in.senderAddress, storage.adminAddress);
            checkAmountIsEnoughToBurn(in.valueCoins);

            val burnMsg = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                dest: calcAddressOfJettonWallet(storage.supplyRecipient, contract.getAddress(), storage.jettonWalletCode),
                value: 0,
                body: AskToBurn {
                    queryId: msg.queryId,
                    jettonAmount: msg.jettonAmount,
                    sendExcessesTo: in.senderAddress,
                    customPayload: null,
                }
            });
            burnMsg.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }

        // Lock or unlock.
        CallTo => {
            val storage = lazy MinterStorage.load();
            assertSenderIs(in.senderAddress, storage.adminAddress);

            // Not lazy: the whole order must be well formed before it is sent.
            val order = msg.order.load({
                throwIfOpcodeDoesNotMatch: ERROR_INVALID_OP
            });
            match (order) {
                LockWallet => checkAmountIsEnoughToRestrict(msg.tonAmount),
                UnlockWallet => checkAmountIsEnoughToRestrict(msg.tonAmount),
            }

            reserveToncoinsOnBalance(MINTER_RESERVE, RESERVE_MODE_EXACT_AMOUNT);
            val orderMsg = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                dest: calcAddressOfJettonWallet(msg.holderAddress, contract.getAddress(), storage.jettonWalletCode),
                value: msg.tonAmount,
                body: msg.order,
            });
            orderMsg.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }

        // One message per holder. If any entry is wrong or the TON is not enough, nothing is sent at all.
        FreezeBatch => {
            val storage = lazy MinterStorage.load();
            assertSenderIs(in.senderAddress, storage.adminAddress);
            checkAmountIsEnoughToRestrict(msg.tonPerWallet);

            reserveToncoinsOnBalance(MINTER_RESERVE, RESERVE_MODE_EXACT_AMOUNT);
            var entry = msg.freezes.findFirst();
            while (entry.isFound) {
                val terms = entry.loadValue();
                assert (terms.amount == 0 || terms.lockUntil > blockchain.now()) throw ERROR_INVALID_LOCK_TIME;

                val freezeMsg = createMessage({
                    bounce: BounceMode.Only256BitsOfBody,
                    dest: calcAddressOfJettonWallet(entry.getKey(), contract.getAddress(), storage.jettonWalletCode),
                    value: msg.tonPerWallet,
                    body: FreezeTokens {
                        queryId: msg.queryId,
                        terms: terms,
                    }
                });
                freezeMsg.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
                entry = msg.freezes.iterateNext(entry);
            }
        }

        // Step 1: the admin names a new owner. Nothing changes until that owner confirms.
        TransferOwnership => {
            var storage = lazy MinterStorage.load();
            assertSenderIs(in.senderAddress, storage.adminAddress);
            storage.nextAdminAddress = msg.newOwnerAddress;
            storage.save();
        }

        // Step 2: the new owner accepts and becomes the admin. The old admin loses all powers.
        ConfirmNewOwner => {
            var storage = lazy MinterStorage.load();
            assertSenderIs(in.senderAddress, storage.nextAdminAddress);
            storage.adminAddress = storage.nextAdminAddress;
            storage.nextAdminAddress = null;
            storage.save();
        }

        // PERMANENT. Erases the admin and any pending new owner: lock, freeze, burn, metadata
        // and ownership changes are off forever. Wallets still locked stay locked: unlock them first.
        // Freezes still end at their time.
        RenounceAdmin => {
            var storage = lazy MinterStorage.load();
            assertSenderIs(in.senderAddress, storage.adminAddress);
            storage.adminAddress = null;
            storage.nextAdminAddress = null;
            storage.save();
        }

        ChangeMinterMetadataUri => {
            var storage = lazy MinterStorage.load();
            assertSenderIs(in.senderAddress, storage.adminAddress);
            // An inline snake string becomes a normal string (in a ref).
            storage.metadataUri = msg.newMetadataUri.toCell() as unknown as string;
            storage.save();
        }

        TopUpTons => {
            // just accept TON
        }

        else => throw ERROR_WRONG_OP
    }
}

struct JettonDataReply {
    totalSupply: int
    mintable: bool
    adminAddress: address?
    jettonContent: Cell<OnchainMetadataReply>
    jettonWalletCode: cell
}

struct (0x00) OnchainMetadataReply {
    contentDict: map<uint256, cell>
}

// TEP-64 snake value: 0x00, then the text in the same cell or in the next one if it does not fit.
// string.prefixWith00 is not used: it always leaves the first cell empty, and some apps may not read that.
fun snakeValue(text: cell): cell {
    val data = text.beginParse();
    if (data.remainingBitsCount() > 1023 - 8) { // the first cell is full: put the text in the next cell
        return beginCell().storeUint(0, 8).storeRef(text).endCell();
    }
    return beginCell().storeUint(0, 8).storeSlice(data).endCell();
}

get fun get_jetton_data(): JettonDataReply {
    val storage = lazy MinterStorage.load();
    var metadata: OnchainMetadataReply = {
        contentDict: []
    };
    metadata.contentDict.set("uri".sha256(), snakeValue(storage.metadataUri as unknown as cell));
    metadata.contentDict.set("decimals".sha256(), beginCell().storeUint(0x0039, 16).endCell()); // "9"

    return {
        totalSupply: storage.totalSupply,
        mintable: !storage.isSupplyMinted,
        adminAddress: storage.adminAddress,
        jettonContent: metadata.toCell(),
        jettonWalletCode: storage.jettonWalletCode,
    }
}

get fun get_wallet_address(ownerAddress: address): address {
    val storage = lazy MinterStorage.load();
    return calcAddressOfJettonWallet(ownerAddress, contract.getAddress(), storage.jettonWalletCode);
}

get fun get_next_admin_address(): address? {
    val storage = lazy MinterStorage.load();
    return storage.nextAdminAddress;
}
