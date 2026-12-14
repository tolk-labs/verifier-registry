// Copyright (c) 2026 Lotton (lotton.io).
// Licensed under the Lotton Source-Available Audit License 1.0 (see LICENSE).

// TON each hop of a Lotton purchase carries, and the total a purchase must bring.
//
// The contracts are immutable and the network can reprice gas, forwarding and storage at any time
// (it cut gas prices by 83% in April 2026). So no fee is a fixed TON amount: every hop budget is
// gas units and message sizes, priced at run time from the current config (GETGASFEE,
// GETFORWARDFEE, GETSTORAGEFEE). The only fixed TON amount is ACCOUNT_DEPOSIT, a storage reserve.
//
// The budgets are measured on these contracts: each constant below names its worst measured case and
// headroom, and message sizes are upper bounds. What a purchase must bring is
// requiredPurchaseValue(count, mode), priced from live network config; the Round's purchase budget is
// priced for the largest round, and its unspent part returns to the buyer.
//
// Unspent TON is never lost: it travels on with the purchase and returns to the buyer as excesses,
// except what stays in contracts by design (account deposit, receipt and Round storage, credits).
import "@stdlib/gas-payments"
import "messages"
import "params"

/// Kept by a UserAccount when it is created: multi-year storage reserve. Exact. Once the
/// account owes rent, its handlers top the deposit up from the incoming message, so a message whose
/// bounce must put something back leaves only with what the account lacks of its deposit beyond its
/// storage debt on top of its core (UserAccount keepsDepositFor; findings F1, F4): a request that debits
/// a balance, RetryCredits, Activate and a mixed purchase bring it (the quotes below carry
/// ACCOUNT_DEPOSIT for it); a Purchase without it books its credits for RetryCredits instead.
const ACCOUNT_DEPOSIT = ton("0.01")

const YEAR = 365 * 24 * 3600

// ---------------------------------------------------------------------------------------------
// Gas budgets, in gas units (spike measurement -> budget)
// ---------------------------------------------------------------------------------------------

/// The Round's gas budget for a purchase: ROUND_PURCHASE_GAS + count x the mode's per-ticket gas
/// (roundPurchaseGas), which requiredPurchaseValue() prices and the Round's gas cap enforces: a
/// purchase whose map work would cost more is abandoned and refunded (REJECT_TOO_COSTLY), so the
/// budget decides what can be bought, never whether the buyer's money is safe. What is guaranteed
/// (Round):
///   explicit, a bound by enumeration. A list opens the top of the map once (no level for one
///   number, one for 2..4, two from EXPLICIT_TWO_LEVELS_FROM), takes each number in its subtree
///   below the opened levels and rebuilds the opened nodes once, so up to its last gas check it
///   costs at most overhead + count x M + E + C + K: M the dearest single-number take at that
///   height over every class a canonical subtree can be in (at most 15_700 from the root, 14_100
///   below one opened level, 12_500 below two); the overhead (the handler around the map, the
///   opened and rebuilt nodes, the loop over the numbers) measured on a purchase of that count,
///   plus what the opened nodes can change; E, opening the levels that reach past a round's end, at
///   most 15_600; C and K, the first loads of the code's constant cells and of the code cells the
///   measured purchase does not run (K at most 2_000, counted in the test's own build of the same
///   code), each once a purchase. M, E and the opened nodes are measured with every data cell they
///   open loaded for the first time (each map salted, the few nodes no salt reaches counted as
///   first loads) and the code loaded before. Both sides are linear in the count within a step, and
///   bounded at the smallest and largest count of every step (1; 2
///   and 4; 5 and 50) at least 1.10x below the gas cap (for one number, which has no cap, within
///   its budget), and buys the dearest class at each of those counts, accepted within its budget
///   and not above the bound;
///   any-free, measured only: the walk's cost depends on how the free numbers are grouped, which is
///   not enumerated. The most expensive maps measured, 100 numbers in pairs inside one leaf far
///   apart, cost up to 677_585 (a pair with taken numbers between them, wrapping around): 1.28x
///   within the budget, and the tests hold every shape measured to 1.2x. A dearer map may exist; its
///   purchase is then refused and refunded by the gas cap, never run out of gas. One any-free number
///   cost at most 93_278 on every map tried, 1.37x within its budget;
///   range: at most the two words it touches, 100_371 measured (budget 220_000).
/// The budget is the largest round's. A round of 1_048_576 tickets or fewer has a shallower map and
/// costs less (any larger one has the largest map's height); what a purchase does not spend returns
/// to the buyer.
const ROUND_PURCHASE_GAS = 120_000
const ROUND_GAS_PER_EXPLICIT_TICKET = 15_000
/// An explicit list of EXPLICIT_TWO_LEVELS_FROM numbers or more opens two levels of the map's top
/// (five nodes, opened and rebuilt once; bitmap.tolk takeExplicit): its budget carries them.
const ROUND_EXPLICIT_TOP_GAS = 30_000
const EXPLICIT_TWO_LEVELS_FROM = 5
const ROUND_GAS_PER_RANGE_TICKET = 1_000
const ROUND_GAS_PER_ANY_FREE_TICKET = 7_500
/// What the Round's purchase handler may still spend after the map's last gas check, base and per
/// ticket, so that a purchase that passed it stays within its budget and an abandoned one has the
/// gas for its refund (Round's purchaseGasCap). Explicit lists and ranges: the rest of the map's
/// work (one number's subtree or one top node; a single number and a range have no check, so their
/// whole take) and the accept path: saving the state, the receipt's number list and deploy, the
/// events and the sale transfer; measured 21_289 .. 33_394 (one number). Any-free: one node of the
/// interval it marks and the accept path; measured 41_798 (one number) .. 63_804 (100). An
/// abandoned purchase's refund 8_823, its return to the Vault 14_063.
const ROUND_PURCHASE_TAIL_GAS = 40_000
const ROUND_PURCHASE_TAIL_GAS_PER_TICKET = 100
const ROUND_ANY_FREE_TAIL_GAS = 50_000
const ROUND_ANY_FREE_TAIL_GAS_PER_TICKET = 250
/// TicketBatch handling InitBatch (TicketBatch: 1_833 for 1, 50 and 100 numbers alike).
const BATCH_INIT_GAS = 5_000
/// TicketBatch handling a ClaimWin at its dearest, a receipt of MAX_PER_PURCHASE numbers read to the
/// end: NumberListReader costs ~480 gas a number (TicketBatch: 53_339 for the last of 100, 52_214 for
/// a number not held, 4_870 for the first; 1_770 for a claim refused for too little TON).
const BATCH_CLAIM_GAS = 85_000
/// Round handling a WinnerProof: the receipt's address, the winner, WinnerSet and the prize transfer
/// with PayoutSent (Round: 13_560).
const ROUND_WINNER_PROOF_GAS = 20_000
/// Round handling InitRound: storing the terms and asking the USDT master for its wallet (Round:
/// 7_320).
const ROUND_INIT_GAS = 15_000
/// Round handling a USDT notification it refunds before taking any number (a malformed payload, a
/// wrong amount or count, a closed round, too little TON), with the refund and PurchaseRejected, or
/// returns to the Vault before taking any (Round: wrong amount 15_620, 51 explicit numbers 17_622,
/// too little TON 21_438 and with 50 explicit numbers 23_577, return to the Vault 17_013). A refusal
/// after the numbers were looked at is paid by requiredPurchaseValue() (a return to the Vault of
/// numbers taken: 33_708).
const ROUND_REFUND_GAS = 30_000
/// Round handling a Draw: the verification (drand: ~65_000) and the decision (Round: 71_643).
const ROUND_DRAW_GAS = 100_000
/// Round handling FallbackArm, FallbackDraw or Payout (Round: 6_734, 8_894, 11_178).
const ROUND_COMMAND_GAS = 20_000
/// A jetton wallet sending and receiving a transfer. Covers the USDT wallet without its config-45
/// precompile (9_255 / 10_355; with it 1_000 each) and the reference LOTTON wallet (6_327 / 7_443: the
/// vendored wallet's own constants, a transfer and a receipt with a forward notification; the receipt
/// of a mint, which forwards none, takes 4_144, deployed by it or not:
/// verified against the vendored jetton wallet).
const JETTON_WALLET_SEND_GAS = 10_000
const JETTON_WALLET_RECEIVE_GAS = 11_000
/// Vault handling a sale (Vault: 28_915 with the minter's top-up, both mints and the Purchase, 29_664
/// in full traces; 20_736 when it keeps the sale undelivered; 23_019 when its mints wait in the
/// Vault's own entry, about 625 more per level of the Vault's own path in `undelivered`, 43_519 at
/// 32 levels: 1.3x stays within this and the unsent mints' TON at every depth).
const VAULT_SALE_GAS = 35_000
/// LOTTON minter handling one mint (vendored minter: 6_472, deploying it included; spike: up to 8_916).
/// What a mint's value does not spend stays on the minter: kept close, so that a sale leaves the
/// minter under 0.001 TON besides its rent.
const MINTER_GAS = 9_000
/// Buyer account handling a Purchase and paying it out (UserAccount: ~16_441 with no upline,
/// ~45_193..45_832 to ten levels with an Unallocated). When an indebted account books ten levels'
/// credits unsent: 49_865 with empty retry counters, 59_355 onto ten populated ones, 61_612 with an
/// Unallocated too (covered by the ten unsent Credits' CREDIT_GAS budget).
const ACCOUNT_PURCHASE_GAS = 52_000
/// Referrer account answering BindRequest (UserAccount: 5_217 to 5_251; an Unbound account never
/// turns Root on a bind).
const BIND_ANSWER_GAS = 10_000
/// Buyer account's bind on top of the payout: the Purchase that starts it and storing the upline from
/// BindResponse (UserAccount: ~12_153 + 16_184 with a ten-level upline). Paying out several purchases
/// merged while binding costs more (up to 70_556 measured with the cap); their own TON pays for that.
const BIND_STORE_GAS = 30_000
/// An upline account handling one Credit (UserAccount: 5_563; Global Constraints demand at least 2x).
const CREDIT_GAS = 15_000
/// Vault handling Unallocated (Vault: 4_489).
const UNALLOCATED_GAS = 10_000
/// An account handling an owner's command, a Vault request or RetryCredits, besides the Credits it
/// resends (UserAccount: Withdraw 10_945, ClaimLotton 9_992, BuyWithBalance 11_725,
/// DebitForPurchase 11_845;
/// RetryCredits 14_949 with one credit, so ~11_450 before its credits, and 13_074 resending a bind).
const ACCOUNT_COMMAND_GAS = 20_000
/// An account taking a purchase that arrives while a bind is under way (UserAccount: 8_965; it only
/// records it); the TON above this stays for the bind's settle.
const ACCOUNT_WAITING_PURCHASE_GAS = 20_000
/// An account sending one more Credit in RetryCredits (UserAccount: 14_949 for
/// one, 46_495 for ten, ~3_500 a credit; 51_705 for ten whose amounts exceed the inline bounds of a
/// Credit, the dearest: ACCOUNT_COMMAND_GAS + 10 x this is 1.35x that; in debt or not alike).
const ACCOUNT_GAS_PER_CREDIT = 5_000
/// An account restoring a debit when its request to the Vault bounces (UserAccount: 7_788 .. 8_025).
/// A Credit's rich bounce (6_909 for its first counter, up to 9_909 across all 10,240 10-level retry
/// states) is paid from what the Credit carried instead: creditValue() less the bounce forward leaves
/// ~886_000 nanoTON, 1.9 to 1.34 times that handler's cost; beyond that the credit is lost.
const ACCOUNT_BOUNCE_GAS = 15_000
/// Vault handling a WithdrawRequest or ClaimLottonRequest whole (its decision and the payout), and any
/// account request up to its refusal, which throws within it so that vaultRequestValue() pays for it
/// and the rich bounce still restores the debit. At least 1.25x the dearest refusal, a balance-only
/// DebitDone of 50 explicit numbers with too little TON for the round (Vault: 20_865;
/// withdraw 11_939, claim 12_141, whose payout check prices the undo of the books).
const VAULT_REQUEST_GAS = 27_000
/// Vault handling a DebitDone it accepts: its decision and the USDT transfer to the round with the
/// VaultBuyPayload (Vault: 31_450 with 50 explicit numbers). A refusal is paid for by what any request
/// carries, vaultRequestValue(), so it must throw within VAULT_REQUEST_GAS.
const VAULT_ROUND_BUY_GAS = 40_000
/// Vault handling a USDT notification it does not take as a sale, a DebitFailed or a bounce (Vault:
/// mixed-buy start 26_614 with 50 explicit numbers, a returned purchase 16_610, a refund 11_843, a
/// DebitFailed 9_766, a bounced Purchase 10_085..11_903 (+610 per level, 31_278 at 32 levels),
/// a bounced mint 10_358, a bounced debit 8_225; undoing a transfer refused by the Vault's own wallet:
/// withdrawal 16_001, claim 16_138, sweep USDT 12_964 / LOTTON 13_145, balance-only purchase of 50
/// explicit numbers 18_396, mixed purchase with refund 20_322, kept credit 12_499 (~13_100 + 625 per
/// level, 32_826 at 32 levels), refused refund 2_651).
const VAULT_NOTIFY_GAS = 35_000
/// Vault handling a Recredit that bounced (its account frozen): the account's credit kept for
/// RetryUndelivered, from the account it was sent to only, on an owner's path in `undelivered` up to 32
/// levels deep and an owner's entry that already holds a Purchase, a mint and a credit (Vault:
/// about 9_100 + 625 per level of the path, events aside: within this at 32 levels, 1.3x at 20). What a Recredit carries pays for it (recreditValue()).
const VAULT_RECREDIT_BOUNCE_GAS = 32_000
/// What one optional event of a bounce handler costs it, with what the handler still does after it (its
/// last send, the excess or a refund): the Undelivered or TransferRefused event built and sent, its check
/// included (Vault: about 2_500 to 3_000 per event). A bounce handler emits an event
/// only if this, 1.3x over, still fits what the bounce brought after the gas already used (Vault
/// eventFits).
const VAULT_EVENT_GAS = 5_000
/// Vault handling SweepOwners, RetryUndelivered, RegisterVersion, RoundOpened or DiscoverWallets (Vault:
/// 15_073..16_403, 20_891 with a top-up, mint and Purchase (25_157 with a credit too, +625 per level
/// of the path in `undelivered`; Vault's own entry 14_572), 8_191, 6_825, 8_325 asking one master).
const VAULT_COMMAND_GAS = 30_000
/// Vault handling InitVault: the minter's deploy top-up, the initial mint and two wallet discoveries
/// (Vault: 19_731).
const VAULT_INIT_GAS = 30_000
/// The LOTTON minter taking a top-up (MinterTopUp, the vendored TopUpGrams: it only accepts the TON;
/// vendored minter: 1_189). Its gas comes out of the top-up's own value, so the top-up adds this.
/// 3.4x, so that a top-up still goes through if gas prices triple between the Vault's transaction
/// and the minter's: a failed top-up would leave the mints after it without the minter's rent.
const MINTER_TOP_UP_GAS = 4_000
/// A jetton master answering the Vault's provide_wallet_address and the Vault taking the answer (USDT
/// master 6_251 + Vault 4_762 = 11_013, LOTTON minter 3_380 + Vault 4_883 = 8_263).
const WALLET_DISCOVERY_GAS = 20_000

