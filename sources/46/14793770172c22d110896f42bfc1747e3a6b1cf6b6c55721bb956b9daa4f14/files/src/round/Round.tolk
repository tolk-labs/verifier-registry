// Copyright (c) 2026 Lotton (lotton.io).
// Licensed under the Lotton Source-Available Audit License 1.0 (see LICENSE).

// Round: one per lottery round, at the address derived from (Factory, round id), immutable and
// ownerless. It sells the round's tickets for USDT, keeps the prize reserve in its own USDT wallet,
// determines the winning number from a drand beacon it verifies itself, and pays the prize to the
// holder of that number.
//
// Life: 0 AwaitingWallet -> 1 Open -> 2 AwaitingBeacon -> 3 Drawn -> 4 WinnerKnown.
//   - InitRound, only from the Factory in the Round's data, once, with valid terms
//     (isValidRound): the Round stores the terms and asks the USDT master for its own USDT wallet;
//   - the master's take_wallet_address (only from that master, only once) opens the sale;
//   - selling the last ticket fixes the drand round emitted DRAW_DELAY after it (state 2);
//   - Draw{signature} from anyone with quicknet's signature of that round decides the winning
//     number (state 3). If nobody brings one for FALLBACK_DELAY after the scheduled time, anyone may
//     arm the fallback and, at least FALLBACK_ARM_DELAY later, draw from TON's own randomness
//     instead; until then a valid Draw still decides. Whichever comes first is final;
//   - the receipt (TicketBatch) holding the winning number proves its owner (WinnerProof): the
//     Round records the winner (state 4) and pays the prize. Anyone may resend the prize transfer
//     (Payout), once per PAYOUT_RETRY_INTERVAL.
// After InitRound nothing the Factory, the owner, the treasury or the Vault sends changes a term or
// the state: there is no admin path, no pause, no cancel and no code change. The Vault is recognised
// only as the jetton sender of balance-assisted purchases (VaultBuyPayload).
//
// Purchases. Only a transfer_notification from the Round's own USDT wallet counts; any other
// notification is ignored. Before the wallet is known (state 0) a notification can only be refunded,
// through the wallet that sent it. A purchase is valid in state 1 when the amount is count x price,
// the count within its mode's limit, the numbers free and inside the round, the buyer basechain and
// the TON attached at least requiredPurchaseValue(count, mode). A valid one takes the numbers,
// deploys the TicketBatch receipt of purchase `purchaseSeq`, keeps the prize share in the Round's
// wallet and sends the rest to the Vault with RoundSalePayload, forwarding the Vault's sale budget.
// Finding and taking the numbers is capped at the purchase's gas budget (purchaseGasCap): a map
// whose work would cost more is abandoned, and the purchase refused (REJECT_TOO_COSTLY), so a
// purchase never runs out of gas nor spends more than requiredPurchaseValue() pays for.
// Anything else is refunded whole (to the Vault with VaultBuyRejectedPayload for a balance-assisted
// one) from the TON attached to it; with too little TON for that, nothing is sent and nothing
// changes (the USDT stays unbooked). Kept as they are too, with no one to refund or no way to:
// USDT the Vault sends without a VaultBuyPayload, and a notification whose jetton sender is null or
// outside the basechain. A notification handler never throws: the payload is parsed inside `try`,
// and the ticket map refuses without throwing.
//
// TON. A handler never spends the Round's own TON: before it sends anything it reserves what the
// Round held before the message (plus a purchase's storage share), so only the incoming value, less
// gas, can leave. Sends after a decision carry +16; returning a caller's change ignores errors
// instead, so that it can never undo the decision it follows.
import "@stdlib/exotic-cells"
import "@src/common/addresses"
import "@src/common/errors"
import "@src/common/fees"
import "@src/common/math"
import "@src/common/messages"
import "@src/common/params"
import "@src/drand/drand"
import "bitmap"

contract Round {
    author: "lotton"
    version: "1.0.0"
    description: "Lotton round: ticket sales in USDT, prize reserve, drand draw and payout"
    storage: RoundData<RoundState>
    incomingMessages: RoundMessage
}

type RoundMessage =
    | JettonTransferNotification
    | TakeWalletAddress
    | InitRound
    | Draw
    | FallbackArm
    | FallbackDraw
    | WinnerProof
    | Payout
    | TopUp
    | JettonExcesses

/// Forward payloads the Round acts on: by ref in a transfer_notification from its USDT wallet.
type RoundPayload = BuyPayload | VaultBuyPayload

