// Modified from TON Core nft-v1.1. See TON-Core-LICENSE.txt.
import "@stdlib/strings"
import "errors"
import "fees-management"
import "messages"
import "types"

contract NftItem {
    version: "3.1"
    description: "Pocket Goat. TEP-62 item with owner-only Gram, NFT and jetton returns"
    incomingMessages: AllowedMessageToNftItem
    storage: NftItemStorage
    storageAtDeployment: NftItemStorageNotInitialized
}

type AllowedMessageToNftItem =
    | AskToChangeOwnership | RequestStaticData
    | WithdrawNFT | WithdrawJetton | LockVault | DepositGram | WithdrawGram
    | NotificationForNewOwner | JettonNotice | ReturnExcessesBack | RequestReceipt

// Reserve the desired post-command balance before any mode-128 send. An
// unfulfillable reserve fails the action phase instead of reducing principal.
fun keepBalance(desired: int) {
    reserveGramsOnBalance(max(desired, MIN_TONS_FOR_STORAGE),
                          RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL);
}

// All other operations preserve the full balance that predates this call.
fun protectReserve(value: coins) {
    keepBalance(contract.getOriginalBalance() - value);
}

fun requireTarget(dest: address, collection: address) {
    assert (dest.getWorkchain() == BASECHAIN) throw Errors.InvalidWorkchain;
    assert (dest != contract.getAddress() && dest != collection
            && dest != address.fromWorkchainAndHash(0,0)) throw Errors.InvalidTarget;
}

fun checkReturn(st: NftItemStorage, from: address, target: address, value: coins, floor: coins) {
    assert (from == st.ownerAddress) throw Errors.NotFromOwner;
    assert (blockchain.now() >= st.lockedUntil) throw Errors.WithdrawalLocked;
    assert (value >= floor) throw Errors.TooSmallRestAmount;
    requireTarget(target, st.collectionAddress);
    assert (target != st.ownerAddress) throw Errors.InvalidTarget;
    protectReserve(value);
}

