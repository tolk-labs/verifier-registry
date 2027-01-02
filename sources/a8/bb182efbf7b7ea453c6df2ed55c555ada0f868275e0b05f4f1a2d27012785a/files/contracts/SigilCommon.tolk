// SIGIL — shared protocol constants, messages and item state layouts.
// No admin/owner fields and no code-upgrade paths are present anywhere.

const CAP = 256;

const F_NET = grams("1");
// Measured in the current sandbox/mainnet-like config: item storage is
// ~0.00422 TON/year (10y ~0.0422 TON); 0.05 TON gives a 10+ year reserve.
const ITEM_RENT = grams("0.05");
const R_COL = grams("0.01");
const ITEM_DEPLOY_GAS = grams("0.01");
const MINT_GAS_BUDGET = grams("0.08");
const MINT_PRICE = F_NET + ITEM_RENT + R_COL + ITEM_DEPLOY_GAS + MINT_GAS_BUDGET;

const ITEM_TRANSFER_GAS = grams("0.005");

const ROYALTY_NUMERATOR = 100;
const ROYALTY_DENOMINATOR = 1000;

const OP_MINT_SIGIL = 0x53494701;
const OP_DEPLOY_ITEM = 0x53494710;
const OP_REQUEST_STATIC_DATA = 0x2fcb26a2;
const OP_REQUEST_ROYALTY_PARAMS = 0x693d3950;
const OP_REPORT_ROYALTY_PARAMS = 0xa8cb00ad;
const OP_TRANSFER = 0x5fcc3d14;
const OP_REPORT_STATIC_DATA = 0x8b771735;

const ERR_WRONG_OP = 0xffff;
const ERR_NOT_FROM_OWNER = 401;
const ERR_NOT_FROM_COLLECTION = 405;
const ERR_NOT_ENOUGH_TON = 402;
const ERR_CAP_REACHED = 403;
const ERR_INVALID_ITEM_INDEX = 406;
const ERR_INVALID_WORKCHAIN = 333;

struct RoyaltyParams {
    numerator: uint16
    denominator: uint16
    royaltyAddress: address
}

struct NftItemStorageNotInitialized {
    itemIndex: uint64
    collectionAddress: address
}

struct NftItemStorage {
    itemIndex: uint64
    collectionAddress: address
    ownerAddress: address
    content: cell
}

struct (0x53494701) MintSigil {
    queryId: uint64
}

struct (0x53494710) DeployItem {
    itemIndex: uint16
    ownerAddress: address
    content: cell
    treasury: address
    fnet: coins
}

struct (0x693d3950) RequestRoyaltyParams {
    queryId: uint64
}

struct (0xa8cb00ad) ResponseRoyaltyParams {
    queryId: uint64
    royaltyParams: RoyaltyParams
}

struct (0x5fcc3d14) AskToChangeOwnership {
    queryId: uint64
    newOwnerAddress: address
    sendExcessesTo: address?
    customPayload: dict
    forwardGrams: coins
    forwardPayload: RemainingBitsAndRefs
}

struct (0x2fcb26a2) RequestStaticData {
    queryId: uint64
}

struct (0x8b771735) ResponseStaticData {
    queryId: uint64
    itemIndex: uint256
    collectionAddress: address
}

struct (0x05138d91) NotificationForNewOwner {
    queryId: uint64
    oldOwnerAddress: address
    payload: RemainingBitsAndRefs
}

struct (0xd53276db) ReturnExcessesBack {
    queryId: uint64
}

fun calcDeployedItem(
    itemIndex: uint64,
    collectionAddress: address,
    itemCode: cell,
): AutoDeployAddress {
    val initialStorage: NftItemStorageNotInitialized = {
        itemIndex,
        collectionAddress,
    };
    return {
        stateInit: {
            code: itemCode,
            data: initialStorage.toCell(),
        }
    };
}

fun calcItemAddress(
    itemIndex: uint64,
    collectionAddress: address,
    itemCode: cell,
): address {
    return calcDeployedItem(itemIndex, collectionAddress, itemCode).calculateAddress();
}
