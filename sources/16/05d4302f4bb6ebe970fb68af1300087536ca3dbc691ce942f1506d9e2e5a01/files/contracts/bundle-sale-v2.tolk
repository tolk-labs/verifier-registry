import "@stdlib/gas-payments"

tolk 1.4.2

// A notification that lands before the deploy is lost; the server marks those NFTs with a signed external.

enum State: uint2 {
    Config = 0,
    Active = 1,
    Completed = 2,
    Canceled = 3,
}

const BASE_GAS = ton("0.05");
const PER_NFT_GAS = ton("0.015");

const OP_NFT_TRANSFER: int = 0x5fcc3d14;
const TOPIC_NFT_TRANSFER_BOUNCED: int = 0x4254424E;

const ERR_PAYLOAD_FOR_ANOTHER_OP = 420;

struct NftEntry {
    received: bool
    offchain: bool
    returned: bool
}

struct Fees {
    marketplaceAddress: address
    marketplaceFeeAddress: address
    feeFactor: uint32
    feeBase: uint32
}

struct Storage {
    state: State
    publicKey: uint256
    sellerAddress: address
    bundlePrice: coins
    nftCount: uint8
    onchainNftCount: uint8
    nftsReceived: uint8
    fees: Cell<Fees>
    nfts: map<uint256, NftEntry>
    queryId: uint64
    salt: uint64
}

fun Storage.load() {
    return Storage.fromCell(contract.getData())
}

fun Storage.save(self) {
    contract.setData(self.toCell())
}

struct (0x00000000) Deploy {
    rest: RemainingBitsAndRefs
}

struct (0x05138d91) OwnershipAssigned {
    queryId: uint64
    prevOwner: address
    rest: RemainingBitsAndRefs
}

struct (0x42554E44) BuyBundle {
    queryId: uint64
    rest: RemainingBitsAndRefs
}

struct (0x43414E43) CancelBundle {
    queryId: uint64
}

struct (0x55504442) UpdateBundle {
    queryId: uint64
    signature: bits512
    payload: cell
}

struct ProxiedMessage {
    mode: uint8
    message: cell
}

struct (0x0000022b) Emergency {
    queryId: uint64
    proxied: Cell<ProxiedMessage>
}

type BundleMessage = Deploy | OwnershipAssigned | BuyBundle | CancelBundle | UpdateBundle | Emergency

// A signed payload starts with the opcode of its message: one server key signs payloads of several contracts.
struct (0x42554E44) BuyPayload {
    bundleAddress: address
    queryId: uint64
    buyerAddress: address
}

struct (0x55504442) UpdatePayload {
    bundleAddress: address
    queryId: uint64
    newPrice: coins
}

struct (0x4d4b4e46) MarkNfts {
    signature: bits512
    payload: cell
}

struct (0x4d4b4e46) MarkPayload {
    bundleAddress: address
    validUntil: uint32
    nfts: map<uint256, bool>
}

struct (0x5fcc3d14) NftTransfer {
    queryId: uint64
    newOwner: address
    responseDestination: address
    customPayload: cell?
    forwardTonAmount: coins
    forwardPayload: cell?
}

@inline
fun minGas(nftCount: int): int {
    return BASE_GAS + nftCount * PER_NFT_GAS;
}

@inline
fun isLive(state: State): bool {
    return (state == State.Config) | (state == State.Active);
}

@noinline
fun sendMoney(dest: address, amount: int, mode: int) {
    val msg = createMessage({
        bounce: BounceMode.NoBounce,
        value: amount,
        dest: dest,
    });
    msg.send(mode);
}

// The excess goes to the new owner. value == 0 carries the rest of the incoming message: that is how an NFT goes back.
@noinline
fun transferNft(nftAddress: address, newOwner: address, queryId: int, value: int, mode: int, bounce: BounceMode) {
    val msg = createMessage({
        bounce,
        value: value,
        dest: nftAddress,
        body: NftTransfer {
            queryId,
            newOwner,
            responseDestination: newOwner,
            customPayload: null,
            forwardTonAmount: value == 0 ? 0 : 1,
            forwardPayload: null,
        },
    });
    msg.send(mode);
}

