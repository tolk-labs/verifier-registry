// Copyright (c) 2026 Lotton (lotton.io).
// Licensed under the Lotton Source-Available Audit License 1.0 (see LICENSE).

// Lotton message catalogue: every message, jetton forward payload and event the contracts exchange.
// Single source of truth: contracts, tests and the TS SDK build and parse messages only through these
// structs. Names and fields follow the shared catalogue (plan, "Shared message catalogue").
//
// Opcodes are 32-bit, 0x4c54_GGNN ("LT", group GG, number NN):
//   01 Round  02 TicketBatch  03 Vault  04 UserAccount  05 Factory  06 jetton forward payloads
//   e1 Round events  e3 Vault events  e4 UserAccount events  e5 Factory events
// None of them collides with the standard jetton opcodes at the end of this file.
//
// Every message and event struct in this protocol carries a unique 32-bit opcode.
//
// Ticket numbers and ticket counts are uint32 everywhere: a round has up to MAX_TICKET_COUNT
// (4_194_304) tickets. Per-purchase counts (Range.count, AnyFree.count) stay uint8 (at most 100).
//
// Number list: the layout of every list of ticket numbers (Explicit.numbers, InitBatch.numbers,
// PurchaseAccepted.numbers). A snake of cells holding the numbers in order as uint32 values, nothing
// else: NUMBERS_PER_CELL = 31 per cell (992 of 1023 bits). Every cell but the last holds exactly 31
// numbers and one ref, the next cell; the last cell holds the rest (1..31) and no ref. n numbers take
// numberListCells(n) = ceil(n / 31) cells: 50 explicit numbers 2, a 100-number receipt 4. Build one
// with buildNumberList, read one with NumberListReader; Explicit.ticketCount validates a sender's list.
// Neither the validation nor the reader (used as documented) ever throws on a list a sender built: an
// exotic cell anywhere in it (library, pruned branch, Merkle) is recognised without being opened and
// makes the list malformed.
//
// Selection stays inline in its message: the 2-bit tag, then Range (32 + 8 bits) or AnyFree (8 + 64
// bits) inline, or an explicit list in one ref. Its widest form is AnyFree, 74 bits, which uint32
// numbers did not change: Range grew from 26 to 42 bits and the explicit numbers live in their ref.
// Worst cases (maximal coins, non-null addresses, the widest Selection), root cell bits / refs, pinned
// worst-case layouts fit their root cell:
//   VaultBuyPayload 1012 / 1 (the tightest: 11 bits to spare; anything added to it or to Selection
//   must first move `selection` into a ref), InitRound 862 / 1, PurchaseAccepted 767 / 1,
//   MixedBuyPayload 669 / 1, DebitContext 513 / 1, BuyWithBalance 402 / 1, BuyPayload 373 / 1,
//   InitBatch 299 / 1.
import "@stdlib/exotic-cells"
import "params"

// ---------------------------------------------------------------------------------------------
// Ticket numbers
// ---------------------------------------------------------------------------------------------

const TICKET_NUMBER_BITS = 32
/// Numbers per cell of a number list: 31 * 32 = 992 bits, the most whole uint32 values a cell holds.
const NUMBERS_PER_CELL = 31
const FULL_NUMBER_CELL_BITS = NUMBERS_PER_CELL * TICKET_NUMBER_BITS
/// Cells an explicit list may use: ceil(MAX_EXPLICIT / NUMBERS_PER_CELL).
const EXPLICIT_MAX_CELLS = (MAX_EXPLICIT + NUMBERS_PER_CELL - 1) / NUMBERS_PER_CELL

/// Cells of a number list of `count` numbers; the empty list is one empty cell.
fun numberListCells(count: int): int {
    return max(1, (count + NUMBERS_PER_CELL - 1) / NUMBERS_PER_CELL);
}

/// Stores numbers[from..to) as uint32 values; throws (range check, 5) on a value outside uint32.
fun builder.storeNumbers(mutate self, numbers: array<int>, from: int, to: int): self {
    var i = from;
    while (i < to) {
        self.storeUint(numbers.get(i), TICKET_NUMBER_BITS);
        i += 1;
    }
    return self;
}

