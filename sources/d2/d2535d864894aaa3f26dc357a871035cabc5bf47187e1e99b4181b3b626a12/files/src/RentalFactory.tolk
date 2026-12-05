import "shared/errors"
import "shared/helpers"
import "shared/messages"
import "shared/storage"

contract RentalFactory {
    description: "Immutable factory for permanent NFT rental vaults"
    storage: FactoryStorage
    incomingMessages: FactoryMessages
}

fun makeVaultBoot(config: FactoryConfig, request: VaultRequest, owner: address): VaultInit {
    return {
        identity: VaultIdentity {
            factory: contract.getAddress(),
            owner,
            nft: request.nft,
            nonce: request.nonce,
        }.toCell(),
        config: VaultConfig {
            protocolFeeRelay: config.protocolFeeRelay,
            networkId: config.networkId,
            version: config.version,
            leaseCode: config.leaseCode,
        }.toCell(),
        policy: request.policy,
    };
}

fun FactoryStorage.ensureVault(
    self,
    record: VaultCreationRecord,
    queryId: uint64,
    prepare: bool = false,
    refundTo: address? = null,
    incomingValue: coins = 0,
) {
    val protected = refundTo != null
        ? max(0, contract.getOriginalBalance() - incomingValue) as coins
        : P_RESERVE;
    reserveGramsOnBalance(protected, RESERVE_MODE_EXACT_AMOUNT);
    val sendMode = refundTo != null
        ? SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_IGNORE_ERRORS
        : SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL;
    val boot = record.boot.load();
    if (prepare) {
        val priming = createMessage({
            dest: record.vault,
            value: messageValue(),
            bounce: BounceMode.NoBounce,
        });
        priming.send(sendMode);
    }
    val deploy = createMessage({
        dest: vaultDeployment(boot, self.config.load().vaultCode),
        value: vaultSeedValue(),
        bounce: BounceMode.Only256BitsOfBody,
        body: EnsureVault {
            queryId,
            identityHash: record.boot.hash(),
            recovery: prepare,
        },
    });
    deploy.send(sendMode);
    if (refundTo != null) {
        val refund = createMessage({
            dest: refundTo,
            value: 0,
            bounce: BounceMode.NoBounce,
            body: paymentComment("Rent change".literalSlice()),
        });
        // SAFETY: Only this payment's remainder may leave.
        refund.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
    }
}

fun FactoryStorage.validateCreation(
    self,
    body: slice,
    sender: address,
    value: coins,
): VaultCreationRecord? {
    try {
        val message = CreateVault.fromSlice(body);
        val request = message.request.load();
        val config = self.config.load();
        if (
            !(value >= createBudget(config) && request.factory == contract.getAddress() &&
                request.networkId == config.networkId &&
                request.version == config.version &&
                config.version == P_PROTOCOL_VERSION)
        ) {
            return null;
        }
        val policy = request.policy.load();
        policy.validate();
        if (policy.revision != 0) {
            return null;
        }
        val boot = makeVaultBoot(config, request, sender);
        val found = self.vaults.get(vaultId(boot.identity.load()));
        if (found.isFound) {
            val record = found.loadValue().load();
            return record.boot.hash() == boot.toCell().hash() ? record : null;
        }
        if (blockchain.now() > message.validUntil) {
            return null;
        }
        return VaultCreationRecord {
            boot: boot.toCell(),
            vault: vaultDeployment(boot, config.vaultCode).calculateAddress(),
        };
    } catch (_error) {
        return null;
    }
}

