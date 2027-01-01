// Dictator Reward distributor. Receives 90 % of the tax in DTR (10 % is burned before), sells it for GRAM on the official
// pool, and all the GRAM goes to the holders' pot. The team has no share of the tax.
// - Convert (keeper or team): sells DTR; the GRAM can only come back here.
// - PayHolders (keeper): pays a batch of holders from the pot; batches are numbered, so none can be paid twice.
// - The team can only replace the keeper, or renounce this too. Nobody can withdraw the pot or the DTR.
// - Both orders need, besides the usual wallet, a post-quantum one-time signature: a stolen or quantum-broken wallet key alone
//   cannot touch the pot.
// The split per holder is computed off chain from the balances (keeper/) and is publicly verifiable.
tolk 1.5

import "@stdlib/gas-payments"
import "common"
import "pq"

const OP_PAY_HOLDERS = 0xd7a0b003
const OP_SET_KEEPER = 0xd7a0b004

// text comment of every payout: "reward from Dictator Reward"
const REWARD_COMMENT = stringHexToSlice("000000007265776172642066726f6d204469637461746f7220526577617264")

type RewardsMessage = RewardsInit | Convert | PayHolders | SetKeeper

fun onInternalMessage(in: InMessage) {
    var s = RewardsStorage.fromCell(contract.getData());

    if (s.pool != null && in.senderAddress == s.pool!) {
        takeProceeds(mutate s, in.valueCoins);
        return;
    }

    val msg = lazy RewardsMessage.fromSlice(in.body);
    match (msg) {
        RewardsInit => {
            var l = s.links.load();
            assert (in.senderAddress == l.master && s.pool == null) throw ERR_UNAUTHORIZED;
            s.pool = msg.pool;
            l.jettonWallet = msg.jettonWallet;
            s.links = l.toCell();
            contract.setData(s.toCell());
        }

        Convert => {
            assert (in.senderAddress == s.keeper || (s.team != null && in.senderAddress == s.team!)) throw ERR_UNAUTHORIZED;
            assert (s.pool != null) throw ERR_STATE;
            assert (msg.amount > 0) throw ERR_ZERO;
            assert (in.valueCoins >= CONVERT_VALUE) throw ERR_VALUE;
            val me = contract.getAddress();
            val swap: DedustSwapPayload = { minimalAmountOut: msg.minGramOut, deadline: 0, next: null, partnerAndReferrer: beginCell().storeUint(0, 2).toSlice() };
            val payout: DedustExtendedPayoutConfig = {
                fulfill: { destination: me, extraGas: PROCEEDS_GAS, payload: null, wrapPayload: false },
                reject: { destination: me, extraGas: 0, payload: null, wrapPayload: false },
                excessesTo: in.senderAddress,
            };
            val pay: DedustPayJetton = { paymentPayload: swap.toCell(), payoutConfig: payout.toCell() };
            createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                value: 0,
                dest: s.links.load().jettonWallet!,
                body: AskToTransfer {
                    queryId: msg.queryId,
                    jettonAmount: msg.amount,
                    transferRecipient: s.pool!,
                    sendExcessesTo: in.senderAddress,
                    customPayload: null,
                    forwardTonAmount: CONVERT_FORWARD,
                    forwardPayload: beginCell().storeBool(true).storeRef(pay.toCell()).toSlice(),
                }
            }).send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }

        PayHolders => {
            assert (in.senderAddress == s.keeper) throw ERR_UNAUTHORIZED;
            val order = msg.order.load();
            assert (order.batch == s.nextBatch) throw ERR_BATCH;
            assert (order.total <= s.pot) throw ERR_POT;
            var keys = s.keys.load();
            assert (pqRecover(keys.keeperId, keys.keeperSeq, pqMessage(OP_PAY_HOLDERS, msg.order), msg.signature) == keys.keeperKey) throw ERR_PQ_SIGNATURE;
            keys.keeperSeq += 1;
            keys.keeperKey = order.nextKey;
            s.keys = keys.toCell();
            var total = 0;
            var count = 0;
            var r = order.payouts.findFirst();
            while (r.isFound) {
                val amount = r.loadValue();
                assert (amount > 0) throw ERR_ZERO;
                total += amount;
                count += 1;
                assert (count <= MAX_PAYOUTS && r.getKey().getWorkchain() == BASECHAIN) throw ERR_PARAMS;
                createMessage({ bounce: BounceMode.NoBounce, value: amount, dest: r.getKey(), body: UnsafeBodyNoRef { forceInline: REWARD_COMMENT } }).send(SEND_MODE_PAY_FEES_SEPARATELY);
                r = order.payouts.iterateNext(r);
            }
            assert (total > 0) throw ERR_ZERO;
            assert (total == order.total) throw ERR_PARAMS;
            s.pot -= total;
            s.nextBatch += 1;
            var t = s.totals.load();
            t.paidHolders += total;
            s.totals = t.toCell();
            contract.setData(s.toCell());
            // fees and gas are paid by the keeper's message: if it is too small the whole batch fails and nothing changes
            reserveGramsOnBalance(contract.getOriginalBalance() - in.valueCoins - total, RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL);
            createMessage({ bounce: BounceMode.NoBounce, value: 0, dest: in.senderAddress, body: ReturnExcessesBack { queryId: msg.queryId } })
                .send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
        }

        SetKeeper => {
            assert (s.team != null && in.senderAddress == s.team!) throw ERR_UNAUTHORIZED;
            val order = msg.order.load();
            var keys = s.keys.load();
            assert (pqRecover(keys.teamId, keys.teamSeq, pqMessage(OP_SET_KEEPER, msg.order), msg.signature) == keys.teamKey) throw ERR_PQ_SIGNATURE;
            if (order.keeper == null) {
                s.team = null;
            } else {
                // the counter restarts from 0: with the same chain, keys already used would sign again
                assert (order.keeperId != keys.keeperId) throw ERR_PARAMS;
                s.keeper = order.keeper!;
                keys.keeperId = order.keeperId;
                keys.keeperKey = order.keeperKey;
                keys.keeperSeq = 0;
                keys.teamSeq += 1;
                keys.teamKey = order.nextTeamKey;
                s.keys = keys.toCell();
            }
            contract.setData(s.toCell());
            reserveGramsOnBalance(contract.getOriginalBalance() - in.valueCoins, RESERVE_MODE_AT_MOST);
            createMessage({ bounce: BounceMode.NoBounce, value: 0, dest: in.senderAddress, body: ReturnExcessesBack { queryId: msg.queryId } })
                .send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
        }

        else => {
            // DTR notifications, excesses and plain GRAM (storage top-up) are accepted
        }
    }
}

// a bounced Convert: the DTR never left the wallet, the gas stays here as storage
fun onBouncedMessage(in: InMessageBounced) {
}

fun takeProceeds(mutate s: RewardsStorage, value: coins) {
    if (value <= PROCEEDS_GAS) {
        return;
    }
    val gram = value - PROCEEDS_GAS;
    s.pot += gram;
    var t = s.totals.load();
    t.received += gram;
    s.totals = t.toCell();
    contract.setData(s.toCell());
}

struct RewardsReply {
    pot: int
    nextBatch: int
    received: int
    paidHolders: int
    keeper: address
    team: address?
    pool: address?
    jettonWallet: address?
}

get fun get_pq_keys(): PqKeys {
    return RewardsStorage.fromCell(contract.getData()).keys.load();
}

get fun get_rewards_data(): RewardsReply {
    val s = RewardsStorage.fromCell(contract.getData());
    val l = s.links.load();
    val t = s.totals.load();
    return {
        pot: s.pot, nextBatch: s.nextBatch, received: t.received, paidHolders: t.paidHolders,
        keeper: s.keeper, team: s.team, pool: s.pool, jettonWallet: l.jettonWallet,
    };
}
