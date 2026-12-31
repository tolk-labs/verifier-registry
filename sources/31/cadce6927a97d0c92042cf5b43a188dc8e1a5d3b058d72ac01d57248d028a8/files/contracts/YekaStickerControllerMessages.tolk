import "NftTypes"

// ST01 D1b: separate, snapshot-bound initialization only.
// No mint/activation or arbitrary data payload.
struct (0x79535401) InitializeStickerStorage {
    proposalId: uint64
    expectedVersion: uint32
    validUntil: uint64
    expectedDataHash: uint256
}

// Direct existing project admin, not Multisig. No public collection creation.
struct StickerCollectionTerms {
    maxItems: uint64
    minimumStorageReserve: coins
    mintExecutionBudget: coins
    itemStorageFunding: coins
    royalty: Cell<RoyaltyParams>
    metadataUri: string
}

struct (0x79535403) CreateStickerCollection {
    queryId: uint64
    templateId: uint32
    terms: Cell<StickerCollectionTerms>
}

// Existing upgrade authority only: pin/rotate/revoke a public verifier key.
// Configuration never activates minting. Zero public key means revoked.
struct (0x79535402) ConfigureStickerVerifier {
    proposalId: uint64
    expectedVersion: uint32
    validUntil: uint64
    expectedDataHash: uint256
    keyVersion: uint32
    publicKey: uint256
}

// Schema2-only code upgrade; full root binds Classic and Sticker together.
// The signed code must be reviewed for schema2 compatibility before approval.
struct (0x7953540B) ControllerSchema2Upgrade {
    proposalId: uint64
    expectedVersion: uint32
    nextVersion: uint32
    validUntil: uint64
    expectedDataHash: uint256
    newCodeHash: uint256
    newCode: cell
}

// E3: snapshot-bound runtime configuration; terms are verified against
// the registered Collection's deterministic StateInit address.
struct (0x7953540C) ConfigureStickerRuntime {
    proposalId: uint64
    expectedVersion: uint32
    validUntil: uint64
    expectedDataHash: uint256
    templateId: uint32
    terms: Cell<StickerCollectionTerms>
    minimumMintValue: coins
    collectionContribution: coins
    enabled: bool
}