fun onInternalMessage(in: InMessage) {
    if (in.body.isEmpty()) {
        return;
    }
    assert (in.body.remainingBitsCount() >= 32) throw ProtocolErrors.UnknownMessage;
    var state = FactoryStorage.load();
    val msg = lazy FactoryMessages.fromSlice(in.body);
    match (msg) {
        CreateVault => {
            val record = state.validateCreation(in.body, in.senderAddress, in.valueCoins);
            if (record == null) {
                refundRejectedPayment(in.senderAddress, in.valueCoins);
                return;
            }
            val key = vaultId(record.boot.load().identity.load());
            val recovery = state.vaults.exists(key);
            state.vaults.set(key, record.toCell());
            state.ensureVault(record, msg.queryId, recovery, in.senderAddress, in.valueCoins);
        }
        RetryCreateVault => {
            requireBudget(in.valueCoins, createBudget(state.config.load()));
            val found = state.vaults.get(msg.vaultId);
            assert (found.isFound) throw ProtocolErrors.UnknownRecord;
            state.ensureVault(found.loadValue().load(), msg.queryId, true);
            protectRefundRemainder(protectedOperationalBalance(in.valueCoins), P_RESERVE);
            refundSurplus(in.senderAddress);
        }
        RecoverRentalNft => {
            requireBudget(in.valueCoins, recoveryBudget(state.config.load()));
            val found = state.vaults.get(msg.vaultId);
            assert (found.isFound) throw ProtocolErrors.UnknownRecord;
            val record = found.loadValue().load();
            val vault = record.boot.load().identity.load();
            val id = msg.identity.load();
            assert (
                id.vault == record.vault && id.nft == vault.nft &&
                id.parties.load().owner == vault.owner
            ) throw ProtocolErrors.InvalidIdentity;
            assert (blockchain.now() >= id.emergencyReturnAt()) throw ProtocolErrors.NotExpired;
            state.ensureVault(record, msg.queryId, true);
            val prepare = createMessage({
                dest: leaseDeployment(
                    msg.identity,
                    state.config.load().leaseCode,
                ).calculateAddress(),
                value: messageValue(),
                bounce: BounceMode.NoBounce,
            });
            prepare.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            val recover = createMessage({
                dest: leaseDeployment(msg.identity, state.config.load().leaseCode),
                value: leaseRestoreValue(),
                bounce: BounceMode.Only256BitsOfBody,
                body: EmergencyReturnNft { queryId: msg.queryId },
            });
            recover.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            protectRefundRemainder(protectedOperationalBalance(in.valueCoins), P_RESERVE);
            refundSurplus(in.senderAddress);
        }
        VaultReady => {
            val found = state.vaults.get(msg.vaultId);
            assert (found.isFound) throw ProtocolErrors.UnknownRecord;
            var record = found.loadValue().load();
            assert (
                in.senderAddress == record.vault && msg.identityHash == record.boot.hash()
            ) throw ProtocolErrors.Unauthorized;
            record.ready = true;
            state.vaults.set(msg.vaultId, record.toCell());
            reserveGramsOnBalance(
                max(0, contract.getOriginalBalance() - in.valueCoins) as coins,
                RESERVE_MODE_EXACT_AMOUNT,
            );
            refundSurplus(record.boot.load().identity.load().owner);
        }
        ClaimFactorySurplus => {
            val beneficiary = state.config.load().refundAddress;
            assert (in.senderAddress == beneficiary) throw ProtocolErrors.Unauthorized;
            requireBudget(in.valueCoins, accountingBudget());
            reserveGramsOnBalance(P_RESERVE, RESERVE_MODE_EXACT_AMOUNT);
            refundSurplus(beneficiary);
        }
        else => {
            throw ProtocolErrors.UnknownMessage;
        }
    }
    state.save();
}

fun onBouncedMessage(_in: InMessageBounced) {}

get fun factoryInfo(): FactoryConfig {
    return FactoryStorage.load().config.load();
}

get fun vaultAddress(owner: address, request: Cell<VaultRequest>): address {
    val config = FactoryStorage.load().config.load();
    return vaultDeployment(
        makeVaultBoot(config, request.load(), owner),
        config.vaultCode,
    ).calculateAddress();
}

get fun vaultRecord(id: uint256): VaultCreationRecord? {
    val found = FactoryStorage.load().vaults.get(id);
    return found.isFound ? found.loadValue().load() : null;
}

get fun minimumValue(opcode: uint32): coins {
    val config = FactoryStorage.load().config.load();
    return match (opcode) {
        0x52460001 => createBudget(config),
        0x52460002 => createBudget(config),
        0x52460005 => recoveryBudget(config),
        0x52460006 => accountingBudget(),
        else => throw ProtocolErrors.UnknownMessage,
    };
}
