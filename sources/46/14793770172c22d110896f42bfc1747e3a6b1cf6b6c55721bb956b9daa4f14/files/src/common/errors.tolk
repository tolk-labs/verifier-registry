// Copyright (c) 2026 Lotton (lotton.io).
// Licensed under the Lotton Source-Available Audit License 1.0 (see LICENSE).
// Lotton exit-code ranges. Definitions for the dispatcher live in src/dispatcher/errors.tolk.
// The exit code identifies the unit that raised it:
//
//   300-399  common (src/common)
//   400-499  UserAccount
//   500-599  Vault
//   600-699  TicketBatch
//   700-799  Round
//   800-899  Factory
//   900-999  drand
// 1000-1099  Dispatcher (currently 1001-1021)
// TVM reserves exit codes 0-127 (Tolk itself throws 0, 5, 9 and 63) and docs.ton.org leaves
// 256-65535 free for contracts, so every range starts at 300 or above. The vendored LOTTON jetton
// (src/jetton) keeps its own upstream codes (47-49, 72-74, 333, 0xFFFF); they are raised only by the
// LOTTON minter and wallets, never by a Lotton contract.
//
// Add a code to its unit's range when the unit first throws it; never reuse or renumber a code.
// ---------------------------------------------------------------------------------------------
// UserAccount (src/account/UserAccount.tolk)
// ---------------------------------------------------------------------------------------------

/// Purchase, DebitForPurchase or Recredit from an address other than the account's Vault.
const ERR_NOT_VAULT = 401
/// Credit, BindRequest or BindResponse from an address that is not the UserAccount of the owner the
/// message names; a BindResponse also from any account other than the referrer being bound to.
const ERR_NOT_ACCOUNT = 402
/// Activate, Withdraw, ClaimLotton or BuyWithBalance from anyone but the account's owner.
const ERR_NOT_OWNER = 403
/// Credit for a level outside 1..10.
const ERR_BAD_LEVEL = 404
/// The message carries less TON than its handling needs (src/common/fees.tolk).
const ERR_LOW_VALUE = 405
/// Withdraw of less than MIN_WITHDRAW_USDT.
const ERR_BELOW_MIN_WITHDRAW = 406
/// Withdraw, ClaimLotton or BuyWithBalance of more than the balance it draws on.
const ERR_INSUFFICIENT_BALANCE = 407
/// ClaimLotton or BuyWithBalance of nothing.
const ERR_ZERO_AMOUNT = 408
/// BindRequest to an account that cannot be a referrer: Unbound (not yet bound, nor made Root by its
/// owner's Activate{null}) or itself binding (only Bound and Root accounts are
/// referrers).
const ERR_NOT_FINAL_REFERRER = 409
/// RetryCredits on an account with no bounced credit and no bind to resend.
const ERR_NOTHING_TO_RETRY = 410
/// A message the account does not handle (plain TON and text comments are accepted as top-ups).
const ERR_UNKNOWN_MESSAGE = 411

// ---------------------------------------------------------------------------------------------
// Vault (src/vault/Vault.tolk). The Vault never throws on a USDT notification from its own wallet,
// on DebitFailed or on Unallocated; it refuses a WithdrawRequest, ClaimLottonRequest or balance-only
// DebitDone by throwing, so that the account's rich bounce gives the debit back.
// ---------------------------------------------------------------------------------------------