// The Round's states (get_round().state).
const AWAITING_WALLET = 0
const OPEN = 1
const AWAITING_BEACON = 2
const DRAWN = 3
const WINNER_KNOWN = 4

/// FallbackDraw needs at least this many seconds after FallbackArm: the number comes from the
/// randomness of a later block than the one that armed it.
const FALLBACK_ARM_DELAY = 60

// ---------------------------------------------------------------------------------------------
// Storage
// ---------------------------------------------------------------------------------------------

/// The Round's state; null until InitRound.
struct RoundState {
    state: uint3
    sold: uint32
    /// Purchases accepted so far: the sequence number of the next receipt.
    purchaseSeq: uint32
    /// Learnt from the USDT master's take_wallet_address; null until then.
    usdtWallet: address?
    terms: Cell<RoundTerms>
    /// The ticket map's root (src/round/bitmap.tolk).
    tickets: cell
    draw: Cell<DrawState>
}

/// The terms fixed by InitRound.
struct RoundTerms {
    prize: coins
    ticketPrice: coins
    ticketCount: uint32
    version: uint16
    vault: address
    usdtMaster: address
    batchCode: cell
}

/// The draw and the payout; zeros until the round sells out.
struct DrawState {
    /// The drand round fixed at sell-out, and when drand emits it.
    drandRound: uint64
    drawAt: uint32
    /// When FallbackArm ran (0: not armed), and the randomness of the block it ran in.
    armedAt: uint32
    armSeed: uint256
    winningNumber: uint32
    winner: address?
    /// The receipt that proved the winner.
    winnerSeq: uint32
    /// When the prize was last sent (0: never).
    payoutAt: uint32
}

fun loadRound(): RoundData<RoundState> {
    return RoundData<RoundState>.fromCell(contract.getData());
}

fun saveRound(factory: address, roundId: int, state: RoundState) {
    val data: RoundData<RoundState> = {
        factory,
        roundId,
        state,
    };
    contract.setData(data.toCell());
}

fun RoundState.ticketMap(self, terms: RoundTerms): TicketMap {
    return { ticketCount: terms.ticketCount, root: self.tickets };
}

// ---------------------------------------------------------------------------------------------
// TON, sends and events
// ---------------------------------------------------------------------------------------------

/// Reserves what the Round held before this message, plus `keep` of it, so that what this
/// transaction sends comes from the incoming value only. Call once, before the first send.
fun keepOwnBalance(inValue: coins, keep: coins) {
    reserveGramsOnBalance(contract.getOriginalBalance() - inValue + keep, RESERVE_MODE_AT_MOST);
}

/// Sends `to` everything above the reserve (keepOwnBalance must have run). Ignores errors: change
/// that cannot be returned stays with the Round, and never undoes what the handler decided.
fun returnExcess(to: address) {
    val excess = createMessage({
        bounce: BounceMode.NoBounce,
        value: 0,
        dest: to,
        body: JettonExcesses { queryId: 0 },
    });
    // SAFETY: CARRY_ALL_BALANCE after keepOwnBalance() reserved the Round's own TON
    excess.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
}

