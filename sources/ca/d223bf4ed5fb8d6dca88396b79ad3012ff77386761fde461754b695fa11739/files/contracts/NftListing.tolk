import "@stdlib/gas-payments"
import "const"
import "messages"
import "storage"
import "transfers"
import "types"

contract NftListing {
    author: "Marketapp & Getgems"
    version: "0.1.0"
    description: "NFT fixed-price sale and auction with buyout, GRAM or Jetton payments"
    storage: ListingStorage
    incomingMessages: ListingMessage
    incomingExternal: ListingExternalMessage
}

fun ListingStorage.isValid(self): bool {
    // Loaded without `lazy` on purpose: `lazy` does not detect extra data in a cell, and a later strict load would throw.
    val config = self.config.load();
    val market = config.market.load();
    val addressesOk = isBasechain(config.owner) & isBasechain(config.nft) & isBasechain(market.mpFeeAddress) &
        isNullOrBasechain(market.mpAddress) &
        isNullOrBasechain(market.royaltyAddress) &
        isNullOrBasechain(self.jettonMaster);
    val feesOk = (market.mpFeeBps as int + market.royaltyBps as int <= BPS_DENOMINATOR) &
        ((market.royaltyAddress != null) | (market.royaltyBps == 0));
    val termsOk = (self.minBid > 0) & ((self.maxBid == 0) | (self.maxBid >= self.minBid)) &
        ((self.minBid == self.maxBid) == (self.auction == null));
    if (self.auction == null) {
        return addressesOk & feesOk & termsOk;
    }
    val params = self.auction.load();
    return addressesOk & feesOk & termsOk & (params.minStepPercent > 0) & (params.duration > 0);
}

fun splitDeal(amount: coins, mpFeeBps: uint16, royaltyBps: uint16): DealSplit {
    val mpFee = mulDivFloor(amount, mpFeeBps, BPS_DENOMINATOR) as coins;
    val royalty = mulDivFloor(amount, royaltyBps, BPS_DENOMINATOR) as coins;
    return {
        mpFee,
        royalty,
        net: amount - mpFee - royalty,
    };
}

fun isBasechain(addr: address): bool {
    return addr.getWorkchain() == BASECHAIN;
}

@inline_ref
fun isNullOrBasechain(addr: address?): bool {
    return addr == null || isBasechain(addr);
}

@inline_ref
fun saveDeployedAt() {
    var storage = lazy ListingStorage.load();
    if (storage.deployedAt == 0) {
        storage.deployedAt = blockchain.now();
        storage.save();
    }
}

@inline_ref
fun heldForLeader(leader: Cell<Leader>?, isJetton: bool): coins {
    if (leader == null) {
        return 0;
    }
    if (isJetton) {
        return JETTON_BID_DEPOSIT;
    }
    val held = lazy leader.load();
    return held.bid + GRAM_BID_DEPOSIT;
}

// Returns everything held for the displaced leader in one message. Jetton: the deposit is the value of the transfer,
// its rest reaches the leader as excesses.
@inline_ref
fun sendOutbid(leaderCell: Cell<Leader>, jettonWallet: address?, isJetton: bool, queryId: uint64) {
    val leader = lazy leaderCell.load();
    if (isJetton) {
        sendJetton(
            jettonWallet!,
            JETTON_BID_DEPOSIT,
            leader.bid,
            leader.bidder,
            leader.bidder,
            queryId,
            SEND_MODE_PAY_FEES_OR_SKIP,
        );
    } else {
        sendMessage(leader.bidder, leader.bid + GRAM_BID_DEPOSIT, Outbid { queryId }, SEND_MODE_PAY_FEES_OR_BOUNCE);
    }
}

@inline_ref
fun closeListing(status: ListingStatus, buyer: Cell<Leader>?) {
    var storage = lazy ListingStorage.load();
    storage.status = status;
    storage.closedAt = blockchain.now();
    storage.leader = buyer;
    storage.save();
}