// Only received entries: each one brought its forward amount, which pays for its transfer.
fun transferReceived(nfts: map<uint256, NftEntry>, newOwner: address, queryId: int) {
    var entry = nfts.findFirst();
    while (entry.isFound) {
        if (entry.loadValue().received) {
            transferNft(address.fromWorkchainAndHash(BASECHAIN, entry.getKey()), newOwner, queryId, PER_NFT_GAS, SEND_MODE_PAY_FEES_SEPARATELY, BounceMode.Only256BitsOfBody);
        }
        entry = nfts.iterateNext(entry);
    }
}

fun Storage.markReceived(mutate self, nftHash: uint256) {
    self.nfts.set(nftHash, { received: true, offchain: false, returned: false });
    self.nftsReceived += 1;
    if (self.nftsReceived == self.onchainNftCount) {
        self.state = State.Active;
    }
}

fun onOwnershipAssigned(mutate storage: Storage, nftAddress: address, prevOwner: address, queryId: int) {
    val (nftWorkchain, nftHash) = nftAddress.getWorkchainAndHash();
    val lookup = storage.nfts.get(nftHash);
    if (lookup.isFound & (nftWorkchain == BASECHAIN)) {
        val nft = lookup.loadValue();
        // After the sale the NFT has left: a new notification means it came back, and it is returned.
        if (nft.received & isLive(storage.state)) {
            return;
        }
        if (!nft.offchain & (storage.state == State.Config)) {
            if (prevOwner == storage.sellerAddress) {
                storage.markReceived(nftHash);
                storage.save();
                return;
            }
            storage.nfts.set(nftHash, { received: false, offchain: false, returned: true });
            storage.save();
        }
    }
    // A return never bounces: a stale notification of an NFT that has left makes a return the NFT rejects.
    transferNft(nftAddress, prevOwner, queryId, 0, SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE, BounceMode.NoBounce);
}

fun onInternalMessage(inMsg: InMessage) {
    if (inMsg.body.remainingBitsCount() < 32) {
        return;
    }

    val senderAddress = inMsg.senderAddress;
    val msgValue = inMsg.valueCoins;
    var storage = lazy Storage.load();

    val msg = lazy BundleMessage.fromSlice(inMsg.body);
    match (msg) {
        Deploy => {
            return;
        }
        OwnershipAssigned => {
            onOwnershipAssigned(mutate storage, senderAddress, msg.prevOwner, msg.queryId);
        }
        BuyBundle => {
            assert(storage.state == State.Active) throw 501;

            val requiredGas = minGas(storage.nftsReceived);
            assert(msgValue >= storage.bundlePrice + requiredGas) throw 503;
            assert(msgValue <= storage.bundlePrice + requiredGas) throw 504;

            if (storage.nftCount > storage.onchainNftCount) {
                var rest = msg.rest;
                val signature = rest.loadBits(512);
                val payloadCell = rest.loadRef();
                assert(isSignatureValid(payloadCell.hash(), signature, storage.publicKey)) throw 35;

                val payload = BuyPayload.fromCell(payloadCell, { throwIfOpcodeDoesNotMatch: ERR_PAYLOAD_FOR_ANOTHER_OP });
                assert(payload.bundleAddress == contract.getAddress()) throw 505;
                assert(payload.queryId == msg.queryId) throw 506;
                assert(payload.buyerAddress == senderAddress) throw 507;
            }

            val fees = storage.fees.load();
            val mpFee = fees.feeBase == 0 ? 0 : mulDivFloor(storage.bundlePrice, fees.feeFactor, fees.feeBase);
            if (mpFee > 0) {
                sendMoney(fees.marketplaceFeeAddress, mpFee, SEND_MODE_PAY_FEES_SEPARATELY);
            }

            transferReceived(storage.nfts, senderAddress, msg.queryId);
            sendMoney(storage.sellerAddress, 0, SEND_MODE_CARRY_ALL_BALANCE);

            storage.state = State.Completed;
            storage.queryId = msg.queryId;
            storage.save();
        }
        CancelBundle => {
            assert(isLive(storage.state)) throw 601;
            val fees = storage.fees.load();
            assert((senderAddress == storage.sellerAddress) | (senderAddress == fees.marketplaceAddress)) throw 603;
            setGasLimitToMaximum();

            transferReceived(storage.nfts, storage.sellerAddress, msg.queryId);
            sendMoney(storage.sellerAddress, 0, SEND_MODE_CARRY_ALL_BALANCE);

            storage.state = State.Canceled;
            storage.queryId = msg.queryId;
            storage.save();
        }
        UpdateBundle => {
            assert(isLive(storage.state)) throw 701;
            assert(senderAddress == storage.sellerAddress) throw 703;
            assert(isSignatureValid(msg.payload.hash(), msg.signature as slice, storage.publicKey)) throw 35;

            val payload = UpdatePayload.fromCell(msg.payload, { throwIfOpcodeDoesNotMatch: ERR_PAYLOAD_FOR_ANOTHER_OP });
            assert(payload.bundleAddress == contract.getAddress()) throw 704;
            assert(payload.queryId == msg.queryId) throw 705;
            assert(msg.queryId > storage.queryId) throw 706;

            storage.bundlePrice = payload.newPrice;
            storage.queryId = msg.queryId;
            storage.save();
        }
        Emergency => {
            val fees = storage.fees.load();
            assert(senderAddress == fees.marketplaceAddress) throw 801;
            assert(!isLive(storage.state)) throw 802;

            val proxied = msg.proxied.load();
            assert((proxied.mode & SEND_MODE_DESTROY) != SEND_MODE_DESTROY) throw 803;
            val out: OutMessage = { messageCell: proxied.message };
            out.send(proxied.mode);
        }
        else => {
            throw 0xffff;
        }
    }
}