fun emitEvent<T>(body: T) {
    val event = createExternalLogMessage({ dest: createAddressNone(), body });
    event.send(SEND_MODE_REGULAR | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

/// Sends `amount` USDT from the Round's USDT wallet `wallet` to `to`, with `forwardTon` and
/// `payload` by ref (none if null), the wallet's excess to `excessTo`, and everything above the
/// reserve as value (keepOwnBalance must have run).
fun sendUsdt(
    wallet: address,
    amount: coins,
    to: address,
    excessTo: address,
    forwardTon: coins,
    payload: cell?,
) {
    val forwardPayload = (payload == null)
        ? beginCell().storeBool(false).toSlice()
        : beginCell().storeBool(true).storeRef(payload).toSlice();
    val transfer = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        value: 0,
        dest: wallet,
        body: JettonTransfer {
            queryId: 0,
            amount,
            destination: to,
            responseDestination: excessTo,
            customPayload: null,
            forwardTonAmount: forwardTon,
            forwardPayload,
        },
    });
    // SAFETY: CARRY_ALL_BALANCE after keepOwnBalance() reserved the Round's own TON
    transfer.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

// ---------------------------------------------------------------------------------------------
// Handlers
// ---------------------------------------------------------------------------------------------

fun onInternalMessage(in: InMessage) {
    val msg = lazy RoundMessage.fromSlice(in.body);
    match (msg) {
        JettonTransferNotification => {
            onTransferNotification(in.senderAddress, in.valueCoins, msg);
        }
        TakeWalletAddress => {
            onTakeWalletAddress(in.senderAddress, msg);
        }
        InitRound => {
            onInitRound(in.senderAddress, in.valueCoins, msg);
        }
        Draw => {
            onDraw(in.senderAddress, in.valueCoins, msg);
        }
        FallbackArm => {
            onFallbackArm(in.senderAddress, in.valueCoins);
        }
        FallbackDraw => {
            onFallbackDraw(in.senderAddress, in.valueCoins);
        }
        WinnerProof => {
            onWinnerProof(in.senderAddress, in.valueCoins, msg);
        }
        Payout => {
            onPayout(in.senderAddress, in.valueCoins);
        }
        TopUp => {
            // TON for the storage reserve
        }
        JettonExcesses => {
            // TON a jetton wallet returned: storage reserve too
        }
        else => {
            // plain TON or a text comment tops the storage reserve up
            assert (
                in.body.isEmpty() ||
                (in.body.remainingBitsCount() >= 32 && in.body.preloadUint(32) == 0)
            ) throw ERR_ROUND_UNKNOWN_MESSAGE;
        }
    }
}

/// Factory -> Round, once: the terms, then the Round asks the USDT master for its own USDT wallet.
/// Refused only with less TON than that needs (roundInitCoreValue()); what the TON brings beyond it
/// stays as the Round's storage reserve, however little: a Round that refused its InitRound for its
/// reserve would be a round the Vault knows, and routes balance-assisted purchases to, that never
/// opens.
fun onInitRound(sender: address, value: coins, msg: InitRound) {
    val data = loadRound();
    assert (sender == data.factory) throw ERR_ROUND_NOT_FACTORY;
    assert (data.state == null) throw ERR_ROUND_INITIALIZED;
    assert (
        isValidRound(msg.prize, msg.ticketPrice, msg.ticketCount)
    ) throw ERR_ROUND_INVALID_TERMS;
    assert (value >= roundInitCoreValue()) throw ERR_ROUND_LOW_VALUE;
    val terms: RoundTerms = {
        prize: msg.prize,
        ticketPrice: msg.ticketPrice,
        ticketCount: msg.ticketCount,
        version: msg.version,
        vault: msg.vault,
        usdtMaster: msg.usdtMaster,
        batchCode: msg.batchCode,
    };
    val draw: DrawState = {
        drandRound: 0,
        drawAt: 0,
        armedAt: 0,
        armSeed: 0,
        winningNumber: 0,
        winner: null,
        winnerSeq: 0,
        payoutAt: 0,
    };
    saveRound(
        data.factory,
        data.roundId,
        {
            state: AWAITING_WALLET,
            sold: 0,
            purchaseSeq: 0,
            usdtWallet: null,
            terms: terms.toCell(),
            tickets: TicketMap.create(msg.ticketCount).root,
            draw: draw.toCell(),
        },
    );
    val ask = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        value: walletDiscoveryValue(),
        dest: msg.usdtMaster,
        body: ProvideWalletAddress {
            queryId: 0,
            ownerAddress: contract.getAddress(),
            includeAddress: false,
        },
    });
    ask.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

/// USDT master -> Round: the Round's USDT wallet, learnt once; the sale opens. Anything else (another
/// sender, a second answer, no address) is ignored.
fun onTakeWalletAddress(sender: address, msg: TakeWalletAddress) {
    val data = loadRound();
    if (data.state == null) {
        return;
    }
    var state = data.state!;
    if ((state.state != AWAITING_WALLET) || (msg.walletAddress == null)) {
        return;
    }
    if (sender != state.terms.load().usdtMaster) {
        return;
    }
    state.usdtWallet = msg.walletAddress;
    state.state = OPEN;
    saveRound(data.factory, data.roundId, state);
}

/// The payload a notification carries for the Round, or null if it carries none the Round knows.
/// Payloads travel by ref. Never throws, whatever the sender built (an exotic cell included).
fun parsePayload(forwardPayload: slice): RoundPayload? {
    try {
        var s = forwardPayload;
        if (!s.loadBool()) {
            return null;
        }
        return RoundPayload.fromCell(s.loadRef());
    } catch {
        return null;
    }
}

