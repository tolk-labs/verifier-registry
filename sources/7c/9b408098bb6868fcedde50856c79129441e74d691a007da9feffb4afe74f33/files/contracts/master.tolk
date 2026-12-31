// Dictator Reward (DTR) jetton master (TEP-74 / TEP-89). No admin, from birth.
// Launch (once, by anyone: every parameter is already fixed by the address) mints the whole supply:
//   50M into the locker (forever) and 50M to the team wallet, which brings them to DeDust;
//   deploys the locker and the rewards contract; opens the official DeDust CPMM v2 pool DTR/GRAM, empty, where only the
//   team wallet can make the first deposit. After that the supply can only go down (burn).
tolk 1.5

import "@stdlib/gas-payments"
import "common"

const DEDUST_NOT_UNINITIALIZED = 20       // DeDust error: the pool is already initialised

struct Codes {
    wallet: cell                            // holders' wallet
    poolWallet: cell                        // the pool's wallet (tax)
    rewards: cell
    more: Cell<MoreCodes>
}
struct MoreCodes {
    pool: cell                              // DeDust CPMM v2 pool code (a library cell)
    locker: cell
}

struct Setup {
    team: address
    keeper: address                       // first keeper of the rewards contract
    keys: Cell<PqKeys>                      // first post-quantum keys of the rewards contract
    content: cell
    codes: Cell<Codes>
}

struct MasterStorage {
    launched: bool
    totalSupply: coins
    setup: Cell<Setup>
    cfg: Cell<WalletCfg>?                   // set by Launch
}

fun MasterStorage.load(): MasterStorage {
    return MasterStorage.fromCell(contract.getData());
}

type MasterMessage = Launch | RetryPoolInit | BurnNotificationForMinter | RequestWalletAddress | DedustInitResult

fun onInternalMessage(in: InMessage) {
    val msg = lazy MasterMessage.fromSlice(in.body);
    match (msg) {
        Launch => {
            var s = MasterStorage.load();
            assert (!s.launched) throw ERR_STATE;
            assert (in.valueCoins >= LAUNCH_VALUE) throw ERR_VALUE;
            launch(mutate s, msg.queryId, in.senderAddress);
        }

        RetryPoolInit => {
            val s = MasterStorage.load();
            assert (s.launched) throw ERR_STATE;
            assert (in.valueCoins >= POOL_INIT_VALUE) throw ERR_VALUE;
            sendPoolInit(s.setup.load(), msg.queryId, 0);
        }

        BurnNotificationForMinter => {
            var s = MasterStorage.load();
            assert (s.launched) throw ERR_UNAUTHORIZED;
            assert (in.senderAddress == walletOf(s, msg.burnInitiator)) throw ERR_UNAUTHORIZED;
            s.totalSupply -= msg.jettonAmount;
            contract.setData(s.toCell());
            val back = msg.sendExcessesTo == null ? msg.burnInitiator : msg.sendExcessesTo!;
            createMessage({ bounce: BounceMode.NoBounce, value: 0, dest: back, body: ReturnExcessesBack { queryId: msg.queryId } })
                .send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_IGNORE_ERRORS);
        }

        RequestWalletAddress => {
            assert (in.valueCoins > in.originalForwardFee + calculateGasFee(BASECHAIN, 8000)) throw ERR_VALUE;
            val s = MasterStorage.load();
            var wallet: address? = null;
            if (s.launched && msg.ownerAddress.getWorkchain() == BASECHAIN) {
                wallet = walletOf(s, msg.ownerAddress);
            }
            createMessage({
                bounce: BounceMode.NoBounce,
                value: 0,
                dest: in.senderAddress,
                body: ResponseWalletAddress {
                    queryId: msg.queryId,
                    jettonWalletAddress: wallet,
                    ownerAddress: msg.includeOwnerAddress ? msg.ownerAddress.toCell() : null,
                }
            }).send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }

        DedustInitResult => {
            val s = MasterStorage.load();
            assert (s.launched) throw ERR_UNAUTHORIZED;
            val pool = s.cfg!.load().pool;
            assert (in.senderAddress == pool) throw ERR_UNAUTHORIZED;
            if (msg.exitCode == DEDUST_NOT_UNINITIALIZED) {
                // somebody opened the pool before us: if it is stuck waiting for its DTR wallet, tell it
                // (a complete pool refuses the answer, harmless)
                createMessage({
                    bounce: BounceMode.NoBounce,
                    value: 0,
                    dest: pool,
                    body: ResponseWalletAddress { queryId: msg.queryId, jettonWalletAddress: walletOf(s, pool), ownerAddress: null }
                }).send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
            }
        }

        else => {
            // plain GRAM is accepted (storage top-up)
            assert (in.body.isEmpty() || in.body.preloadUint(32) == 0xd53276db) throw ERR_UNKNOWN_OP;
        }
    }
}

fun onBouncedMessage(in: InMessageBounced) {
}

fun walletOf(s: MasterStorage, owner: address): address {
    val cfg = s.cfg!.load();
    if (owner == cfg.pool) {
        return cfg.poolWallet;
    }
    return walletDeploy(owner, s.cfg!, s.setup.load().codes.load().wallet).calculateAddress();
}

