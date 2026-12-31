// Dictator Reward (DTR): constants, message layouts and helpers shared by the five contracts.
// One token, no factory, no admin: every number below is compiled into the code and cannot be changed after the launch.
tolk 1.5

import "@stdlib/gas-payments"

const BPS = 10000
const TOTAL_SUPPLY = 100000000000000000            // 100 000 000 DTR, 9 decimals
const LOCKED_SUPPLY = 50000000000000000            // 50 000 000 DTR minted into the locker, forever
const TEAM_SUPPLY = 50000000000000000              // 50 000 000 DTR minted to the team wallet, for the DeDust liquidity

const BUY_TAX_BPS = 1200                           // 12 %
const SELL_TAX_BPS = 1800                          // 18 %
const BURN_SHARE_BPS = 1000                        // of the tax: 10 % burned (in DTR)
const HOLDER_SHARE_BPS = 9000                      //             90 % holders (in GRAM)
const POOL_BASE_FEE_BPS = 50                       // DeDust's own trade fee: 0.5 %
const FULL_LOCK = 10000                            // DeDust lockedLiquidityShare: 100 % of the LP locked forever

// ---------- gas ----------
const STORAGE_RESERVE = 50000000                   // 0.05 GRAM kept by the master
const WALLET_STORAGE = 10000000                    // 0.01 GRAM kept by a jetton wallet
const LOCKER_STORAGE = 50000000                    // 0.05 GRAM kept by the locker
const LAUNCH_VALUE = 1000000000                    // Launch must carry at least 1 GRAM (the rest comes back)
const MINT_GAS = 50000000
const LOCKER_DEPLOY_VALUE = 100000000
const REWARDS_DEPLOY_VALUE = 200000000
const POOL_WALLET_DEPLOY_VALUE = 200000000        // stays there as storage
const POOL_INIT_VALUE = 250000000                  // DeDust v2 Init (as observed on chain)
const TAKE_WALLET_VALUE = 50000000
const FLUSH_GAS = 150000000                        // FlushTax: burn + transfer to the rewards contract
const FLUSH_PART = 50000000
const CONVERT_VALUE = 500000000                    // Convert must carry at least 0.5 GRAM (the rest comes back)
const CONVERT_FORWARD = 300000000                  //   forwarded to the pool with the swap
const PROCEEDS_GAS = 20000000                      //   extra gas the pool adds to the proceeds
const MIN_SELL_FORWARD = 100000000                 // a swap must reach the pool with 0.1 GRAM: see SellGuard in pool-wallet.tolk
const GUARD_TTL = 86400                             // the pool normally answers within seconds
const MAX_PAYOUTS = 200                            // per transaction, within the 1M gas limit with the signature check

// ---------- errors ----------
const ERR_UNAUTHORIZED = 401
const ERR_VALUE = 408
const ERR_STATE = 410
const ERR_ZERO = 412
const ERR_BALANCE = 413
const ERR_ALT_DEX = 414
const ERR_PARAMS = 415
const ERR_NOT_A_SWAP = 417                         // only one-hop swaps can enter the pool
const ERR_POT = 418
const ERR_BATCH = 419
const ERR_PQ_SIGNATURE = 420
const ERR_UNKNOWN_OP = 0xFFFF

// ---------- TEP-74 / TEP-89 jetton messages ----------
type ForwardPayloadRemainder = RemainingBitsAndRefs

struct (0x0f8a7ea5) AskToTransfer {
    queryId: uint64
    jettonAmount: coins
    transferRecipient: address
    sendExcessesTo: address?
    customPayload: cell?
    forwardTonAmount: coins
    forwardPayload: ForwardPayloadRemainder
}

struct (0x178d4519) InternalTransferStep {
    queryId: uint64
    jettonAmount: coins
    transferInitiator: address?            // null only for a mint from the master
    sendExcessesTo: address?
    forwardTonAmount: coins
    forwardPayload: ForwardPayloadRemainder
}

struct (0x7362d09c) TransferNotificationForRecipient {
    queryId: uint64
    jettonAmount: coins
    transferInitiator: address?
    forwardPayload: ForwardPayloadRemainder
}

struct (0xd53276db) ReturnExcessesBack {
    queryId: uint64
}

struct (0x595f07bc) AskToBurn {
    queryId: uint64
    jettonAmount: coins
    sendExcessesTo: address?
    customPayload: cell?
}

