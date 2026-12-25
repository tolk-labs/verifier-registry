import "@stdlib/gas-payments"
import "const"
import "messages"

// Balance before the storage phase and the inbound value.
fun balanceBeforeTx(inValue: coins): coins {
    return (contract.getOriginalBalance() - inValue + contract.getStoragePaidPayment()) as coins;
}

fun sendGram(dest: address, value: coins, mode: int) {
    val out = createMessage({
        bounce: BounceMode.NoBounce,
        dest,
        value,
    });
    out.send(mode);
}

fun sendMessage<TBody>(dest: address, value: coins, body: TBody, mode: int) {
    val out = createMessage({
        bounce: BounceMode.NoBounce,
        dest,
        value,
        body,
    });
    out.send(mode);
}

@inline_ref
fun sendNft(nft: address, newOwner: address, responseDestination: address, queryId: uint64, mode: int) {
    val out = createMessage({
        bounce: BounceMode.NoBounce,
        dest: nft,
        value: 0,
        // SAFETY: header (384 bits) + body (636 bits) fit into 1023 bits
        body: UnsafeBodyNoRef { forceInline: NftTransferNoForward { queryId, newOwner, responseDestination } },
    });
    out.send(mode);
}

@inline_ref
fun sendJetton(
    wallet: address,
    value: coins,
    amount: coins,
    destination: address,
    responseDestination: address,
    queryId: uint64,
    mode: int,
) {
    val transfer = JettonTransfer { queryId, amount, destination, responseDestination };
    sendMessage(wallet, value, transfer, mode);
}

@inline_ref
fun sendExcesses(dest: address, queryId: uint64) {
    sendMessage(dest, 0, Excesses { queryId }, SEND_MODE_CARRY_ALL_OR_SKIP);
}

fun returnJetton(
    wallet: address,
    to: address,
    amount: coins,
    queryId: uint64,
    exitCode: int,
    preTx: coins,
) {
    reserveGramsOnBalance(preTx, RESERVE_MODE_AT_MOST);
    if (exitCode < 0 || exitCode > 0xFFFF) {
        exitCode = Err.InvalidMessage as int;
    }
    val giveBack = JettonTransfer<Cell<JettonRefund>> {
        queryId,
        amount,
        destination: to,
        responseDestination: to,
        forwardTonAmount: 1,
        forwardPayload: JettonRefund { exitCode: exitCode as uint16 }.toCell(),
    };
    sendMessage(wallet, 0, giveBack, SEND_MODE_CARRY_ALL_OR_SKIP);
}
