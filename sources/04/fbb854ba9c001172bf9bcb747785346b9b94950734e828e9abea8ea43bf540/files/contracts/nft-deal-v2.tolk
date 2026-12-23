import "@stdlib/gas-payments"
import "deal-signed-payloads"

tolk 1.4.2

enum Status: uint2 {
    Awaiting = 0,
    Completed = 1,
    Cancelled = 2,
    Funded = 3,
}

const OP_NFT_TRANSFER: int = 0x5fcc3d14;

const TOPIC_NFT_TRANSFER_BOUNCED: int = 0x4254424E;

const MONEY_MESSAGE_TOLL = ton("0.015");
const BASE_PAYOUT_GAS = 30000;
const PER_ASSET_PAYOUT_GAS = 5000;
const ASSET_RECEIVE_GAS = 18000;
const ENTRY_WALK_GAS = 800;
const BASE_PAYOUT_MESSAGES = 3;
const MESSAGE_FEE_BITS = 1023;
const ASSET_RESERVE = ton("0.01");
const STORAGE_RESERVE = ton("0.001");

const ERR_PAYLOAD_FOR_ANOTHER_OP = 420;

struct AssetEntry {
    received: bool
    returned: bool
}

struct DealSide {
    ownerAddress: address
    assetCount: uint8
    offchainAssetCount: uint8
    receivedCount: uint8
    paid: coins
    assets: map<uint256, AssetEntry>
}

struct Terms {
    surcharge: coins
    platformFee: coins
    depositPerAsset: coins
    feePerAsset: coins
    surchargeFromInitiator: bool
    lifetime: uint32
}

struct Storage {
    status: Status
    publicKey: uint256
    marketplaceAddress: address
    marketplaceFeeAddress: address
    salt: uint64
    deadline: uint32
    terms: Cell<Terms>
    initiator: Cell<DealSide>
    taker: Cell<DealSide>
}

fun Storage.load() {
    return Storage.fromCell(contract.getData())
}

fun Storage.save(self) {
    contract.setData(self.toCell())
}

struct (0x05138d91) OwnershipAssigned {
    queryId: uint64
    prevOwner: address
    rest: RemainingBitsAndRefs
}

struct (0x20c6b8fa) TopUp {}

struct (0x88103986) CancelDeal {
    queryId: uint64
}

struct (0x5d42014a) TouchDeal {
    queryId: uint64
}

struct (0x3ef2b4c1) FinalizeDeal {
    queryId: uint64
}

struct (0x7a06d5e8) AbortDeal {
    queryId: uint64
}

struct ProxiedMessage {
    mode: uint8
    message: cell
}

struct (0x0000022b) Emergency {
    queryId: uint64
    proxied: Cell<ProxiedMessage>
}

type DealMessage = OwnershipAssigned | TopUp | CancelDeal | TouchDeal | FinalizeDeal | AbortDeal | Emergency

struct (0x4d4b4441) MarkAssets {
    signed: SignedPayload
}

struct (0x4d4b4441) MarkPayload {
    dealAddress: address
    validUntil: uint32
    nfts: map<uint256, bool>
}

struct (0x9d1b4f07) DeclineDeal {
    signed: SignedPayload
}

struct (0x9d1b4f07) DeclinePayload {
    dealAddress: address
    validUntil: uint32
    comment: cell?
}

struct (0xcbaa2f44) ExpireDeal {}

type ExternalMessage = MarkAssets | DeclineDeal | ExpireDeal

struct (0x5fcc3d14) NftTransfer {
    queryId: uint64
    newOwner: address
    responseDestination: address
    customPayload: cell?
    forwardTonAmount: coins
    forwardPayload: cell?
}

@inline
fun handOnValue(terms: Terms): int {
    return terms.depositPerAsset - ASSET_RESERVE;
}

@inline
fun reserveBack(spare: int, side: DealSide, perAsset: int): int {
    return max(0, min(spare, side.receivedCount * perAsset));
}

