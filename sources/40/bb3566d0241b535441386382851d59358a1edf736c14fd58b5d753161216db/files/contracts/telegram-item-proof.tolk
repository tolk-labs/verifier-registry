import "collectible-v2-messages"
import "collectible-errors"

// Immutable official address namespace. No registry setter or admin attestation.
fun telegramItemCodeHash(collection: address): int {
    if (collection == address("0:80d78a35f955a14b679faa887ff4cd5bfc0f43b4a4eea2a7e6927f3701b273c2")) {
        return 0xa7a2616a4d639a076c2f67e7cce0423fd2a1c2ee550ad651c1eda16ee13bcaca;
    }
    if (collection == address("0:0e41dc1dc3c9067ed24248580e12b3359818d83dee0304fabcf80845eafafdb2")) {
        return 0x5b092991650fbc48b3288b08acc7677b22e4c25d48458c56d2a17f23e806b6b4;
    }
    // Six exact gift collections use the second Telemint library implementation.
    if (
        collection == address("0:fd8a466aeb13e02a3ce67411b41b44bcd11bd42636f0807acf6570ca73fc2c13") ||
        collection == address("0:d3ae8fa88096d2ee8f8e043e9bb76372b0fb7b4a71a6e737ee457181d6713fad") ||
        collection == address("0:46fa0e9a864014196a5e7d66f1f83ffdb10f2859bbf2ea9baeabbf14d9ce0d50") ||
        collection == address("0:388b9f22b92f4351846d519f7bb19a399a791b898501a565d039eddd11409c3f") ||
        collection == address("0:13b9419dbeb8cbbd3584e69a5514e542a94d9d9422d49ca4ecbb49f52589bd95") ||
        collection == address("0:70dad3b951a27873f617b7723ccb9283d24dfbb2d699c5e755d8ee479abca22b")) {
        return 0x30dcd7d5b6fcf5968c2791e1e31ad732f2672f2986e1d6970eb03cca22d23251;
    }
    if (
        collection == address("0:c845e95e3a44f1083e20fd7126f318f42d8360ebecccb13180030080faf11b90") ||
        collection == address("0:b01057d46db47edb67e7dd583152906297b6f0050a841e6ef081061b598f5cd3") ||
        collection == address("0:8c06079134e8d9a3a03f1a91781bae954c0f15e2fa528ad219cc93f7433e193b") ||
        collection == address("0:cb33ae6dd2c852ee064083494c96d187621b14f783f3b0c24785889b99157b91") ||
        collection == address("0:2d81b8521cea93c63b912cb38069be93eba14f71059335dfc34f7560086d7eb4") ||
        collection == address("0:342418950a3760aa48878989888135016d923a98d6e74b29aa7f41c50bb161c6") ||
        collection == address("0:42c059da94dd1a1b3a098158a1b4c2d3797b8a3bfb47231abb6dd74d9671f626") ||
        collection == address("0:147df416974f7fca15c34e9f28375dcfc7cca03e6d317323468473a238d57ec7") ||
        collection == address("0:2ab45e6d64880d65a97cd0287374f32f64237c3846c909524f9ffd3134f82140") ||
        collection == address("0:add82df2091357dbaec1de5ea1d50b14e9a826e1981301becda551a214a9415c") ||
        collection == address("0:427bbe46d00863a82eb807b1ff0473f4c207ce357ff1f7caecce6b04c2774354") ||
        collection == address("0:7cccbcc438540adea4f231880f0fc06ece63706e59e8baa681f343d6facd84ee") ||
        collection == address("0:2544ea639b5935996df4afad6a471de5607b1991329755289a1c42213a59d803") ||
        collection == address("0:a0d216c63d98d105d72b138cb23df32476966c62557395641f7ea813d2bfabff") ||
        collection == address("0:488f4b85faa2004aabfaa88bdc4e27f6c0a49db7859073899ca01cb0369e469e") ||
        collection == address("0:812bf241012000e57573d43d7b3e7fbe91068c5a6d1bf7045e56db047513b84e") ||
        collection == address("0:8170c3e9123289cac4dbe77e0dbeddc55d0824cd5ca169a043232adc68a0f53e") ||
        collection == address("0:ec899ba58909ff15351ec8255a561a2396363b2e68a6754b492b54a7b464f37d") ||
        collection == address("0:bace389df2f24d116a9c5e4d745e3b1d0cb44a6dc3d9cdb1eeb2e116e85a2439") ||
        collection == address("0:ea1f04b353823f538e2f48cf440cfe07186296cbdc968dbce4a426b72bc88c04") ||
        collection == address("0:3694772f6565bf6cdff634c2ab90452ff71cfa7f1f304c4e6ea5af2ed677996f") ||
        collection == address("0:de5f4175183ba0363b7190546286ef59c8516e981bf68d8179025d6d871d800c") ||
        collection == address("0:bba0f6be8090d9e894705b4596e161ff5639fb8a82a67c374522d0fb9d814675") ||
        collection == address("0:63cdd8b6ed923e45ef7738e2226b49bb626514f1df2e6c936c4ad65373ba8d26") ||
        collection == address("0:198ee50999b3fe578472a308dec61edb21c74daeba23af458a4a9760801d336e") ||
        collection == address("0:5ac82636c19c2b54113135f2cbf2ff4ad261cd9ab4139ed665760a58891c01fd") ||
        collection == address("0:412d116d0bfdcf2f1369597e677dc8706a993b796706dddccaa316d5e9c5b3a9") ||
        collection == address("0:341334585f9c26feae3afcd5fc6fb11886d3a45df5e0b2bd3a1136e8bf56bb4a") ||
        collection == address("0:075827023de994693139142aec3240f4ecb7582258ad209aa2f8860d1e574a12") ||
        collection == address("0:8305b4186efde7f754f0cb00510fd62b24db8d5666c3dd2a6ba6aea15880c756") ||
        collection == address("0:a0693c5bdb003fdc18bc11ce0514dbbc09aba81e8d153e99f0c5dae10203ab39") ||
        collection == address("0:48d3b3d77b0f78610cfb1b037bda73cd185ea1b524ce264b94e0ac7f6e34d9bf") ||
        collection == address("0:03bc9c4cc421c0edf465623a1c7813917fb4702acd2bce355a29ea5000232767") ||
        collection == address("0:e305dbb7cd2f894fde0ec08ba9e0a54d6908f10f319c20f449db81dad18f232f") ||
        collection == address("0:43f1a04a0b836c9d832ab6409f3d09361159e27b29c9429d54819572c7556647")) {
        return 0x8b711e6809672c0335dc61d1da1dcc4059c973248af707bd586245085ea70b32;
    }
    throw OtcCollectibleErrors.NotItem;
}

fun verifiedTelegramItem(proof: TelegramItemProof): address {
    assert (proof.itemCode.hash() == telegramItemCodeHash(proof.collection)) throw OtcCollectibleErrors.NotItem;
    // Telemint canonical initial storage: config ^(uint256 index, collection), absent state.
    // Never accept supplied initial data, owners, library dictionaries or initialized state.
    val config = beginCell().storeUint(proof.index, 256).storeAddress(proof.collection).endCell();
    val data = beginCell().storeRef(config).storeUint(0, 1).endCell();
    val init: AutoDeployAddress = { stateInit: { code: proof.itemCode, data } };
    return init.calculateAddress();
}