/// The number list of `numbers`, in their order. Built from its last cell back to the first, since
/// a cell refers to the next one. An array holds at most 255 values.
fun buildNumberList(numbers: array<int>): cell {
    val count = numbers.size();
    // index of the first number of the last cell
    var start = max(count - 1, 0) / NUMBERS_PER_CELL * NUMBERS_PER_CELL;
    var list = beginCell().storeNumbers(numbers, start, count).endCell();
    while (start > 0) {
        start -= NUMBERS_PER_CELL;
        list = beginCell()
            .storeNumbers(numbers, start, start + NUMBERS_PER_CELL)
            .storeRef(list)
            .endCell();
    }
    return list;
}

/// Opens `c` as a cell of a number list if the cell itself follows the layout: an ordinary cell (not
/// exotic) of whole uint32 numbers with at most one ref, and a ref only after 31 numbers; null if not.
/// An empty cell without a ref passes: it is the empty list, or a malformed continuation (callers
/// tell). Never throws: an exotic cell is recognised (XCTOS) and refused, never opened.
@inline
fun openNumberCell(c: cell): slice? {
    val (s, isExotic) = c.beginParseSpecial();
    if (isExotic) {
        return null;
    }
    val bits = s.remainingBitsCount();
    val refs = s.remainingRefsCount();
    // `|` and `&` evaluate every operand: cheaper here than the branches of `||` and `&&`
    if (
        (bits % TICKET_NUMBER_BITS != 0) | (refs > 1) |
        ((refs == 1) & (bits != FULL_NUMBER_CELL_BITS))
    ) {
        return null;
    }
    return s;
}

/// Reads a number list in order, without ever throwing:
///     var reader = NumberListReader.create(list);
///     while (!reader.isEnd()) { val number = reader.next(); ... }
///     if (reader.malformed) { ... the list broke the layout where the numbers stopped ... }
/// It stops at the first cell that breaks the layout, an exotic one included: isEnd() turns true and
/// `malformed` is set, after the numbers before that cell were read. It does not bound a list's
/// length: check a sender's list with Explicit.ticketCount first.
struct NumberListReader {
    rest: slice
    /// Set when the reader stopped at a cell that breaks the layout rather than at the list's end.
    malformed: bool
}

fun NumberListReader.create(list: cell): NumberListReader {
    val first = openNumberCell(list);
    if (first == null) {
        return { rest: createEmptySlice(), malformed: true };
    }
    return { rest: first, malformed: false };
}

/// True when no number is left: the list ended, or it broke the layout (see `malformed`).
fun NumberListReader.isEnd(self): bool {
    return self.rest.isEndOfBits();
}

/// The next number. Call it only while !isEnd(): past the end it throws (cell underflow, 9). Opens
/// the next cell as soon as this one is read out, so that isEnd() is exact.
fun NumberListReader.next(mutate self): int {
    val number = self.rest.loadUint(TICKET_NUMBER_BITS);
    if (self.rest.isEndOfBits() && !self.rest.isEndOfRefs()) {
        val following = openNumberCell(self.rest.preloadRef());
        // a continuation holds 1..31 numbers
        if (following == null || following.isEndOfBits()) {
            self.rest = createEmptySlice();
            self.malformed = true;
        } else {
            self.rest = following;
        }
    }
    return number;
}

// ---------------------------------------------------------------------------------------------
// Ticket selection
// ---------------------------------------------------------------------------------------------

// Selection modes; each equals the 2-bit tag its struct is serialized with.
const MODE_EXPLICIT = 0
const MODE_RANGE = 1
const MODE_ANY_FREE = 2

/// An exact list of ticket numbers (1-based): `numbers` is a number list (see the top of this file)
/// of 1..50 numbers, so one or two cells.
struct (0b00) Explicit {
    numbers: cell
}

/// `count` consecutive numbers starting at `from` (1-based).
struct (0b01) Range {
    from: uint32
    count: uint8
}

