import "shared/errors"
import "shared/helpers"
import "shared/messages"
import "shared/storage"

contract ProtocolFeeRelay {
    description: "Forwards rental protocol fees to the admin-configured wallet"
    storage: ProtocolFeeRelayStorage
    incomingMessages: ProtocolFeeRelayMessages
}

fun onInternalMessage(in: InMessage) {
    if (in.body.isEmpty()) {
        return;
    }
    assert (in.body.remainingBitsCount() >= 32) throw ProtocolErrors.UnknownMessage;
    var state = ProtocolFeeRelayStorage.fromCell(contract.getData());
    val msg = lazy ProtocolFeeRelayMessages.fromSlice(in.body);
    val priorBalance = max(0, contract.getOriginalBalance() - in.valueCoins) as coins;
    reserveGramsOnBalance(priorBalance, RESERVE_MODE_BOUNCE_ON_ACTION_FAIL);
    match (msg) {
        ForwardProtocolFee => {
            assert (msg.amount > 0) throw ProtocolErrors.InvalidTerms;
            requireBudget(in.valueCoins, msg.amount + protocolFeeRelayBudget());
            nativeCredit(state.recipient, msg.amount, "Protocol fees".literalSlice());
            refundSurplus(msg.refundTo);
        }
        SetProtocolFeeRecipient => {
            assert (in.senderAddress == state.admin) throw ProtocolErrors.Unauthorized;
            requireBudget(in.valueCoins, accountingBudget());
            val (workchain, hash) = msg.recipient.getWorkchainAndHash();
            assert (
                workchain == BASECHAIN && hash != 0 && msg.recipient != contract.getAddress()
            ) throw ProtocolErrors.InvalidIdentity;
            state.recipient = msg.recipient;
            contract.setData(state.toCell());
            refundSurplus(in.senderAddress);
        }
        else => {
            throw ProtocolErrors.UnknownMessage;
        }
    }
}

fun onBouncedMessage(_in: InMessageBounced) {}

get fun feeRelayInfo(): ProtocolFeeRelayStorage {
    return ProtocolFeeRelayStorage.fromCell(contract.getData());
}

get fun minimumValue(opcode: uint32): coins {
    return match (opcode) {
        0x52450001 => protocolFeeRelayBudget(),
        0x52450002 => accountingBudget(),
        else => throw ProtocolErrors.UnknownMessage,
    };
}