fun launch(mutate s: MasterStorage, queryId: uint64, payer: address) {
    val me = contract.getAddress();
    val setup = s.setup.load();
    val codes = setup.codes.load();
    val pool = poolDeployOf(me, setup.team, codes.more.load().pool).calculateAddress();
    val rewards = rewardsDeploy(me, setup.keeper, setup.team, setup.keys, codes.rewards);
    val locker = lockerDeploy(me, setup.team, codes.more.load().locker);
    val rewardsAddress = rewards.calculateAddress();
    val poolWallet = poolWalletDeploy(me, pool, setup.team, rewardsAddress, codes.poolWallet);
    val cfg: WalletCfg = { minter: me, pool: pool, poolWallet: poolWallet.calculateAddress() };
    s.launched = true;
    s.totalSupply = TOTAL_SUPPLY;
    s.cfg = cfg.toCell();
    contract.setData(s.toCell());

    createMessage({ bounce: BounceMode.NoBounce, value: LOCKER_DEPLOY_VALUE, dest: locker }).send(SEND_MODE_PAY_FEES_SEPARATELY);
    createMessage({
        bounce: BounceMode.NoBounce,
        value: REWARDS_DEPLOY_VALUE,
        dest: rewards,
        body: RewardsInit { pool: pool, jettonWallet: walletOf(s, rewardsAddress) }
    }).send(SEND_MODE_PAY_FEES_SEPARATELY);
    createMessage({
        bounce: BounceMode.NoBounce,
        value: POOL_WALLET_DEPLOY_VALUE,
        dest: poolWallet,
        body: PoolWalletInit { cfg: s.cfg!, walletCode: codes.wallet }
    }).send(SEND_MODE_PAY_FEES_SEPARATELY);
    mint(s, codes.wallet, locker.calculateAddress(), LOCKED_SUPPLY, queryId, payer);
    mint(s, codes.wallet, setup.team, TEAM_SUPPLY, queryId, payer);
    sendPoolInit(setup, queryId, POOL_INIT_VALUE);

    reserveGramsOnBalance(STORAGE_RESERVE, RESERVE_MODE_EXACT_AMOUNT);
    createMessage({ bounce: BounceMode.NoBounce, value: 0, dest: payer, body: ReturnExcessesBack { queryId: queryId } })
        .send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
}

fun mint(s: MasterStorage, walletCode: cell, owner: address, amount: coins, queryId: uint64, excessesTo: address) {
    createMessage({
        bounce: BounceMode.NoBounce,
        value: MINT_GAS,
        dest: walletDeploy(owner, s.cfg!, walletCode),
        body: InternalTransferStep {
            queryId: queryId,
            jettonAmount: amount,
            transferInitiator: null,
            sendExcessesTo: excessesTo,
            forwardTonAmount: 0,
            forwardPayload: beginCell().storeBool(false).toSlice(),
        }
    }).send(SEND_MODE_PAY_FEES_SEPARATELY);
}

fun sendPoolInit(setup: Setup, queryId: uint64, value: coins) {
    createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        value: value,
        dest: poolDeployOf(contract.getAddress(), setup.team, setup.codes.load().more.load().pool),
        body: DedustInit { queryId: queryId, customPayload: null }
    }).send(value == 0 ? SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE : SEND_MODE_PAY_FEES_SEPARATELY);
}

// ---------- getters ----------
struct JettonDataReply {
    totalSupply: int
    mintable: bool
    adminAddress: any_address              // addr_none as a slice (TEP-74): a TVM null makes the indexers drop the token
    jettonContent: cell
    jettonWalletCode: cell
}

get fun get_jetton_data(): JettonDataReply {
    val s = MasterStorage.load();
    val setup = s.setup.load();
    return { totalSupply: s.totalSupply, mintable: false, adminAddress: createAddressNone(), jettonContent: setup.content, jettonWalletCode: setup.codes.load().wallet };
}

get fun get_wallet_address(ownerAddress: address): address {
    return walletOf(MasterStorage.load(), ownerAddress);
}

struct TokenInfoReply {
    launched: bool
    pool: address
    rewards: address
    locker: address
    team: address
    buyTaxBps: int
    sellTaxBps: int
    holderShareBps: int
    burnShareBps: int
}

get fun get_reward_token_data(): TokenInfoReply {
    val s = MasterStorage.load();
    val setup = s.setup.load();
    val codes = setup.codes.load();
    val me = contract.getAddress();
    return {
        launched: s.launched,
        pool: poolDeployOf(me, setup.team, codes.more.load().pool).calculateAddress(),
        rewards: rewardsDeploy(me, setup.keeper, setup.team, setup.keys, codes.rewards).calculateAddress(),
        locker: lockerDeploy(me, setup.team, codes.more.load().locker).calculateAddress(),
        team: setup.team,
        buyTaxBps: BUY_TAX_BPS,
        sellTaxBps: SELL_TAX_BPS,
        holderShareBps: HOLDER_SHARE_BPS,
        burnShareBps: BURN_SHARE_BPS,
    };
}
