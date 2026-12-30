import "errors"

type ForwardPayloadRemainder = RemainingBitsAndRefs

// ---- wallet messages (TEP-74) ----

struct (0x0f8a7ea5) AskToTransfer {
    queryId: uint64
    jettonAmount: coins
    transferRecipient: address
    sendExcessesTo: address?
    customPayload: cell?
    forwardTonAmount: coins
    forwardPayload: ForwardPayloadRemainder
}

struct (0x7362d09c) TransferNotificationForRecipient {
    queryId: uint64
    jettonAmount: coins
    transferInitiator: address?
    forwardPayload: ForwardPayloadRemainder
}

struct (0x178d4519) InternalTransferStep {
    queryId: uint64
    jettonAmount: coins
    transferInitiator: address? // null when minting
    sendExcessesTo: address?
    forwardTonAmount: coins
    forwardPayload: ForwardPayloadRemainder
}

struct (0xd53276db) ReturnExcessesBack {
    queryId: uint64
}

struct (0x595f07bc) AskToBurn {
    queryId: uint64
    jettonAmount: coins
    sendExcessesTo: address?
    customPayload: cell?
}

struct (0x7bdd97de) BurnNotificationForMinter {
    queryId: uint64
    jettonAmount: coins
    burnInitiator: address
    sendExcessesTo: address?
}

struct (0x6d607dc8) LockWallet {
    queryId: uint64
}

struct (0x7c687dc9) UnlockWallet {
    queryId: uint64
}

struct (0x685758e6) FreezeTokens {
    queryId: uint64
    terms: FreezeTerms
}

// The holder must keep at least `amount` until `lockUntil`. It replaces the holder's previous freeze.
struct FreezeTerms {
    amount: coins     // 0 ends the freeze now
    lockUntil: uint32 // unix time in seconds
}

// ---- minter messages ----

struct (0x2c76b973) RequestWalletAddress {
    queryId: uint64
    ownerAddress: address
    includeOwnerAddress: bool
}

struct (0xd1735400) ResponseWalletAddress {
    queryId: uint64
    jettonWalletAddress: address?
    ownerAddress: Cell<address>?
}

// Creates the whole supply. Works once.
struct (0x0e13377d) MintInitialSupply {
    queryId: uint64
}

// What the admin may order a wallet to do.
type AdminOrderToWallet = LockWallet | UnlockWallet

// Destroys tokens that are still in the supply recipient's wallet.
struct (0x3f556fd5) Burn {
    queryId: uint64
    jettonAmount: coins
}

// Lock or unlock.
struct (0x235caf52) CallTo {
    queryId: uint64
    holderAddress: address
    tonAmount: coins
    order: Cell<AdminOrderToWallet>
}

// Freezes tokens of many holders at once, each with its own amount and time.
struct (0x47ead4a2) FreezeBatch {
    queryId: uint64
    tonPerWallet: coins
    freezes: map<address, FreezeTerms> // key: the holder's address
}

struct (0x6501f354) TransferOwnership {
    queryId: uint64
    newOwnerAddress: address? // null cancels a pending transfer
}

struct (0xfb88e119) ConfirmNewOwner {
    queryId: uint64
}

struct (0x36e4b7aa) RenounceAdmin {
    queryId: uint64
}

struct (0xcb862902) ChangeMinterMetadataUri {
    queryId: uint64
    newMetadataUri: RemainingBitsAndRefs // snake string, not in a ref
}

struct (0xd372158c) TopUpTons {
}

// The forward payload is `Either Cell ^Cell`: if it is in a ref, nothing else may follow.
fun ForwardPayloadRemainder.checkIsCorrectTLBEither(self) {
    var copy = self;
    if (copy.loadMaybeRef() != null) {
        assert (copy.isEmpty()) throw ERROR_INVALID_MESSAGE;
    }
}