/// Any `count` free numbers; the Round picks them, scanning from a position derived from `seed`.
struct (0b10) AnyFree {
    count: uint8
    seed: uint64
}

type Selection = Explicit | Range | AnyFree

/// Number of numbers in the list if it follows the number-list layout within the EXPLICIT_MAX_CELLS
/// cells an explicit list may use (so up to 62, which `hasValidCount` then refuses above 50); 0 if it
/// does not: an exotic cell anywhere in the list (library, pruned branch, Merkle), an empty cell, bits
/// that are not whole uint32 values, a cell with two or more refs, a cell that continues before it
/// holds 31 numbers, or a third cell. A malformed list therefore never passes `hasValidCount`.
/// Never throws, whatever the sender built, and opens at most EXPLICIT_MAX_CELLS cells: neither this
/// nor `ticketCount`/`hasValidCount` on a Selection needs a `try`. Parsing the payload struct that
/// carries the selection out of an arbitrary jetton `forward_payload` still can throw (its own cell
/// can be exotic, its fields malformed): that outer parse stays the caller's to do inside `try`.
fun Explicit.ticketCount(self): int {
    var s = openNumberCell(self.numbers);
    var count = 0;
    var cells = 1;
    while (s != null) {
        val numbers = s.remainingBitsCount() / TICKET_NUMBER_BITS;
        // no numbers at all, or an empty continuation
        if (numbers == 0) {
            return 0;
        }
        count += numbers;
        if (s.isEndOfRefs()) {
            return count;
        }
        // a third cell
        if (cells == EXPLICIT_MAX_CELLS) {
            return 0;
        }
        s = openNumberCell(s.preloadRef());
        cells += 1;
    }
    return 0;
}

fun Selection.mode(self): int {
    return match (self) {
        Explicit => MODE_EXPLICIT,
        Range => MODE_RANGE,
        AnyFree => MODE_ANY_FREE,
    };
}

fun Selection.ticketCount(self): int {
    return match (self) {
        Explicit => self.ticketCount(),
        Range => self.count,
        AnyFree => self.count,
    };
}

/// True if the selection asks for at least one ticket and no more than its mode allows:
/// an explicit list 1..MAX_EXPLICIT, a range or any-free 1..MAX_PER_PURCHASE. Never throws (see
/// Explicit.ticketCount). Whether the numbers exist and are free is for the Round to check.
fun Selection.hasValidCount(self): bool {
    val count = self.ticketCount();
    val limit = (self is Explicit) ? MAX_EXPLICIT : MAX_PER_PURCHASE;
    return count >= 1 && count <= limit;
}

// ---------------------------------------------------------------------------------------------
// Jetton forward payloads: travel inside `forwardPayload` of a USDT transfer (see JettonTransfer)
// ---------------------------------------------------------------------------------------------

/// buyer -> Round. `referrer` is the referrer's wallet address.
struct (0x4c540601) BuyPayload {
    selection: Selection
    referrer: address?
}

/// Vault -> Round: a purchase paid partly from the buyer's balance. The Round trusts
/// `externalBase` only when this payload comes from the Vault.
struct (0x4c540602) VaultBuyPayload {
    buyer: address
    externalBase: coins
    internalPartner: coins
    internalCashback: coins
    selection: Selection
    referrer: address?
}

/// Round -> Vault: the non-prize part of a sale.
struct (0x4c540603) RoundSalePayload {
    roundId: uint32
    version: uint16
    buyer: address
    externalBase: coins
    referrer: address?
}

/// Round -> Vault: a VaultBuyPayload purchase the Round refused; the Vault restores the balances.
struct (0x4c540604) VaultBuyRejectedPayload {
    roundId: uint32
    version: uint16
    buyer: address
    externalBase: coins
    internalPartner: coins
    internalCashback: coins
}

/// buyer -> Vault: USDT plus a part paid from the buyer's balance.
struct (0x4c540605) MixedBuyPayload {
    roundId: uint32
    version: uint16
    selection: Selection
    usePartner: coins
    useCashback: coins
    referrer: address?
}