/// The numbers of an explicit list that passed Selection.hasValidCount: at most MAX_EXPLICIT, in at
/// most EXPLICIT_MAX_CELLS ordinary cells of whole uint32 values, each but the last with one ref (so
/// read here directly, without the checks NumberListReader makes, and without throwing).
fun explicitNumbers(list: cell): array<int> {
    var numbers: array<int> = [];
    var s = list.beginParse();
    var more = true;
    while (more) {
        while (s.remainingBitsCount() >= TICKET_NUMBER_BITS) {
            numbers.push(s.loadUint(TICKET_NUMBER_BITS));
        }
        more = s.remainingRefsCount() != 0;
        if (more) {
            s = s.preloadRef().beginParse();
        }
    }
    return numbers;
}

/// What a purchase asks for, from either payload.
struct PurchaseOrder {
    buyer: address
    externalBase: coins
    internalPartner: coins
    internalCashback: coins
    selection: Selection
    referrer: address?
}

/// A jetton transfer_notification. Only one from the Round's own USDT wallet means USDT was credited
/// to the Round; any other is ignored, except in state 0, before the wallet is known, when a
/// notification can only be refunded, through the wallet that sent it. Never throws.
fun onTransferNotification(sender: address, value: coins, msg: JettonTransferNotification) {
    val data = loadRound();
    if (data.state == null) {
        return;
    }
    var state = data.state!;
    if (state.state != AWAITING_WALLET) {
        if (sender != state.usdtWallet!) {
            return;
        }
    }
    // the wallet the USDT is in: the Round's own, or, before the Round knows it, the sender
    val wallet = sender;
    val terms = state.terms.load();
    val paid = msg.amount;
    val from = msg.sender;
    if (from == null) {
        // no one to refund
        return;
    }
    val payload = parsePayload(msg.forwardPayload);
    var order: PurchaseOrder;
    var reason = 0;
    if (from == terms.vault) {
        // the Vault sends only VaultBuyPayload; anything else from it is kept as it is: refunding
        // the Vault without one would come back as a refund from it
        if (payload !is VaultBuyPayload) {
            return;
        }
        order = {
            buyer: payload.buyer,
            externalBase: payload.externalBase,
            internalPartner: payload.internalPartner,
            internalCashback: payload.internalCashback,
            selection: payload.selection,
            referrer: payload.referrer,
        };
        if (payload.externalBase > paid) {
            reason = REJECT_MALFORMED;
        }
    } else {
        // a buyer's own USDT can only be refunded to a basechain address (the USDT wallet sends
        // nowhere else)
        if (from.getWorkchain() != BASECHAIN) {
            return;
        }
        if (payload !is BuyPayload) {
            refund(wallet, value, from, paid, REJECT_MALFORMED);
            return;
        }
        order = {
            buyer: from,
            externalBase: paid,
            internalPartner: 0,
            internalCashback: 0,
            selection: payload.selection,
            referrer: payload.referrer,
        };
    }
    val count = order.selection.ticketCount();
    val mode = order.selection.mode();
    if (reason != 0) {
        // set above
    } else if (order.buyer.getWorkchain() != BASECHAIN) {
        reason = REJECT_NOT_BASECHAIN;
    } else if (state.state != OPEN) {
        reason = REJECT_NOT_OPEN;
    } else if (!order.selection.hasValidCount()) {
        reason = REJECT_BAD_COUNT;
    } else if (paid != count * terms.ticketPrice) {
        reason = REJECT_WRONG_AMOUNT;
    } else if (value < requiredPurchaseValue(count, mode)) {
        reason = REJECT_LOW_TON;
    }
    if (reason == 0) {
        // the numbers: taken all or none, and abandoned at the gas cap (by construction a purchase
        // never runs out of gas nor spends more than its budget)
        var map = state.ticketMap(terms);
        map.gasCap = purchaseGasCap(count, mode);
        var numbers: array<int>? = null;
        match (order.selection) {
            Explicit => {
                val list = explicitNumbers(order.selection.numbers);
                if (map.takeExplicit(list)) {
                    numbers = list;
                }
            }
            Range => {
                if (map.takeRange(order.selection.from, count)) {
                    var list: array<int> = [];
                    var number = order.selection.from;
                    repeat (count) {
                        list.push(number);
                        number += 1;
                    }
                    numbers = list;
                }
            }
            AnyFree => {
                numbers = map.takeAnyFree(count, order.selection.seed, state.sold);
            }
        }
        if (numbers != null) {
            state.tickets = map.root;
            accept(
                data.factory,
                data.roundId,
                mutate state,
                terms,
                wallet,
                value,
                order,
                paid,
                numbers!,
            );
            return;
        }
        reason = mapAbandoned ? REJECT_TOO_COSTLY : REJECT_NUMBERS_TAKEN;
    }
    if (from == terms.vault) {
        returnToVault(
            wallet,
            value,
            terms,
            data.roundId,
            order,
            paid,
            reason,
        );
    } else {
        refund(wallet, value, from, paid, reason);
    }
}