// ---------------------------------------------------------------------------------------------
// Message sizes, upper bounds in bits and cells (what forward fees are charged on)
// ---------------------------------------------------------------------------------------------

/// Receipt deploy: TicketBatch StateInit (code + data) and InitBatch, without the numbers, by structure
/// whatever the layout: the TicketBatch code (4_326 bits in 11 cells), its data (300 / 1, fixed
/// widths), InitBatch (op and owner, 299 / 1) and the StateInit cell (5 / 1), as if StateInit and body
/// each had a ref of their own. The numbers come on top
/// (roundPurchaseValue). The Round puts both in the message's root cell, which is not charged: measured
/// 4_658 / 13 with one number, 6_226 / 14 with 50, 7_826 / 16 with 100.
/// Exact for version 1's TicketBatch code, with no room above it. The Round prices its receipt deploys
/// from this compiled constant, not from the batch code InitRound gives it: a round version that ships
/// a different TicketBatch code must ship a Round code compiled with that code's size here.
const BATCH_DEPLOY_MSG_BITS = 4_930
const BATCH_DEPLOY_MSG_CELLS = 14
/// A jetton transfer or internal transfer carrying a payload ref.
const JETTON_TRANSFER_MSG_BITS = 1_500
const JETTON_TRANSFER_MSG_CELLS = 4
/// A jetton transfer the Round sends its USDT wallet: the transfer itself (at most 880 bits, coins
/// and addresses at their widest) and RoundSalePayload or VaultBuyRejectedPayload by ref (at most
/// 719 bits). Round: a sale 1_073 bits in 2 cells, a return to the Vault 1_119 / 2, a refund or the
/// prize 664 / 1.
const ROUND_TRANSFER_MSG_BITS = 1_700
const ROUND_TRANSFER_MSG_CELLS = 2
/// A recipient jetton wallet's StateInit, sent with every internal transfer (reference LOTTON
/// wallet ~5_600 bits / 20 cells; the USDT wallet's code is a library: 931 / 3).
const JETTON_WALLET_INIT_BITS = 6_000
const JETTON_WALLET_INIT_CELLS = 24
/// A jetton wallet's storage, which the wallet checks the transfer covers for 5 years
/// (USDT 1_033 bits / 3 cells, reference LOTTON 1_026 / 3).
const JETTON_WALLET_STORAGE_BITS = 1_100
const JETTON_WALLET_STORAGE_CELLS = 3
const JETTON_WALLET_STORAGE_SECONDS = 5 * YEAR
/// Vault -> minter: the mint with its internal transfer in a ref.
const MINT_MSG_BITS = 1_500
const MINT_MSG_CELLS = 4
/// The LOTTON minter's StateInit, which the Vault's deploy top-up carries: the vendored minter's code
/// (11_996 bits in 24 cells, its wallet code compiled in) and its data with the on-chain metadata
/// (1_206 bits in 13 cells), 13_207 bits in 38 cells with the StateInit cell. Also the minter's
/// storage.
const MINTER_INIT_BITS = 14_000
const MINTER_INIT_CELLS = 40
/// The storage the Vault funds on the minter when it deploys it (beside the minter's own 0.01 TON):
/// 100 years at today's prices (~0.0025 TON a year), so that the minter, which a frozen state stops
/// from minting (L17), lives at least that long beyond its reserve with no mint at all
/// (100-year prepaid storage horizon). Every mint leaves its unspent gas there too, and anyone can top the minter up
/// (TopUpGrams).
const MINTER_STORAGE_SECONDS = 100 * YEAR
/// Vault -> buyer account: Purchase carrying the UserAccount StateInit, at its widest (maximal coins, a
/// referrer): the UserAccount code (38_796 bits in 66 cells), its data (535 / 1), and the Purchase
/// body (938 / 1); the StateInit sits in the message's root cell, which is not charged.
const ACCOUNT_DEPLOY_MSG_BITS = 40_269
const ACCOUNT_DEPLOY_MSG_CELLS = 68
/// Credit, BindRequest, Unallocated, excesses.
const SMALL_MSG_BITS = 1_000
const SMALL_MSG_CELLS = 2
/// BindResponse with up to 10 upline addresses.
const UPLINE_MSG_BITS = 3_500
const UPLINE_MSG_CELLS = 6
/// An event (external-out log message), without ticket numbers.
const EVENT_MSG_BITS = 1_200
const EVENT_MSG_CELLS = 2
/// An account's request to the Vault (or the Vault's DebitForPurchase), by structure: the request's own
/// cell and DebitDone's or DebitForPurchase's purchase context, at most 988 bits in 2 cells (maximal
/// coins, addresses and ids), plus the explicit list of up to 50 uint32 numbers the context carries
/// (1_600 / 2). Largest DebitDone 2_588 / 4; measured in a purchase 2_019 / 4.
const VAULT_REQUEST_MSG_BITS = 1_000 + MAX_EXPLICIT * TICKET_NUMBER_BITS
const VAULT_REQUEST_MSG_CELLS = 2 + EXPLICIT_MAX_CELLS
/// That request bounced back whole (BounceMode.RichBounce: the body plus the bounce details; measured
/// 2_120 / 5 for a request of 1_987 / 4).
const RICH_BOUNCE_MSG_BITS = VAULT_REQUEST_MSG_BITS + 1_000
const RICH_BOUNCE_MSG_CELLS = VAULT_REQUEST_MSG_CELLS + 3
/// A jetton transfer of the Vault's own that its wallet refused, bounced back whole (RichBounce): the
/// transfer (JETTON_TRANSFER_MSG_*: a withdrawal's, a claim's or a sweep's, none with a custom payload;
/// a withdrawal's cashback part travels in its query_id) and what a rich bounce adds, as for a request.
/// A balance-assisted purchase's transfer also carries its VaultBuyPayload with the ticket numbers: its
/// bounce is not budgeted here; its forward TON (requiredPurchaseValue) pays for it many times over.
const TRANSFER_BOUNCE_MSG_BITS = JETTON_TRANSFER_MSG_BITS + 1_000
const TRANSFER_BOUNCE_MSG_CELLS = JETTON_TRANSFER_MSG_CELLS + 3