struct (0x7bdd97de) BurnNotificationForMinter {
    queryId: uint64
    jettonAmount: coins
    burnInitiator: address
    sendExcessesTo: address?
}

struct (0x2c76b973) RequestWalletAddress {
    queryId: uint64
    ownerAddress: address
    includeOwnerAddress: bool
}

struct (0xd1735400) ResponseWalletAddress {
    queryId: uint64
    jettonWalletAddress: address?
    ownerAddress: Cell<address>?
}

// ---------- Dictator Reward messages ----------
// anyone -> master, once: mints the supply, deploys the locker and the rewards contract, opens the (empty) pool
struct (0xd7a0c001) Launch { queryId: uint64 }
// anyone -> master: opens the pool again if DeDust's Init failed
struct (0xd7a0c002) RetryPoolInit { queryId: uint64 }

// master -> the pool's DTR wallet, once: how to recognise and deploy the holders' wallets
struct (0xd7a0a001) PoolWalletInit {
    cfg: Cell<WalletCfg>
    walletCode: cell
}
// anyone -> the pool's DTR wallet: 10 % of the collected tax is burned, 90 % goes to the rewards contract
struct (0xd7a0a002) FlushTax { queryId: uint64 }

// master -> rewards contract, once
struct (0xd7a0b001) RewardsInit { pool: address; jettonWallet: address }
// keeper / team -> rewards contract: sell collected DTR for GRAM on the official pool
struct (0xd7a0b002) Convert { queryId: uint64; amount: coins; minGramOut: coins }
// keeper -> rewards contract: pay holders out of the pot. Needs the keeper's wallet AND a post-quantum signature (pq.tolk)
struct (0xd7a0b003) PayHolders { queryId: uint64; order: Cell<PayOrder>; signature: cell }
struct PayOrder {
    batch: uint32
    total: coins
    nextKey: uint256                       // the keeper's next one-time key
    payouts: map<address, coins>
}
// team -> rewards contract: replace the keeper, or (keeper = null) renounce this power forever.
// Needs the team wallet AND a post-quantum signature
struct (0xd7a0b004) SetKeeper { queryId: uint64; order: Cell<KeeperOrder>; signature: cell }
struct KeeperOrder {
    keeper: address?
    keeperId: uint128
    keeperKey: uint256                     // the new keeper's one-time key number 0
    nextTeamKey: uint256
}

// one-time keys: the hash of the only key that can sign the next order
struct PqKeys {
    keeperId: uint128
    keeperKey: uint256
    keeperSeq: uint32
    teamId: uint128
    teamKey: uint256
    teamSeq: uint32
}

// immutable, the same for every holder's wallet (part of its address)
struct WalletCfg {
    minter: address
    pool: address
    poolWallet: address                    // the pool's DTR wallet: a separate contract, so the holders' wallets stay small
}

struct WalletStorage {
    jettonBalance: coins
    ownerAddress: address
    cfg: Cell<WalletCfg>
}

// a sell the pool has not answered yet
struct SellGuard {
    net: coins
    tax: coins
    queryId: uint64
    expiresAt: uint32
    excessesTo: address?
}

struct PoolWalletIds {
    minter: address
    pool: address
    team: address
}

struct HolderWallets { cfg: Cell<WalletCfg>; code: cell }

struct PoolWalletStorage {
    jettonBalance: coins                   // what the pool owns and trades
    taxBalance: coins                      // tax not flushed yet
    rewards: address
    ids: Cell<PoolWalletIds>
    holders: Cell<HolderWallets>?          // set by PoolWalletInit
    guards: map<uint64, SellGuard>
}

struct RewardsTotals {
    received: coins                        // GRAM obtained from the tax
    paidHolders: coins
}

struct RewardsLinks {
    master: address
    jettonWallet: address?                 // set by RewardsInit
}

struct RewardsStorage {
    keeper: address
    team: address?                         // null after the renounce
    pool: address?                         // set by RewardsInit
    pot: coins                             // GRAM owed to the holders
    nextBatch: uint32
    links: Cell<RewardsLinks>
    totals: Cell<RewardsTotals>
    keys: Cell<PqKeys>
}

struct LockerStorage { master: address; beneficiary: address }