/// The gas a purchase of `count` tickets in selection `mode` may have consumed when its map work
/// checks (TicketMap.gasCap): its budget, roundPurchaseGas(), less what the handler spends after the
/// map's last check, roundPurchaseTailGas(), and never more than the basechain's gas limit allows
/// for that tail. So an accepted purchase stays within its budget and an abandoned one has the gas
/// for its refund.
fun purchaseGasCap(count: int, mode: int): int {
    val tail = roundPurchaseTailGas(count, mode);
    val limit = basechainGasLimit();
    val cap = roundPurchaseGas(count, mode) - tail;
    return (limit > 0) ? min(cap, limit - tail) : cap;
}

/// The basechain's gas limit per transaction (config param 21: gas_prices or gas_prices_ext, behind
/// gas_flat_pfx or not), or 0 if it cannot be read (purchaseGasCap then keeps to the budget, which
/// is below today's limit). Never throws.
fun basechainGasLimit(): int {
    try {
        var s = blockchain.configParam(21)!.beginParse();
        var tag = s.loadUint(8);
        if (tag == 0xd1) {
            // flat_gas_limit and flat_gas_price, then the prices
            s.skipBits(128);
            tag = s.loadUint(8);
        }
        if ((tag != 0xdd) & (tag != 0xde)) {
            return 0;
        }
        // gas_price, then gas_limit
        s.skipBits(64);
        return s.loadUint(64);
    } catch {
        return 0;
    }
}

/// Gives `amount` USDT back to `to` with the TON the notification brought, if it brought enough
/// for that, and emits PurchaseRejected; otherwise sends nothing.
fun refund(wallet: address, value: coins, to: address, amount: coins, reason: int) {
    if (value < roundRefundValue()) {
        return;
    }
    keepOwnBalance(value, 0);
    emitEvent(PurchaseRejected {
        buyer: to,
        reason,
    });
    sendUsdt(
        wallet,
        amount,
        to,
        to,
        0,
        null,
    );
}

/// Returns a balance-assisted purchase the Round refused to the Vault, which gives the balance
/// part back to the buyer's account and the rest to the buyer: everything that came, forwarding for the
/// Vault's handling vaultReturnForwardValue(), 1.5 x what the Vault needs at this transaction's prices
/// or, when the purchase's TON does not afford that margin, all it brought beyond the
/// refund's own need. With too little TON even for the return without a margin
/// (roundVaultReturnValue()), sends nothing: the margin never raises that threshold.
fun returnToVault(
    wallet: address,
    value: coins,
    terms: RoundTerms,
    roundId: int,
    order: PurchaseOrder,
    amount: coins,
    reason: int,
) {
    if (value < roundVaultReturnValue()) {
        return;
    }
    keepOwnBalance(value, 0);
    emitEvent(PurchaseRejected {
        buyer: order.buyer,
        reason,
    });
    val returned: VaultBuyRejectedPayload = {
        roundId,
        version: terms.version,
        buyer: order.buyer,
        externalBase: order.externalBase,
        internalPartner: order.internalPartner,
        internalCashback: order.internalCashback,
    };
    sendUsdt(
        wallet,
        amount,
        terms.vault,
        order.buyer,
        min(vaultReturnForwardValue(), value - roundRefundValue()),
        returned.toCell(),
    );
}