// ---------------------------------------------------------------------------------------------
// Storage reserves (what stays in contracts for rent)
// ---------------------------------------------------------------------------------------------

/// A receipt (the TicketBatch account: code, data, its own fields) holding the most numbers it can,
/// MAX_PER_PURCHASE uint32 numbers in 4 cells, funded for a year: 5_500 bits in 15 cells besides the
/// numbers (TicketBatch: 4_448 bits in 12 cells; 7_648 / 16 with 100 numbers). Later rent the receipt
/// cannot pay stays owed (a bounceable claim leaves it so, its value untouched) until a message that
/// is credited before the storage phase, a non-bounceable one such as a plain top-up, pays it; a
/// receipt freezes only when its debt passes the config's freeze limit (decades).
const BATCH_STORAGE_BITS = 5_500 + MAX_PER_PURCHASE * TICKET_NUMBER_BITS
const BATCH_STORAGE_CELLS = 15 + (MAX_PER_PURCHASE + NUMBERS_PER_CELL - 1) / NUMBERS_PER_CELL
const BATCH_STORAGE_SECONDS = YEAR
/// Bitmap growth a purchase can cause on the Round, funded for two years.
const ROUND_STORAGE_BITS_PER_PURCHASE = 600
const ROUND_STORAGE_CELLS_PER_PURCHASE = 2
const ROUND_STORAGE_SECONDS = 2 * YEAR
/// How long InitRound prepays the Round's own storage (ROUND_BASE_STORAGE_*), so that a round lives at
/// least that long on its own TON with no purchase and no top-up (10 years since the 10y reserve update;
/// 30 years before, two years originally). The Factory's roundDeployValue() carries 1.5 times it (finding
/// F7's margin), and the bound exceeds today's Round: 19.00 years at today's prices (~18.75 years from the
/// 1.5x cell bound on v1's 160 cells, plus bit/init headroom). That
/// reserve pays 10 years for a Round account of up to about 301 cells (version 1's is 160); a future
/// version's larger Round gets proportionally less (about 4.4 years near the code caps, about 694 cells),
/// and the Factory refuses no such version: for one, the owner or the keeper tops each of its rounds up at
/// its opening with 10 years of its rent at its size, less the TON it opened with.
const ROUND_RESERVE_SECONDS = 10 * YEAR
/// The Round's account before its first purchase (code, terms with the receipt code, state),
/// funded for ROUND_RESERVE_SECONDS by InitRound (Round: 88_374 bits in 160 cells; sold out, the
/// map one cell again). A round's map in between is paid for by its purchases'
/// reserves and anyone's TopUp: at its largest, MAX_TICKET_COUNT tickets half sold over every leaf,
/// 4_278_499 bits in 5_619 cells (~0.37 TON a year at today's prices).
const ROUND_BASE_STORAGE_BITS = 100_000
const ROUND_BASE_STORAGE_CELLS = 200

// ---------------------------------------------------------------------------------------------
// Hop values, in nanoTON at the current config
// ---------------------------------------------------------------------------------------------

/// Number of LOTTON mints per sale: E x 1 to the buyer and E x 0.06 to the Vault's own wallet.
const MINTS_PER_SALE = 2

fun gasValue(gas: int): coins {
    return calculateGasFee(BASECHAIN, gas);
}

fun forwardValue(bits: int, cells: int): coins {
    return calculateForwardFee(BASECHAIN, bits, cells);
}

/// Carried by every Credit (one per upline level); what the handler does not burn stays on the
/// receiving account as storage reserve.
fun creditValue(): coins {
    return gasValue(CREDIT_GAS);
}

/// Carried by Unallocated (UserAccount -> Vault).
fun unallocatedValue(): coins {
    return gasValue(UNALLOCATED_GAS);
}

/// Attached to the TicketBatch deploy: InitBatch handling and the receipt's storage.
fun batchDeployValue(): coins {
    return gasValue(BATCH_INIT_GAS) +
        calculateStorageFee(
            BASECHAIN,
            BATCH_STORAGE_SECONDS,
            BATCH_STORAGE_BITS,
            BATCH_STORAGE_CELLS,
        );
}

/// TON a ClaimWin must bring (else the receipt refuses it before reading its numbers): the receipt's
/// gas, the WinnerProof's forward, and what the proof must bring the Round (winnerProofValue()),
/// which it pays for with what the claim brought beyond the receipt's share.
fun claimWinValue(): coins {
    return gasValue(BATCH_CLAIM_GAS) + forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS) +
        winnerProofValue();
}

/// A USDT transfer the Round makes from its own wallet without forward TON: its message to the
/// wallet and what the wallets consume.
fun roundTransferValue(): coins {
    return forwardValue(ROUND_TRANSFER_MSG_BITS, ROUND_TRANSFER_MSG_CELLS) + jettonTransferValue();
}

/// TON a WinnerProof must bring (else the Round refuses it): the Round's handling, WinnerSet and
/// PayoutSent, and the prize transfer to the winner.
fun winnerProofValue(): coins {
    return gasValue(ROUND_WINNER_PROOF_GAS) + 2 * forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS) +
        roundTransferValue();
}

/// TON a Payout must bring (else the Round refuses it): the Round's handling, PayoutSent and the
/// prize transfer, whose excess returns to the caller.
fun payoutRetryValue(): coins {
    return gasValue(ROUND_COMMAND_GAS) + forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS) +
        roundTransferValue();
}

/// TON FallbackArm and FallbackDraw must bring: the Round's handling, the Drawn event and the
/// change back to the caller.
fun roundCommandValue(): coins {
    return gasValue(ROUND_COMMAND_GAS) + forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS) +
        forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
}

/// TON a Draw must bring: the verification and the decision, the Drawn event and the change back
/// to the caller. Checked before the verification, whose running out of gas could not be caught.
fun drawValue(): coins {
    return gasValue(ROUND_DRAW_GAS) + forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS) +
        forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
}

/// TON a USDT notification must bring for the Round to refund it to its sender (else the USDT stays,
/// the Round's gas, PurchaseRejected and the transfer back.
fun roundRefundValue(): coins {
    return gasValue(ROUND_REFUND_GAS) + forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS) +
        roundTransferValue();
}