@inline
fun messageFee(): int {
    return calculateForwardFee(BASECHAIN, MESSAGE_FEE_BITS, 1);
}

@inline
fun assetPayoutGas(): int {
    return calculateGasFeeWithoutFlatPrice(BASECHAIN, PER_ASSET_PAYOUT_GAS) + messageFee();
}

@inline
fun reservePerAsset(makerCancels: bool): int {
    val left = ASSET_RESERVE - calculateGasFee(BASECHAIN, ASSET_RECEIVE_GAS);
    return max(0, makerCancels ? left : left - assetPayoutGas());
}

@inline
fun payoutGas(assetCount: int): int {
    return calculateGasFee(BASECHAIN, BASE_PAYOUT_GAS) + BASE_PAYOUT_MESSAGES * messageFee() + assetCount * assetPayoutGas();
}

@inline
fun sideDue(terms: Terms, side: DealSide, owesSurcharge: bool): int {
    val surchargeDue = owesSurcharge ? terms.surcharge as int : 0;
    return terms.feePerAsset * side.offchainAssetCount + surchargeDue;
}

@inline
fun sideIsFunded(terms: Terms, side: DealSide, owesSurcharge: bool): bool {
    return (side.receivedCount == side.assetCount) & (side.paid >= sideDue(terms, side, owesSurcharge));
}

@inline
fun sideIsEmpty(side: DealSide): bool {
    return (side.receivedCount == 0) & (side.paid == 0);
}

@inline
fun takerStarted(taker: DealSide): bool {
    return (taker.receivedCount > 0) | (taker.paid > 0);
}

@inline
fun takerMayEnter(storage: Storage): bool {
    return (storage.deadline != 0) & (blockchain.now() <= storage.deadline);
}

@inline
fun takerWindowDeadline(deadline: int, terms: Terms): int {
    val opensAt = blockchain.now() + terms.lifetime;
    return opensAt > deadline ? opensAt : deadline;
}

fun hatchIsOpen(storage: Storage): bool {
    if ((storage.status == Status.Completed) | (storage.status == Status.Cancelled)) {
        return true;
    }
    if (storage.status != Status.Awaiting) {
        return false;
    }
    return sideIsEmpty(storage.initiator.load()) & sideIsEmpty(storage.taker.load());
}

@noinline
fun sendMoney(dest: address, amount: int, mode: int) {
    val msg = createMessage({
        bounce: BounceMode.NoBounce,
        value: amount,
        dest: dest,
    });
    msg.send(mode);
}

@noinline
fun transferNft(nftAddress: address, newOwner: address, responseAddress: address, queryId: int,
                value: int, mode: int, bounce: BounceMode) {
    val msg = createMessage({
        bounce,
        value: value,
        dest: nftAddress,
        body: NftTransfer {
            queryId,
            newOwner,
            responseDestination: responseAddress,
            customPayload: null,
            forwardTonAmount: value == 0 ? 0 : 1,
            forwardPayload: null,
        },
    });
    msg.send(mode);
}

@inline
fun returnNft(nftAddress: address, prevOwner: address, queryId: int) {
    transferNft(nftAddress, prevOwner, prevOwner, queryId, 0,
        SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE + SEND_MODE_IGNORE_ERRORS, BounceMode.NoBounce);
}

fun dispatchSideAssets(assets: map<uint256, AssetEntry>, newOwner: address, responseAddress: address, queryId: int, value: int) {
    var entry = assets.findFirst();
    while (entry.isFound) {
        if (entry.loadValue().received) {
            transferNft(address.fromWorkchainAndHash(BASECHAIN, entry.getKey()), newOwner, responseAddress, queryId,
                value, SEND_MODE_PAY_FEES_SEPARATELY, BounceMode.Only256BitsOfBody);
        }
        entry = assets.iterateNext(entry);
    }
}