/// InitVault or RegisterVersion from anyone but the Vault's Factory.
const ERR_NOT_FACTORY = 501
/// InitVault to a Vault that is already initialised.
const ERR_ALREADY_INITIALIZED = 502
/// A message that needs the Vault's state, before InitVault.
const ERR_NOT_INITIALIZED = 503
/// WithdrawRequest, ClaimLottonRequest or DebitDone from an address that is not the UserAccount of
/// the owner it names.
const ERR_SENDER_NOT_ACCOUNT = 504
/// The message carries less TON than its handling needs (src/common/fees.tolk).
const ERR_VAULT_LOW_VALUE = 505
/// A payout or a balance-assisted purchase of more than the pool holds (for LOTTON: more than the
/// pool holds on hand, while a mint of the Vault's own partner budget is undelivered).
const ERR_POOL_SHORT = 506
/// A payout to, a purchase for, or a treasury at an address outside the basechain.
const ERR_NOT_BASECHAIN = 507
/// A balance-only purchase for a round version that is not registered or not yet active.
const ERR_UNKNOWN_ROUND = 508
/// A balance-only purchase whose ticket selection is empty or above its limit.
const ERR_BAD_SELECTION = 509
/// ChangeTreasury from anyone but the current treasury.
const ERR_NOT_TREASURY = 510
/// RegisterVersion of a version number that is already registered.
const ERR_VERSION_EXISTS = 511
/// SweepOwners while the owners' free share holds nothing that can be sent.
const ERR_NOTHING_TO_SWEEP = 512
/// RetryUndelivered for a buyer with nothing undelivered.
const ERR_NOTHING_UNDELIVERED = 513
/// A payout or purchase before the Vault has learnt the jetton wallet it would pay from.
const ERR_WALLET_UNKNOWN = 514
/// A WithdrawRequest or ClaimLottonRequest of nothing.
const ERR_VAULT_ZERO_AMOUNT = 515
/// A message the Vault does not handle (plain TON, text comments and TopUp are accepted).
const ERR_VAULT_UNKNOWN_MESSAGE = 516
/// RoundOpened for a round other than the next one in sequence.
const ERR_ROUND_OUT_OF_SEQUENCE = 517
/// RoundOpened for a version that is not registered or not yet active.
const ERR_VERSION_INACTIVE = 518
/// DiscoverWallets while the Vault already knows both its wallets.
const ERR_WALLETS_KNOWN = 519
/// A WithdrawRequest whose cashback part does not fit below the kind in its transfer's query_id
/// (2^VAULT_TRANSFER_KIND_SHIFT units, over a trillion USDT): refused, so the bounce gives it back; a
/// withdrawal of less goes through.
const ERR_CASHBACK_TOO_LARGE = 520

// ---------------------------------------------------------------------------------------------
// TicketBatch (src/ticket/TicketBatch.tolk). A receipt throws only before it sends anything: a
// refused InitBatch or ClaimWin changes nothing and sends nothing but the bounce.
// ---------------------------------------------------------------------------------------------

/// InitBatch from anyone but the receipt's Round (the round in its deploy-time data).
const ERR_BATCH_NOT_ROUND = 601
/// InitBatch to a receipt that already holds its owner and numbers.
const ERR_BATCH_INITIALIZED = 602
/// ClaimWin to a receipt whose deploy carried no valid InitBatch: it holds no numbers.
const ERR_BATCH_NOT_INITIALIZED = 603
/// ClaimWin with less TON than claimWinValue() (src/common/fees.tolk): its proof could not be handled.
const ERR_BATCH_LOW_VALUE = 604
/// ClaimWin for a number the receipt does not hold.
const ERR_NUMBER_NOT_HELD = 605
/// A message the receipt does not handle (plain TON and text comments are accepted as top-ups).
const ERR_BATCH_UNKNOWN_MESSAGE = 606

// ---------------------------------------------------------------------------------------------
// Round (src/round/Round.tolk). The Round never throws on a USDT notification (a purchase it
// refuses is refunded, or kept when its TON cannot pay for that); it refuses any other message by
// throwing before it changes anything, so that the sender's TON bounces back.
// ---------------------------------------------------------------------------------------------

