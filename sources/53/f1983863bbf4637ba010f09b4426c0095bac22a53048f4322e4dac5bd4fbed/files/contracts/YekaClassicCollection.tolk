import "@stdlib/strings"
import "NftErrors"
import "NftFees"
import "NftMessages"
import "NftTypes"
import "YekaClassicCollectionMessages"
import "YekaClassicSaleMessages"
import "YekaClassicTypes"
import "messages"

contract ClassicCollection {
    author: "YekaCoin"
    version: "2.0"
    description: "YekaCoin classic edition collection with immutable TEP-66 royalty"
    incomingMessages: AllowedMessageToClassicCollection
    storage: ClassicCollectionStorage
}

fun deployPrimaryNftItem(
    itemIndex: int,
    nftItemCode: cell,
    initParams: Cell<NftItemInitAtDeployment>,
) {
    val deployMsg = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        dest: calcDeployedNftItem(itemIndex, contract.getAddress(), nftItemCode),
        value: 0,
        body: initParams,
    });
    deployMsg.send(
        SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_BOUNCE_ON_ACTION_FAIL,
    );
}

type AllowedMessageToClassicCollection =
    | RequestRoyaltyParams
    | DeployClassicNft
    | ChangeCollectionAdmin
    | SetClassicMaxItems
    | SetClassicEditionPrice
    | PrepareClassicEdition
    | ApproveClassicEdition
    | RequestPreparedClassicEdition
    | InitializeClassicCollection
    | MintLegAcknowledgement