// The query_id of every jetton transfer the Vault sends its own wallets says what the Vault puts back
// on its books if its wallet refuses the transfer (the transfer goes with BounceMode.RichBounce and comes
// back whole; Vault onTransferRefused): its kind (VAULT_TRANSFER_*) in the top four bits, and below them,
// for a withdrawal, the part of the amount the account took from its cashback balance (the rest came from
// its partner balance), so that each part goes back to its own balance; nothing for the other kinds.
const VAULT_TRANSFER_KIND_SHIFT = 60
/// A refund of USDT the Vault never booked: nothing to undo (a refused one leaves the USDT in the
/// Vault's wallet, unbooked).
const VAULT_TRANSFER_REFUND = 0
/// A withdrawal: back to poolUsdt, and to the account's partner and cashback balances.
const VAULT_TRANSFER_WITHDRAW = 1
/// A LOTTON claim: back to poolLotton, and to the account's LOTTON balance.
const VAULT_TRANSFER_CLAIM = 2
/// A sweep of the owners' share: back to ownersUsdt or ownersLotton, whichever wallet refused it.
const VAULT_TRANSFER_SWEEP = 3
/// A balance-assisted purchase on its way to its round (VaultBuyPayload): undone as if the round had
/// refused it.
const VAULT_TRANSFER_ROUND_BUY = 4

/// The query_id of a Vault transfer of `kind` (VAULT_TRANSFER_*); `cashback` is a withdrawal's cashback
/// part, below 2^VAULT_TRANSFER_KIND_SHIFT (0 for the other kinds).
fun vaultTransferQueryId(kind: int, cashback: int): int {
    return (kind << VAULT_TRANSFER_KIND_SHIFT) | cashback;
}

// ---------------------------------------------------------------------------------------------
// Round and TicketBatch
// ---------------------------------------------------------------------------------------------

/// Factory -> Round, once, right after deploy.
struct (0x4c540101) InitRound {
    prize: coins
    ticketPrice: coins
    ticketCount: uint32
    version: uint16
    vault: address
    usdtMaster: address
    batchCode: cell
}

/// anyone -> Round: the drand signature, exactly 48 bytes (loading a ref of any other length throws).
struct (0x4c540102) Draw {
    signature: Cell<bits384>
}

/// anyone -> Round
struct (0x4c540103) FallbackArm {}

/// anyone -> Round
struct (0x4c540104) FallbackDraw {}

/// anyone -> Round
struct (0x4c540105) Payout {}

/// anyone -> Round (or Vault): adds TON to the storage reserve.
struct (0x4c540106) TopUp {}

/// TicketBatch -> Round
struct (0x4c540107) WinnerProof {
    seq: uint32
    number: uint32
    owner: address
}

/// Round -> TicketBatch, with the deploy. `numbers`: the purchase's ticket numbers, a number list (see
/// the top of this file) of 1..100 numbers, so up to four cells.
struct (0x4c540201) InitBatch {
    owner: address
    numbers: cell
}

/// anyone -> TicketBatch
struct (0x4c540202) ClaimWin {
    number: uint32
}

// ---------------------------------------------------------------------------------------------
// Vault
//
// A UserAccount sends WithdrawRequest, ClaimLottonRequest and DebitDone with BounceMode.RichBounce:
// their amounts follow the owner's 267-bit address, beyond the 256 bits a plain bounce returns, and
// a refused request must give the account back exactly what it debited.
// ---------------------------------------------------------------------------------------------

/// LOTTON minter code and metadata, one ref of InitVault (a cell holds at most 4 refs). No wallet
/// code: the vendored minter compiles its wallet code in, and the Vault asks the minter for its own
/// LOTTON wallet (provide_wallet_address).
struct LottonJettonInit {
    minterCode: cell
    lottonMetadata: cell
}

/// The version number under which the Vault registers InitVault.roundCodeV1, active from InitVault.
const FIRST_ROUND_VERSION = 1

