// Dictator Reward locker: owns 50 000 000 DTR forever.
// There is no code that can transfer, sell or burn the DTR: this contract never sends a message to its jetton wallet.
// Every GRAM it receives (its holder rewards) is forwarded at once to the beneficiary, the team wallet.
// No owner, no admin, no code upgrade.
tolk 1.5

import "common"

fun onInternalMessage(in: InMessage) {
    val s = lazy LockerStorage.fromCell(contract.getData());
    reserveGramsOnBalance(LOCKER_STORAGE, RESERVE_MODE_AT_MOST);
    createMessage({ bounce: BounceMode.NoBounce, value: 0, dest: s.beneficiary })
        .send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_IGNORE_ERRORS);
}

fun onBouncedMessage(in: InMessageBounced) {
}

struct LockerReply { master: address; beneficiary: address }

get fun get_locker_data(): LockerReply {
    val s = LockerStorage.fromCell(contract.getData());
    return { master: s.master, beneficiary: s.beneficiary };
}
