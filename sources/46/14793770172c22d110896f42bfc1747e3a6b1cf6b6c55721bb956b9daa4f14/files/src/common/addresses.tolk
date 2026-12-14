// Copyright (c) 2026 Lotton (lotton.io).
// Licensed under the Lotton Source-Available Audit License 1.0 (see LICENSE).
// Addresses of Lotton contracts. A contract's address is the hash of its code and its deploy-time
// data, so a receiver checks a sender by re-deriving the sender's address from its identity, and a
// deployer attaches the same ContractState (`dest: { stateInit: roundInit(...) }`).
//
// Storage convention, all five contracts: the identity fields below, then `state: S?` — the
// contract's own state struct S (it must be a struct), serialized inline as `Maybe S`. A contract is
// deployed with `state == null`, so its data is the identity followed by a single 0 bit, and fills
// its state on its first accepted message. Each contract declares its storage with these generic
// structs (e.g. `UserAccountData<AccountState>`), so its deploy-time data cannot drift from the data
// its address is derived from.

/// UserAccount, one per (Vault, owner wallet).
struct UserAccountData<S> {
    vault: address
    owner: address
    state: S?
}

/// Round, one per (Factory, round id).
struct RoundData<S> {
    factory: address
    roundId: uint32
    state: S?
}

/// TicketBatch, one per (Round, purchase sequence number).
struct TicketBatchData<S> {
    round: address
    seq: uint32
    state: S?
}

/// Vault, one per Factory.
struct VaultData<S> {
    factory: address
    state: S?
}

/// Factory, one per deployer: only the deployer can initialise it (InitFactory), and is its first
/// owner.
struct FactoryData<S> {
    deployer: address
    state: S?
}

/// State type of deploy-time data. The state is null there, so its type does not affect the bits.
struct NoState {}

fun userAccountInit(vault: address, owner: address, accountCode: cell): ContractState {
    val data: UserAccountData<NoState> = {
        vault,
        owner,
        state: null,
    };
    return { code: accountCode, data: data.toCell() };
}

fun userAccountAddress(vault: address, owner: address, accountCode: cell): address {
    return deployAddress(userAccountInit(vault, owner, accountCode));
}

fun roundInit(factory: address, roundId: int, roundCode: cell): ContractState {
    val data: RoundData<NoState> = {
        factory,
        roundId,
        state: null,
    };
    return { code: roundCode, data: data.toCell() };
}

fun roundAddress(factory: address, roundId: int, roundCode: cell): address {
    return deployAddress(roundInit(factory, roundId, roundCode));
}

fun ticketBatchInit(round: address, seq: int, batchCode: cell): ContractState {
    val data: TicketBatchData<NoState> = {
        round,
        seq,
        state: null,
    };
    return { code: batchCode, data: data.toCell() };
}

fun ticketBatchAddress(round: address, seq: int, batchCode: cell): address {
    return deployAddress(ticketBatchInit(round, seq, batchCode));
}

fun vaultInit(factory: address, vaultCode: cell): ContractState {
    val data: VaultData<NoState> = { factory, state: null };
    return { code: vaultCode, data: data.toCell() };
}

fun vaultAddress(factory: address, vaultCode: cell): address {
    return deployAddress(vaultInit(factory, vaultCode));
}

fun factoryInit(deployer: address, factoryCode: cell): ContractState {
    val data: FactoryData<NoState> = { deployer, state: null };
    return { code: factoryCode, data: data.toCell() };
}

fun factoryAddress(deployer: address, factoryCode: cell): address {
    return deployAddress(factoryInit(deployer, factoryCode));
}

/// Basechain address of a contract deployed with `init`.
fun deployAddress(init: ContractState): address {
    return AutoDeployAddress {
        workchain: BASECHAIN,
        stateInit: init,
    }.calculateAddress();
}