// One transaction: refund of the displaced leader, fees, payout and, last, the NFT carrying the rest of the balance.
// The item returns that rest to the initiator as excesses.
@inline_ref
fun executeSale(sale: Sale, preTx: coins) {
    val storage = lazy ListingStorage.load();
    val config = lazy storage.config.load();
    val market = lazy config.market.load();
    val isJetton = storage.jettonMaster != null;
    val split = splitDeal(sale.amount, market.mpFeeBps, market.royaltyBps);
    // The owner's buffer: the balance before this transaction except what belongs to the auction leader.
    val buffer = preTx - heldForLeader(storage.leader, isJetton);
    if (!sale.isFinalize && storage.leader != null) {
        sendOutbid(storage.leader, storage.jettonWallet, isJetton, sale.queryId);
    }

    if (!isJetton) {
        if (split.mpFee > 0) {
            sendGram(market.mpFeeAddress, split.mpFee, SEND_MODE_PAY_FEES_OR_BOUNCE);
        }
        if (split.royalty > 0) {
            sendGram(market.royaltyAddress!, split.royalty, SEND_MODE_PAY_FEES_OR_BOUNCE);
        }
        sendGram(config.owner, split.net + buffer, SEND_MODE_PAY_FEES_OR_BOUNCE);
    } else {
        val wallet = storage.jettonWallet!;
        if (sale.jettonSurplus > 0) {
            sendJettonLeg(wallet, sale.initiator, sale.initiator, sale.jettonSurplus, sale.queryId);
        }
        if (split.mpFee > 0) {
            sendJettonLeg(wallet, market.mpFeeAddress, sale.initiator, split.mpFee, sale.queryId);
        }
        if (split.royalty > 0) {
            sendJettonLeg(wallet, market.royaltyAddress!, sale.initiator, split.royalty, sale.queryId);
        }
        sendJettonLeg(wallet, config.owner, sale.initiator, split.net, sale.queryId);
        if (buffer > 0) {
            sendGram(config.owner, buffer, SEND_MODE_REGULAR + SEND_MODE_IGNORE_ERRORS);
        }
    }

    sendNft(
        config.nft,
        sale.buyer,
        sale.initiator,
        sale.queryId,
        isJetton ? SEND_MODE_CARRY_ALL_OR_SKIP : SEND_MODE_CARRY_ALL_OR_BOUNCE,
    );

    closeListing(
        ListingStatus.Sold,
        Leader {
            bidder: sale.buyer,
            bid: sale.amount,
            bidAt: blockchain.now(),
        }.toCell(),
    );
}

fun sendJettonLeg(wallet: address, destination: address, responseDestination: address, amount: coins, queryId: uint64) {
    sendJetton(
        wallet,
        JETTON_TRANSFER_VALUE,
        amount,
        destination,
        responseDestination,
        queryId,
        SEND_MODE_PAY_FEES_OR_SKIP,
    );
}

// In Active the contract owns the NFT: one transfer carries the NFT and the whole balance. In Waiting the NFT is assumed
// absent; if it did arrive, it is recovered by RescueNft.
@inline_ref
fun executeCancel(response: address?, queryId: uint64) {
    val storage = lazy ListingStorage.load();
    val config = lazy storage.config.load();
    val to = response == null ? config.owner : response;
    if (storage.status == ListingStatus.Waiting) {
        sendExcesses(to, queryId);
    } else {
        sendNft(config.nft, config.owner, to, queryId, SEND_MODE_CARRY_ALL_OR_BOUNCE);
    }
    closeListing(ListingStatus.Cancelled, null);
}

fun acceptBid(bidder: address, amount: coins, queryId: uint64, preTx: coins) {
    var st = lazy ListingStorage.load();
    val params = st.auction!.load();
    val isJetton = st.jettonMaster != null;
    val buffer = preTx - heldForLeader(st.leader, isJetton);

    if (st.leader != null) {
        sendOutbid(st.leader, st.jettonWallet, isJetton, queryId);
    }

    val held = isJetton ? JETTON_BID_DEPOSIT : amount + GRAM_BID_DEPOSIT;
    reserveGramsOnBalance(buffer + held, RESERVE_MODE_EXACT_OR_BOUNCE);
    sendExcesses(bidder, queryId);

    val now = blockchain.now();
    if (st.endTime == 0) {
        st.startedAt = now;
        st.endTime = now + params.duration;
    }
    st.endTime = max(st.endTime, now + params.extendTime);
    st.leader = Leader {
        bidder,
        bid: amount,
        bidAt: now,
    }.toCell();
    var next = mulDivCeil(amount, 100 + params.minStepPercent, 100) as coins;
    if (st.maxBid > 0 && next > st.maxBid) {
        next = st.maxBid;
    }
    st.minBid = next;
    st.save();
}