/// Factory -> Vault, once, with the deploy.
struct (0x4c540301) InitVault {
    treasury: address
    usdtMaster: address
    accountCode: cell
    roundCodeV1: cell
    lottonJetton: Cell<LottonJettonInit>
}

/// UserAccount -> Vault: shares of absent levels (and the cashback without a referrer) go to owners.
struct (0x4c540302) Unallocated {
    owner: address
    usdt: coins
    lotton: coins
}

/// Purchase context a balance payment carries through the Vault <-> UserAccount debit round trip.
struct DebitContext {
    roundId: uint32
    version: uint16
    selection: Selection
    externalBase: coins
    referrer: address?
}

/// UserAccount -> Vault
struct (0x4c540303) DebitDone {
    owner: address
    usePartner: coins
    useCashback: coins
    ctx: Cell<DebitContext>
}

/// UserAccount -> Vault
struct (0x4c540304) DebitFailed {
    owner: address
    usePartner: coins
    useCashback: coins
    ctx: Cell<DebitContext>
}

/// UserAccount -> Vault: pay `partner + cashback` USDT to `owner`. The two parts are what the account
/// took from its partner and cashback balances, carried apart so that a bounce gives each back to its
/// own balance exactly.
struct (0x4c540305) WithdrawRequest {
    owner: address
    partner: coins
    cashback: coins
}

/// UserAccount -> Vault: send `amount` LOTTON to `owner`.
struct (0x4c540306) ClaimLottonRequest {
    owner: address
    amount: coins
}

/// Factory -> Vault
struct (0x4c540307) RegisterVersion {
    version: uint16
    code: cell
    activeFrom: uint32
}

/// anyone -> Vault
struct (0x4c540308) SweepOwners {}

/// anyone -> Vault
struct (0x4c540309) RetryUndelivered {
    buyer: address
}

/// treasury -> Vault
struct (0x4c54030a) ChangeTreasury {
    newTreasury: address
}

/// Factory -> Vault, each time the Factory opens a round: round `roundId` runs round code `version`.
/// Rounds are numbered from 0 in the order they open. The Vault knows a round only from this, and
/// derives a round's address from the version recorded here, never from a version a payload names
/// (the `version` fields of RoundSalePayload, VaultBuyRejectedPayload, MixedBuyPayload and
/// DebitContext are not used for that).
struct (0x4c54030b) RoundOpened {
    roundId: uint32
    version: uint16
}

/// anyone -> Vault: ask the USDT master and the LOTTON minter again for the Vault's wallets it has not
/// learnt yet (their first answer never arrived), with the caller's TON. Refused once both are known.
struct (0x4c54030c) DiscoverWallets {}

// ---------------------------------------------------------------------------------------------
// UserAccount
// ---------------------------------------------------------------------------------------------

/// Vault -> UserAccount (with the account's StateInit): a purchase on external base `base`, for which
/// the Vault reserved `budgetUsdt` USDT (usdtBudget of each purchase, summed when the Vault re-sends
/// several undelivered ones at once); the account pays out at most that. `lotton` is LOTTON the account
/// adds to the owner's LOTTON balance: the buyer's own E x 1000 of a sale whose mints wait in the Vault's
/// own undelivered entry (more than 30 days after the Vault's last mint), already in the
/// Vault's pool; 0 on every other Purchase. `buyer` is the account's owner: the account ignores it, it
/// is there so that the Vault can attribute a bounce (sent with BounceMode.RichBounce; a bounce comes
/// from the account's address, which does not name its owner).
struct (0x4c540401) Purchase {
    buyer: address
    base: coins
    budgetUsdt: coins
    lotton: coins
    referrer: address?
}

/// UserAccount -> UserAccount
struct (0x4c540402) BindRequest {
    requesterOwner: address
}

/// UserAccount -> UserAccount. `upline`: up to 10 account addresses (level 1 first) in a ref chain,
/// null when empty; the chain encoding belongs to UserAccount.
struct (0x4c540403) BindResponse {
    responderOwner: address
    upline: cell?
}

