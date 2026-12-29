// ST01 D1: shared runtime storage boundary for the existing Controller.
// Keep the original Classic codec and all Classic message/getter paths frozen.
import "YekaClassicControllerState"

struct StickerModuleState {
    enabled: bool
}

// One record per project template, not per user or edition.
const STICKER_COLLECTION_PENDING = 1
const STICKER_COLLECTION_READY = 2
const STICKER_COLLECTION_RETRYABLE = 3

struct StickerCollectionRegistration {
    collection: address
    payer: address
    queryId: uint64
    minimumStorageReserve: coins
    status: uint8
}

struct StickerRegistryState {
    enabled: bool
    collections: map<uint32, StickerCollectionRegistration>
}

struct StickerControllerExtension {
    version: uint8
    sticker: Cell<StickerModuleState>
}

// D3b: one public verification key and monotonic revision, never a secret.
struct StickerVerifierPolicy {
    keyVersion: uint32
    publicKey: uint256
}

struct StickerControllerVerifierExtension {
    version: uint8
    sticker: Cell<StickerRegistryState>
    verifier: StickerVerifierPolicy
}

// A bounded runtime record per registered collection, never per user or NFT.
// Synthetic funding terms in emulator only until the authorized policy gate.
struct StickerMintRuntime {
    nextItemIndex: uint64
    lastRequestId: uint64
    maxItems: uint64
    minimumMintValue: coins
    collectionContribution: coins
    pendingRecipient: address?
}

struct StickerControllerMintExtension {
    version: uint8
    sticker: Cell<StickerRegistryState>
    verifier: StickerVerifierPolicy
    mint: map<address, StickerMintRuntime>
}

// Same fields and order as the legacy root, plus exactly one reference.
struct (0x59435304) StickerControllerStorage {
    jettonMaster: address
    ecosystemAddress: address
    projectTreasury: address
    nextEditionId: uint64
    governance: Cell<ClassicSaleGovernance>
    registry: Cell<ClassicSaleRegistry>
    upgrade: Cell<ClassicControllerUpgradeState>
    extension: Cell<StickerControllerExtension>
}

// In-memory view, never serialized directly.
struct StickerStorageView {
    classic: UpgradeableClassicSaleStorage
    readonly extension: cell?
}

// Accept original D1 and the D2b registry layout. Mint stays disabled.
fun loadStickerRegistry(extension: cell): StickerRegistryState {
    if (extension.beginParse().preloadUint(8) == 4) {
        val ext = StickerControllerMintExtension.fromCell(extension);
        val registry = ext.sticker.load();
        assert (
            ext.verifier.keyVersion > 0 && (!registry.enabled || ext.verifier.publicKey != 0)
        ) throw 899;
        return registry;
    }
    if (extension.beginParse().preloadUint(8) == 3) {
        val ext = StickerControllerVerifierExtension.fromCell(extension);
        assert (ext.verifier.keyVersion > 0) throw 899;
        val registry = ext.sticker.load();
        assert (!registry.enabled) throw 899;
        return registry;
    }
    val ext = StickerControllerExtension.fromCell(extension);
    if (ext.version == 1) {
        assert (!ext.sticker.load().enabled) throw 899;
        return { enabled: false, collections: [] };
    }
    assert (ext.version == 2) throw 899;
    val registry = StickerRegistryState.fromCell(ext.sticker);
    assert (!registry.enabled) throw 899;
    return registry;
}

fun loadDisabledStickerRegistry(extension: cell): StickerRegistryState {
    val registry = loadStickerRegistry(extension);
    assert (!registry.enabled) throw 899;
    return registry;
}

fun validateStickerExtension(extension: cell) {
    loadStickerRegistry(extension);
}

// Called only on a strictly decoded view.
fun loadStickerVerifierPolicy(extension: cell): StickerVerifierPolicy {
    if (extension.beginParse().preloadUint(8) == 4) {
        return StickerControllerMintExtension.fromCell(extension).verifier;
    }
    if (extension.beginParse().preloadUint(8) == 3) {
        return StickerControllerVerifierExtension.fromCell(extension).verifier;
    }
    return { keyVersion: 0, publicKey: 0 };
}

fun encodeDisabledStickerRegistry(
    registry: StickerRegistryState,
    verifier: StickerVerifierPolicy,
): cell {
    assert (!registry.enabled) throw 899;
    if (verifier.keyVersion != 0) {
        return StickerControllerVerifierExtension {
            version: 3,
            sticker: registry.toCell(),
            verifier,
        }.toCell();
    }
    assert (verifier.publicKey == 0) throw 899;
    val registryCell: cell = registry.toCell();
    return StickerControllerExtension {
        version: 2,
        sticker: registryCell as Cell<StickerModuleState>,
    }.toCell();
}

// Preserve the runtime frontier and pending liability when registry/key changes.
fun encodeStickerRegistryWithPolicy(
    extension: cell,
    registry: StickerRegistryState,
    verifier: StickerVerifierPolicy,
): cell {
    if (extension.beginParse().preloadUint(8) == 4) {
        var ext = StickerControllerMintExtension.fromCell(extension);
        ext.sticker = registry.toCell();
        ext.verifier = verifier;
        return ext.toCell();
    }
    return encodeDisabledStickerRegistry(registry, verifier);
}

fun saveStickerRegistry(view: StickerStorageView, registry: StickerRegistryState) {
    val verifier = loadStickerVerifierPolicy(view.extension!);
    contract.setData(
        encodeStickerStorage({
            classic: view.classic,
            extension: encodeStickerRegistryWithPolicy(view.extension!, registry, verifier),
        }),
    );
}