/// InitRound from anyone but the Factory in the Round's data.
const ERR_ROUND_NOT_FACTORY = 701
/// InitRound to a Round that is already initialised.
const ERR_ROUND_INITIALIZED = 702
/// InitRound with terms isValidRound refuses: 10 x price x count != 13 x prize, no tickets, more
/// than MAX_TICKET_COUNT, or a zero price.
const ERR_ROUND_INVALID_TERMS = 703
/// The message carries less TON than its handling needs (src/common/fees.tolk).
const ERR_ROUND_LOW_VALUE = 704
/// Draw, FallbackArm or FallbackDraw while the Round is not waiting for its beacon (state 2).
const ERR_ROUND_NOT_AWAITING_BEACON = 705
/// Draw with a signature that is not drand quicknet's of the Round's drand round (or an exotic cell).
const ERR_ROUND_BAD_SIGNATURE = 706
/// FallbackArm before FALLBACK_DELAY after the scheduled drand time, or FallbackDraw before
/// FALLBACK_ARM_DELAY after FallbackArm.
const ERR_ROUND_FALLBACK_EARLY = 707
/// FallbackArm when the fallback is armed already.
const ERR_ROUND_FALLBACK_ARMED = 708
/// FallbackDraw before FallbackArm.
const ERR_ROUND_FALLBACK_NOT_ARMED = 709
/// WinnerProof while the winning number is not drawn yet, or after the winner is known (state 3).
const ERR_ROUND_NOT_DRAWN = 710
/// WinnerProof from anything but a receipt (TicketBatch) of this Round.
const ERR_ROUND_NOT_BATCH = 711
/// WinnerProof for a number other than the winning one.
const ERR_ROUND_NOT_WINNING_NUMBER = 712
/// Payout before the winner is known (state 4).
const ERR_ROUND_NO_WINNER = 713
/// Payout within PAYOUT_RETRY_INTERVAL of the last one.
const ERR_ROUND_PAYOUT_EARLY = 714
/// A message the Round does not handle (plain TON, text comments, TopUp and excesses are accepted).
const ERR_ROUND_UNKNOWN_MESSAGE = 715

// ---------------------------------------------------------------------------------------------
// Factory (src/factory/Factory.tolk). The Factory refuses a message by throwing before it changes
// or sends anything, so the sender's TON bounces back; it never throws on a bounce.
// ---------------------------------------------------------------------------------------------

/// InitFactory from anyone but the deployer in the Factory's data.
const ERR_FACTORY_NOT_DEPLOYER = 801
/// InitFactory to a Factory that is already initialised.
const ERR_FACTORY_INITIALIZED = 802
/// A message that needs the Factory's state, before InitFactory.
const ERR_FACTORY_NOT_INITIALIZED = 803
/// The message carries less TON than its handling needs (src/common/fees.tolk).
const ERR_FACTORY_LOW_VALUE = 804
/// OpenRound, ProposeVersion, TransferOwnership or RenounceOwnership from anyone but the owner (from
/// everyone once the ownership was renounced).
const ERR_FACTORY_NOT_OWNER = 805
/// AcceptOwnership from anyone but the pending owner (from everyone while there is none).
const ERR_FACTORY_NOT_PENDING_OWNER = 806
/// OpenRound with terms isValidRound refuses: 10 x price x count != 13 x prize, no tickets, more
/// than MAX_TICKET_COUNT, or a zero price.
const ERR_FACTORY_INVALID_TERMS = 807
/// A treasury (InitFactory) or a new owner (TransferOwnership) outside the basechain.
const ERR_FACTORY_NOT_BASECHAIN = 808
/// AnnounceRound for a round the Factory has not opened.
const ERR_FACTORY_UNKNOWN_ROUND = 809
/// AnnounceVersion for a version the Factory does not hold.
const ERR_FACTORY_UNKNOWN_VERSION = 810
/// A version's Round or TicketBatch code above its size cap, or a Vault deploy above the size the
/// deployment is priced for (src/common/fees.tolk).
const ERR_FACTORY_CODE_TOO_LARGE = 811
/// A message the Factory does not handle (plain TON, text comments and TopUp are accepted).
const ERR_FACTORY_UNKNOWN_MESSAGE = 812
/// ProposeVersion once the Factory holds MAX_VERSIONS versions.
const ERR_FACTORY_TOO_MANY_VERSIONS = 813
/// InitFactory whose version 1 or LOTTON jetton codes do not parse (the Vault would refuse them).
const ERR_FACTORY_MALFORMED_DEPLOYMENT = 814

// ---------------------------------------------------------------------------------------------
// drand (src/drand/drand.tolk)
// ---------------------------------------------------------------------------------------------

/// winningNumber was asked for a round with no tickets: a caller bug, never valid input.
const ERR_NO_TICKETS = 901