/// UserAccount -> UserAccount: what level `level` (1..10) earns on the sender's purchase, computed by
/// the sender (the buyer's account): amounts, never a base, so that merging credits (a retry counter)
/// is exact. The receiver checks the sender by deriving the account address of `senderOwner` and adds
/// the amounts. Sent with BounceMode.RichBounce: a bounce returns both amounts whole.
struct (0x4c540404) Credit {
    level: uint4
    usdt: coins
    lotton: coins
    senderOwner: address
}

/// owner -> own UserAccount, sent with the account's StateInit.
struct (0x4c540405) Activate {
    referrer: address?
}

/// owner -> UserAccount
struct (0x4c540406) Withdraw {
    amount: coins
}

/// owner -> UserAccount
struct (0x4c540407) ClaimLotton {
    amount: coins
}

/// owner -> UserAccount
struct (0x4c540408) BuyWithBalance {
    roundId: uint32
    version: uint16
    selection: Selection
    usePartner: coins
    useCashback: coins
}

/// Vault -> UserAccount: debit the balance part of a mixed purchase. `buyer` is the account's owner:
/// the account ignores it, it is there so that the Vault can refund the buyer's external USDT when
/// this message bounces (sent with BounceMode.RichBounce; a bounce comes from the account's address).
struct (0x4c540409) DebitForPurchase {
    buyer: address
    usePartner: coins
    useCashback: coins
    ctx: Cell<DebitContext>
}

/// Vault -> UserAccount: give back a debit the purchase did not use, or a withdrawal or LOTTON claim the
/// Vault's own wallet refused (the amounts back to the partner, cashback and LOTTON balances). `buyer`
/// is the account's owner: the account ignores it, it is there so that the Vault can keep a refused
/// Recredit for RetryUndelivered (sent with BounceMode.RichBounce; a bounce comes from the account's
/// address, which does not name its owner).
struct (0x4c54040a) Recredit {
    buyer: address
    partner: coins
    cashback: coins
    lotton: coins
}

/// anyone -> UserAccount
struct (0x4c54040b) RetryCredits {}

/// anyone -> UserAccount: public read of the account's upline.
struct (0x4c54040c) ProvideUpline {
    queryId: uint64
}

/// UserAccount -> whoever sent ProvideUpline. `state`: 0 Unbound, 1 Binding, 2 Bound, 3 Root;
/// `upline` as in BindResponse.
struct (0x4c54040d) TakeUpline {
    queryId: uint64
    owner: address
    state: uint2
    upline: cell?
}

// ---------------------------------------------------------------------------------------------
// Factory
// ---------------------------------------------------------------------------------------------

/// owner -> Factory: open the next round with these terms, on the version active now (the highest
/// whose activeFrom <= now). The owner does not choose the version.
struct (0x4c540501) OpenRound {
    prize: coins
    ticketPrice: coins
    ticketCount: uint32
}

/// owner -> Factory: a version is the pair (round code, batch code); the Vault stores only the
/// round code.
struct (0x4c540502) ProposeVersion {
    code: cell
    batchCode: cell
}

/// owner -> Factory: `newOwner` becomes the pending owner (replacing any earlier one); the owner
/// stays in control until the pending owner sends AcceptOwnership.
struct (0x4c540503) TransferOwnership {
    newOwner: address
}

/// owner -> Factory: there is no owner from now on, nor a pending one.
struct (0x4c540504) RenounceOwnership {}

/// A round version's codes, one ref of InitFactory: the Round code, and the code of the TicketBatch
/// receipts its rounds deploy.
struct VersionCode {
    code: cell
    batchCode: cell
}

/// deployer -> Factory, once, with the Factory's deploy: what creates the Vault (its code and
/// InitVault's content) and round version 1. Four refs, the most a cell holds: the version's codes
/// and the LOTTON jetton's travel in a ref each.
struct (0x4c540505) InitFactory {
    treasury: address
    usdtMaster: address
    vaultCode: cell
    accountCode: cell
    firstVersion: Cell<VersionCode>
    lottonJetton: Cell<LottonJettonInit>
}