fun saveStickerMintExtension(view: StickerStorageView, ext: StickerControllerMintExtension) {
    contract.setData(
        encodeStickerStorage({
            classic: view.classic,
            extension: ext.toCell(),
        }),
    );
}

fun decodeStickerStorage(root: cell): StickerStorageView {
    var header = root.beginParse();
    val tag = header.loadUint(32);
    if (tag == 0x59435303) {
        val classic = UpgradeableClassicSaleStorage.fromCell(root);
        assert (classic.upgrade.load().schemaVersion == 1) throw 899;
        return { classic, extension: null };
    }
    assert (tag == 0x59435304) throw 899;
    val state = StickerControllerStorage.fromCell(root);
    assert (state.upgrade.load().schemaVersion == 2) throw 899;
    validateStickerExtension(state.extension);
    return {
        classic: UpgradeableClassicSaleStorage {
            jettonMaster: state.jettonMaster,
            ecosystemAddress: state.ecosystemAddress,
            projectTreasury: state.projectTreasury,
            nextEditionId: state.nextEditionId,
            governance: state.governance,
            registry: state.registry,
            upgrade: state.upgrade,
        },
        extension: state.extension,
    };
}

fun encodeStickerStorage(view: StickerStorageView): cell {
    val classic = view.classic;
    val extension = view.extension;
    val schema = classic.upgrade.load().schemaVersion;
    if (extension == null) {
        assert (schema == 1) throw 899;
    } else {
        assert (schema == 2) throw 899;
        validateStickerExtension(extension);
    }
    return serializeValidatedStickerStorage(view);
}

// Runtime views are strictly decoded on entry. Classic handlers update
// typed Classic fields, never the readonly extension or schema.
// The pure encoder above still validates arbitrary supplied views.
fun serializeValidatedStickerStorage(view: StickerStorageView): cell {
    val classic = view.classic;
    val extension = view.extension;
    if (extension == null) {
        return classic.toCell();
    }
    return StickerControllerStorage {
        jettonMaster: classic.jettonMaster,
        ecosystemAddress: classic.ecosystemAddress,
        projectTreasury: classic.projectTreasury,
        nextEditionId: classic.nextEditionId,
        governance: classic.governance,
        registry: classic.registry,
        upgrade: classic.upgrade,
        extension: extension as Cell<StickerControllerExtension>,
    }.toCell();
}

// Pure one-way transformation. NOT an authorization or transaction handler.
// The later integration must bind the current snapshot, Multisig authority,
// expiry/code version, drain and funding before calling this function.
fun initializeDisabledStickerStorage(root: cell, proposalId: uint64): cell {
    var view = decodeStickerStorage(root);
    assert (view.extension == null) throw 899;
    var upgrade = view.classic.upgrade.load();
    assert (proposalId > upgrade.lastProposalId) throw 891;
    upgrade.schemaVersion = 2;
    upgrade.lastProposalId = proposalId;
    view.classic.upgrade = upgrade.toCell();
    return encodeStickerStorage({
        classic: view.classic,
        extension: StickerControllerExtension {
            version: 1,
            sticker: StickerModuleState { enabled: false }.toCell(),
        }.toCell(),
    });
}

// Runtime boundary for the existing Controller; no separate contract.
fun StickerStorageView.load(): StickerStorageView {
    return decodeStickerStorage(contract.getData());
}

fun StickerStorageView.save(self) {
    // The strict load validated this immutable extension already.
    // Retain schema consistency without decoding unrelated upgrade fields.
    val upgrade = lazy self.classic.upgrade.load();
    assert (upgrade.schemaVersion == (self.extension == null ? 1 : 2)) throw 899;
    contract.setData(serializeValidatedStickerStorage(self));
}

// Bound the administrative drain scan without an additional persistent counter.
// A project template can contain many editions; this is NOT an edition cap.
const STICKER_MAX_REGISTERED_COLLECTIONS = 128

fun assertStickerRegistrationCapacity(registry: StickerRegistryState) {
    var count = 0;
    var entry = registry.collections.findFirst();
    while (entry.isFound) {
        count += 1;
        assert (count < STICKER_MAX_REGISTERED_COLLECTIONS) throw 930;
        entry = registry.collections.iterateNext(entry);
    }
}

fun assertStickerUpgradeDrained(extension: cell) {
    val registry = loadDisabledStickerRegistry(extension);
    var count = 0;
    var entry = registry.collections.findFirst();
    while (entry.isFound) {
        count += 1;
        assert (count <= STICKER_MAX_REGISTERED_COLLECTIONS) throw 930;
        val record = entry.loadValue();
        assert (
            record.status == STICKER_COLLECTION_READY ||
            record.status == STICKER_COLLECTION_RETRYABLE
        ) throw 898;
        entry = registry.collections.iterateNext(entry);
    }
    if (extension.beginParse().preloadUint(8) == 4) {
        val ext = StickerControllerMintExtension.fromCell(extension);
        var runtime = ext.mint.findFirst();
        count = 0;
        while (runtime.isFound) {
            count += 1;
            assert (count <= STICKER_MAX_REGISTERED_COLLECTIONS) throw 930;
            assert (runtime.loadValue().pendingRecipient == null) throw 898;
            runtime = ext.mint.iterateNext(runtime);
        }
    }
}