/// TON a balance-assisted purchase must bring for the Round to return it to the Vault: the refund
/// and what the Vault's handling of the return needs (vaultReturnValue()), with no margin: below it the
/// Round sends nothing and the USDT stays in its wallet, so a margin here would only strand returns the
/// Round could have made. The Round forwards the margin when the purchase's
/// TON affords it (Round returnToVault, vaultReturnForwardValue()). The Vault always forwards
/// requiredPurchaseValue(), which covers it.
fun roundVaultReturnValue(): coins {
    return roundRefundValue() + vaultReturnValue();
}

/// What the Factory prices a Round's deploy on (roundDeployValue(), 1.5 x this): the Round's gas, its
/// provide_wallet_address to the USDT master and the answer (roundInitCoreValue()), and
/// ROUND_RESERVE_SECONDS of the Round's storage before its first purchase.
fun roundInitValue(): coins {
    return gasValue(ROUND_INIT_GAS) + forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS) +
        walletDiscoveryValue() +
        calculateStorageFee(
            BASECHAIN,
            ROUND_RESERVE_SECONDS,
            ROUND_BASE_STORAGE_BITS,
            ROUND_BASE_STORAGE_CELLS,
        );
}

/// TON InitRound must bring (else the Round refuses it): what it needs to run, the Round's gas and its
/// provide_wallet_address to the USDT master with the answer. Whatever else comes stays as the Round's
/// storage reserve: the reserve is no condition, so a rise of the network's prices between the
/// Factory's transaction and the Round's leaves a round with less reserve (the keeper's TopUp, L1),
/// never a round the Vault knows but that never opens. roundInitValue() less its storage.
fun roundInitCoreValue(): coins {
    return gasValue(ROUND_INIT_GAS) + forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS) +
        walletDiscoveryValue();
}

/// Left on the Round by every purchase towards its own storage rent.
fun roundStorageReservePerPurchase(): coins {
    return calculateStorageFee(
        BASECHAIN,
        ROUND_STORAGE_SECONDS,
        ROUND_STORAGE_BITS_PER_PURCHASE,
        ROUND_STORAGE_CELLS_PER_PURCHASE,
    );
}

/// Storage a jetton wallet checks a transfer covers (5 years of the recipient wallet).
fun jettonWalletStorageValue(): coins {
    return calculateStorageFee(
        BASECHAIN,
        JETTON_WALLET_STORAGE_SECONDS,
        JETTON_WALLET_STORAGE_BITS,
        JETTON_WALLET_STORAGE_CELLS,
    );
}

/// TON a jetton transfer consumes on top of its forward_ton_amount, as the wallets check it: the
/// transfer and the notification forwards, the recipient wallet's StateInit overhead, both wallets'
/// gas, the recipient wallet's 5-year storage, plus the excesses message.
fun jettonTransferValue(): coins {
    return 2 * forwardValue(JETTON_TRANSFER_MSG_BITS, JETTON_TRANSFER_MSG_CELLS) +
        calculateForwardFeeWithoutLumpPrice(
            BASECHAIN,
            JETTON_WALLET_INIT_BITS,
            JETTON_WALLET_INIT_CELLS,
        ) +
        gasValue(JETTON_WALLET_SEND_GAS) +
        gasValue(JETTON_WALLET_RECEIVE_GAS) +
        jettonWalletStorageValue() +
        forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
}

/// The `tonAmount` of a LOTTON mint: what the minter forwards to the recipient wallet. The vendored
/// minter refuses a mint unless tonAmount exceeds its transfer check (the mint message's forward fee,
/// a library-sized wallet StateInit, two wallet gas constants and 5 years of wallet storage); this is
/// the same sum with Lotton's larger budgets, so it always passes. The wallet's gas and the excess it
/// returns come out of it.
fun mintTonAmount(): coins {
    return forwardValue(MINT_MSG_BITS, MINT_MSG_CELLS) +
        calculateForwardFeeWithoutLumpPrice(
            BASECHAIN,
            JETTON_WALLET_INIT_BITS,
            JETTON_WALLET_INIT_CELLS,
        ) +
        gasValue(JETTON_WALLET_SEND_GAS) +
        gasValue(JETTON_WALLET_RECEIVE_GAS) +
        jettonWalletStorageValue();
}

/// One LOTTON mint, the value of the Vault's mint message (its own forward fee is paid on top):
/// tonAmount, the minter's gas, and the minter's internal transfer carrying the recipient wallet's
/// StateInit.
fun mintValue(): coins {
    return mintTonAmount() + gasValue(MINTER_GAS) +
        forwardValue(
            JETTON_TRANSFER_MSG_BITS + JETTON_WALLET_INIT_BITS,
            JETTON_TRANSFER_MSG_CELLS + JETTON_WALLET_INIT_CELLS,
        );
}

/// The vendored minter reserves exactly this on every mint (RESERVE_MODE_EXACT_AMOUNT, a fixed TON
/// amount in its code, without bounce-on-failure): a mint to a minter holding less than about this
/// fails without a bounce, and its LOTTON is lost. The Vault deploys the minter with a top-up that
/// brings this reserve and years of storage (minterDeployValue). After that, the minter's balance can
/// only fall through storage rent: a mint spends nothing but its own value, and every other message
/// pays its own way. So every transaction in which the Vault mints first sends the minter a top-up of
/// its rent since the Vault's last mint (minterRentTopUp), which no recipient can make it refuse. By
/// induction the minter holds at least this reserve at every mint, and its exact reserve cannot fail.
const LOTTON_MINTER_RESERVE = ton("0.01")

/// A generous bound on the minter's storage, for its rent: twice its StateInit budget
/// (MINTER_INIT_*, itself above the measured 13_207 bits in 38 cells), so at least twice the real
/// size. The factor also absorbs a storage price that has fallen since the rent was incurred (the
/// network charges past periods at their own prices, GETSTORAGEFEE only knows today's).
const MINTER_RENT_BITS = 2 * MINTER_INIT_BITS
const MINTER_RENT_CELLS = 2 * MINTER_INIT_CELLS
/// The least rent a top-up pays for: one day, so that it is never nothing and covers the time between
/// the Vault pricing it and the minter paying its rent, and fee rounding (~14_000 nanoTON today).
const MINTER_RENT_FLOOR_SECONDS = 24 * 3600
/// Rent a sale's attached TON allows for: 30 days without a mint (~430_000 nanoTON today). After a
/// longer idle period the sale's mints wait undelivered for a RetryUndelivered that brings the rent.
const MINTER_RENT_ALLOWANCE_SECONDS = 30 * 24 * 3600

/// What the Vault leaves on the minter when it deploys it: the minter's own reserve and
/// MINTER_STORAGE_SECONDS of its storage.
fun minterStorageReserve(): coins {
    return LOTTON_MINTER_RESERVE +
        calculateStorageFee(BASECHAIN, MINTER_STORAGE_SECONDS, MINTER_INIT_BITS, MINTER_INIT_CELLS);
}

/// The value of the top-up that deploys the minter (with its StateInit): minterStorageReserve(), which
/// stays on the minter, and the minter's gas to take it.
fun minterDeployValue(): coins {
    return minterStorageReserve() + gasValue(MINTER_TOP_UP_GAS);
}

/// The value of a top-up of `rent`: the rent, which stays on the minter, and the minter's gas to take
/// it.
fun minterTopUpValue(rent: coins): coins {
    return rent + gasValue(MINTER_TOP_UP_GAS);
}

/// The minter's rent over `elapsedSeconds` (at least MINTER_RENT_FLOOR_SECONDS), at today's storage
/// prices and the generous size MINTER_RENT_*: what the top-up before a transaction's mints brings, so
/// that the minter meets them no poorer than after the Vault's previous mint.
fun minterRentTopUp(elapsedSeconds: int): coins {
    return calculateStorageFee(
        BASECHAIN,
        max(elapsedSeconds, MINTER_RENT_FLOOR_SECONDS),
        MINTER_RENT_BITS,
        MINTER_RENT_CELLS,
    );
}

/// The rent top-up a sale's attached TON allows for (MINTER_RENT_ALLOWANCE_SECONDS).
fun minterRentAllowance(): coins {
    return minterRentTopUp(MINTER_RENT_ALLOWANCE_SECONDS);
}

/// A provide_wallet_address the Vault sends (USDT master, LOTTON minter): the master's gas, its answer
/// and the Vault's gas to take the answer.
fun walletDiscoveryValue(): coins {
    return gasValue(WALLET_DISCOVERY_GAS) + forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
}

/// TON InitVault must bring at least (else the Vault refuses it and stays uninitialised): the Vault's
/// gas, the top-up that deploys the minter with its StateInit, the initial mint, two wallet
/// discoveries and the VersionRegistered event. What it brings beyond what these spend stays with the
/// Vault as its storage reserve.
fun vaultInitValue(): coins {
    return gasValue(VAULT_INIT_GAS) +
        forwardValue(SMALL_MSG_BITS + MINTER_INIT_BITS, SMALL_MSG_CELLS + MINTER_INIT_CELLS) +
        minterDeployValue() +
        forwardValue(MINT_MSG_BITS, MINT_MSG_CELLS) +
        mintValue() +
        2 * (forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS) + walletDiscoveryValue()) +
        forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS);
}