// ---------- DeDust CPMM v2 (layouts from @dedust/kit 0.0.4, checked against mainnet transactions) ----------
struct (0xde8402ce) DedustInit {
    queryId: uint64
    customPayload: cell?
}

struct (0xce185bd7) DedustInitResult {
    queryId: uint64
    exitCode: int32
    customPayload: cell?
}

struct DedustPayoutOptions {
    destination: address?
    extraGas: coins
    payload: cell?
    wrapPayload: bool
}

@overflow1023_policy("suppress")
struct DedustExtendedPayoutConfig {
    fulfill: DedustPayoutOptions
    reject: DedustPayoutOptions
    excessesTo: address?
}

struct (0xc9a015da) DedustDepositPayload {
    amountX: coins
    amountY: coins
    minimalLiquidity: coins
    lockedLiquidityShare: uint16
}

struct (0xa5a7cbf8) DedustPayNative {
    queryId: uint64
    amount: coins
    paymentPayload: cell
    payoutConfig: Cell<DedustExtendedPayoutConfig>
}

struct (0xcbc33949) DedustPayJetton {
    paymentPayload: cell
    payoutConfig: Cell<DedustExtendedPayoutConfig>
}

struct (0x01) DedustActivationTime { activeSince: uint40 }
struct (0x02) DedustActivationInitiator { initiator: address }

struct DedustPoolConfig {
    assetX: address?                       // null = native GRAM
    assetY: address?                       // the jetton master
    creatorAddress: address?
    baseFeeBps: uint16
    creatorFeeBps: uint16
    depositActivation: Cell<DedustActivationInitiator>?
    swapActivation: Cell<DedustActivationTime>?
    feeIn: uint2                           // 0b01 = fees taken in asset X (GRAM)
    customResolvers: dict
    allowedRewards: dict
}

struct DedustPoolFees {
    protocolFeeX: coins
    protocolFeeY: coins
    creatorFeeX: coins
    creatorFeeY: coins
    xFeePerToken: varuint32
    yFeePerToken: varuint32
}

struct DedustPoolExtra {
    controller: address
    walletsByAssets: dict
    assetsByWallets: dict
    resolutions: dict
}

struct DedustPoolStorage {
    config: Cell<DedustPoolConfig>
    fees: Cell<DedustPoolFees>
    extra: Cell<DedustPoolExtra>
    rewards: dict
    status: uint2
    depositActive: bool
    swapActive: bool
    liquidity: coins
    reserveX: coins
    reserveY: coins
}

struct (0xc442500f) DedustSwapPayload {
    minimalAmountOut: coins
    deadline: uint40
    next: cell?
    partnerAndReferrer: RemainingBitsAndRefs
}

// opcodes that open a trading venue other than the official pool (blocked for tax tokens)
const OP_DEDUST_V2_PAY_JETTON = 0xcbc33949
const OP_DEDUST_V1_SWAP = 0xe3a0d482
const OP_DEDUST_V1_DEPOSIT = 0x40e108d6
const OP_STONFI_V1_SWAP = 0x25938561
const OP_STONFI_V1_PROVIDE = 0xfcf9e58f
const OP_STONFI_V2_SWAP = 0x6664de2a
const OP_STONFI_V2_PROVIDE = 0x37c096df

// ---------- helpers ----------
@inline
fun ceilBps(amount: int, bps: int): int {
    return mulDivCeil(amount, bps, BPS);
}

// first 32 bits of a jetton forward payload (Either inline / ref), or -1 when there are none
fun forwardPayloadOp(payload: slice): int {
    var p = payload;
    if (p.remainingBitsCount() < 1) {
        return -1;
    }
    val inRef = p.loadBool();
    if (inRef) {
        if (p.remainingRefsCount() < 1) {
            return -1;
        }
        var r = p.loadRef().beginParse();
        return r.remainingBitsCount() >= 32 ? r.loadUint(32) : -1;
    }
    return p.remainingBitsCount() >= 32 ? p.loadUint(32) : -1;
}

fun isAltDexOp(op: int): bool {
    return op == OP_DEDUST_V2_PAY_JETTON || op == OP_DEDUST_V1_SWAP || op == OP_DEDUST_V1_DEPOSIT
        || op == OP_STONFI_V1_SWAP || op == OP_STONFI_V1_PROVIDE || op == OP_STONFI_V2_SWAP || op == OP_STONFI_V2_PROVIDE;
}