fun executionPayouts(terms: Terms, initiator: DealSide, taker: DealSide) {
    val surchargeNet = terms.surcharge - terms.platformFee;
    val initiatorSpare = initiator.paid - sideDue(terms, initiator, terms.surchargeFromInitiator);
    val takerSpare = taker.paid - sideDue(terms, taker, !terms.surchargeFromInitiator);
    if (terms.surchargeFromInitiator) {
        return (initiatorSpare, takerSpare + surchargeNet)
    }
    return (initiatorSpare + surchargeNet, takerSpare)
}

fun cancelSpare(terms: Terms, initiator: DealSide, taker: DealSide): int {
    val assetCount = initiator.receivedCount + taker.receivedCount;
    val takerAmount = taker.paid + terms.feePerAsset * taker.receivedCount;

    val walkGas = calculateGasFeeWithoutFlatPrice(BASECHAIN, ENTRY_WALK_GAS * (initiator.assetCount + taker.assetCount));

    return contract.getOriginalBalance()
        - assetCount * handOnValue(terms) - payoutGas(assetCount) - walkGas - STORAGE_RESERVE - takerAmount;
}

fun makerSideSpare(terms: Terms, initiator: DealSide): int {
    return contract.getOriginalBalance() - initiator.paid - STORAGE_RESERVE
        - initiator.receivedCount * (assetPayoutGas() + handOnValue(terms) + terms.feePerAsset);
}

fun settleCancel(storage: Storage, initiator: DealSide, taker: DealSide, queryId: int, refundTo: address?, refundAmount: int, comment: cell?) {
    val terms = storage.terms.load();
    val makerCancels = (refundTo != null) && (refundTo == initiator.ownerAddress);
    val spare = cancelSpare(terms, initiator, taker);
    assert(spare >= (makerCancels ? taker.receivedCount * reservePerAsset(true) : 0)) throw 504;
    if (refundTo == null) {
        acceptExternalMessage();
    } else {
        setGasLimitToMaximum();
    }

    dispatchSideAssets(initiator.assets, initiator.ownerAddress, initiator.ownerAddress, queryId, handOnValue(terms));
    dispatchSideAssets(taker.assets, taker.ownerAddress, taker.ownerAddress, queryId, handOnValue(terms));

    var refund = 0;
    if ((refundTo != null) && !makerCancels) {
        refund = min(refundAmount, spare);
        if (refund > 0) {
            sendMoney(refundTo, refund, SEND_MODE_PAY_FEES_SEPARATELY);
        }
    }
    val takerAmount = taker.paid + terms.feePerAsset * taker.receivedCount + reserveBack(spare - refund, taker, reservePerAsset(makerCancels));
    if (takerAmount > 0) {
        sendMoney(taker.ownerAddress, takerAmount, SEND_MODE_PAY_FEES_SEPARATELY);
    }

    var updated = storage;
    updated.status = Status.Cancelled;
    updated.save();

    reserveToncoinsOnBalance(STORAGE_RESERVE, RESERVE_MODE_AT_MOST);
    if (comment == null) {
        sendMoney(initiator.ownerAddress, 0, SEND_MODE_CARRY_ALL_BALANCE);
        return;
    }
    val msg = createMessage({
        bounce: BounceMode.NoBounce,
        value: 0,
        dest: initiator.ownerAddress,
        body: comment,
    });
    msg.send(SEND_MODE_CARRY_ALL_BALANCE);
}

