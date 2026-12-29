import "YekaClassicControllerState"

// CM-02/E1: FROZEN Classic-only policy constants. No value, type, fee or reserve changes.
// The Controller imports these declarations as source-only helpers; no new on-chain account.
const SALE_AWAIT_QUOTE = 1
const SALE_AWAIT_NFT = 2
const SALE_AWAIT_YEKA = 3
const SALE_COMPLETE = 4
const SALE_CANCELLED = 5
const SALE_YEKA_FAILED = 6
const SALE_SOURCE_BUY_NOW = 1
const SALE_SOURCE_BID = 2
const SALE_ACTION_CAP = 1
const SALE_ACTION_CREATOR = 2
const SALE_CREATOR_PAYOUT = 1
const SALE_PROJECT_PAYOUT = 2
const SALE_COLLECTION_DEPLOY_MIN = grams("0.1")
const BID_ACTION_RESERVE = grams("0.05")
const PRICE_UPDATE_RESERVE = grams("0.1")
// The execution reserve is separate from the per-classic price. Rebenchmark
// against a real new Controller before making a paid Testnet build available.
const SALE_EXECUTION_RESERVE = grams("1.5")

fun classicAdminBit(governance: ClassicSaleGovernance, sender: address): uint8 {
    if (sender == governance.admin1) {
        return 1;
    }
    if (sender == governance.admin2) {
        return 2;
    }
    if (sender == governance.admin3) {
        return 4;
    }
    return 0;
}

fun classicLegQueryId(queryId: uint64, leg: uint8): uint64 {
    return (queryId * 4) + leg;
}