// ---------- jetton wallet helpers ----------
fun notifyAndReturnExcesses(msgValue: coins, fwdFee: coins, owner: address, queryId: uint64, amount: coins,
                            initiator: address?, excessesTo: address?, forwardTonAmount: coins, forwardPayload: RemainingBitsAndRefs) {
    var rest = msgValue;
    if (forwardTonAmount > 0) {
        rest -= forwardTonAmount + fwdFee;
        val notify = createMessage({
            bounce: BounceMode.NoBounce,
            value: forwardTonAmount,
            dest: owner,
            body: TransferNotificationForRecipient {
                queryId: queryId,
                jettonAmount: amount,
                transferInitiator: initiator,
                forwardPayload: forwardPayload,
            }
        });
        notify.send(SEND_MODE_PAY_FEES_SEPARATELY);
    }
    if (excessesTo != null && rest > 0) {
        val toLeave = contract.getOriginalBalance() - msgValue;
        reserveGramsOnBalance(max(toLeave, WALLET_STORAGE), RESERVE_MODE_AT_MOST);
        val excess = createMessage({
            bounce: BounceMode.NoBounce,
            value: 0,
            dest: excessesTo!,
            body: ReturnExcessesBack { queryId: queryId }
        });
        excess.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
    }
}

// ---------- addresses ----------
fun walletDeploy(owner: address, cfg: Cell<WalletCfg>, code: cell): AutoDeployAddress {
    val d: WalletStorage = { jettonBalance: 0, ownerAddress: owner, cfg: cfg };
    return { stateInit: ContractState { code: code, data: d.toCell() } };
}

fun poolWalletDeploy(minter: address, pool: address, team: address, rewards: address, code: cell): AutoDeployAddress {
    val ids: PoolWalletIds = { minter: minter, pool: pool, team: team };
    val d: PoolWalletStorage = { jettonBalance: 0, taxBalance: 0, rewards: rewards, ids: ids.toCell(), holders: null, guards: createEmptyMap() };
    return { stateInit: ContractState { code: code, data: d.toCell() } };
}

fun rewardsDeploy(master: address, keeper: address, team: address, keys: Cell<PqKeys>, code: cell): AutoDeployAddress {
    val links: RewardsLinks = { master: master, jettonWallet: null };
    val totals: RewardsTotals = { received: 0, paidHolders: 0 };
    val d: RewardsStorage = { keeper: keeper, team: team, pool: null, pot: 0, nextBatch: 0, links: links.toCell(), totals: totals.toCell(), keys: keys };
    return { stateInit: ContractState { code: code, data: d.toCell() } };
}

fun lockerDeploy(master: address, beneficiary: address, code: cell): AutoDeployAddress {
    val d: LockerStorage = { master: master, beneficiary: beneficiary };
    return { stateInit: ContractState { code: code, data: d.toCell() } };
}

// DeDust CPMM v2 pool TOKEN/GRAM of a master (PoolV2.fromConfig of @dedust/kit; checked against mainnet in the tests)
fun poolDeployOf(master: address, team: address, poolCode: cell): AutoDeployAddress {
    val cfg: DedustPoolConfig = {
        assetX: null,
        assetY: master,
        creatorAddress: null,
        baseFeeBps: POOL_BASE_FEE_BPS,
        creatorFeeBps: 0,
        depositActivation: DedustActivationInitiator { initiator: team }.toCell(),
        swapActivation: DedustActivationTime { activeSince: 0 }.toCell(),
        feeIn: 1,
        customResolvers: null,
        allowedRewards: null,
    };
    val fees: DedustPoolFees = { protocolFeeX: 0, protocolFeeY: 0, creatorFeeX: 0, creatorFeeY: 0, xFeePerToken: 0, yFeePerToken: 0 };
    val extra: DedustPoolExtra = { controller: master, walletsByAssets: null, assetsByWallets: null, resolutions: null };
    val storage: DedustPoolStorage = {
        config: cfg.toCell(), fees: fees.toCell(), extra: extra.toCell(), rewards: null,
        status: 0, depositActive: false, swapActive: false, liquidity: 0, reserveX: 0, reserveY: 0,
    };
    return { stateInit: ContractState { code: poolCode, data: storage.toCell() } };
}