/// A valid purchase whose numbers are taken: books it, deploys its receipt, keeps the prize share
/// in the Round's wallet and sends the rest to the Vault; on the last ticket, fixes the draw.
fun accept(
    factory: address,
    roundId: int,
    mutate state: RoundState,
    terms: RoundTerms,
    wallet: address,
    value: coins,
    order: PurchaseOrder,
    paid: coins,
    numbers: array<int>,
) {
    val count = numbers.size();
    val seq = state.purchaseSeq;
    val share = prizeShare(terms.ticketPrice, state.sold, count);
    state.sold += count;
    state.purchaseSeq += 1;
    val soldOut = state.sold == terms.ticketCount;
    var drandRound = 0;
    var drawAt = 0;
    if (soldOut) {
        state.state = AWAITING_BEACON;
        var draw = state.draw.load();
        drandRound = drandRoundAt(blockchain.now() + DRAW_DELAY);
        drawAt = drandTimeOf(drandRound);
        draw.drandRound = drandRound;
        draw.drawAt = drawAt;
        state.draw = draw.toCell();
    }
    saveRound(factory, roundId, state);

    val list = buildNumberList(numbers);
    // the purchase's share of the Round's storage stays with it
    keepOwnBalance(value, roundStorageReservePerPurchase());
    val me = contract.getAddress();
    val receipt = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        value: batchDeployValue(),
        dest: { workchain: BASECHAIN, stateInit: ticketBatchInit(me, seq, terms.batchCode) },
        body: InitBatch {
            owner: order.buyer,
            numbers: list,
        },
    });
    receipt.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
    emitEvent(PurchaseAccepted {
        seq,
        buyer: order.buyer,
        count,
        numbers: list,
        paid,
        externalBase: order.externalBase,
        prizeReserve: prizeReserveAt(terms.ticketPrice, state.sold),
        sold: state.sold,
    });
    if (soldOut) {
        emitEvent(SoldOut { drandRound, drawAt });
    }
    val sale: RoundSalePayload = {
        roundId,
        version: terms.version,
        buyer: order.buyer,
        externalBase: order.externalBase,
        referrer: order.referrer,
    };
    sendUsdt(
        wallet,
        paid - share,
        terms.vault,
        order.buyer,
        vaultSaleValue() + accountPurchaseValue(),
        sale.toCell(),
    );
}

/// Anyone -> Round: quicknet's signature of the drand round fixed at sell-out decides the winning
/// number. Refused (by throwing, so the caller's TON bounces) in any state but 2, with too little
/// TON for the verification, or with a signature that is not that round's.
fun onDraw(sender: address, value: coins, msg: Draw) {
    val data = loadRound();
    assert (data.state != null) throw ERR_ROUND_NOT_AWAITING_BEACON;
    var state = data.state!;
    assert (state.state == AWAITING_BEACON) throw ERR_ROUND_NOT_AWAITING_BEACON;
    // before the verification, whose running out of gas could not be caught
    assert (value >= drawValue()) throw ERR_ROUND_LOW_VALUE;
    // an exotic cell is no signature, and is not opened
    val (signature, isExotic) = (msg.signature as cell).beginParseSpecial();
    assert (!isExotic) throw ERR_ROUND_BAD_SIGNATURE;
    var draw = state.draw.load();
    assert (verifyQuicknet(draw.drandRound, signature)) throw ERR_ROUND_BAD_SIGNATURE;
    draw.winningNumber = winningNumber(signature, state.terms.load().ticketCount);
    decide(
        data.factory,
        data.roundId,
        mutate state,
        draw,
        value,
        sender,
        DRAW_SOURCE_DRAND,
    );
}

/// Records the winning number of `draw` (state 3), emits Drawn and returns the caller's change.
fun decide(
    factory: address,
    roundId: int,
    mutate state: RoundState,
    draw: DrawState,
    value: coins,
    caller: address,
    source: int,
) {
    state.state = DRAWN;
    state.draw = draw.toCell();
    saveRound(factory, roundId, state);
    keepOwnBalance(value, 0);
    emitEvent(Drawn {
        number: draw.winningNumber,
        source,
    });
    returnExcess(caller);
}

/// Anyone -> Round, FALLBACK_DELAY after the scheduled drand time with no drand draw: arms the
/// fallback draw, recording when and the randomness of this block. Once.
fun onFallbackArm(sender: address, value: coins) {
    val data = loadRound();
    assert (data.state != null) throw ERR_ROUND_NOT_AWAITING_BEACON;
    var state = data.state!;
    assert (state.state == AWAITING_BEACON) throw ERR_ROUND_NOT_AWAITING_BEACON;
    var draw = state.draw.load();
    assert (blockchain.now() >= draw.drawAt + FALLBACK_DELAY) throw ERR_ROUND_FALLBACK_EARLY;
    assert (draw.armedAt == 0) throw ERR_ROUND_FALLBACK_ARMED;
    assert (value >= roundCommandValue()) throw ERR_ROUND_LOW_VALUE;
    random.initialize();
    draw.armSeed = random.uint256();
    draw.armedAt = blockchain.now();
    state.draw = draw.toCell();
    saveRound(data.factory, data.roundId, state);
    keepOwnBalance(value, 0);
    returnExcess(sender);
}

