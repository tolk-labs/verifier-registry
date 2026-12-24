// Derive the escrow's official USDT wallet from the canonical master, exact wallet code
// and owner address, preventing unrelated jetton wallets from authenticating notifications.
//
// The mainnet Tether code epoch is pinned through an exotic library reference. A code
// change fails closed; checkout must remain disabled until a compatible escrow is released.
// The layout matches the mainnet get_wallet_address result.

import "@acton/tolk-stdlib/exotic-cells"
import "@contracts/common/usdt/network_constants"

fun usdtMaster(): address {
    return address(USDT_MASTER_RAW);
}

// Library-reference cell: an 8-bit type-2 tag followed by the code hash.
fun usdtWalletCode(): cell {
    return beginCell()
        .storeInt(ExoticCellType.LibraryReference, 8)
        .storeUint(USDT_WALLET_CODE_HASH, 256)
        .endCellSpecial();
}

// Official USDT wallet StateInit: status:uint4=0, balance:coins=0, owner, master.
// Derivation and deployment share this builder; one changed bit yields a different address.
fun usdtWalletInitFor(owner: address): AutoDeployAddress {
    val walletData = beginCell()
        .storeUint(0, 4)
        .storeCoins(0)
        .storeAddress(owner)
        .storeAddress(usdtMaster())
        .endCell();

    return { stateInit: { code: usdtWalletCode(), data: walletData } };
}

// Official USDT wallet address for owner.
fun deriveUsdtWalletFor(owner: address): address {
    return usdtWalletInitFor(owner).calculateAddress();
}
