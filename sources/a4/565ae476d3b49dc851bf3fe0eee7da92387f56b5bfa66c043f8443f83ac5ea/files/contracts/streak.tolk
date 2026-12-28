/**
 * DGDreams daily streak — TON / GRAM edition.
 *
 * One contract per user, deployed with `stateInit` in the very first mission
 * transaction (TonConnect supports `stateInit` on SendTransaction messages).
 * The init data cell is built off-chain by scripts/ton/streakClient.ts and by
 * scripts/ton/deploy.mjs, matching Storage's field order exactly.
 *
 * Missions are once per UTC day:
 *   0 = Check-in (+15 pts, +1 streak day)
 *   1 = GM       (+25 pts)
 *   2 = GN       (+25 pts)
 */
struct Storage {
    owner: address
    lastDay: int64
    streakDays: int64
    totalPoints: int64
    todayMask: uint8
}

fun Storage.load() {
    return Storage.fromCell(contract.getData())
}

fun Storage.save(self) {
    contract.setData(self.toCell())
}

struct(0x44474d53) RunMission {
    mission: uint8
}

type AllowedMessage = RunMission

contract DGDreamsStreak {
    storage: Storage
    incomingMessages: AllowedMessage
}

const ERR_NOT_OWNER = 401
const ERR_BAD_MISSION = 402
const ERR_ALREADY_DONE = 403

fun onInternalMessage(in: InMessage) {
    val msg = lazy AllowedMessage.fromSlice(in.body);
    match (msg) {
        RunMission => {
            var s = lazy Storage.load();
            assert (in.senderAddress == s.owner) throw ERR_NOT_OWNER;
            assert (msg.mission <= 2) throw ERR_BAD_MISSION;

            val day = blockchain.now() / 86400;
            if (day > s.lastDay + 1) {
                s.streakDays = 0;
                s.todayMask = 0;
            } else if (day > s.lastDay) {
                s.todayMask = 0;
            }
            s.lastDay = day;

            val bit = 1 << msg.mission;
            assert ((s.todayMask & bit) == 0) throw ERR_ALREADY_DONE;
            s.todayMask = s.todayMask | bit;

            if (msg.mission == 0) {
                s.totalPoints += 15;
                s.streakDays += 1;
            } else {
                s.totalPoints += 25;
            }
            s.save();
        }
        else => {
            assert (in.body.isEmpty()) throw 0xFFFF
        }
    }
}

get fun lastDay(): int {
    var s = lazy Storage.load();
    return s.lastDay
}

get fun streakDays(): int {
    var s = lazy Storage.load();
    return s.streakDays
}

get fun totalPoints(): int {
    var s = lazy Storage.load();
    return s.totalPoints
}

get fun todayMask(): int {
    var s = lazy Storage.load();
    return s.todayMask
}

get fun ownerAddress(): address {
    var s = lazy Storage.load();
    return s.owner
}

/** One RPC call for the whole UI state: (lastDay, streakDays, totalPoints, todayMask). */
get fun state(): (int, int, int, int) {
    var s = lazy Storage.load();
    return (s.lastDay, s.streakDays, s.totalPoints, s.todayMask)
}
