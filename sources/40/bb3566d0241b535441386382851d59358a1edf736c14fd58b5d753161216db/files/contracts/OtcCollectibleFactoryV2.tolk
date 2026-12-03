import "@gen/OtcCollectibleOrderV2.code"
import "collectible-constants"
import "collectible-errors"
import "collectible-messages"
import "collectible-v2-messages"
import "telegram-item-proof"
import "collectible-storage"

contract OtcCollectibleFactoryV2 {
    author: "GroypFi"
    version: "2.0.0"
    description: "GroypFi Telegram collectible OTC factory: isolated seller-first NFT escrow, GRAM only"
    storage: CollectibleFactoryStorage
    incomingMessages: AllowedMessageToCollectibleFactory
}

type AllowedMessageToCollectibleFactory =
    | CreateCollectibleOrderV2
    | CollectibleSetPaused
    | CollectibleRaiseCap
    | CollectibleProposeAdmin
    | CollectibleClaimAdmin

fun collectibleOrderStateInit(maker: address, nonce: uint64): AutoDeployAddress {
    return {
        stateInit: {
            code: otcCollectibleOrderV2CompiledCode(),
            data: initialCollectibleOrderStorage(contract.getAddress(), maker, nonce).toCell(),
        },
    };
}

fun onBouncedMessage(_in: InMessageBounced) {
    // InitCollectibleOrder cannot fail for the factory, so nothing bounces back here.
}

fun onInternalMessage(in: InMessage) {
    val msg = lazy AllowedMessageToCollectibleFactory.fromSlice(in.body);
    match (msg) {
        CreateCollectibleOrderV2 => {
            val storage = lazy CollectibleFactoryStorage.load();
            assert (!storage.paused) throw OtcCollectibleErrors.Paused;
            assert (in.valueCoins >= COLLECTIBLE_CREATE_VALUE) throw OtcCollectibleErrors.NotEnoughValue;
            assert (in.senderAddress.getWorkchain() == BASECHAIN) throw OtcCollectibleErrors.WrongWorkchain;
            assert (msg.nonce < (1 << 56)) throw OtcCollectibleErrors.BadDeposit;
            val req = msg.request.load();
            val proof = msg.proof.load();
            assert (req.nftItem == verifiedTelegramItem(proof)) throw OtcCollectibleErrors.NotItem;
            assert (req.nftItem.getWorkchain() == BASECHAIN) throw OtcCollectibleErrors.WrongWorkchain;
            if (req.privateTaker != null) {
                assert (req.privateTaker!.getWorkchain() == BASECHAIN) throw OtcCollectibleErrors.WrongWorkchain;
                assert (req.privateTaker! != in.senderAddress) throw OtcCollectibleErrors.NotPrivateTaker;
            }
            assert (req.totalPrice >= COLLECTIBLE_MIN_ORDER_PRICE) throw OtcCollectibleErrors.BelowMinPrice;
            assert (req.totalPrice <= storage.maxOrderNano) throw OtcCollectibleErrors.AboveCap;

            val deploy = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                dest: collectibleOrderStateInit(in.senderAddress, msg.nonce),
                value: 0,
                body: InitCollectibleOrder {
                    queryId: msg.queryId,
                    feeWallet: storage.feeWallet,
                    request: msg.request,
                },
            });
            deploy.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }

        CollectibleSetPaused => {
            var storage = lazy CollectibleFactoryStorage.load();
            assert (in.senderAddress == storage.admin) throw OtcCollectibleErrors.NotAdmin;
            storage.paused = msg.paused;
            storage.save();
        }

        CollectibleRaiseCap => {
            var storage = lazy CollectibleFactoryStorage.load();
            assert (in.senderAddress == storage.admin) throw OtcCollectibleErrors.NotAdmin;
            assert (msg.newMaxOrderNano > storage.maxOrderNano) throw OtcCollectibleErrors.CapCanOnlyRise;
            storage.maxOrderNano = msg.newMaxOrderNano;
            storage.save();
        }

        CollectibleProposeAdmin => {
            var storage = lazy CollectibleFactoryStorage.load();
            assert (in.senderAddress == storage.admin) throw OtcCollectibleErrors.NotAdmin;
            storage.pendingAdmin = msg.newAdmin;
            storage.save();
        }

        CollectibleClaimAdmin => {
            var storage = lazy CollectibleFactoryStorage.load();
            assert (storage.pendingAdmin != null) throw OtcCollectibleErrors.NotAdmin;
            assert (in.senderAddress == storage.pendingAdmin!) throw OtcCollectibleErrors.NotAdmin;
            storage.admin = storage.pendingAdmin!;
            storage.pendingAdmin = null;
            storage.save();
        }

        else => {
            assert (in.body.isEmpty()) throw OtcCollectibleErrors.UnknownOp;
        }
    }
}

get fun get_collectible_factory_data(): CollectibleFactoryStorage {
    return CollectibleFactoryStorage.load();
}

get fun get_collectible_order_address(maker: address, nonce: int): address {
    return collectibleOrderStateInit(maker, nonce).calculateAddress();
}

get fun get_collectible_order_code_hash(): int {
    return otcCollectibleOrderV2CompiledCode().hash();
}