fun sendChange(dest: address, queryId: uint64) {
    val excess = createMessage({
        bounce: BounceMode.NoBounce, dest, value: 0,
        body: ReturnExcessesBack { queryId }
    });
    excess.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

// A receipt transports only the unreserved processing budget. Its destination
// and order identifiers are immutable even after the gift has changed hands.
fun sendReceipt(st: NftItemStorage) {
    val receipt = createMessage({
        bounce: BounceMode.NoBounce,
        dest: st.collectionAddress, value: 0,
        body: MintReceipt { index: st.itemIndex, generation: st.generation }
    });
    receipt.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
}

fun onInternalMessage(in: InMessage) {
    var rd = NftItemStorage.startLoading();
    // Never approve a refund by timeout alone. After the delivery cutoff
    // this same account can no longer accept that setup, even if it is late.
    if (in.body.remainingBitsCount() >= 32 && in.body.preloadUint(32) == 0x5047434b) {
        assert (in.senderAddress == rd.collectionAddress) throw Errors.NotFromCollection;
        val request = CheckDelivery.fromSlice(in.body);
        assert (request.index == rd.itemIndex && rd.itemIndex >= 1 && rd.itemIndex <= MAX_ITEMS) throw Errors.InvalidItemIndex;
        assert (blockchain.now() >= request.expiresAt) throw Errors.SaleNotReady;
        if (rd.isNotInitialized()) {
            val proof = createMessage({
                bounce: BounceMode.NoBounce,
                dest: rd.collectionAddress, value: 0,
                body: NotDelivered { index: rd.itemIndex, generation: request.generation }
            });
            proof.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        } else {
            val active = rd.endLoading();
            assert (active.generation == request.generation) throw Errors.BadReceipt;
            protectReserve(in.valueCoins);
            sendReceipt(active);
        }
        return;
    }
    if (rd.isNotInitialized()) {
        assert (in.senderAddress == rd.collectionAddress) throw Errors.NotFromCollection;
        assert (rd.itemIndex >= 1 && rd.itemIndex <= MAX_ITEMS) throw Errors.InvalidItemIndex;
        val paid = SetupPaid.fromSlice(in.body);
        assert (paid.index == rd.itemIndex) throw Errors.InvalidItemIndex;
        assert (blockchain.now() < paid.expiresAt) throw Errors.SaleNotReady;
        assert (in.valueCoins >= ITEM_FUND + RECEIPT_FUND) throw Errors.TooSmallRestAmount;
        val owner = paid.ownerAddress;
        val generation = paid.generation;
        requireTarget(owner, rd.collectionAddress);
        val suffix = StringBuilder.create().appendInt(rd.itemIndex).append(".json").build();
        val st: NftItemStorage = {
            itemIndex: rd.itemIndex,
            collectionAddress: rd.collectionAddress,
            ownerAddress: owner,
            content: suffix,
            lockedUntil: 0,
            generation,
        };
        st.save();
        keepBalance(max(0, contract.getOriginalBalance() - in.valueCoins) + ITEM_FUND);
        sendReceipt(st);
        return;
    }
    if (in.body.isEmpty()) { return; }
    var st = rd.endLoading();
    val msg = lazy AllowedMessageToNftItem.fromSlice(in.body);
    match (msg) {
        RequestReceipt => {
            val request = RequestReceipt.fromSlice(in.body);
            assert (in.valueCoins >= SALE_CONTROL_MIN) throw Errors.TooSmallRestAmount;
            protectReserve(in.valueCoins);
            sendReceipt(st);
        }
        // Asset balances live at their own contracts. A notification, spoofed
        // or genuine, is never evidence of ownership and updates no state.
        NotificationForNewOwner => { return; }
        JettonNotice => { return; }
        ReturnExcessesBack => { return; }
        DepositGram => {
            val request = DepositGram.fromSlice(in.body);
            assert (request.expectedOwner == st.ownerAddress) throw Errors.OwnerChanged;
            assert (request.amount > 0) throw Errors.InvalidAmount;
            assert (in.valueCoins >= request.amount + GRAM_COMMAND_MIN) throw Errors.TooSmallRestAmount;
            // The attached fee budget is distinct from the deposit. If storage
            // depleted the floor, restoring that floor takes priority over change.
            val previous = contract.getOriginalBalance() - in.valueCoins;
            keepBalance(previous + request.amount);
            sendChange(in.senderAddress, request.queryId);
        }
        WithdrawGram => {
            val request = WithdrawGram.fromSlice(in.body);
            assert (in.senderAddress == st.ownerAddress) throw Errors.NotFromOwner;
            assert (blockchain.now() >= st.lockedUntil) throw Errors.WithdrawalLocked;
            assert (in.valueCoins >= GRAM_COMMAND_MIN) throw Errors.TooSmallRestAmount;
            assert (request.amount > 0) throw Errors.InvalidAmount;
            // Subtract the entire incoming payment, including any overpayment.
            // 'Max' may shrink for rent but never includes a later deposit above its cap.
            val previous = contract.getOriginalBalance() - in.valueCoins;
            val available = previous - MIN_TONS_FOR_STORAGE;
            assert (available > 0 && (request.upTo || request.amount <= available)) throw Errors.InsufficientGram;
            keepBalance(previous - min(request.amount, available));
            // Principal and unused fee budget go to the same owner in one message.
            sendChange(st.ownerAddress, request.queryId);
        }
        WithdrawNFT => {
            // Non-lazy parse rejects trailing bits and refs.
            val request = WithdrawNFT.fromSlice(in.body);
            checkReturn(st, in.senderAddress, request.nftAddress, in.valueCoins, NFT_COMMAND_MIN);
            val out = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                dest: request.nftAddress,
                value: 0,
                body: AskToChangeOwnership {
                    queryId: request.queryId,
                    newOwnerAddress: st.ownerAddress,
                    sendExcessesTo: st.ownerAddress,
                    customPayload: null,
                    forwardTonAmount: grams("0.005"),
                    forwardPayload: beginCell().storeUint(0,1).endCell().beginParse()
                }
            });
            out.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }
        WithdrawJetton => {
            val request = WithdrawJetton.fromSlice(in.body);
            checkReturn(st, in.senderAddress, request.walletAddress, in.valueCoins, JETTON_COMMAND_MIN);
            assert (request.amount > 0) throw Errors.InvalidAmount;
            val out = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                dest: request.walletAddress,
                value: 0,
                body: JettonTransfer {
                    queryId: request.queryId, amount: request.amount,
                    destination: st.ownerAddress, responseDestination: st.ownerAddress
                }
            });
            out.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }
        LockVault => {
            val request = LockVault.fromSlice(in.body);
            assert (in.senderAddress == st.ownerAddress) throw Errors.NotFromOwner;
            assert (in.valueCoins >= LOCK_COMMAND_MIN) throw Errors.TooSmallRestAmount;
            val now = blockchain.now();
            assert (request.until > now && request.until <= now + MAX_LOCK_SECONDS
                    && request.until > st.lockedUntil) throw Errors.InvalidLock;
            st.lockedUntil = request.until;
            st.save();
            protectReserve(in.valueCoins);
            sendChange(st.ownerAddress, request.queryId);
        }
        AskToChangeOwnership => {
            assert (in.senderAddress == st.ownerAddress) throw Errors.NotFromOwner;
            val (bits, refs) = msg.forwardPayload.remainingBitsAndRefsCount();
            assert (bits > 0) throw Errors.IncorrectForwardPayload;
            if (msg.forwardPayload.preloadUint(1) != 0) {
                assert (bits == 1 && refs == 1) throw Errors.IncorrectForwardPayload;
            }
            requireTarget(msg.newOwnerAddress, st.collectionAddress);
            val response = msg.sendExcessesTo;
            if (response != null) {
                assert (response.getWorkchain() == BASECHAIN) throw Errors.InvalidWorkchain;
            }
            var needed = msg.forwardTonAmount;
            if (msg.forwardTonAmount > 0) { needed += in.originalForwardFee; }
            if (response != null) { needed += in.originalForwardFee; }
            assert (in.valueCoins >= needed) throw Errors.TooSmallRestAmount;
            protectReserve(in.valueCoins);
            if (msg.forwardTonAmount != 0) {
                val notice = createMessage({
                    bounce: BounceMode.NoBounce, dest: msg.newOwnerAddress,
                    value: msg.forwardTonAmount,
                    body: NotificationForNewOwner {
                        queryId: msg.queryId,
                        oldOwnerAddress: st.ownerAddress,
                        payload: msg.forwardPayload,
                    },
                });
                notice.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            }
            if (response != null) { sendChange(response, msg.queryId); }
            st.ownerAddress = msg.newOwnerAddress;
            // Deliberately retain lockedUntil across owner changes and escrow.
            st.save();
        }
        RequestStaticData => {
            val reply = createMessage({
                bounce: BounceMode.NoBounce,
                dest: in.senderAddress,
                value: 0,
                body: UnsafeBodyNoRef {forceInline: ResponseStaticData {
                    queryId: msg.queryId, itemIndex: st.itemIndex as uint256,
                    collectionAddress: st.collectionAddress
                }},
            });
            reply.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }
        else => { throw 0xffff; }
    }
}

// Bounced requests never credit a balance or mutate vault control.
fun onBouncedMessage(_in: InMessageBounced) {}

get fun get_nft_data(): NftDataReply {
    var rd = NftItemStorage.startLoading();
    if (rd.isNotInitialized()) {
        return { isInitialized: false, itemIndex: rd.itemIndex, collectionAddress: rd.collectionAddress };
    }
    val st = rd.endLoading();
    return { isInitialized: true, itemIndex: st.itemIndex, collectionAddress: st.collectionAddress,
             ownerAddress: st.ownerAddress, content: st.content };
}

get fun get_vault(): (int,address,int,int,int,int) {
    var rd = NftItemStorage.startLoading();
    assert (!rd.isNotInitialized()) throw Errors.NotFromCollection;
    val st = rd.endLoading();
    return (2,st.ownerAddress,st.lockedUntil,MAX_LOCK_SECONDS,MIN_TONS_FOR_STORAGE,contract.getOriginalBalance());
}
