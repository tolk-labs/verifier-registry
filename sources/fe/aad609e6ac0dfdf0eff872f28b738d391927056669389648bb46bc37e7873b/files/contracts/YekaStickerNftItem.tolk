import "@stdlib/gas-payments"
import "@contracts/NftErrors"
import "@contracts/NftMessages"
import "@contracts/NftTypes"
import "@contracts/messages"

import "YekaStickerItemFees"
import "YekaStickerMintMessages"

// Sticker-only private initialization. Standard transfer and getters use
// the existing NFT types and messages; Classic Item is frozen.

contract StickerNftItem {
    author: "YekaCoin"
    version: "1.1"
    description: "YekaCoin Sticker NFT Item; standard public NFT ABI"
    incomingMessages: AllowedMessageToNftItem
    storage: NftItemStorage
    storageAtDeployment: NftItemStorageNotInitialized
}

type AllowedMessageToNftItem =
    | AskToChangeOwnership
    | RequestStaticData
    | ST01RecoverStatus

fun onInternalMessage(in: InMessage) {
    var loadingStorage = NftItemStorage.startLoading();
    if (loadingStorage.isNotInitialized()) {
        assert (
            in.senderAddress == loadingStorage.collectionAddress
        ) throw Errors.NotFromCollection;
        assert (in.body.preloadUint(32) == 0x7953540A) throw Errors.ArtworkInvalidAck;
        val initParams = ST01AtomicInit.fromSlice(in.body);
        val storage: NftItemStorage = {
            itemIndex: loadingStorage.itemIndex,
            collectionAddress: loadingStorage.collectionAddress,
            ownerAddress: initParams.ownerAddress,
            content: initParams.content,
        };
        storage.save();

        assert (
            initParams.mintQueryId != 0 && initParams.rent >= stickerItemStorageReserve() &&
            initParams.statusBudget > 0
        ) throw Errors.TooSmallRestAmount;
        assert (
            in.valueCoins >= initParams.rent + initParams.statusBudget
        ) throw Errors.TooSmallRestAmount;
        assert (initParams.ownerAddress.getWorkchain() == BASECHAIN) throw Errors.InvalidWorkchain;
        val prior = contract.getOriginalBalance() - in.valueCoins;
        val floor = prior > initParams.rent ? prior : initParams.rent;
        reserveGramsOnBalance(
            floor,
            RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL,
        );
        // Fixed status budget only, not the original excess.
        val ack = createMessage({
            bounce: BounceMode.RichBounceOnlyRootCell,
            dest: loadingStorage.collectionAddress,
            value: initParams.statusBudget,
            body: ST01AtomicAck {
                queryId: initParams.mintQueryId,
                leg: 0,
                itemIndex: loadingStorage.itemIndex,
                recipient: initParams.ownerAddress,
            },
        });
        ack.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        val refund = createMessage({
            bounce: BounceMode.NoBounce,
            dest: initParams.ownerAddress,
            value: 0,
            body: ReturnExcessesBack { queryId: initParams.mintQueryId },
        });
        refund.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        return;
    }

    var storage = loadingStorage.endLoading();
    val msg = lazy AllowedMessageToNftItem.fromSlice(in.body);

    match (msg) {
        AskToChangeOwnership => {
            assert (in.senderAddress == storage.ownerAddress) throw Errors.NotFromOwner;

            val (fwdBits, fwdRefs) = msg.forwardPayload.remainingBitsAndRefsCount();
            assert (fwdBits != 0) throw Errors.IncorrectForwardPayload;
            if (msg.forwardPayload.preloadUint(1) != 0) {
                assert (fwdBits == 1 && fwdRefs == 1) throw Errors.IncorrectForwardPayload;
            }
            assert (msg.newOwnerAddress.getWorkchain() == BASECHAIN) throw Errors.InvalidWorkchain;

            val fwdFee = in.originalForwardFee;
            val prior = contract.getOriginalBalance() - in.valueCoins;
            val target = stickerItemStorageReserve();
            val floor = prior > target ? prior : target;
            var restAmount = contract.getOriginalBalance() - floor;
            if (msg.forwardTonAmount != 0) {
                restAmount -= (msg.forwardTonAmount + fwdFee);
            }
            if (msg.sendExcessesTo != null) {
                assert (
                    msg.sendExcessesTo.getWorkchain() == BASECHAIN
                ) throw Errors.InvalidWorkchain;
                restAmount -= fwdFee;
            }
            assert (restAmount >= 0) throw Errors.TooSmallRestAmount;
            reserveGramsOnBalance(
                floor,
                RESERVE_MODE_EXACT_AMOUNT | RESERVE_MODE_BOUNCE_ON_ACTION_FAIL,
            );

            if (msg.forwardTonAmount != 0) {
                val ownershipMsg = createMessage({
                    bounce: BounceMode.NoBounce,
                    dest: msg.newOwnerAddress,
                    value: msg.forwardTonAmount,
                    body: NotificationForNewOwner {
                        queryId: msg.queryId,
                        oldOwnerAddress: storage.ownerAddress,
                        payload: msg.forwardPayload,
                    },
                });
                ownershipMsg.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            }
            if (msg.sendExcessesTo != null) {
                val excessesMsg = createMessage({
                    bounce: BounceMode.NoBounce,
                    dest: msg.sendExcessesTo,
                    value: 0,
                    body: ReturnExcessesBack { queryId: msg.queryId },
                });
                excessesMsg.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            }

            storage.ownerAddress = msg.newOwnerAddress;
            storage.save();
        }

        ST01RecoverStatus => {
            assert (in.senderAddress == storage.collectionAddress) throw Errors.NotFromCollection;
            assert (
                msg.itemIndex == storage.itemIndex && msg.recipient.getWorkchain() == BASECHAIN
            ) throw Errors.ArtworkInvalidAck;
            reserveGramsOnBalance(
                contract.getOriginalBalance() - in.valueCoins,
                RESERVE_MODE_EXACT_AMOUNT,
            );
            val ack = createMessage({
                bounce: BounceMode.RichBounceOnlyRootCell,
                dest: storage.collectionAddress,
                value: 0,
                body: ST01AtomicAck {
                    queryId: msg.queryId,
                    leg: 0,
                    itemIndex: storage.itemIndex,
                    recipient: msg.recipient,
                },
            });
            ack.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }
        RequestStaticData => {
            val respondMsg = createMessage({
                bounce: BounceMode.NoBounce,
                dest: in.senderAddress,
                value: 0,
                body: UnsafeBodyNoRef {
                    forceInline: ResponseStaticData {
                        queryId: msg.queryId,
                        itemIndex: storage.itemIndex as uint256,
                        collectionAddress: storage.collectionAddress,
                    },
                },
            });
            respondMsg.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }

        else => {
            assert (in.body.isEmpty()) throw 0xFFFF;
        }
    }
}

