import "@stdlib/gas-payments"
import "common"

// One-time genesis: send the whole fixed supply to `supplyRecipient`. No other way to create tokens exists.
struct (0x53454b31) DistributeSupply {
    queryId: uint64
}

struct MinterStorage {
    totalSupply: coins
    supplyRecipient: address
    distributed: bool
    content: cell
    jettonWalletCode: cell
}

fun MinterStorage.load() { return MinterStorage.fromCell(contract.getData()) }
fun MinterStorage.save(self) { contract.setData(self.toCell()) }

// Genesis transfer bounced (wallet could not be created): allow retrying so the supply is never stuck.
fun onBouncedMessage(in: InMessageBounced) {
    in.bouncedBody.skipBouncedPrefix();
    val msg = lazy InternalTransferStep.fromSlice(in.bouncedBody);
    var storage = lazy MinterStorage.load();
    assert (msg.jettonAmount == storage.totalSupply) throw 0xFFFF;
    storage.distributed = false;
    storage.save();
}

fun onInternalMessage(in: InMessage) {
    val msg = lazy DistributeSupply.fromSlice(in.body);
    var storage = lazy MinterStorage.load();
    assert (!storage.distributed) throw 0xFFFF;
    // Only the recipient may trigger it, with enough TON: a stranger sending dust could otherwise make the
    // genesis transfer fail without a bounce and lock the whole supply forever.
    assert (in.senderAddress == storage.supplyRecipient) throw ERR_NOT_FROM_OWNER;
    assert (in.valueCoins >= ton("0.05")) throw ERR_NOT_ENOUGH_TON;
    storage.distributed = true;
    storage.save();

    val genesisMsg = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        dest: calcDeployedJettonWallet(storage.supplyRecipient, contract.getAddress(), storage.jettonWalletCode),
        value: 0,
        body: InternalTransferStep {
            queryId: msg.queryId,
            jettonAmount: storage.totalSupply,
            transferInitiator: null,
            sendExcessesTo: storage.supplyRecipient,
            forwardTonAmount: 0,
            forwardPayload: beginCell().storeUint(0, 1).endCell().beginParse(),
        }
    });
    genesisMsg.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
}

struct JettonDataReply {
    totalSupply: coins
    mintable: bool
    adminAddress: slice // addr_none (b{00}) like jetton-2.0 after drop_admin; indexers expect a slice, not null
    content: cell
    jettonWalletCode: cell
}

get fun get_jetton_data(): JettonDataReply {
    val storage = lazy MinterStorage.load();
    return {
        totalSupply: storage.totalSupply,
        mintable: false,
        adminAddress: beginCell().storeUint(0, 2).endCell().beginParse(),
        content: storage.content,
        jettonWalletCode: storage.jettonWalletCode,
    }
}

get fun get_wallet_address(ownerAddress: address): address {
    val storage = lazy MinterStorage.load();
    return calcDeployedJettonWallet(ownerAddress, contract.getAddress(), storage.jettonWalletCode).calculateAddress()
}