// No side effects. Throws on any refusal: a GRAM payment bounces, a Jetton payment is caught and returned.
@inline_ref
fun processPayment(p: Payment): PaymentPlan {
    assert (isBasechain(p.payer) && isBasechain(p.recipient)) throw Err.WrongWorkchain;

    val st = lazy ListingStorage.load();
    if (st.auction == null) {
        assert (p.kind != PaymentKind.Bid) throw Err.NotAuction;
        assert (p.quote >= st.minBid) throw Err.PriceTooLow;
        assert (p.paid >= st.minBid) throw Err.InsufficientValue;
        return { isBid: false, charged: st.minBid };
    }
    assert (st.endTime == 0 || blockchain.now() < st.endTime) throw Err.AuctionEnded;
    if (st.maxBid > 0 && p.quote >= st.maxBid) {
        assert (p.paid >= st.maxBid) throw Err.InsufficientValue;
        return { isBid: false, charged: st.maxBid };
    }
    assert (p.kind != PaymentKind.Buy) throw Err.PriceTooLow;
    assert (p.quote >= st.minBid) throw Err.PriceTooLow;
    assert (p.paid >= p.quote) throw Err.InsufficientValue;
    return { isBid: true, charged: p.quote };
}

@inline_ref
fun executePayment(plan: PaymentPlan, p: Payment, jettonSurplus: coins, preTx: coins) {
    if (plan.isBid) {
        acceptBid(p.payer, plan.charged, p.queryId, preTx);
        return;
    }
    executeSale(
        {
            isFinalize: false,
            amount: plan.charged,
            buyer: p.recipient,
            initiator: p.payer,
            queryId: p.queryId,
            jettonSurplus,
        },
        preTx,
    );
}

@inline_ref
fun handleGramPayment(
    kind: PaymentKind,
    payer: address,
    recipient: address,
    quote: coins?,
    queryId: uint64,
    value: coins,
) {
    val storage = lazy ListingStorage.load();
    assert (storage.status == ListingStatus.Active) throw Err.WrongStatus;
    assert (storage.jettonMaster == null) throw Err.WrongCurrency;
    val reserved = GRAM_SETTLE_GAS + contract.getStoragePaidPayment();
    assert (value > reserved) throw Err.InsufficientValue;
    val paid = value - reserved;
    val p: Payment = {
        kind,
        payer,
        recipient,
        paid,
        quote: quote == null ? paid : quote,
        queryId,
    };
    executePayment(processPayment(p), p, 0, balanceBeforeTx(value));
}

@inline_ref
fun parseJettonIntent(payload: RemainingBitsAndRefs): Buy? {
    var s = payload;
    if (s.isEmpty()) {
        return null;
    }
    if (s.loadBool()) {
        s = s.loadRef().beginParse();
    }
    if (s.remainingBitsCount() == 0) {
        return null;
    }
    if (s.preloadUint(32) == 0) {
        return null;
    }
    return Buy.fromSlice(s);
}

// Never throws: transfer_notification cannot bounce, so a refused payment is returned as a jetton transfer.
@inline_ref
fun handleJettonPayment(wallet: address, value: coins, msg: JettonTransferNotification) {
    val preTx = balanceBeforeTx(value);
    var p: Payment = {
        kind: PaymentKind.Any,
        payer: msg.sender,
        recipient: msg.sender,
        paid: msg.amount,
        quote: msg.amount,
        queryId: msg.queryId,
    };
    var plan: PaymentPlan = { isBid: false, charged: 0 };
    try {
        val storage = lazy ListingStorage.load();
        assert (storage.status == ListingStatus.Active) throw Err.WrongStatus;
        assert (storage.jettonWallet != null && wallet == storage.jettonWallet) throw Err.WrongCurrency;
        val buy = parseJettonIntent(msg.forwardPayload);
        if (buy != null) {
            p.kind = PaymentKind.Buy;
            p.recipient = buy.recipient;
            p.quote = buy.expectedPrice;
        }
        assert (value >= JETTON_SETTLE_GAS + contract.getStoragePaidPayment()) throw Err.InsufficientValue;
        plan = processPayment(p);
    } catch (exitCode) {
        saveDeployedAt();
        returnJetton(
            wallet,
            msg.sender,
            msg.amount,
            msg.queryId,
            exitCode,
            preTx,
        );
        return;
    }
    executePayment(plan, p, p.paid - plan.charged, preTx);
}

