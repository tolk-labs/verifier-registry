import "@stdlib/gas-payments"
import "constants"
import "deployment"
import "enums"
import "messages"
import "storage"

contract EscrowDeploymentFactory {
    author: "Gettran"
    version: "1.0.0"
    description: "Immutable deployment protocol with append-only escrow code catalog"
    storage: EscrowDeploymentFactoryStorage
    incomingMessages: EscrowFactoryMessage
}

fun onInternalMessage(in: InMessage) {
    // Empty messages only fund storage, including the initial infrastructure deposit.
    if (in.body.isEmpty()) {
        return;
    }
    val message = lazy EscrowFactoryMessage.fromSlice(in.body);
    match (message) {
        PublishEscrowCode => {
            publishEscrowCode(message, in.senderAddress, in.valueCoins);
            return;
        }
        DeployEscrowAndCall => {
            deployEscrow(message, in.senderAddress, in.valueCoins);
        }
        else => throw EscrowFactoryErrors.UnsupportedOperation,
    }
}

fun deployEscrow(request: DeployEscrowAndCall, caller: address, incomingValue: coins) {
    val storage = EscrowDeploymentFactoryStorage.load();
    val outgoing = storage.deploymentMessage(request, caller);
    val forwardingFee = outgoing.estimateFeeWithoutSending(SEND_MODE_PAY_FEES_SEPARATELY);
    // The getter's advance covers canonical requests. Arbitrary cell graphs can cost
    // more; never forward below the caller's requested escrow minimum in that case.
    // A credit-first message can pay overdue storage from its incoming value.
    val availableIncoming = min(incomingValue, contract.getOriginalBalance());
    val reserve = factoryRentReserve(incomingValue);
    val requiredGas = max(
        ESCROW_FACTORY_CALL_GAS,
        getGasConsumedAtTheMoment() + ESCROW_FACTORY_SEND_TAIL_GAS,
    );
    assert (
        availableIncoming >=
        request.escrowValue + forwardingFee + calculateGasFee(BASECHAIN, requiredGas) +
        max(0, reserve - max(0, contract.getOriginalBalance() - incomingValue))
    ) throw EscrowFactoryErrors.NotEnoughValue;

    reserveGramsOnBalance(reserve, RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL);
    // SAFETY: Exact RAWRESERVE protects prior funds; the gas/forwarding guard
    // guarantees the caller minimum before sending only the unreserved remainder.
    outgoing.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun onBouncedMessage(in: InMessageBounced) {
    val bounce = lazy RichBounceBody.fromSlice(in.bouncedBody);
    val original = BouncedFactoryEscrowCall.fromCell(bounce.originalBody);
    assert (in.senderAddress == original.origin.escrow) throw EscrowFactoryErrors.UnexpectedBounce;

    protectFactoryRent(in.valueCoins);
    val refund = createMessage({
        bounce: BounceMode.NoBounce,
        dest: original.origin.caller,
        value: grams("0"),
    });
    // SAFETY: The authenticated bounce origin selects its own refund recipient;
    // exact RAWRESERVE protects the pre-message infrastructure balance.
    refund.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun protectFactoryRent(incomingValue: coins) {
    // Gas, outbound forwarding and bounced-call refunds may consume only this
    // message's value. Earlier participants and the infrastructure reserve are protected.
    reserveGramsOnBalance(
        factoryRentReserve(incomingValue),
        RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL,
    );
}

fun factoryRentReserve(incomingValue: coins): coins {
    val (codeCells, codeBits, _) = contract.getCode().calculateSizeStrict(8192);
    val storage = EscrowDeploymentFactoryStorage.load();
    val dataCells = storage.catalogCells;
    val dataBits = storage.catalogBits;
    val year = calculateStorageFee(
        BASECHAIN,
        365 * 86400,
        codeBits + dataBits + 2048,
        codeCells + dataCells + 16,
    );
    // Each call restores accrued rent and retains one year of infrastructure storage.
    return max(
        year,
        max(0, contract.getOriginalBalance() - incomingValue + contract.getStoragePaidPayment()),
    );
}

// Publication has no code upgrade, deletion, withdrawal, pause or arbitrary-send path.
fun publishEscrowCode(request: PublishEscrowCode, sender: address, incomingValue: coins) {
    var storage = EscrowDeploymentFactoryStorage.load();
    assert (sender == storage.publisher) throw EscrowFactoryErrors.NotPublisher;
    val hash = request.code.hash();
    assert (!storage.codes.exists(hash)) throw EscrowFactoryErrors.CodeAlreadyPublished;
    val (cells, bits, _) = request.code.calculateSizeStrict(ESCROW_FACTORY_MAX_CODE_CELLS);
    // Adding the whole new code and dictionary margins is always a safe upper
    // bound. A bounded quiet recount removes duplicate subtrees when affordable.
    storage.catalogCells += cells + 4;
    storage.catalogBits += bits + 1024;
    storage.codeCount += 1;
    storage.codes.set(hash, request.code);
    val (uniqueCells, uniqueBits, _, recounted) = storage
        .toCell()
        .calculateSize(
            ESCROW_FACTORY_CATALOG_RECOUNT_CELLS,
        );
    if (recounted) {
        // These counters have fixed widths, so replacing their values does not
        // change the measured storage layout or introduce another reference.
        storage.catalogCells = uniqueCells!;
        storage.catalogBits = uniqueBits!;
    }
    assert (
        storage.catalogCells <= ESCROW_FACTORY_MAX_CATALOG_CELLS &&
        storage.catalogBits <= ESCROW_FACTORY_MAX_CATALOG_BITS
    ) throw EscrowFactoryErrors.CatalogFull;
    storage.save();
    val reserve = factoryRentReserve(incomingValue);
    val gas = max(
        ESCROW_FACTORY_PUBLISH_GAS,
        getGasConsumedAtTheMoment() + ESCROW_FACTORY_SEND_TAIL_GAS,
    );
    val refund = createMessage({ bounce: BounceMode.NoBounce, dest: sender, value: grams("0") });
    assert (
        min(incomingValue, contract.getOriginalBalance()) >=
        calculateGasFee(BASECHAIN, gas) +
        refund.estimateFeeWithoutSending(SEND_MODE_PAY_FEES_SEPARATELY) +
        max(0, reserve - max(0, contract.getOriginalBalance() - incomingValue))
    ) throw EscrowFactoryErrors.NotEnoughValue;
    reserveGramsOnBalance(reserve, RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL);
    // SAFETY: RAWRESERVE retains prior funds and the expanded catalog floor;
    // only this publisher message's unused funding is returned to its sender.
    refund.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

get fun published_code(hash: uint256): cell? {
    val entry = EscrowDeploymentFactoryStorage.load().codes.get(hash);
    return entry.isFound ? entry.loadValue() : null;
}

get fun catalog_info(): (address, int, int, int) {
    val storage = EscrowDeploymentFactoryStorage.load();
    return (storage.publisher, storage.codeCount, storage.catalogCells, storage.catalogBits);
}

get fun deployment_value(request: Cell<DeployEscrowAndCall>, caller: address): coins {
    return EscrowDeploymentFactoryStorage.load().deploymentValue(request.load(), caller) +
        max(0, factoryRentReserve(0) - contract.getOriginalBalance());
}