/// pending owner -> Factory: completes TransferOwnership.
struct (0x4c540506) AcceptOwnership {}

/// anyone -> Factory: send the Vault RoundOpened again for a round the Factory has opened, with the
/// version it runs (the caller pays).
struct (0x4c540507) AnnounceRound {
    roundId: uint32
}

/// anyone -> Factory: send the Vault RegisterVersion again for a version the Factory holds (the
/// caller pays).
struct (0x4c540508) AnnounceVersion {
    version: uint16
}

// ---------------------------------------------------------------------------------------------
// Events: bodies of external-out log messages
// ---------------------------------------------------------------------------------------------

// Drawn.source
const DRAW_SOURCE_DRAND = 0
const DRAW_SOURCE_FALLBACK = 1

// Round

/// `numbers`: the purchase's ticket numbers, a number list like InitBatch's.
struct (0x4c54e101) PurchaseAccepted {
    seq: uint32
    buyer: address
    count: uint32
    numbers: cell
    paid: coins
    externalBase: coins
    prizeReserve: coins
    sold: uint32
}

// PurchaseRejected.reason: why a Round refunded a purchase.
/// The round is not selling: its wallet is not known yet, or it is sold out.
const REJECT_NOT_OPEN = 1
/// The forward payload is not one the Round takes from this sender (none, another struct, a
/// VaultBuyPayload from anyone but the Vault), or a Vault purchase claims more external base than
/// it paid.
const REJECT_MALFORMED = 2
/// The amount is not ticket count x ticket price.
const REJECT_WRONG_AMOUNT = 3
/// The selection asks for no ticket, or more than its mode allows (or its explicit list is
/// malformed).
const REJECT_BAD_COUNT = 4
/// Less TON than requiredPurchaseValue(count, mode).
const REJECT_LOW_TON = 5
/// A number is outside the round, appears twice or is taken; or fewer numbers are free than asked.
const REJECT_NUMBERS_TAKEN = 6
/// The buyer a VaultBuyPayload names is outside the basechain.
const REJECT_NOT_BASECHAIN = 7
/// Finding or taking the numbers would have cost more gas than the purchase's budget (the map's
/// work was abandoned at its gas cap): the purchase is refunded whole.
const REJECT_TOO_COSTLY = 8

struct (0x4c54e102) PurchaseRejected {
    buyer: address
    reason: uint8
}

struct (0x4c54e103) SoldOut {
    drandRound: uint64
    drawAt: uint32
}

struct (0x4c54e104) Drawn {
    number: uint32
    source: uint8
}

struct (0x4c54e105) WinnerSet {
    seq: uint32
    owner: address
}

struct (0x4c54e106) PayoutSent {
    owner: address
    amount: coins
}

// Vault

struct (0x4c54e301) SaleProcessed {
    roundId: uint32
    buyer: address
    externalBase: coins
    minted: coins
}

struct (0x4c54e302) Withdrawn {
    owner: address
    amount: coins
}

struct (0x4c54e303) LottonClaimed {
    owner: address
    amount: coins
}

struct (0x4c54e304) Swept {
    usdt: coins
    lotton: coins
}

struct (0x4c54e305) VersionRegistered {
    version: uint16
    activeFrom: uint32
}

/// What the Vault now holds undelivered for `buyer` (the entry's totals after this bounce): the
/// external base of Purchases that bounced, LOTTON whose mint bounced or could not be paid for, and what
/// `buyer`'s account is owed back (`credit*`: a Recredit that bounced, or the undo of a refused transfer
/// whose bounce could not pay for one). RetryUndelivered{buyer} re-sends it. `buyer` is the Vault itself
/// for its own partner-budget mint.
struct (0x4c54e306) Undelivered {
    buyer: address
    base: coins
    lotton: coins
    creditPartner: coins
    creditCashback: coins
    creditLotton: coins
}

