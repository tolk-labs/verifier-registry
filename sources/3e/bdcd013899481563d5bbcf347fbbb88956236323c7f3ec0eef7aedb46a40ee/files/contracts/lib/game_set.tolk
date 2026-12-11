/// Fixed-size immutable set shared by Prize Master, Prize Bank and Keeper
/// Reserve. Three cells avoid dictionaries and keep storage cost constant.
struct PrizeGames012 {
    game0: address
    game1: address
    game2: address
}

struct PrizeGames34 {
    game3: address
    game4: address
}

struct PrizeGames56 {
    game5: address
    game6: address
}

struct PrizeGameSet {
    games012: Cell<PrizeGames012>
    games34: Cell<PrizeGames34>
    games56: Cell<PrizeGames56>
}

fun prizeGameAddress(gamesCell: Cell<PrizeGameSet>, gameId: int, errorCode: int): address {
    assert (gameId >= 0 && gameId < 7) throw errorCode;
    val games = gamesCell.load();
    if (gameId < 3) {
        val first = games.games012.load();
        if (gameId == 0) {
            return first.game0;
        }
        if (gameId == 1) {
            return first.game1;
        }
        return first.game2;
    }
    if (gameId < 5) {
        val middle = games.games34.load();
        return gameId == 3 ? middle.game3 : middle.game4;
    }
    val last = games.games56.load();
    return gameId == 5 ? last.game5 : last.game6;
}

fun prizeGameSetContains(gamesCell: Cell<PrizeGameSet>, candidate: address): bool {
    var gameId = 0;
    while (gameId < 7) {
        if (prizeGameAddress(gamesCell, gameId, 5) == candidate) {
            return true;
        }
        gameId += 1;
    }
    return false;
}

fun prizeGameSetId(gamesCell: Cell<PrizeGameSet>, candidate: address): int {
    var gameId = 0;
    while (gameId < 7) {
        if (prizeGameAddress(gamesCell, gameId, 5) == candidate) {
            return gameId;
        }
        gameId += 1;
    }
    return -1;
}