@inline_ref
fun checkFinalize(): (coins, coins) {
    val storage = lazy ListingStorage.load();
    assert (storage.auction != null) throw Err.NotAuction;
    assert (storage.status == ListingStatus.Active) throw Err.WrongStatus;
    assert (storage.endTime != 0 && blockchain.now() >= storage.endTime) throw Err.AuctionNotEnded;
    val base = storage.leader == null ? CANCEL_GAS : 0 as coins;
    return (base + contract.getStoragePaidPayment(), heldForLeader(storage.leader, storage.jettonMaster != null));
}

@inline_ref
fun executeFinalize(preTx: coins, queryId: uint64) {
    val storage = lazy ListingStorage.load();
    if (storage.leader == null) {
        executeCancel(null, queryId);
        return;
    }
    val leader = lazy storage.leader.load();
    executeSale(
        {
            isFinalize: true,
            amount: leader.bid,
            buyer: leader.bidder,
            initiator: leader.bidder,
            queryId,
        },
        preTx,
    );
}

fun ListingConfig.isMarket(self, sender: address): bool {
    val market = lazy self.market.load();
    return market.mpAddress != null && sender == market.mpAddress;
}

@inline_ref
fun handleFinalize(sender: address, value: coins, queryId: uint64) {
    val (budget, _) = checkFinalize();
    assert (isBasechain(sender)) throw Err.WrongWorkchain;
    assert (value >= budget) throw Err.InsufficientValue;
    executeFinalize(balanceBeforeTx(value), queryId);
}

@inline_ref
fun handleCancel(sender: address, value: coins, queryId: uint64) {
    val storage = lazy ListingStorage.load();
    val config = lazy storage.config.load();
    assert (sender == config.owner || config.isMarket(sender)) throw Err.Forbidden;
    if (storage.status == ListingStatus.Waiting) {
        val cancelFrom = storage.deployedAt + WAITING_CANCEL_DELAY;
        assert (storage.deployedAt != 0 && blockchain.now() >= cancelFrom) throw Err.CancelTooEarly;
    } else {
        assert (storage.status == ListingStatus.Active) throw Err.WrongStatus;
        assert (storage.leader == null) throw Err.HasBids;
    }
    assert (value >= CANCEL_GAS) throw Err.InsufficientValue;
    executeCancel(sender, queryId);
}

fun assertClosedLongEnough() {
    val storage = lazy ListingStorage.load();
    assert (storage.status == ListingStatus.Sold || storage.status == ListingStatus.Cancelled) throw Err.WrongStatus;
    assert (blockchain.now() >= storage.closedAt + RESCUE_DELAY) throw Err.RescueTooEarly;
}

@inline_ref
fun assertCanRescue(sender: address) {
    val storage = lazy ListingStorage.load();
    val config = lazy storage.config.load();
    assert (config.isMarket(sender)) throw Err.Forbidden;
    assertClosedLongEnough();
}