/// Anyone -> Round, FALLBACK_ARM_DELAY after FallbackArm, while no drand draw has decided: the
/// winning number from TON's randomness, that of this block mixed with this transaction's logical
/// time and the arming block's (weaker than drand: validators can influence TON randomness).
fun onFallbackDraw(sender: address, value: coins) {
    val data = loadRound();
    assert (data.state != null) throw ERR_ROUND_NOT_AWAITING_BEACON;
    var state = data.state!;
    assert (state.state == AWAITING_BEACON) throw ERR_ROUND_NOT_AWAITING_BEACON;
    var draw = state.draw.load();
    assert (draw.armedAt != 0) throw ERR_ROUND_FALLBACK_NOT_ARMED;
    assert (blockchain.now() >= draw.armedAt + FALLBACK_ARM_DELAY) throw ERR_ROUND_FALLBACK_EARLY;
    // before the number is drawn: its gas does not depend on the number
    assert (value >= roundCommandValue()) throw ERR_ROUND_LOW_VALUE;
    random.initialize();
    random.initializeBy(draw.armSeed);
    draw.winningNumber = random.uint256() % state.terms.load().ticketCount + 1;
    decide(
        data.factory,
        data.roundId,
        mutate state,
        draw,
        value,
        sender,
        DRAW_SOURCE_FALLBACK,
    );
}

/// TicketBatch -> Round: receipt `seq` holds the winning number and names its owner. Records the
/// winner (state 4) and pays the prize. Refused (by throwing; the proof bounces to the receipt) from
/// anything but receipt `seq` of this Round, in any state but 3, for another number, or with less
/// TON than the payout needs (a genuine claim brings it: claimWinValue()).
fun onWinnerProof(sender: address, value: coins, msg: WinnerProof) {
    val data = loadRound();
    assert (data.state != null) throw ERR_ROUND_NOT_DRAWN;
    var state = data.state!;
    assert (state.state == DRAWN) throw ERR_ROUND_NOT_DRAWN;
    val terms = state.terms.load();
    assert (
        sender == ticketBatchAddress(contract.getAddress(), msg.seq, terms.batchCode)
    ) throw ERR_ROUND_NOT_BATCH;
    var draw = state.draw.load();
    assert (msg.number == draw.winningNumber) throw ERR_ROUND_NOT_WINNING_NUMBER;
    assert (value >= winnerProofValue()) throw ERR_ROUND_LOW_VALUE;
    draw.winner = msg.owner;
    draw.winnerSeq = msg.seq;
    draw.payoutAt = blockchain.now();
    state.state = WINNER_KNOWN;
    state.draw = draw.toCell();
    saveRound(data.factory, data.roundId, state);
    keepOwnBalance(value, 0);
    emitEvent(WinnerSet {
        seq: msg.seq,
        owner: msg.owner,
    });
    payPrize(state.usdtWallet!, terms.prize, msg.owner, msg.owner);
}

/// Sends the prize to the winner, the wallet's excess to `excessTo` (keepOwnBalance must have run).
/// While the Round's wallet holds just the prize, a transfer after one that arrived finds nothing to send
/// USDT that reached the wallet beyond the prize can be paid out again by a later Payout.
fun payPrize(wallet: address, prize: coins, winner: address, excessTo: address) {
    emitEvent(PayoutSent {
        owner: winner,
        amount: prize,
    });
    sendUsdt(
        wallet,
        prize,
        winner,
        excessTo,
        0,
        null,
    );
}

/// Anyone -> Round, once the winner is known and PAYOUT_RETRY_INTERVAL after the last payout: sends
/// the prize transfer again, with the caller's TON (the Round cannot see whether a
/// jetton transfer arrived).
fun onPayout(sender: address, value: coins) {
    val data = loadRound();
    assert (data.state != null) throw ERR_ROUND_NO_WINNER;
    var state = data.state!;
    assert (state.state == WINNER_KNOWN) throw ERR_ROUND_NO_WINNER;
    var draw = state.draw.load();
    assert (blockchain.now() >= draw.payoutAt + PAYOUT_RETRY_INTERVAL) throw ERR_ROUND_PAYOUT_EARLY;
    assert (value >= payoutRetryValue()) throw ERR_ROUND_LOW_VALUE;
    draw.payoutAt = blockchain.now();
    state.draw = draw.toCell();
    saveRound(data.factory, data.roundId, state);
    keepOwnBalance(value, 0);
    payPrize(state.usdtWallet!, state.terms.load().prize, draw.winner!, sender);
}

/// A message the Round sent came back: its TON stays as storage reserve, nothing else changes. (A
/// refund or payout its wallet refused leaves the USDT in the wallet; a refused provide_wallet_address
/// leaves the round in state 0, where every purchase is refunded.)
fun onBouncedMessage(in: InMessageBounced) {}