fun settleExecution(storage: Storage, terms: Terms, initiator: DealSide, taker: DealSide, queryId: int): bool {
    val (initiatorAmount, takerAmount) = executionPayouts(terms, initiator, taker);
    val assetCount = initiator.receivedCount + taker.receivedCount;
    val required = assetCount * handOnValue(terms)
        + initiatorAmount + takerAmount + terms.platformFee + payoutGas(assetCount) + STORAGE_RESERVE;
    val spare = contract.getOriginalBalance() - required;
    if (spare < 0) {
        return false;
    }
    commitContractDataAndActions();
    setGasLimitToMaximum();
    val unspent = spare - terms.feePerAsset * (assetCount + initiator.offchainAssetCount + taker.offchainAssetCount);
    val perAsset = reservePerAsset(false);
    val takerBack = reserveBack(unspent, taker, perAsset);
    val initiatorBack = reserveBack(unspent - takerBack, initiator, perAsset);

    dispatchSideAssets(initiator.assets, taker.ownerAddress, initiator.ownerAddress, queryId, handOnValue(terms));
    dispatchSideAssets(taker.assets, initiator.ownerAddress, taker.ownerAddress, queryId, handOnValue(terms));
    if (initiatorAmount + initiatorBack > 0) {
        sendMoney(initiator.ownerAddress, initiatorAmount + initiatorBack, SEND_MODE_PAY_FEES_SEPARATELY);
    }
    if (takerAmount + takerBack > 0) {
        sendMoney(taker.ownerAddress, takerAmount + takerBack, SEND_MODE_PAY_FEES_SEPARATELY);
    }

    var updated = storage;
    updated.status = Status.Completed;
    updated.save();

    reserveToncoinsOnBalance(STORAGE_RESERVE, RESERVE_MODE_AT_MOST);
    sendMoney(storage.marketplaceFeeAddress, 0, SEND_MODE_CARRY_ALL_BALANCE + SEND_MODE_IGNORE_ERRORS);
    return true;
}

fun tryExecute(storage: Storage, queryId: int) {
    if (storage.status != Status.Awaiting) {
        return;
    }

    val terms = storage.terms.load();
    val initiator = storage.initiator.load();
    val taker = storage.taker.load();

    if (!sideIsFunded(terms, initiator, terms.surchargeFromInitiator)) {
        return;
    }

    var updated = storage;
    if (updated.deadline == 0) {
        if (makerSideSpare(terms, initiator) < 0) {
            return;
        }
        updated.deadline = blockchain.now() + terms.lifetime;
        updated.save();
    }

    if (blockchain.now() > updated.deadline) {
        return;
    }

    if (!sideIsFunded(terms, taker, !terms.surchargeFromInitiator)) {
        return;
    }

    if ((initiator.offchainAssetCount + taker.offchainAssetCount) > 0) {
        updated.status = Status.Funded;
        updated.save();
        return;
    }

    settleExecution(updated, terms, initiator, taker, queryId);
}

fun Storage.putSide(mutate self, isInitiator: bool, side: DealSide) {
    if (isInitiator) {
        self.initiator = side.toCell();
    } else {
        self.taker = side.toCell();
    }
}

fun onOwnershipAssigned(storage: Storage, nftAddress: address, prevOwner: address, msgValue: int, queryId: int) {
    val (nftWorkchain, nftHash) = nftAddress.getWorkchainAndHash();

    var updated = storage;
    var side = updated.initiator.load();
    var lookup = side.assets.get(nftHash);
    val isInitiatorAsset = lookup.isFound;
    if (!isInitiatorAsset) {
        side = updated.taker.load();
        lookup = side.assets.get(nftHash);
    }
    if (!lookup.isFound | (nftWorkchain != BASECHAIN)) {
        returnNft(nftAddress, prevOwner, queryId);
        return;
    }

    val asset = lookup.loadValue();
    val isAwaiting = updated.status == Status.Awaiting;
    if (asset.received & (isAwaiting | (updated.status == Status.Funded))) {
        tryExecute(updated, queryId);
        return;
    }

    val terms = updated.terms.load();
    val assetDue = terms.depositPerAsset + terms.feePerAsset;
    val accepted = isAwaiting
        & (prevOwner == side.ownerAddress)
        & (msgValue >= assetDue)
        & (isInitiatorAsset | takerMayEnter(updated));
    if (!accepted) {
        if (isAwaiting & !asset.returned) {
            side.assets.set(nftHash, { received: false, returned: true });
            updated.putSide(isInitiatorAsset, side);
            updated.save();
        }
        returnNft(nftAddress, prevOwner, queryId);
        return;
    }

    if (!isInitiatorAsset & !takerStarted(side)) {
        updated.deadline = takerWindowDeadline(updated.deadline, terms);
    }

    side.assets.set(nftHash, { received: true, returned: false });
    side.receivedCount += 1;
    side.paid += msgValue - assetDue;
    updated.putSide(isInitiatorAsset, side);
    updated.save();
    tryExecute(updated, queryId);
}