/// A jetton transfer the Vault makes from one of its own wallets, without forward TON: its message to
/// its wallet and what the wallets consume (jettonTransferValue()).
fun vaultTransferValue(): coins {
    return forwardValue(JETTON_TRANSFER_MSG_BITS, JETTON_TRANSFER_MSG_CELLS) +
        jettonTransferValue();
}

/// What the ticket numbers of a selection add to one message that carries them beyond
/// JETTON_TRANSFER_MSG_*: an explicit list's numberListCells(count) cells of 32-bit numbers. Range and
/// any-free are inline and already counted.
fun selectionForwardValue(ticketCount: int, mode: int): coins {
    if (mode == MODE_RANGE || mode == MODE_ANY_FREE) {
        return 0;
    }
    return forwardValue(
        JETTON_TRANSFER_MSG_BITS + ticketCount * TICKET_NUMBER_BITS,
        JETTON_TRANSFER_MSG_CELLS + numberListCells(ticketCount),
    ) -
        forwardValue(JETTON_TRANSFER_MSG_BITS, JETTON_TRANSFER_MSG_CELLS);
}

/// TON a DebitDone must bring for the Vault to send the purchase on (else a balance-only purchase is
/// refused): the Vault's gas and its USDT transfer to the round, whose three hops (Vault -> wallet,
/// wallet -> wallet, notification) carry the VaultBuyPayload with the selection, forwarding
/// requiredPurchaseValue(count, mode) to the round.
fun vaultRoundBuyValue(ticketCount: int, mode: int): coins {
    return gasValue(VAULT_ROUND_BUY_GAS) + vaultTransferValue() +
        3 * selectionForwardValue(ticketCount, mode) +
        requiredPurchaseValue(ticketCount, mode);
}

/// The forward TON of a buyer's USDT transfer to the Vault with a MixedBuyPayload (else the Vault
/// refunds): the Vault's gas, DebitForPurchase to the buyer's account and its gas there, DebitDone
/// back, and vaultRoundBuyValue(). The Vault's minimum: it cannot see the buyer's account, which keeps
/// what it lacks of its deposit beyond its storage debt out of DebitForPurchase (its deficit; finding
/// F4), and answers DebitFailed when the message does not cover debitForPurchaseCoreValue() and that
/// (a DebitDone always carries what the Vault's refusal needs). On an account that
/// owes rent, mixedBuyValue() alone may leave DebitDone short of the round's share: the Vault then gives
/// both parts back, a Recredit and the USDT refunded. A client attaches mixedBuyValue() + ACCOUNT_DEPOSIT,
/// which goes through while the account is not in debt beyond its balance (its deficit at most
/// ACCOUNT_DEPOSIT), and mixedBuyValue() and the deficit deeper in debt, which goes through whatever it
/// owes below the network's freeze limit (a frozen account refuses DebitForPurchase, and the Vault
/// refunds the USDT). With less, deeper in debt, it is refused whole: a Recredit and the refund, or
/// DebitFailed and the refund (with one ticket today: the quote is bought while the account owes at
/// most 1_683_067 nanoTON beyond a zero balance, refused with a Recredit to 54_623_353, DebitFailed
/// beyond); the
/// cashback and partner balance untouched or given back, the USDT refunded, nothing left in the Vault
/// unbooked. The rest returns.
fun mixedBuyValue(ticketCount: int, mode: int): coins {
    return gasValue(VAULT_NOTIFY_GAS) +
        2 * forwardValue(VAULT_REQUEST_MSG_BITS, VAULT_REQUEST_MSG_CELLS) +
        gasValue(ACCOUNT_COMMAND_GAS) +
        vaultRoundBuyValue(ticketCount, mode);
}

/// TON a USDT notification must bring for the Vault to refund it (else the USDT stays unbooked):
/// the Vault's gas and the transfer back.
fun vaultRefundValue(): coins {
    return gasValue(VAULT_NOTIFY_GAS) + vaultTransferValue();
}

/// A Recredit bounced whole (its account frozen): the Recredit, a small message, and what a rich bounce
/// adds, as RICH_BOUNCE_MSG_* for a request.
const RECREDIT_BOUNCE_MSG_BITS = SMALL_MSG_BITS + 1_000
const RECREDIT_BOUNCE_MSG_CELLS = SMALL_MSG_CELLS + 3

/// The value of a Recredit: what the account needs for it (its gas, ACCOUNT_COMMAND_GAS, and the excess
/// it returns to its owner, a small message), or what the Vault needs to keep it if the account refuses
/// it (the rich bounce back and VAULT_RECREDIT_BOUNCE_GAS), whichever is more; the second, both larger
/// by construction. What the account does not spend returns to its owner.
fun recreditValue(): coins {
    return gasValue(VAULT_RECREDIT_BOUNCE_GAS) +
        forwardValue(RECREDIT_BOUNCE_MSG_BITS, RECREDIT_BOUNCE_MSG_CELLS);
}

/// TON a USDT notification returning a balance-assisted purchase (VaultBuyRejectedPayload) must
/// bring for the Vault to restore it: its gas, the Recredit and the external part's transfer back.
/// With less, the Vault keeps the balance part as a credit owed to the buyer's account and the
/// external part stays in its wallet unbooked (Vault onVaultBuyRejected).
fun vaultReturnValue(): coins {
    return gasValue(VAULT_NOTIFY_GAS) + forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS) +
        recreditValue() +
        vaultTransferValue();
}

/// What a Round forwards to the Vault with a balance-assisted purchase it refuses, when the purchase's
/// TON affords it: vaultReturnValue() at the Round's prices with a margin of one half, so that the
/// Vault still gives both parts back if network prices rise by up to that much between the Round's
/// transaction and the Vault's, or the Vault owes up to that margin of storage rent (paid first). A purchase whose TON covers the return but not the
/// margin forwards what it has beyond the refund (Round returnToVault). The surplus goes back to the
/// buyer with the refund or the Vault's excess.
fun vaultReturnForwardValue(): coins {
    return vaultReturnValue() * 3 / 2;
}

/// What a jetton transfer of the Vault's own must bring back when its wallet refuses it, for the Vault
/// to restore its books (Vault onTransferRefused): the wallet's gas up to its refusal, the transfer's
/// rich bounce, and the Vault's handling with its TransferRefused event. A refused withdrawal or LOTTON
/// claim also gives the account its debit back by a Recredit when the bounce brings that too (a request
/// sent with an account's core does: payoutCoreValue() carries vaultRequestValue() on top); else the
/// account's credit waits in `undelivered` for RetryUndelivered.
fun vaultUndoValue(): coins {
    return gasValue(JETTON_WALLET_SEND_GAS) +
        forwardValue(TRANSFER_BOUNCE_MSG_BITS, TRANSFER_BOUNCE_MSG_CELLS) +
        gasValue(VAULT_NOTIFY_GAS) +
        forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS);
}

/// What a jetton transfer of the Vault's own whose refusal the Vault undoes (a withdrawal, a LOTTON
/// claim, a sweep) carries beyond its own forward: what the wallets consume to deliver it
/// (jettonTransferValue()), or what the Vault needs to restore its books if its wallet refuses it
/// (vaultUndoValue()), whichever is more.
fun undoableTransferValue(): coins {
    return max(jettonTransferValue(), vaultUndoValue());
}

/// TON a WithdrawRequest or ClaimLottonRequest must bring for the Vault to pay (else it refuses): its
/// gas, the transfer from its wallet to the owner, which carries what its delivery or the undo of the
/// books needs (undoableTransferValue()), and the Withdrawn / LottonClaimed event. payoutValue()
/// covers it.
fun vaultPayoutValue(): coins {
    return gasValue(VAULT_REQUEST_GAS) +
        forwardValue(JETTON_TRANSFER_MSG_BITS, JETTON_TRANSFER_MSG_CELLS) +
        undoableTransferValue() +
        forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS);
}

/// TON SweepOwners needs for `transfers` transfers (1 or 2): the Vault's gas, the transfers to the
/// treasury (each with its forward and undoableTransferValue()), the Swept event and the excess back to
/// the caller.
fun sweepValue(transfers: int): coins {
    return sweepValueFor(transfers, undoableTransferValue());
}

/// sweepValue(transfers), each transfer carrying `transferValue` (undoableTransferValue()).
fun sweepValueFor(transfers: int, transferValue: coins): coins {
    return gasValue(VAULT_COMMAND_GAS) +
        transfers *
            (forwardValue(JETTON_TRANSFER_MSG_BITS, JETTON_TRANSFER_MSG_CELLS) + transferValue) +
        forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS) +
        forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
}

/// What a mint RetryUndelivered sends carries beyond mintValue() (in its tonAmount too): the gas of the
/// Vault's handling of the mint's bounce if the minter refuses it, VAULT_NOTIFY_GAS. The
/// Vault's own retried mint may carry a whole idle window's LOTTON, and onMintBounced writes it back on
/// the Vault's own path in `undelivered`: with this, its bounce keeps it on a path 32 levels deep with
/// gas three times dearer by then. Paid by whoever retries; when the
/// mint is delivered the recipient's wallet returns it to the retrier with its excess.
fun retriedMintExtraValue(): coins {
    return gasValue(VAULT_NOTIFY_GAS);
}