// Every check runs before acceptExternalMessage: a replayed external must not spend the balance.
fun onExternalMessage(inMsg: slice) {
    var storage = lazy Storage.load();
    assert(storage.state == State.Config) throw 501;

    val msg = MarkNfts.fromSlice(inMsg);
    assert(isSignatureValid(msg.payload.hash(), msg.signature as slice, storage.publicKey)) throw 35;

    val payload = MarkPayload.fromCell(msg.payload, { throwIfOpcodeDoesNotMatch: ERR_PAYLOAD_FOR_ANOTHER_OP });
    assert(payload.bundleAddress == contract.getAddress()) throw 419;
    assert(blockchain.now() < payload.validUntil) throw 507;

    var accepted = false;
    var entry = payload.nfts.findFirst();
    while (entry.isFound) {
        val nftHash = entry.getKey();
        val lookup = storage.nfts.get(nftHash);
        if (lookup.isFound) {
            val nft = lookup.loadValue();
            if (!nft.received & !nft.offchain & !nft.returned) {
                if (!accepted) {
                    acceptExternalMessage();
                    accepted = true;
                }
                storage.markReceived(nftHash);
            }
        }
        entry = payload.nfts.iterateNext(entry);
    }
    storage.save();
}

fun onBouncedMessage(inMsg: InMessageBounced) {
    var bouncedBody = inMsg.bouncedBody;
    bouncedBody.skipBouncedPrefix();
    if (bouncedBody.remainingBitsCount() < 32 + 64) {
        return;
    }

    val op = bouncedBody.loadUint(32);
    if (op != OP_NFT_TRANSFER) {
        return;
    }
    val queryId = bouncedBody.loadUint(64);

    // Only buy and cancel send a bounceable transfer, and only of received NFTs.
    // So a bounced transfer of a received NFT strands it: log it for the emergency recovery.
    val storage = lazy Storage.load();
    val (_, nftHash) = inMsg.senderAddress.getWorkchainAndHash();
    val lookup = storage.nfts.get(nftHash);
    if (!lookup.isFound || !lookup.loadValue().received) {
        return;
    }

    val logMsg = createExternalLogMessage({
        dest: ExtOutLogBucket { topic: TOPIC_NFT_TRANSFER_BOUNCED },
        body: beginCell()
            .storeAddress(inMsg.senderAddress)
            .storeUint(queryId, 64)
            .endCell(),
    });
    logMsg.send(SEND_MODE_REGULAR);
}

get fun get_bundle_data_v2() {
    val storage = Storage.load();
    val fees = storage.fees.load();

    return (
        storage.state as int,
        storage.sellerAddress,
        storage.bundlePrice,
        storage.nftCount,
        storage.onchainNftCount,
        storage.nftsReceived,
        storage.nfts,
        fees.marketplaceAddress,
        fees.marketplaceFeeAddress,
        fees.feeFactor,
        fees.feeBase,
        storage.publicKey,
        storage.queryId,
        minGas(storage.nftsReceived),
        storage.salt,
    )
}