fun onInternalMessage(in: InMessage) {
    val msg = lazy AllowedMessageToClassicCollection.fromSlice(in.body);

    match (msg) {
        InitializeClassicCollection => {
            val storage = lazy ClassicCollectionStorage.load();
            assert (in.senderAddress == storage.adminAddress) throw Errors.NotFromAdmin;
            assert (msg.collectionId == storage.collectionId) throw Errors.InvalidItemIndex;
        }

        DeployClassicNft => {
            var storage = lazy ClassicCollectionStorage.load();
            assert (in.senderAddress == storage.adminAddress) throw Errors.NotFromAdmin;
            assert (msg.itemIndex == storage.nextItemIndex) throw Errors.InvalidItemIndex;
            assert (storage.nextItemIndex < storage.maxItems) throw Errors.ArtworkCapacityReached;
            assert (storage.pendingMintQueryId == 0) throw Errors.ArtworkMintPending;
            val result = storage.preparedEditions.get(msg.itemIndex);
            assert (result.isFound) throw Errors.ArtworkEditionNotPrepared;
            val edition = result.loadValue();
            assert (edition.creatorApproved) throw Errors.ArtworkEditionNotApproved;
            assert (edition.version == msg.expectedVersion) throw CLASSIC_VERSION_CHANGED;
            val init = msg.initParams.load();
            assert (
                OffchainMetadataReply { string: init.content }.toCell().hash() ==
                OffchainMetadataReply { string: edition.content }.toCell().hash()
            ) throw Errors.ArtworkContentChanged;
            assert (init.ackAddress == contract.getAddress()) throw Errors.ArtworkInvalidAck;
            assert (init.mintQueryId != 0) throw Errors.ArtworkInvalidAck;
            storage.pendingMintQueryId = init.mintQueryId;
            storage.pendingMintIndex = msg.itemIndex;
            deployPrimaryNftItem(msg.itemIndex, storage.nftItemCode, msg.initParams);
            storage.nextItemIndex += 1;
            storage.save();
        }

        MintLegAcknowledgement => {
            var storage = lazy ClassicCollectionStorage.load();
            val expectedItem = calcDeployedNftItem(
                msg.itemIndex,
                contract.getAddress(),
                storage.nftItemCode,
            ).calculateAddress();
            assert (in.senderAddress == expectedItem) throw Errors.NotFromCollection;

            assert (msg.leg == 0) throw Errors.ArtworkInvalidAck;
            if (storage.pendingMintQueryId == 0) {
                return;
            }
            if (storage.pendingMintQueryId != 0) {
                assert (
                    msg.queryId == storage.pendingMintQueryId &&
                    msg.itemIndex == storage.pendingMintIndex
                ) throw Errors.ArtworkInvalidAck;
                storage.pendingMintQueryId = 0;
                storage.preparedEditions.delete(msg.itemIndex);
                storage.save();
            }

            val ack = createMessage({
                bounce: BounceMode.NoBounce,
                dest: storage.adminAddress,
                value: 0,
                body: msg,
            });
            ack.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }

        RequestRoyaltyParams => {
            val storage = lazy ClassicCollectionStorage.load();
            val respondMsg = createMessage({
                bounce: BounceMode.NoBounce,
                dest: in.senderAddress,
                value: 0,
                body: ResponseRoyaltyParams {
                    queryId: msg.queryId,
                    royaltyParams: storage.royaltyParams.load(),
                },
            });
            respondMsg.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }

        ChangeCollectionAdmin => {
            var storage = lazy ClassicCollectionStorage.load();
            assert (in.senderAddress == storage.adminAddress) throw Errors.NotFromAdmin;
            storage.adminAddress = msg.newAdminAddress;
            storage.save();
        }

        SetClassicMaxItems => {
            var storage = lazy ClassicCollectionStorage.load();
            assert (in.senderAddress == storage.adminAddress) throw Errors.NotFromAdmin;
            assert (msg.maxItems >= storage.nextItemIndex) throw Errors.ArtworkCapacityBelowMinted;
            storage.maxItems = msg.maxItems;
            storage.save();
        }

        SetClassicEditionPrice => {
            var storage = lazy ClassicCollectionStorage.load();
            assert (in.senderAddress == storage.adminAddress) throw Errors.NotFromAdmin;
            assert (storage.pendingMintQueryId == 0) throw Errors.ArtworkMintPending;
            assert (
                msg.itemIndex >= storage.nextItemIndex
            ) throw Errors.ArtworkEditionAlreadyMinted;
            val result = storage.preparedEditions.get(msg.itemIndex);
            assert (result.isFound) throw Errors.ArtworkEditionNotPrepared;
            var edition = result.loadValue();
            assert (edition.version == msg.expectedVersion) throw CLASSIC_VERSION_CHANGED;
            assert (msg.price > 0) throw Errors.ArtworkPriceInvalid;
            edition.price = msg.price;
            edition.version += 1;
            storage.preparedEditions.set(msg.itemIndex, edition);
            storage.save();

            val creator = storage.royaltyParams.load().royaltyAddress;
            val excess = createMessage({
                bounce: BounceMode.NoBounce,
                dest: creator,
                value: 0,
                body: ReturnExcessesBack { queryId: msg.queryId },
            });
            excess.send(
                SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_IGNORE_ERRORS,
            );
        }

        PrepareClassicEdition => {
            var storage = lazy ClassicCollectionStorage.load();
            val royalty = storage.royaltyParams.load();
            val fromCreator = in.senderAddress == royalty.royaltyAddress;
            assert (
                in.senderAddress == storage.adminAddress || fromCreator
            ) throw Errors.NotFromAdmin;
            assert (storage.pendingMintQueryId == 0) throw Errors.ArtworkMintPending;
            assert (
                msg.itemIndex >= storage.nextItemIndex
            ) throw Errors.ArtworkEditionAlreadyMinted;
            assert (msg.itemIndex < storage.maxItems) throw Errors.ArtworkCapacityReached;
            assert (msg.price > 0) throw Errors.ArtworkPriceInvalid;
            val old = storage.preparedEditions.get(msg.itemIndex);
            // Preparation creates an Edition. Existing price changes must pass
            // through Controller's active-sale lock, never through this path.
            assert (!old.isFound) throw 791;
            val version: uint64 = old.isFound ? old.loadValue().version : 0;
            assert (msg.expectedVersion == version) throw CLASSIC_VERSION_CHANGED;
            storage
                .preparedEditions
                .set(
                    msg.itemIndex,
                    ClassicPreparedEdition {
                        content: msg.content,
                        price: msg.price,
                        version: version + 1,
                        creatorApproved: fromCreator,
                    },
                );
            storage.save();
        }

        ApproveClassicEdition => {
            var storage = lazy ClassicCollectionStorage.load();
            val royalty = storage.royaltyParams.load();
            assert (
                in.senderAddress == royalty.royaltyAddress
            ) throw Errors.ArtworkCreatorNotAuthorized;
            assert (
                msg.itemIndex >= storage.nextItemIndex
            ) throw Errors.ArtworkEditionAlreadyMinted;
            assert (msg.itemIndex < storage.maxItems) throw Errors.ArtworkCapacityReached;
            val result = storage.preparedEditions.get(msg.itemIndex);
            assert (result.isFound) throw Errors.ArtworkEditionNotPrepared;
            var prepared = result.loadValue();
            assert (storage.pendingMintQueryId == 0) throw Errors.ArtworkMintPending;
            assert (msg.expectedPrice == prepared.price) throw Errors.ArtworkPriceChanged;
            assert (msg.expectedVersion == prepared.version) throw CLASSIC_VERSION_CHANGED;
            assert (
                OffchainMetadataReply { string: prepared.content }.toCell().hash() ==
                msg.contentHash
            ) throw Errors.ArtworkContentChanged;
            prepared.creatorApproved = true;
            prepared.version += 1;
            storage.preparedEditions.set(msg.itemIndex, prepared);
            storage.save();
        }

        RequestPreparedClassicEdition => {
            val storage = lazy ClassicCollectionStorage.load();
            val result = storage.preparedEditions.get(msg.itemIndex);
            assert (result.isFound) throw Errors.ArtworkEditionNotPrepared;
            val response = createMessage({
                bounce: BounceMode.NoBounce,
                dest: in.senderAddress,
                value: 0,
                body: ResponsePreparedClassicEdition {
                    queryId: msg.queryId,
                    itemIndex: msg.itemIndex,
                    nextItemIndex: storage.nextItemIndex,
                    maxItems: storage.maxItems,
                    adminAddress: storage.adminAddress,
                    royaltyParams: storage.royaltyParams,
                    preparedEdition: result.loadValue().toCell(),
                },
            });
            response.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }

        else => {
            assert (in.body.isEmpty()) throw 0xFFFF;
        }
    }
}