/// TON RetryUndelivered needs: the Vault's gas; if LOTTON is undelivered, the minter's top-up of
/// `rent` (its rent since the Vault's last mint) and the mint with retriedMintExtraValue(); the Purchase
/// with the account's StateInit if a base is; the Recredit if the account is owed a credit back
/// (`credits`); and the excess back to the caller. The Vault's get_retry_value(buyer) gives the amount
/// for an entry, with a day's margin.
fun retryUndeliveredValue(mints: bool, purchases: bool, credits: bool, rent: coins): coins {
    var value = gasValue(VAULT_COMMAND_GAS) + forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
    if (mints) {
        value += forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS) + minterTopUpValue(rent) +
            forwardValue(MINT_MSG_BITS, MINT_MSG_CELLS) +
            mintValue() +
            retriedMintExtraValue();
    }
    if (purchases) {
        value += forwardValue(ACCOUNT_DEPLOY_MSG_BITS, ACCOUNT_DEPLOY_MSG_CELLS) +
            accountPurchaseValue();
    }
    if (credits) {
        value += forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS) + recreditValue();
    }
    return value;
}

/// Round gas per ticket in selection `mode`; an unknown mode is priced as the dearest (explicit).
fun roundGasPerTicket(mode: int): int {
    if (mode == MODE_RANGE) {
        return ROUND_GAS_PER_RANGE_TICKET;
    }
    if (mode == MODE_ANY_FREE) {
        return ROUND_GAS_PER_ANY_FREE_TICKET;
    }
    return ROUND_GAS_PER_EXPLICIT_TICKET;
}

/// The Round's gas budget for a purchase of `ticketCount` tickets in selection `mode`, which
/// requiredPurchaseValue() prices: a purchase never consumes more (Round's purchaseGasCap). An
/// unknown mode is priced as the dearest (explicit), its opened top included.
fun roundPurchaseGas(ticketCount: int, mode: int): int {
    val explicitPriced = (mode != MODE_RANGE) & (mode != MODE_ANY_FREE);
    val top = (explicitPriced & (ticketCount >= EXPLICIT_TWO_LEVELS_FROM))
        ? ROUND_EXPLICIT_TOP_GAS
        : 0;
    return ROUND_PURCHASE_GAS + top + ticketCount * roundGasPerTicket(mode);
}

/// What the purchase handler may still spend after the map's last gas check (see
/// ROUND_PURCHASE_TAIL_GAS).
fun roundPurchaseTailGas(ticketCount: int, mode: int): int {
    if (mode == MODE_ANY_FREE) {
        return ROUND_ANY_FREE_TAIL_GAS + ticketCount * ROUND_ANY_FREE_TAIL_GAS_PER_TICKET;
    }
    return ROUND_PURCHASE_TAIL_GAS + ticketCount * ROUND_PURCHASE_TAIL_GAS_PER_TICKET;
}

/// The Round's own handling of a purchase: its gas and the forwards of the receipt deploy, the USDT
/// transfer to the Vault, the PurchaseAccepted event and, for the last ticket, the SoldOut event.
/// The ticket numbers ride twice, in the receipt deploy (InitBatch) and in the event: 32 bits each,
/// in a number list of numberListCells cells.
fun roundPurchaseValue(ticketCount: int, mode: int): coins {
    val numberBits = ticketCount * TICKET_NUMBER_BITS;
    val numberCells = numberListCells(ticketCount);
    return gasValue(roundPurchaseGas(ticketCount, mode)) +
        forwardValue(BATCH_DEPLOY_MSG_BITS + numberBits, BATCH_DEPLOY_MSG_CELLS + numberCells) +
        forwardValue(ROUND_TRANSFER_MSG_BITS, ROUND_TRANSFER_MSG_CELLS) +
        forwardValue(EVENT_MSG_BITS + numberBits, EVENT_MSG_CELLS + numberCells) +
        forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS);
}

/// The Vault's handling of a sale without its mints: its gas, the Purchase carrying the account
/// StateInit and the SaleProcessed event. A sale's notification that brings this and
/// accountPurchaseValue() but not its mints (vaultSaleValue) is booked and its Purchase sent; its mints
/// wait in the Vault's own undelivered entry. With less, the Vault keeps the whole sale
/// undelivered in the buyer's entry. A genuine round of this code brings less only to a Vault whose own
/// TON has run out, across a rise of every network price by about 1.41 times within the trace, or as a
/// future round version that forwards less. ~5 697 936 nanoTON at reference mainnet prices.
fun vaultSaleCoreValue(): coins {
    return gasValue(VAULT_SALE_GAS) +
        forwardValue(ACCOUNT_DEPLOY_MSG_BITS, ACCOUNT_DEPLOY_MSG_CELLS) +
        forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS);
}

/// A sale's mints: the minter's top-up with its rent for up to 30 days without a mint
/// (minterRentAllowance) and both mints (each message's forward fee, which the Vault pays on top of its
/// value, and its value). ~10 189 363 nanoTON at reference mainnet prices.
fun saleMintsValue(): coins {
    return forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS) + minterTopUpValue(minterRentAllowance()) +
        MINTS_PER_SALE * (forwardValue(MINT_MSG_BITS, MINT_MSG_CELLS) + mintValue());
}

/// The Vault's handling of a sale: vaultSaleCoreValue() and saleMintsValue(). A sale's notification
/// brings this and accountPurchaseValue() (Round), so its mints go at once unless the minter's rent since
/// the Vault's last mint is more than the allowance (after a longer idle period): then they wait, as
/// above.
fun vaultSaleValue(): coins {
    return vaultSaleCoreValue() + saleMintsValue();
}

/// TON the Factory attaches to RoundOpened, and to RegisterVersion besides the storage it prepays
/// there (registerVersionValue): the Vault's gas, and the VersionRegistered event of RegisterVersion
/// (RoundOpened emits none). With less, the Vault refuses it before anything else and it bounces back
/// with what is left: a round the Vault was not told of is no round.
fun factoryCommandValue(): coins {
    return gasValue(VAULT_COMMAND_GAS) + forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS);
}

/// TON DiscoverWallets needs to ask `asks` (1 or 2) masters again: the Vault's gas, each
/// provide_wallet_address with its forward, and the excess back to the caller.
fun discoverWalletsValue(asks: int): coins {
    return gasValue(VAULT_COMMAND_GAS) +
        asks * (forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS) + walletDiscoveryValue()) +
        forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
}

/// First purchase with a referrer: BindRequest, the referrer account's answer, BindResponse with the
/// upline, and the buyer account storing it.
fun bindValue(): coins {
    return forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS) + gasValue(BIND_ANSWER_GAS) +
        forwardValue(UPLINE_MSG_BITS, UPLINE_MSG_CELLS) +
        gasValue(BIND_STORE_GAS);
}

/// The buyer account's handling of a Purchase in the worst case: its gas, the deposit of a new
/// account, binding, ten Credits and an Unallocated (each with its forward), the Bound and
/// Distributed events and the excesses to the buyer.
fun accountPurchaseValue(): coins {
    val smallMsg = forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
    return gasValue(ACCOUNT_PURCHASE_GAS) + ACCOUNT_DEPOSIT + bindValue() +
        PARTNER_LEVELS * (creditValue() + smallMsg) +
        unallocatedValue() +
        smallMsg +
        2 * forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS) +
        smallMsg;
}

/// TON an account's request to the Vault carries at least: the Vault's gas up to its decision and,
/// if it refuses, the whole request bounced back and the account's gas to restore the debit. A
/// request that ran out of TON at the Vault would die without a bounce and lose the debit.
fun vaultRequestValue(): coins {
    return gasValue(VAULT_REQUEST_GAS) + forwardValue(RICH_BOUNCE_MSG_BITS, RICH_BOUNCE_MSG_CELLS) +
        gasValue(ACCOUNT_BOUNCE_GAS);
}

/// The core of a Withdraw's or ClaimLotton's value: the account's gas, the request to the Vault, and
/// the payout: the Vault's jetton transfer to the owner, with its excess, and its event. The account
/// takes the request only with this and what it lacks of its deposit net of the storage rent it owes
/// (UserAccount keepDepositFor), refuses it with a nanoTON less, and sends all of this to the Vault, so
/// that a refusal there bounces back with the gas to give the debit back. The Vault's own payout check,
/// vaultPayoutValue(), also covers the undo of the books if its wallet refuses the transfer; this core
/// covers that check while that undo costs less than jettonTransferValue() and vaultRequestValue()'s
/// bounce part together (at reference mainnet prices with 1.35 M nanoTON to spare). The
/// Recredit of a refused payout goes with it when the bounce brings that too: a payout sent with this
/// core brings 1.35 to 1.37 times what that needs, at least 1.3 times asserted
/// (measured: 6_608_106 nanoTON back from a withdrawal its frozen
/// wallet refused, 6_541_438 from one Tether's lock refused, 6_656_306 from a claim, 4_846_670 needed).
fun payoutCoreValue(): coins {
    return gasValue(ACCOUNT_COMMAND_GAS) +
        forwardValue(VAULT_REQUEST_MSG_BITS, VAULT_REQUEST_MSG_CELLS) +
        vaultRequestValue() +
        forwardValue(JETTON_TRANSFER_MSG_BITS, JETTON_TRANSFER_MSG_CELLS) +
        jettonTransferValue() +
        forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS);
}