get fun get_nft_data(): NftDataReply {
    var loadingStorage = NftItemStorage.startLoading();
    if (loadingStorage.isNotInitialized()) {
        return {
            isInitialized: false,
            itemIndex: loadingStorage.itemIndex,
            collectionAddress: loadingStorage.collectionAddress,
        };
    }

    val storage = loadingStorage.endLoading();
    return {
        isInitialized: true,
        itemIndex: storage.itemIndex,
        collectionAddress: storage.collectionAddress,
        ownerAddress: storage.ownerAddress,
        content: storage.content,
    };
}

// Rich bounce preserves the original private status body.
// A failed status is not a failed NFT. Refund only the returned inbound value.
fun onBouncedMessage(in: InMessageBounced) {
    val loading = NftItemStorage.startLoading();
    if (in.senderAddress != loading.collectionAddress || loading.isNotInitialized()) {
        return;
    }
    if (in.bouncedBody.preloadUint(32) != 0xfffffffe) {
        return;
    }
    val rich = RichBounceBody.fromSlice(in.bouncedBody);
    if (rich.originalBody.beginParse().preloadUint(32) != 0x7a4b9101) {
        return;
    }
    val ack = ST01AtomicAck.fromCell(rich.originalBody);
    assert (
        ack.itemIndex == loading.itemIndex && ack.queryId != 0 && ack.leg == 0 &&
        ack.recipient.getWorkchain() == BASECHAIN
    ) throw Errors.ArtworkInvalidAck;
    reserveGramsOnBalance(contract.getOriginalBalance() - in.valueCoins, RESERVE_MODE_EXACT_AMOUNT);
    val refund = createMessage({
        bounce: BounceMode.NoBounce,
        dest: ack.recipient,
        value: 0,
        body: ReturnExcessesBack { queryId: ack.queryId },
    });
    refund.send(SEND_MODE_CARRY_ALL_BALANCE);
}
