// SIGIL collection — ownerless, immutable cap-256 factory.
// No owner/admin field, no set_code, no pause, no price/content setter.

import "SigilCommon"
import "SigilGenerator"

struct CollectionStorage {
    nextItemIndex: uint64
    itemCode: cell
    collectionContent: cell
    treasury: address
    pendingPayers: map<uint16, address>
}

fun CollectionStorage.load(): CollectionStorage {
    return CollectionStorage.fromCell(contract.getData());
}

fun CollectionStorage.save(self) {
    contract.setData(self.toCell());
}

const KEY_NAME = "name".sha256();
const KEY_DESCRIPTION = "description".sha256();
const KEY_IMAGE_DATA = "image_data".sha256();

const ITEM_DESCRIPTION = "A deterministic on-chain seal of a TON address. 256 impressions, ownerless.";

fun deriveSeed(index: uint16, minter: address): int {
    val minterParts = minter.getWorkchainAndHash();
    val collectionParts = contract.getAddress().getWorkchainAndHash();
    val seedCell = beginCell()
        .storeSlice("SIGIL:GENESIS:v1".literalSlice())
        .storeUint(collectionParts.1, 256)
        .storeUint(index, 16)
        .storeUint(minterParts.1, 256)
        .endCell();
    return seedCell.beginParse().bitsHash() as int;
}

fun buildItemName(index: uint16): cell {
    return beginCell()
        .storeUint(0x00, 8)
        .storeSlice("SIGIL #".literalSlice())
        .storeUint(48 + index / 100, 8)
        .storeUint(48 + (index / 10) % 10, 8)
        .storeUint(48 + index % 10, 8)
        .endCell();
}

fun buildItemDescription(): cell {
    return beginCell()
        .storeUint(0x00, 8)
        .storeSlice(ITEM_DESCRIPTION.literalSlice())
        .endCell();
}

fun buildItemContent(index: uint16, seed: int): cell {
    val imageData = generateImageData(seed, index as int);
    var content: map<uint256, cell> = [];
    content.set(KEY_NAME, buildItemName(index));
    content.set(KEY_DESCRIPTION, buildItemDescription());
    content.set(KEY_IMAGE_DATA, imageData);
    return beginCell()
        .storeUint(0x00, 8)
        .storeDict(content.toLowLevelDict())
        .endCell();
}

type AllowedMessageToCollection =
    | MintSigil
    | RequestRoyaltyParams

fun handleMint(sender: address, value: coins) {
    var storage = lazy CollectionStorage.load();
    assert (storage.nextItemIndex < CAP) throw ERR_CAP_REACHED;
    assert (value >= MINT_PRICE) throw ERR_NOT_ENOUGH_TON;

    val index64 = storage.nextItemIndex;
    val index16 = index64 as uint16;
    storage.nextItemIndex = index64 + 1;
    storage.pendingPayers.set(index16, sender);
    storage.save();

    val seed = deriveSeed(index16, sender);
    val content = buildItemContent(index16, seed);

    val deployMsg = createMessage({
        bounce: BounceMode.Only256BitsOfBody,
        dest: calcDeployedItem(index64, contract.getAddress(), storage.itemCode),
        value: ITEM_RENT + F_NET + ITEM_DEPLOY_GAS,
        body: DeployItem {
            itemIndex: index16,
            ownerAddress: sender,
            content: content,
            treasury: storage.treasury,
            fnet: F_NET,
        }
    });
    deployMsg.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);

    val overpayment = value - MINT_PRICE;
    if (overpayment > 0) {
        val changeMsg = createMessage({
            bounce: BounceMode.NoBounce,
            dest: sender,
            value: overpayment,
        });
        changeMsg.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
    }
}

fun onInternalMessage(in: InMessage) {
    if (in.body.isEmpty()) {
        return;
    }

    val msg = lazy AllowedMessageToCollection.fromSlice(in.body);
    match (msg) {
        MintSigil => {
            handleMint(in.senderAddress, in.valueCoins);
        }

        RequestRoyaltyParams => {
            val storage = lazy CollectionStorage.load();
            val reply = createMessage({
                bounce: BounceMode.NoBounce,
                dest: in.senderAddress,
                value: 0,
                body: ResponseRoyaltyParams {
                    queryId: msg.queryId,
                    royaltyParams: {
                        numerator: ROYALTY_NUMERATOR,
                        denominator: ROYALTY_DENOMINATOR,
                        royaltyAddress: storage.treasury,
                    },
                }
            });
            reply.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }
    }
}

fun onBouncedMessage(in: InMessageBounced) {
    in.bouncedBody.skipBouncedPrefix();
    val bouncedOp = in.bouncedBody.loadUint(32);
    val index = in.bouncedBody.loadUint(16);
    assert (bouncedOp == OP_DEPLOY_ITEM) throw ERR_WRONG_OP;
    var storage = lazy CollectionStorage.load();

    val expectedItem = calcItemAddress(index as uint64, contract.getAddress(), storage.itemCode);
    assert (in.senderAddress == expectedItem) throw ERR_INVALID_ITEM_INDEX;

    val payerResult = storage.pendingPayers.get(index);
    if (payerResult.isFound) {
        val payer = payerResult.loadValue();
        storage.pendingPayers.delete(index);
        storage.save();

        // Index is burned: never reuse it. The bounce-insurance reserve
        // pre-funded at deployment absorbs the fee delta, not the rent floor.
        val refundMsg = createMessage({
            bounce: BounceMode.NoBounce,
            dest: payer,
            value: MINT_PRICE,
        });
        refundMsg.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
    }
}

struct CollectionDataReply {
    nextItemIndex: uint64
    collectionContent: cell
    ownerAddress: address
}

get fun get_collection_data(): CollectionDataReply {
    val storage = lazy CollectionStorage.load();
    return {
        nextItemIndex: storage.nextItemIndex,
        collectionContent: storage.collectionContent,
        // TEP-62: owner_address is a MsgAddress; zero address means no owner.
        // Returning null (addr_none) here breaks TEP-62 interface detection.
        ownerAddress: address("0:0000000000000000000000000000000000000000000000000000000000000000"),
    };
}

get fun get_nft_address_by_index(index: int): address {
    val storage = lazy CollectionStorage.load();
    return calcItemAddress(index as uint64, contract.getAddress(), storage.itemCode);
}

get fun get_nft_content(itemIndex: int, individualNftContent: cell): cell {
    return individualNftContent;
}

get fun get_royalty_params(): RoyaltyParams {
    val storage = lazy CollectionStorage.load();
    return {
        numerator: ROYALTY_NUMERATOR,
        denominator: ROYALTY_DENOMINATOR,
        royaltyAddress: storage.treasury,
    };
}

struct MintDataReply {
    cap: int
    nextItemIndex: uint64
    mintPrice: coins
    fNet: coins
    itemRent: coins
    rCol: coins
    itemDeployGas: coins
    mintGasBudget: coins
    treasury: address
    royaltyNumerator: uint16
    royaltyDenominator: uint16
}

get fun get_mint_data(): MintDataReply {
    val storage = lazy CollectionStorage.load();
    return {
        cap: CAP,
        nextItemIndex: storage.nextItemIndex,
        mintPrice: MINT_PRICE,
        fNet: F_NET,
        itemRent: ITEM_RENT,
        rCol: R_COL,
        itemDeployGas: ITEM_DEPLOY_GAS,
        mintGasBudget: MINT_GAS_BUDGET,
        treasury: storage.treasury,
        royaltyNumerator: ROYALTY_NUMERATOR,
        royaltyDenominator: ROYALTY_DENOMINATOR,
    };
}