fun acceptTopUp(storage: Storage, senderAddress: address, msgValue: int) {
    assert(storage.status == Status.Awaiting) throw 501;
    val terms = storage.terms.load();
    var initiator = storage.initiator.load();
    var taker = storage.taker.load();

    val credited = msgValue > MONEY_MESSAGE_TOLL ? msgValue - MONEY_MESSAGE_TOLL : 0;
    var updated = storage;

    if (senderAddress == initiator.ownerAddress) {
        initiator.paid += credited;
        updated.initiator = initiator.toCell();
    } else if (senderAddress == taker.ownerAddress) {
        if (!takerMayEnter(updated)) {
            sendMoney(senderAddress, 0, SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE + SEND_MODE_IGNORE_ERRORS);
            return;
        }
        if (!takerStarted(taker) & (credited > 0)) {
            updated.deadline = takerWindowDeadline(updated.deadline, terms);
        }
        taker.paid += credited;
        updated.taker = taker.toCell();
    } else {
        assert(senderAddress == updated.marketplaceAddress) throw 405;
    }

    updated.save();
    tryExecute(updated, 0);
}

fun onInternalMessage(inMsg: InMessage) {
    val senderAddress = inMsg.senderAddress;
    val msgValue = inMsg.valueCoins;
    var storage = lazy Storage.load();

    if (inMsg.body.remainingBitsCount() < 32) {
        acceptTopUp(storage, senderAddress, msgValue);
        return;
    }

    val msg = lazy DealMessage.fromSlice(inMsg.body);
    match (msg) {
        OwnershipAssigned => {
            onOwnershipAssigned(storage, senderAddress, msg.prevOwner, msgValue, msg.queryId);
        }
        TopUp => {
            acceptTopUp(storage, senderAddress, msgValue);
        }
        TouchDeal => {
            acceptTopUp(storage, senderAddress, msgValue);
        }
        CancelDeal => {
            assert(storage.status == Status.Awaiting) throw 501;
            val initiator = storage.initiator.load();
            val taker = storage.taker.load();
            assert((senderAddress == initiator.ownerAddress) | (senderAddress == taker.ownerAddress)
                | (senderAddress == storage.marketplaceAddress)) throw 502;
            assert((senderAddress != taker.ownerAddress) | (storage.deadline != 0)) throw 503;
            settleCancel(storage, initiator, taker, msg.queryId, senderAddress, msgValue, null);
        }
        AbortDeal => {
            assert(senderAddress == storage.marketplaceAddress) throw 403;
            assert((storage.status == Status.Awaiting) | (storage.status == Status.Funded)) throw 501;
            settleCancel(storage, storage.initiator.load(), storage.taker.load(), msg.queryId, senderAddress, msgValue, null);
        }
        FinalizeDeal => {
            assert(senderAddress == storage.marketplaceAddress) throw 403;
            assert(storage.status == Status.Funded) throw 501;

            val settled = settleExecution(storage, storage.terms.load(),
                storage.initiator.load(), storage.taker.load(), msg.queryId);
            assert(settled) throw 504;
        }
        Emergency => {
            assert(senderAddress == storage.marketplaceAddress) throw 403;
            assert(hatchIsOpen(storage)) throw 501;

            val proxied = msg.proxied.load();
            assert((proxied.mode & SEND_MODE_DESTROY) != SEND_MODE_DESTROY) throw 505;
            val out: OutMessage = { messageCell: proxied.message };
            out.send(proxied.mode);
        }
        else => {
            throw 0xffff;
        }
    }
}

fun verifiedPayload(storage: Storage, signed: SignedPayload): cell {
    assert(storage.status == Status.Awaiting) throw 501;
    assert(isSignatureValid(signed.payload.hash(), signed.signature as slice, storage.publicKey)) throw 35;
    return signed.payload;
}

