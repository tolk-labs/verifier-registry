import "@stdlib/gas-payments"
import "constants"
import "enums"
import "messages"
import "storage"

fun EscrowDeploymentFactoryStorage.deploymentMessage(
    self,
    request: DeployEscrowAndCall,
    caller: address,
): OutMessage {
    val escrow: AutoDeployAddress = {
        stateInit: {
            code: self.codes.mustGet(request.codeHash, EscrowFactoryErrors.CodeNotPublished),
            data: request.initialData,
        },
    };
    return createMessage({
        bounce: BounceMode.RichBounceOnlyRootCell,
        dest: escrow,
        // RAWRESERVE protects earlier funds; mode +128 sends the unreserved remainder.
        value: grams("0"),
        body: FactoryEscrowCall {
            queryId: request.queryId,
            origin: { caller, escrow: escrow.calculateAddress() },
            body: request.body,
        },
    });
}

fun EscrowDeploymentFactoryStorage.deploymentValue(
    self,
    request: DeployEscrowAndCall,
    caller: address,
): coins {
    val outgoing = self.deploymentMessage(request, caller);
    return request.escrowValue + calculateGasFee(BASECHAIN, ESCROW_FACTORY_CALL_GAS) +
        outgoing.estimateFeeWithoutSending(SEND_MODE_PAY_FEES_SEPARATELY);
}
