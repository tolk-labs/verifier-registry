import "@contracts/common/comments/constants"
import "@contracts/common/comments/messages"
import "@contracts/common/gas/constants"

// Short comments fit with the opcode and TON header in the root cell. Inlining avoids
// an extra body cell and keeps settlement within its gas budget.
fun sendCoins(recipient: address, amount: coins, comment: slice) {
    val tonTransferMessage = createMessage({
        bounce: BounceMode.NoBounce,
        dest: recipient,
        value: amount,
        body: UnsafeBodyNoRef { forceInline: TextComment { text: comment } },
    });
    tonTransferMessage.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

// Call after all obligations have been queued. Return surplus above storage reserve
// to the reserve payer; an uneconomic change transfer must not undo settlement.
fun returnChange(recipient: address, storageReserve: coins = MIN_TONS_FOR_STORAGE) {
    reserveGramsOnBalance(
        storageReserve,
        RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_AT_MOST,
    );
    val changeMessage = createMessage({
        bounce: BounceMode.NoBounce,
        dest: recipient,
        value: grams("0"),
        body: UnsafeBodyNoRef { forceInline: TextComment { text: GAS_REFUND_COMMENT } },
    });
    // SAFETY: Storage and mandatory actions are protected. A dust change failure must not
    // undo completed settlement.
    changeMessage.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
}

fun refundTon(recipient: address, comment: slice) {
    val tonRefundMessage = createMessage({
        bounce: BounceMode.NoBounce,
        dest: recipient,
        value: grams("0"),
        body: UnsafeBodyNoRef { forceInline: TextComment { text: comment } },
    });
    tonRefundMessage.send(
        SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_IGNORE_ERRORS,
    );
}

@noinline
fun reserveCallerOriginalBalance(msgValue: coins) {
    reserveGramsOnBalance(
        max(0, contract.getOriginalBalance() - msgValue),
        RESERVE_MODE_EXACT_AMOUNT,
    );
}

// Must follow reserveCallerOriginalBalance and every required outgoing action.
@noinline
fun returnCallerChange(sponsor: address) {
    val change = createMessage({
        bounce: BounceMode.NoBounce,
        dest: sponsor,
        value: grams("0"),
        body: UnsafeBodyNoRef { forceInline: TextComment { text: GAS_REFUND_COMMENT } },
    });
    // SAFETY: the entire pre-message balance is reserved, including unrelated funds.
    change.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
}