fun onExternalMessage(inMsg: slice) {
    var storage = lazy Storage.load();

    val msg = lazy ExternalMessage.fromSlice(inMsg);
    match (msg) {
        MarkAssets => {
            val payload = MarkPayload.fromCell(verifiedPayload(storage, msg.signed), { throwIfOpcodeDoesNotMatch: ERR_PAYLOAD_FOR_ANOTHER_OP });
            assert(payload.dealAddress == contract.getAddress()) throw 419;
            assert(blockchain.now() < payload.validUntil) throw 507;

            var initiator = storage.initiator.load();
            var accepted = false;
            var entry = payload.nfts.findFirst();
            while (entry.isFound) {
                val nftHash = entry.getKey();
                val lookup = initiator.assets.get(nftHash);
                if (lookup.isFound) {
                    val asset = lookup.loadValue();
                    if (!asset.received & !asset.returned) {
                        if (!accepted) {
                            acceptExternalMessage();
                            accepted = true;
                        }
                        initiator.assets.set(nftHash, { received: true, returned: false });
                        initiator.receivedCount += 1;
                    }
                }
                entry = payload.nfts.iterateNext(entry);
            }
            assert(accepted) throw 508;

            var updated = storage;
            updated.initiator = initiator.toCell();
            updated.save();
            tryExecute(updated, 0);
        }
        DeclineDeal => {
            val payload = DeclinePayload.fromCell(verifiedPayload(storage, msg.signed), { throwIfOpcodeDoesNotMatch: ERR_PAYLOAD_FOR_ANOTHER_OP });
            assert(payload.dealAddress == contract.getAddress()) throw 419;
            assert(blockchain.now() <= payload.validUntil) throw 507;
            settleCancel(storage, storage.initiator.load(), storage.taker.load(), 0, null, 0, payload.comment);
        }
        ExpireDeal => {
            assert(storage.status == Status.Awaiting) throw 501;
            assert(storage.deadline != 0) throw 503;
            assert(blockchain.now() > storage.deadline) throw 503;
            settleCancel(storage, storage.initiator.load(), storage.taker.load(), 0, null, 0, null);
        }
        else => {
            throw 0xffff;
        }
    }
}

fun onBouncedMessage(inMsg: InMessageBounced) {
    var bouncedBody = inMsg.bouncedBody;
    bouncedBody.skipBouncedPrefix();
    if (bouncedBody.remainingBitsCount() < 32 + 64) {
        return;
    }

    val op = bouncedBody.loadUint(32);
    if (op != OP_NFT_TRANSFER) {
        return;
    }
    val queryId = bouncedBody.loadUint(64);

    val logMsg = createExternalLogMessage({
        dest: ExtOutLogBucket { topic: TOPIC_NFT_TRANSFER_BOUNCED },
        body: beginCell()
            .storeAddress(inMsg.senderAddress)
            .storeUint(queryId, 64)
            .endCell(),
    });
    logMsg.send(SEND_MODE_REGULAR);
}

get fun get_deal_data_v2() {
    var storage = lazy Storage.load();
    val terms = storage.terms.load();
    val initiator = storage.initiator.load();
    val taker = storage.taker.load();

    return (
        storage.status as int,
        storage.marketplaceAddress,
        storage.marketplaceFeeAddress,
        storage.salt,
        storage.deadline,
        terms.surcharge,
        terms.platformFee,
        terms.depositPerAsset,
        terms.feePerAsset,
        terms.surchargeFromInitiator,
        terms.lifetime,
        initiator.ownerAddress,
        initiator.assetCount,
        initiator.offchainAssetCount,
        initiator.receivedCount,
        initiator.paid,
        initiator.assets,
        taker.ownerAddress,
        taker.assetCount,
        taker.offchainAssetCount,
        taker.receivedCount,
        taker.paid,
        taker.assets,
    )
}