fun onBouncedMessage(in: InMessageBounced) {
    var storage = lazy ClassicCollectionStorage.load();
    if (storage.pendingMintQueryId == 0) {
        return;
    }
    val expectedItem = calcDeployedNftItem(
        storage.pendingMintIndex,
        contract.getAddress(),
        storage.nftItemCode,
    ).calculateAddress();
    if (in.senderAddress != expectedItem) {
        return;
    }
    val queryId = storage.pendingMintQueryId;
    val itemIndex = storage.pendingMintIndex;
    assert (storage.nextItemIndex == itemIndex + 1) throw Errors.ArtworkInvalidAck;
    storage.nextItemIndex = itemIndex;
    storage.pendingMintQueryId = 0;
    storage.save();

    val failed = createMessage({
        bounce: BounceMode.NoBounce,
        dest: storage.adminAddress,
        value: 0,
        body: ClassicItemDeploymentFailed { queryId, itemIndex },
    });
    failed.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
}

get fun get_collection_data(): CollectionDataReply {
    val storage = lazy ClassicCollectionStorage.load();
    val content = lazy storage.content.load();
    return {
        nextItemIndex: storage.nextItemIndex,
        collectionMetadata: content.collectionMetadata,
        adminAddress: storage.adminAddress,
    };
}

get fun get_nft_address_by_index(itemIndex: int): address {
    val storage = lazy ClassicCollectionStorage.load();
    val nftDeployed = calcDeployedNftItem(itemIndex, contract.getAddress(), storage.nftItemCode);
    return nftDeployed.calculateAddress();
}

get fun royalty_params(): RoyaltyParams {
    val storage = lazy ClassicCollectionStorage.load();
    return storage.royaltyParams.load();
}

get fun max_items(): uint64 {
    val storage = lazy ClassicCollectionStorage.load();
    return storage.maxItems;
}

get fun prepared_edition(itemIndex: uint64): ClassicPreparedEdition {
    val storage = lazy ClassicCollectionStorage.load();
    val result = storage.preparedEditions.get(itemIndex);
    assert (result.isFound) throw Errors.ArtworkEditionNotPrepared;
    return result.loadValue();
}

get fun get_nft_content(
    _itemIndex: int,
    individualNftContent: string,
): Cell<OffchainMetadataReply> {
    val storage = lazy ClassicCollectionStorage.load();
    val content = lazy storage.content.load();
    var b = StringBuilder.create();
    b.append(content.commonContent);
    b.append(individualNftContent);
    return OffchainMetadataReply { string: b.build() }.toCell();
}

get fun collection_id(): uint64 {
    return ClassicCollectionStorage.load().collectionId;
}

get fun protocol_version(): int {
    return CLASSIC_PROTOCOL_VERSION;
}

get fun has_prepared_edition(itemIndex: uint64): bool {
    return ClassicCollectionStorage.load().preparedEditions.exists(itemIndex);
}