/// The quote the owner attaches to Withdraw or ClaimLotton: payoutCoreValue() and ACCOUNT_DEPOSIT, all
/// that an account lacks of its deposit while it is not in debt (its balance covers the rent since its
/// last transaction). An account deeper in debt needs payoutCoreValue() and its whole deficit. What the
/// request does not need returns to the owner, with the payout's excess or with the bounce.
fun payoutValue(): coins {
    return payoutCoreValue() + ACCOUNT_DEPOSIT;
}

/// The core of a BuyWithBalance's value: the account's gas and the DebitDone to the Vault, which the
/// account takes only with what it lacks of its deposit on top, as payoutCoreValue(). The purchase
/// itself needs more, vaultRoundBuyValue(); a Vault that gets too little refuses, and the debit comes
/// back.
fun balanceBuyCoreValue(): coins {
    return gasValue(ACCOUNT_COMMAND_GAS) +
        forwardValue(VAULT_REQUEST_MSG_BITS, VAULT_REQUEST_MSG_CELLS) +
        vaultRequestValue();
}

/// What the Vault needs to refuse a mixed purchase's DebitDone without stranding its external USDT: the
/// Recredit that gives the balance part back (its value and forward) and the refund of the USDT (Vault
/// onDebitDone, the mixed refusal, checks exactly this sum of the same functions; a DebitDone with less
/// makes the Vault throw, and the USDT would stay in its wallet unbooked). Today 8 507 776 nanoTON
/// at reference mainnet prices.
fun vaultMixedRefusalValue(): coins {
    return recreditValue() + forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS) + vaultRefundValue();
}

/// The core of a DebitForPurchase's value for its account to answer DebitDone (UserAccount
/// onDebitForPurchase): the account's gas, DebitDone's forward, and what the Vault's worst answer to
/// that DebitDone needs out of what it carries: a mixed purchase's refusal (vaultMixedRefusalValue()),
/// or a refusal by a throw whose rich bounce gives the debit back (vaultRequestValue(), a context
/// without external USDT), whichever is more, with a margin of one half: priced at the account's transaction, it still pays for the
/// Vault's answer if the network's prices rise by up to that much before the Vault's. The account sends
/// DebitDone only with this and what it lacks of its deposit beyond its storage debt; with less it
/// answers DebitFailed (nothing debited, the Vault refunds the USDT). So a DebitDone from a genuine
/// account always reaches the Vault with what the Vault's answer needs; the Vault's throw for a mixed
/// DebitDone too poor for its refusal stays as its last line of defence. What the answer does not
/// spend goes on to the buyer (the refund's or the round's excess, or the bounce's). Today 14 361 666
/// nanoTON at reference mainnet prices.
fun debitForPurchaseCoreValue(): coins {
    return gasValue(ACCOUNT_COMMAND_GAS) +
        forwardValue(VAULT_REQUEST_MSG_BITS, VAULT_REQUEST_MSG_CELLS) +
        max(vaultRequestValue(), vaultMixedRefusalValue()) * 3 / 2;
}

/// The quote the owner attaches to BuyWithBalance at least: balanceBuyCoreValue() and ACCOUNT_DEPOSIT,
/// as payoutValue(); with vaultRoundBuyValue() on top the purchase goes through. What it does not need
/// returns to the owner.
fun balanceBuyValue(): coins {
    return balanceBuyCoreValue() + ACCOUNT_DEPOSIT;
}

/// TON RetryCredits needs to resend `levels` bounced credits: the account's gas, each Credit with its
/// forward, and the excess back to the caller. Resending a bind needs accountPurchaseValue() on top.
/// The account takes it only with what it lacks of its deposit on top as well (UserAccount
/// keepDepositFor), so that a credit that bounces again is kept however deep its storage debt.
fun retryCreditsValue(levels: int): coins {
    val smallMsg = forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
    return gasValue(ACCOUNT_COMMAND_GAS + levels * ACCOUNT_GAS_PER_CREDIT) +
        levels * (creditValue() + smallMsg) +
        smallMsg;
}

/// TON that must arrive at the Round with a purchase of `ticketCount` tickets in selection `mode`
/// (the forward_ton_amount of the buyer's USDT transfer), else the Round refunds. Covers the worst
/// case: the buyer's first purchase (account deploy, deposit, binding) with a full 10-level chain,
/// counting both the ten Credits and an Unallocated. Strictly increasing in `ticketCount`.
fun requiredPurchaseValue(ticketCount: int, mode: int): coins {
    return roundPurchaseValue(ticketCount, mode) + batchDeployValue() +
        roundStorageReservePerPurchase() +
        jettonTransferValue() +
        vaultSaleValue() +
        accountPurchaseValue();
}

/// TON a buyer attaches to the USDT transfer of a direct purchase: requiredPurchaseValue() as the
/// forward TON, and what the two USDT wallets consume on the way (jettonTransferValue()), plus the
/// explicit numbers that the transfer and the notification carry beyond JETTON_TRANSFER_MSG_* (up to
/// 1 600 bits in 2 cells each).
fun buyTransferValue(ticketCount: int, mode: int): coins {
    return requiredPurchaseValue(ticketCount, mode) + jettonTransferValue() +
        2 * selectionForwardValue(ticketCount, mode);
}

// ---------------------------------------------------------------------------------------------
// Factory (src/factory/Factory.tolk): every command is paid from the TON attached to it
// ---------------------------------------------------------------------------------------------

/// The largest Round code and TicketBatch code a round version may have: InitFactory and
/// ProposeVersion refuse larger ones (ERR_FACTORY_CODE_TOO_LARGE). About four times version 1's
/// (Round: 82_179 bits in 145 cells; TicketBatch: 4_326 bits in 11 cells): a new round version is
/// the only way the system can change, so it gets room. They bound a round's deploy and
/// RegisterVersion, which the Factory prices for them, and what a version adds to the Factory's and
/// the Vault's storage. At the caps every message stays within the network's limits (config 43): the
/// owner's ProposeVersion is a 49_498-byte BoC, inside one external message to its wallet (65_535);
/// a deployment with version 1's codes at the caps would not be (72_178 bytes; the real one is 34_048).
/// With at most MAX_VERSIONS versions (params.tolk), all at the caps, the Factory's account holds
/// 22_194 cells and the Vault's 20_750, about a third of the network's max_acc_state_cells (65_536).
const MAX_ROUND_CODE_BITS = 350_000
const MAX_ROUND_CODE_CELLS = 640
const MAX_BATCH_CODE_BITS = 20_000
const MAX_BATCH_CODE_CELLS = 50

/// A round's deploy: the Round's StateInit (its code and its data) and InitRound with the TicketBatch
/// code in a ref; besides the two codes, the StateInit, data and body cells (Factory: 978 bits in 2
/// cells).
const ROUND_DEPLOY_MSG_BITS = MAX_ROUND_CODE_BITS + MAX_BATCH_CODE_BITS + 1_500
const ROUND_DEPLOY_MSG_CELLS = MAX_ROUND_CODE_CELLS + MAX_BATCH_CODE_CELLS + 3
/// RegisterVersion: 80 bits and the round code in a ref.
const REGISTER_VERSION_MSG_BITS = MAX_ROUND_CODE_BITS + 100
const REGISTER_VERSION_MSG_CELLS = MAX_ROUND_CODE_CELLS
/// The Vault's deploy at InitFactory: its StateInit (Vault code: 108_879 bits in 166 cells, plus data)
/// and InitVault carrying UserAccount code (38_796 / 66), version 1 Round code (up to MAX_ROUND_CODE_*),
/// and LOTTON minter code & metadata (11_996 / 24 and 933 / 12): 511_215 bits in 909 cells at the caps,
/// or 160_053 bits in 266 cells besides version 1's real Round code. InitFactory measures the message and
/// refuses a larger one, so that the deploy is never priced short.
const VAULT_DEPLOY_MSG_BITS = MAX_ROUND_CODE_BITS + 170_000
const VAULT_DEPLOY_MSG_CELLS = MAX_ROUND_CODE_CELLS + 280