// The listed NFT can only go to the buyer (Sold) or to the owner (Cancelled).
@inline_ref
fun sendListedNft(sender: address, queryId: uint64) {
    val storage = lazy ListingStorage.load();
    val config = lazy storage.config.load();
    var nftOwner = config.owner;
    if (storage.status == ListingStatus.Sold) {
        val deal = lazy storage.leader!.load();
        nftOwner = deal.bidder;
    }
    sendNft(config.nft, nftOwner, sender, queryId, SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
}

fun makeCurrency(master: address?, wallet: address?): Cell<JettonCurrency>? {
    if (master == null || wallet == null) {
        return null;
    }
    return JettonCurrency { master, wallet }.toCell();
}

fun replyStatus(to: address, queryId: uint64, value: coins) {
    val storage = ListingStorage.load();
    val mode = SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE;
    if (storage.status == ListingStatus.Cancelled) {
        sendMessage(
            to,
            0,
            ListingCancelled {
                queryId,
                closedAt: storage.closedAt,
            },
            mode,
        );
        return;
    }
    val currency = makeCurrency(storage.jettonMaster, storage.jettonWallet);
    if (storage.status == ListingStatus.Sold) {
        val deal = lazy storage.leader!.load();
        val config = lazy storage.config.load();
        val market = lazy config.market.load();
        val sold = ListingSold {
            queryId,
            buyer: deal.bidder,
            amount: deal.bid,
            profit: splitDeal(deal.bid, market.mpFeeBps, market.royaltyBps).net,
            closedAt: storage.closedAt,
            currency,
        };
        sendMessage(to, 0, sold, mode);
        return;
    }
    val open = ListingOpen {
        queryId,
        status: storage.status,
        minBid: storage.minBid,
        maxBid: storage.maxBid,
        endTime: storage.endTime,
        currency,
    };
    reserveGramsOnBalance(balanceBeforeTx(value), RESERVE_MODE_AT_MOST);
    sendMessage(to, 0, open, SEND_MODE_CARRY_ALL_OR_SKIP);
}

fun onInternalMessage(in: InMessage) {
    val msg = lazy ListingMessage.fromSlice(in.body);
    match (msg) {
        DeployGramListing => {
            var storage = lazy ListingStorage.load();
            assert (storage.status == ListingStatus.Waiting) throw Err.WrongStatus;
            assert (storage.jettonMaster == null) throw Err.WrongCurrency;
            if (storage.deployedAt == 0) {
                storage.deployedAt = blockchain.now();
                storage.save();
            }
        }

        DeployJettonListing => {
            var storage = lazy ListingStorage.load();
            assert (storage.status == ListingStatus.Waiting) throw Err.WrongStatus;
            assert (storage.jettonMaster != null) throw Err.WrongCurrency;
            assert (storage.jettonWallet == null) throw Err.JettonWalletAlreadySet;
            val payload = msg.payload.load();
            assert (payload.listingAddress == contract.getAddress()) throw Err.InvalidSignature;
            assert (payload.jettonMaster == storage.jettonMaster) throw Err.InvalidSignature;
            val config = lazy storage.config.load();
            assert (
                isSignatureValid(msg.payload.hash(), msg.signature as slice, config.publicKey)
            ) throw Err.InvalidSignature;
            assert (isBasechain(payload.jettonWallet)) throw Err.WrongWorkchain;
            if (storage.deployedAt == 0) {
                storage.deployedAt = blockchain.now();
            }
            storage.jettonWallet = payload.jettonWallet;
            storage.save();
        }

        OwnershipAssigned => {
            var storage = lazy ListingStorage.load();
            val config = lazy storage.config.load();
            val accepted = in.senderAddress == config.nft && storage.status == ListingStatus.Waiting;
            val walletReady = storage.jettonMaster == null || storage.jettonWallet != null;
            if (!accepted || !walletReady || !isBasechain(msg.prevOwner) || !storage.isValid()) {
                saveDeployedAt();
                reserveGramsOnBalance(balanceBeforeTx(in.valueCoins), RESERVE_MODE_AT_MOST);
                // Refuse the NFT: only the value of the notification is spent, the balance stays.
                sendNft(in.senderAddress, msg.prevOwner, msg.prevOwner, msg.queryId, SEND_MODE_CARRY_ALL_OR_SKIP);
                return;
            }
            val now = blockchain.now();
            storage.status = ListingStatus.Active;
            if (storage.deployedAt == 0) {
                storage.deployedAt = now;
            }
            if (storage.auction != null) {
                val params = lazy storage.auction.load();
                if (!params.delayedStart) {
                    storage.startedAt = now;
                    storage.endTime = now + params.duration;
                }
            }
            storage.save();
        }

        JettonTransferNotification => {
            handleJettonPayment(in.senderAddress, in.valueCoins, msg);
        }

        Buy => {
            handleGramPayment(
                PaymentKind.Buy,
                in.senderAddress,
                msg.recipient,
                msg.expectedPrice,
                msg.queryId,
                in.valueCoins,
            );
        }

        PlaceBid => {
            handleGramPayment(
                PaymentKind.Bid,
                in.senderAddress,
                in.senderAddress,
                msg.amount,
                msg.queryId,
                in.valueCoins,
            );
        }

        Finalize => {
            handleFinalize(in.senderAddress, in.valueCoins, msg.queryId);
        }

        CancelListing => {
            handleCancel(in.senderAddress, in.valueCoins, msg.queryId);
        }

        ChangePrice => {
            var storage = lazy ListingStorage.load();
            val config = lazy storage.config.load();
            assert (in.senderAddress == config.owner) throw Err.Forbidden;
            assert (storage.status == ListingStatus.Active) throw Err.WrongStatus;
            assert (storage.auction == null) throw Err.NotFixedPrice;
            assert (msg.price > 0) throw Err.InvalidPrice;
            storage.minBid = msg.price;
            storage.maxBid = msg.price;
            if (msg.currency == null) {
                storage.jettonMaster = null;
                storage.jettonWallet = null;
            } else {
                val currency = msg.currency.load();
                assert (isBasechain(currency.master) && isBasechain(currency.wallet)) throw Err.WrongWorkchain;
                storage.jettonMaster = currency.master;
                storage.jettonWallet = currency.wallet;
            }
            storage.save();
            reserveGramsOnBalance(balanceBeforeTx(in.valueCoins), RESERVE_MODE_AT_MOST);
            sendExcesses(in.senderAddress, msg.queryId);
        }

        DeliverNft => {
            assertClosedLongEnough();
            sendListedNft(in.senderAddress, msg.queryId);
        }

        GetStatus => {
            saveDeployedAt();
            replyStatus(in.senderAddress, msg.queryId, in.valueCoins);
        }

        RescueNft => {
            assertCanRescue(in.senderAddress);
            val storage = lazy ListingStorage.load();
            val config = lazy storage.config.load();
            if (msg.nft == config.nft) {
                sendListedNft(in.senderAddress, msg.queryId);
                return;
            }
            assert (isBasechain(msg.to)) throw Err.WrongWorkchain;
            sendNft(msg.nft, msg.to, in.senderAddress, msg.queryId, SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }

        RescueJetton => {
            assertCanRescue(in.senderAddress);
            sendJetton(
                msg.wallet,
                0,
                msg.amount,
                msg.to,
                in.senderAddress,
                msg.queryId,
                SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE,
            );
        }

        RescueGram => {
            assertCanRescue(in.senderAddress);
            sendGram(msg.to, 0, SEND_MODE_CARRY_ALL_BALANCE);
        }

        Excesses => {
            saveDeployedAt();
        }

        TextComment => {
            if (msg.text.bitsEqual("cancel".literalSlice())) {
                handleCancel(in.senderAddress, in.valueCoins, 0);
                return;
            }
            if (msg.text.bitsEqual("finish".literalSlice())) {
                handleFinalize(in.senderAddress, in.valueCoins, 0);
                return;
            }
            handleGramPayment(
                PaymentKind.Any,
                in.senderAddress,
                in.senderAddress,
                null,
                0,
                in.valueCoins,
            );
        }

        else => {
            assert (in.body.isEmpty()) throw Err.InvalidMessage;
            handleGramPayment(
                PaymentKind.Any,
                in.senderAddress,
                in.senderAddress,
                null,
                0,
                in.valueCoins,
            );
        }
    }
}

// Permissionless. Every check runs before acceptExternalMessage(): a rejected external costs nothing, an accepted one
// closes the contract.
fun onExternalMessage(inMsg: slice) {
    val msg = lazy ListingExternalMessage.fromSlice(inMsg);
    match (msg) {
        Finalize => {
            val queryId = msg.queryId;
            val (budget, held) = checkFinalize();
            assert (contract.getOriginalBalance() >= held + budget) throw Err.LowBuffer;
            acceptExternalMessage();
            executeFinalize(balanceBeforeTx(0), queryId);
        }

        else => {
            throw Err.InvalidMessage;
        }
    }
}

get fun getListingData(): ListingStorage {
    return ListingStorage.load();
}

get fun getCanonicalAddress(): address {
    val storage = ListingStorage.load();
    return calcListingAddress(contract.getCode(), storage.config, storage.auction);
}

get fun getGasConstants(): GasConstants {
    return {
        gramSettleGas: GRAM_SETTLE_GAS,
        jettonSettleGas: JETTON_SETTLE_GAS,
        gramBidDeposit: GRAM_BID_DEPOSIT,
        jettonBidDeposit: JETTON_BID_DEPOSIT,
        cancelGas: CANCEL_GAS,
    };
}
