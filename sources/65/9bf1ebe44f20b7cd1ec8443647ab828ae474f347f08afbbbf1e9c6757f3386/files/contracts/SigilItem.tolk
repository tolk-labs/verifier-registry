// SIGIL NFT item — TEP-62 item with an immutable TEP-64 content cell.
// Ownerless collection deploys it once; only the collection may initialize.

import "SigilCommon"

const ERR_WRONG_ITEM = 408;

type AllowedMessageToItem =
    | AskToChangeOwnership
    | RequestStaticData

fun NftItemStorage.save(self) {
    contract.setData(self.toCell());
}

fun onInternalMessage(in: InMessage) {
    var raw = contract.getData().beginParse();
    if (raw.remainingRefsCount() == 0) {
        val uninitialized = NftItemStorageNotInitialized.fromSlice(raw);
        assert (in.senderAddress == uninitialized.collectionAddress) throw ERR_NOT_FROM_COLLECTION;

        val initMsg = DeployItem.fromSlice(in.body);
        assert (initMsg.itemIndex as uint64 == uninitialized.itemIndex) throw ERR_WRONG_ITEM;
        assert (initMsg.fnet == F_NET) throw ERR_WRONG_ITEM;

        val storage: NftItemStorage = {
            itemIndex: uninitialized.itemIndex,
            collectionAddress: uninitialized.collectionAddress,
            ownerAddress: initMsg.ownerAddress,
            content: initMsg.content,
        };
        storage.save();

        // Net revenue leaves in the same deploy cascade. Pay the forward fee
        // separately from the item's locked rent reserve; the collection
        // attaches ITEM_DEPLOY_GAS for this and for item compute.
        val treasuryMsg = createMessage({
            bounce: BounceMode.NoBounce,
            dest: initMsg.treasury,
            value: initMsg.fnet,
        });
        treasuryMsg.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        return;
    }

    var storage = NftItemStorage.fromSlice(raw);
    if (in.body.isEmpty()) {
        return;
    }
    val msg = lazy AllowedMessageToItem.fromSlice(in.body);

    match (msg) {
        AskToChangeOwnership => {
            assert (in.senderAddress == storage.ownerAddress) throw ERR_NOT_FROM_OWNER;
            assert (msg.newOwnerAddress.getWorkchain() == BASECHAIN) throw ERR_INVALID_WORKCHAIN;

            var restAmount = contract.getOriginalBalance() - ITEM_RENT - ITEM_TRANSFER_GAS;
            if (msg.forwardGrams > 0) {
                restAmount -= msg.forwardGrams + in.originalForwardFee;
            }
            if (msg.sendExcessesTo != null) {
                restAmount -= in.originalForwardFee;
            }
            assert (restAmount >= 0) throw ERR_NOT_ENOUGH_TON;

            if (msg.forwardGrams > 0) {
                val ownershipMsg = createMessage({
                    bounce: BounceMode.NoBounce,
                    dest: msg.newOwnerAddress,
                    value: msg.forwardGrams,
                    body: NotificationForNewOwner {
                        queryId: msg.queryId,
                        oldOwnerAddress: storage.ownerAddress,
                        payload: msg.forwardPayload,
                    }
                });
                ownershipMsg.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            }

            if (msg.sendExcessesTo != null) {
                val excessesMsg = createMessage({
                    bounce: BounceMode.NoBounce,
                    dest: msg.sendExcessesTo,
                    value: restAmount,
                    body: ReturnExcessesBack {
                        queryId: msg.queryId,
                    }
                });
                excessesMsg.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            }

            storage.ownerAddress = msg.newOwnerAddress;
            storage.save();
        }

        RequestStaticData => {
            val respondMsg = createMessage({
                bounce: BounceMode.NoBounce,
                dest: in.senderAddress,
                value: 0,
                body: ResponseStaticData {
                    queryId: msg.queryId,
                    itemIndex: storage.itemIndex as uint256,
                    collectionAddress: storage.collectionAddress,
                }
            });
            respondMsg.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }
    }
}

struct NftDataReply {
    isInitialized: bool
    itemIndex: int
    collectionAddress: address
    ownerAddress: address? = null
    content: cell? = null
}

get fun get_nft_data(): NftDataReply {
    var data = contract.getData().beginParse();
    if (data.remainingRefsCount() == 0) {
        val uninitialized = NftItemStorageNotInitialized.fromSlice(data);
        return {
            isInitialized: false,
            itemIndex: uninitialized.itemIndex,
            collectionAddress: uninitialized.collectionAddress,
        };
    }
    val storage = NftItemStorage.fromSlice(data);
    return {
        isInitialized: true,
        itemIndex: storage.itemIndex,
        collectionAddress: storage.collectionAddress,
        ownerAddress: storage.ownerAddress,
        content: storage.content,
    };
}
