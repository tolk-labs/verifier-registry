// Select an already published executable by hash; never carry code in a wallet request.
struct (0x45464443) DeployEscrowAndCall {
    queryId: uint64
    escrowValue: coins
    codeHash: uint256
    initialData: cell
    body: cell
}

struct EscrowFactoryCallOrigin {
    caller: address
    escrow: address
}

struct (0x45464341) FactoryEscrowCall {
    queryId: uint64
    origin: EscrowFactoryCallOrigin
    body: cell
}

// RichBounceOnlyRootCell removes body refs. Keep the same typed origin while
// allowing that intentionally truncated tail instead of decoding a missing ref.
struct (0x45464341) BouncedFactoryEscrowCall {
    queryId: uint64
    origin: EscrowFactoryCallOrigin
    remaining: RemainingBitsAndRefs
}

// Release operation, sent separately from participant transactions.
struct (0x45465043) PublishEscrowCode {
    queryId: uint64
    code: cell
}

type EscrowFactoryMessage = DeployEscrowAndCall | PublishEscrowCode