/// The Vault's own wallet refused its jetton transfer of kind `kind` (VAULT_TRANSFER_*), and the Vault
/// put `amount` back on its books: into the pool for a withdrawal, a claim or a balance-assisted
/// purchase (its balance part), given back to `owner`'s account by a Recredit, or kept for
/// RetryUndelivered{owner} (an Undelivered event then shows it); into the owners' share for a sweep
/// (`owner` is the treasury).
struct (0x4c54e307) TransferRefused {
    kind: uint8
    owner: address
    amount: coins
}

// UserAccount (the buyer's only)

struct (0x4c54e401) Bound {
    owner: address
    referrerAccount: address
}

struct (0x4c54e402) Distributed {
    owner: address
    base: coins
    cashback: coins
    levelsPaid: uint4
}

// Factory

/// Round `roundId` was opened at `round` on `version`, with these terms.
struct (0x4c54e501) RoundCreated {
    roundId: uint32
    version: uint16
    round: address
    prize: coins
    ticketPrice: coins
    ticketCount: uint32
}

/// Version `version` was added: the hashes of its Round and TicketBatch codes, and when it becomes
/// usable.
struct (0x4c54e502) VersionProposed {
    version: uint16
    codeHash: uint256
    batchCodeHash: uint256
    activeFrom: uint32
}

/// `owner` named `pendingOwner`, who takes over by AcceptOwnership.
struct (0x4c54e503) OwnershipTransferStarted {
    owner: address
    pendingOwner: address
}

/// The owner changed from `previousOwner` to `newOwner`; null when the ownership was renounced.
struct (0x4c54e504) OwnershipTransferred {
    previousOwner: address
    newOwner: address?
}

// ---------------------------------------------------------------------------------------------
// Standard jetton messages, TEP-74 (transfer, transfer_notification, excesses) and TEP-89 (wallet
// discovery). MsgAddress fields that may be addr_none are `address?`. `forwardPayload` is TL-B
// `(Either Cell ^Cell)`: a 0 bit and the payload inline, or a 1 bit and the payload in a ref.
// ---------------------------------------------------------------------------------------------

struct (0x0f8a7ea5) JettonTransfer {
    queryId: uint64
    amount: coins
    destination: address
    responseDestination: address?
    customPayload: cell?
    forwardTonAmount: coins
    forwardPayload: RemainingBitsAndRefs
}

struct (0x7362d09c) JettonTransferNotification {
    queryId: uint64
    amount: coins
    sender: address?
    forwardPayload: RemainingBitsAndRefs
}

struct (0xd53276db) JettonExcesses {
    queryId: uint64
}

struct (0x2c76b973) ProvideWalletAddress {
    queryId: uint64
    ownerAddress: address
    includeAddress: bool
}

struct (0xd1735400) TakeWalletAddress {
    queryId: uint64
    walletAddress: address?
    ownerAddress: Cell<address>?
}

/// internal_transfer#178d4519 (TEP-74): wallet -> wallet, or minter -> wallet inside a mint, where
/// `from` is addr_none. `forwardPayload` must hold at least its Either bit: the reference minter
/// refuses a mint whose transfer has an empty one.
struct (0x178d4519) JettonInternalTransfer {
    queryId: uint64
    amount: coins
    from: address?
    responseAddress: address?
    forwardTonAmount: coins
    forwardPayload: RemainingBitsAndRefs
}

/// top_up#d372158c: anyone -> the vendored LOTTON minter (src/jetton/messages.tolk, TopUpGrams): TON
/// for its storage, nothing else. The minter accepts it from anyone and cannot refuse it. The Vault
/// deploys and funds the minter with it, and sends the minter its rent with it before each mint.
struct (0xd372158c) MinterTopUp {}

/// mint#642b7d07: admin -> minter. The minter adds `transfer.amount` to the total supply and sends
/// `transfer` with `tonAmount` TON to `recipient`'s wallet, deploying it if needed. Layout of the
/// vendored LOTTON minter (src/jetton/messages.tolk, MintNewJettons); the mainnet USDT master
/// takes the same message from its admin.
struct (0x642b7d07) JettonMint {
    queryId: uint64
    recipient: address
    tonAmount: coins
    transfer: Cell<JettonInternalTransfer>
}
