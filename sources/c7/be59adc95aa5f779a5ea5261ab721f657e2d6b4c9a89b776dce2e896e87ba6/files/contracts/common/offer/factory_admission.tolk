import "@gen/EscrowDeploymentFactory.code"
import "@contracts/escrow_deployment_factory/address"
import "@contracts/escrow_deployment_factory/constants"
import "@contracts/escrow_deployment_factory/enums"
import "@contracts/escrow_deployment_factory/messages"

struct EscrowInternalCall {
    sender: address
    body: slice
    fromFactory: bool = false
}

fun admitEscrowInternalCall(sender: address, body: slice): EscrowInternalCall {
    if (body.remainingBitsCount() < 32 || body.preloadUint(32) != FACTORY_ESCROW_CALL_OP) {
        return { sender, body };
    }
    val expectedFactory = escrowDeploymentFactoryInit(
        escrowDeploymentFactoryCompiledCode(),
    ).calculateAddress();
    assert (sender == expectedFactory) throw EscrowFactoryErrors.NotFactory;
    val forwarded = FactoryEscrowCall.fromSlice(body);
    assert (forwarded.origin.escrow == contract.getAddress()) throw EscrowFactoryErrors.WrongEscrow;

    // Exactly one unwrap: an inner envelope is not part of either escrow's message union.
    return {
        sender: forwarded.origin.caller,
        body: forwarded.body.beginParse(),
        fromFactory: true,
    };
}