// ---------------------------------------------------------------------------------------------
// Getters
// ---------------------------------------------------------------------------------------------

struct RoundInfo {
    roundId: uint32
    version: uint16
    /// 0 AwaitingWallet, 1 Open, 2 AwaitingBeacon, 3 Drawn, 4 WinnerKnown (also 0 before InitRound,
    /// with ticketCount 0)
    state: uint3
    prize: coins
    ticketPrice: coins
    ticketCount: uint32
    sold: uint32
    /// Calculated cumulative prize share for tickets sold so far (accounting value; check the
    /// Round's USDT jetton wallet directly for its live token balance).
    prizeReserve: coins
    purchaseSeq: uint32
    drandRound: uint64
    drawAt: uint32
    winningNumber: uint32
    winner: address?
    usdtWallet: address?
}

get fun get_round(): RoundInfo {
    val data = loadRound();
    if (data.state == null) {
        return {
            roundId: data.roundId,
            version: 0,
            state: AWAITING_WALLET,
            prize: 0,
            ticketPrice: 0,
            ticketCount: 0,
            sold: 0,
            prizeReserve: 0,
            purchaseSeq: 0,
            drandRound: 0,
            drawAt: 0,
            winningNumber: 0,
            winner: null,
            usdtWallet: null,
        };
    }
    val state = data.state!;
    val terms = state.terms.load();
    val draw = state.draw.load();
    return {
        roundId: data.roundId,
        version: terms.version,
        state: state.state,
        prize: terms.prize,
        ticketPrice: terms.ticketPrice,
        ticketCount: terms.ticketCount,
        sold: state.sold,
        prizeReserve: prizeReserveAt(terms.ticketPrice, state.sold),
        purchaseSeq: state.purchaseSeq,
        drandRound: draw.drandRound,
        drawAt: draw.drawAt,
        winningNumber: draw.winningNumber,
        winner: draw.winner,
        usdtWallet: state.usdtWallet,
    };
}

struct RoundDrawInfo {
    factory: address
    vault: address?
    /// The receipt code; receipt `seq` is at ticketBatchAddress(round, seq, code).
    batchCode: cell?
    /// From when FallbackArm is allowed (0 before sell-out).
    fallbackFrom: uint32
    /// When FallbackArm ran (0: not armed); FallbackDraw is allowed FALLBACK_ARM_DELAY later.
    armedAt: uint32
    /// The receipt that proved the winner.
    winnerSeq: uint32
    /// When the prize was last sent (0: never); Payout is allowed PAYOUT_RETRY_INTERVAL later.
    payoutAt: uint32
}

/// What the client needs beyond get_round to drive the draw, the fallback and the payout.
get fun get_draw(): RoundDrawInfo {
    val data = loadRound();
    if (data.state == null) {
        return {
            factory: data.factory,
            vault: null,
            batchCode: null,
            fallbackFrom: 0,
            armedAt: 0,
            winnerSeq: 0,
            payoutAt: 0,
        };
    }
    val state = data.state!;
    val terms = state.terms.load();
    val draw = state.draw.load();
    return {
        factory: data.factory,
        vault: terms.vault,
        batchCode: terms.batchCode,
        fallbackFrom: (draw.drawAt == 0) ? 0 : draw.drawAt + FALLBACK_DELAY,
        armedAt: draw.armedAt,
        winnerSeq: draw.winnerSeq,
        payoutAt: draw.payoutAt,
    };
}

/// Whether ticket `number` is taken; a number outside 1..ticketCount reads as taken.
get fun is_taken(number: int): bool {
    val data = loadRound();
    if (data.state == null) {
        return true;
    }
    val state = data.state!;
    return state.ticketMap(state.terms.load()).isTaken(number);
}

/// Chunk `index` of the ticket map, numbers index * 256 + 1 .. index * 256 + 256 as a uint256: number
/// index * 256 + p + 1 is bit 255 - p (the first number is the most significant bit), set when the
/// number is taken or past the last ticket. All set for a chunk past the end, and before InitRound
/// (as is_taken: a round without terms sells nothing).
get fun get_bitmap_chunk(index: int): int {
    val data = loadRound();
    if (data.state == null) {
        return ALL_TAKEN;
    }
    val state = data.state!;
    return state.ticketMap(state.terms.load()).chunk(index);
}

/// The ticket map's root cell, to read the whole map at once (layout: src/round/bitmap.tolk); null
/// before InitRound.
get fun get_ticket_map(): cell? {
    val data = loadRound();
    if (data.state == null) {
        return null;
    }
    return data.state!.tickets;
}