/// How long InitFactory prepays the Factory's storage, and ProposeVersion that of each version's codes
/// on the Factory and on the Vault: a version stays stored for good, so the owner who adds it pays
/// for it, not the Factory's or the Vault's reserve, and for as long as the deployment prepaid theirs,
/// so that a version never shortens either's horizon (100 years): the Factory lives at least that long
/// on its own TON, with version 1 at the caps or not, and after any version.
const FACTORY_STORAGE_SECONDS = 100 * YEAR
/// How long InitFactory prepays the Vault's own storage at its deployed size (VAULT_BASE_STORAGE_* and
/// version 1's round code, priced at the caps): the Vault lives at least that long on its own TON
/// (100-year prepaid storage horizon).
const VAULT_STORAGE_SECONDS = 100 * YEAR
/// The Vault's account besides its version 1 round code and its entry: its code, the UserAccount code,
/// the LOTTON jetton cell, its links and maps (Vault: 148_146 bits in 233 cells with version 1's real
/// codes, 149_308 / 236 with a round code at the caps).
const VAULT_BASE_STORAGE_BITS = 200_000
const VAULT_BASE_STORAGE_CELLS = 300
/// The Factory's account besides its versions' codes: its code and its data (Factory: code 31_744 bits
/// in 50 cells, account 33_027 / 54 with version 1's real codes; the 16 cells above it, and the version
/// entry's two, are the headroom of its 100 years: 109.5 years with the real codes, 102.7 at the caps).
const FACTORY_BASE_STORAGE_BITS = 40_000
const FACTORY_BASE_STORAGE_CELLS = 70
/// A version's entries besides its codes, on the Factory and on the Vault alike: a key added to a
/// dictionary adds at most two cells (its leaf and one fork), and a version adds one key to `versions`
/// and one to `versionFrom` (its first round) on each (Factory and Vault: 45 bits in 4 cells each).
const FACTORY_VERSION_ENTRY_BITS = 1_000
const FACTORY_VERSION_ENTRY_CELLS = 4
const VAULT_VERSION_ENTRY_BITS = 1_000
const VAULT_VERSION_ENTRY_CELLS = 4

/// Factory handling InitFactory: measuring the version's codes and the Vault's deploy (each cell
/// loaded costs gas), storing its state and the deploy (Factory: 59_809 with version 1's codes,
/// 125_884 with codes at their caps, 1.27x; 56_522 and 122_722 before the security review's fixes and
/// the prepaid rent).
const FACTORY_DEPLOY_GAS = 160_000
/// Factory handling OpenRound: the active version, the Round's deploy, RoundOpened, RoundCreated and
/// the change (Factory: 16_509 with no version pending; 35_012 walking past MAX_VERSIONS - 1 = 31
/// pending versions; at its dearest 36_224, the first round on a version just become active, version
/// 2 with the 30 after it pending, which adds the version's first round to versionFrom: 1.33x).
const FACTORY_OPEN_ROUND_GAS = 48_000
/// Factory handling ProposeVersion with codes at their caps: measuring them, the new version,
/// RegisterVersion, VersionProposed and the change (Factory: 82_833, 1.33x).
const FACTORY_PROPOSE_GAS = 110_000
/// Factory handling AnnounceRound or AnnounceVersion (Factory: 6_763, 7_338 with 32 versions).
const FACTORY_ANNOUNCE_GAS = 15_000
/// Factory handling TransferOwnership, AcceptOwnership or RenounceOwnership (Factory: 7_065, 6_982,
/// 7_039).
const FACTORY_OWNERSHIP_GAS = 15_000

/// Storage of `bits` in `cells` for FACTORY_STORAGE_SECONDS.
fun factoryStorageFee(bits: int, cells: int): coins {
    return calculateStorageFee(BASECHAIN, FACTORY_STORAGE_SECONDS, bits, cells);
}

/// What InitFactory leaves on the Factory: FACTORY_STORAGE_SECONDS of its storage with version 1,
/// whose codes are `codeBits` in `codeCells` (both codes together).
fun factoryReserveValue(codeBits: int, codeCells: int): coins {
    return factoryStorageFee(
        FACTORY_BASE_STORAGE_BITS + codeBits + FACTORY_VERSION_ENTRY_BITS,
        FACTORY_BASE_STORAGE_CELLS + codeCells + FACTORY_VERSION_ENTRY_CELLS,
    );
}

/// What InitFactory funds the Vault with beyond vaultInitValue(), its own storage reserve:
/// VAULT_STORAGE_SECONDS of the Vault with version 1's round code of `codeBits` in `codeCells`.
fun vaultReserveValue(codeBits: int, codeCells: int): coins {
    return calculateStorageFee(
        BASECHAIN,
        VAULT_STORAGE_SECONDS,
        VAULT_BASE_STORAGE_BITS + codeBits + VAULT_VERSION_ENTRY_BITS,
        VAULT_BASE_STORAGE_CELLS + codeCells + VAULT_VERSION_ENTRY_CELLS,
    );
}

/// What ProposeVersion leaves on the Factory: FACTORY_STORAGE_SECONDS of a version whose codes are
/// `codeBits` in `codeCells` (both codes together).
fun factoryVersionStorageValue(codeBits: int, codeCells: int): coins {
    return factoryStorageFee(
        codeBits + FACTORY_VERSION_ENTRY_BITS,
        codeCells + FACTORY_VERSION_ENTRY_CELLS,
    );
}

/// The value of the RegisterVersion that ProposeVersion sends for a round code of `codeBits` in
/// `codeCells`: factoryCommandValue() and FACTORY_STORAGE_SECONDS of the code on the Vault, which
/// keeps all of it as the code's storage reserve.
fun registerVersionValue(codeBits: int, codeCells: int): coins {
    return factoryCommandValue() +
        factoryStorageFee(
            codeBits + VAULT_VERSION_ENTRY_BITS,
            codeCells + VAULT_VERSION_ENTRY_CELLS,
        );
}

/// TON InitFactory must bring at least (else the Factory refuses it and stays uncreated): the
/// Factory's gas, its storage reserve, the Vault's deploy, what InitVault must bring (vaultInitValue)
/// and the Vault's storage reserve (vaultReserveValue). Everything beyond what the Factory keeps goes
/// to the Vault, which keeps what its initialisation does not spend as its storage reserve. Priced for
/// codes at their caps (with smaller codes the Factory keeps less and the Vault gets the rest).
fun factoryDeployValue(): coins {
    return gasValue(FACTORY_DEPLOY_GAS) +
        factoryReserveValue(
            MAX_ROUND_CODE_BITS + MAX_BATCH_CODE_BITS,
            MAX_ROUND_CODE_CELLS + MAX_BATCH_CODE_CELLS,
        ) +
        forwardValue(VAULT_DEPLOY_MSG_BITS, VAULT_DEPLOY_MSG_CELLS) +
        vaultInitValue() +
        vaultReserveValue(MAX_ROUND_CODE_BITS, MAX_ROUND_CODE_CELLS);
}

/// What the Factory attaches to InitRound: 1.5 x roundInitValue() at the Factory's prices, what InitRound
/// runs on and ROUND_RESERVE_SECONDS of the Round's storage. The Round requires only
/// what it runs on (roundInitCoreValue(), about a 76th of this since the 10-year prepaid rent, a 224th at
/// 30 years, a sixteenth before), so it still takes it if the network's gas and forward prices rise up to
/// about 75 times between the Factory's transaction and the Round's, any rise of storage prices included (a
/// refused InitRound would leave a round the Vault knows but that never opens, and nothing can resend it).
/// The Round keeps the rest as rent reserve.
fun roundDeployValue(): coins {
    return roundInitValue() * 3 / 2;
}

/// TON OpenRound must bring (else the Factory refuses it and nothing changes): the Factory's gas, the
/// Round's deploy with roundDeployValue(), RoundOpened to the Vault with factoryCommandValue() (exact:
/// a refused one is repaired by AnnounceRound), the RoundCreated event and the change back to the
/// owner.
fun openRoundValue(): coins {
    return gasValue(FACTORY_OPEN_ROUND_GAS) +
        forwardValue(ROUND_DEPLOY_MSG_BITS, ROUND_DEPLOY_MSG_CELLS) +
        roundDeployValue() +
        forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS) +
        factoryCommandValue() +
        forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS) +
        forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
}

/// TON ProposeVersion must bring (else the Factory refuses it and nothing changes): the Factory's gas,
/// the version's storage on the Factory, RegisterVersion with the code's storage on the Vault, the
/// VersionProposed event and the change back to the owner. Priced for codes at their caps; what a
/// smaller version does not need comes back.
fun proposeVersionValue(): coins {
    return gasValue(FACTORY_PROPOSE_GAS) +
        factoryVersionStorageValue(
            MAX_ROUND_CODE_BITS + MAX_BATCH_CODE_BITS,
            MAX_ROUND_CODE_CELLS + MAX_BATCH_CODE_CELLS,
        ) +
        forwardValue(REGISTER_VERSION_MSG_BITS, REGISTER_VERSION_MSG_CELLS) +
        registerVersionValue(MAX_ROUND_CODE_BITS, MAX_ROUND_CODE_CELLS) +
        forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS) +
        forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
}

/// TON AnnounceRound and AnnounceVersion must bring (else the Factory refuses them): the Factory's gas,
/// the dearer of the two messages (RegisterVersion carries the round code) with factoryCommandValue(),
/// and the change back to the caller.
fun announceValue(): coins {
    return gasValue(FACTORY_ANNOUNCE_GAS) +
        forwardValue(REGISTER_VERSION_MSG_BITS, REGISTER_VERSION_MSG_CELLS) +
        factoryCommandValue() +
        forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
}

/// TON TransferOwnership, AcceptOwnership and RenounceOwnership must bring: the Factory's gas, the
/// ownership event and the change back to the sender.
fun ownershipValue(): coins {
    return gasValue(FACTORY_OWNERSHIP_GAS) + forwardValue(EVENT_MSG_BITS, EVENT_MSG_CELLS) +
        forwardValue(SMALL_MSG_BITS, SMALL_MSG_CELLS);
}
