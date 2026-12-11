import "game_set"

/// Fixed-size receipt ledger for the seven immutable Games. A receipt proves
/// that a native settlement principal was accepted before an ACK retry can be
/// emitted; storage never grows with draw count.
struct NativeSettlementReceipt {
    valid: bool
    settlementId: uint64
    amountRaw: uint128
}

struct NativeSettlementReceipts012 {
    game0Valid: bool
    game0SettlementId: uint64
    game0AmountRaw: uint128
    game1Valid: bool
    game1SettlementId: uint64
    game1AmountRaw: uint128
    game2Valid: bool
    game2SettlementId: uint64
    game2AmountRaw: uint128
}

struct NativeSettlementReceipts34 {
    game3Valid: bool
    game3SettlementId: uint64
    game3AmountRaw: uint128
    game4Valid: bool
    game4SettlementId: uint64
    game4AmountRaw: uint128
}

struct NativeSettlementReceipts56 {
    game5Valid: bool
    game5SettlementId: uint64
    game5AmountRaw: uint128
    game6Valid: bool
    game6SettlementId: uint64
    game6AmountRaw: uint128
}

struct NativeSettlementReceipts {
    receipts012: Cell<NativeSettlementReceipts012>
    receipts34: Cell<NativeSettlementReceipts34>
    receipts56: Cell<NativeSettlementReceipts56>
}

fun emptyNativeSettlementReceipts(): Cell<NativeSettlementReceipts> {
    return NativeSettlementReceipts {
        receipts012: NativeSettlementReceipts012 {
            game0Valid: false,
            game0SettlementId: 0,
            game0AmountRaw: 0,
            game1Valid: false,
            game1SettlementId: 0,
            game1AmountRaw: 0,
            game2Valid: false,
            game2SettlementId: 0,
            game2AmountRaw: 0,
        }.toCell(),
        receipts34: NativeSettlementReceipts34 {
            game3Valid: false,
            game3SettlementId: 0,
            game3AmountRaw: 0,
            game4Valid: false,
            game4SettlementId: 0,
            game4AmountRaw: 0,
        }.toCell(),
        receipts56: NativeSettlementReceipts56 {
            game5Valid: false,
            game5SettlementId: 0,
            game5AmountRaw: 0,
            game6Valid: false,
            game6SettlementId: 0,
            game6AmountRaw: 0,
        }.toCell(),
    }.toCell();
}

fun NativeSettlementReceipts.get(self, gameId: int): NativeSettlementReceipt {
    assert (gameId >= 0 && gameId < 7) throw 0xFFFF;
    if (gameId <= 2) {
        val group = self.receipts012.load();
        if (gameId == 0) {
            return NativeSettlementReceipt {
                valid: group.game0Valid,
                settlementId: group.game0SettlementId,
                amountRaw: group.game0AmountRaw,
            };
        }
        if (gameId == 1) {
            return NativeSettlementReceipt {
                valid: group.game1Valid,
                settlementId: group.game1SettlementId,
                amountRaw: group.game1AmountRaw,
            };
        }
        return NativeSettlementReceipt {
            valid: group.game2Valid,
            settlementId: group.game2SettlementId,
            amountRaw: group.game2AmountRaw,
        };
    }
    if (gameId <= 4) {
        val group = self.receipts34.load();
        if (gameId == 3) {
            return NativeSettlementReceipt {
                valid: group.game3Valid,
                settlementId: group.game3SettlementId,
                amountRaw: group.game3AmountRaw,
            };
        }
        return NativeSettlementReceipt {
            valid: group.game4Valid,
            settlementId: group.game4SettlementId,
            amountRaw: group.game4AmountRaw,
        };
    }
    val group = self.receipts56.load();
    if (gameId == 5) {
        return NativeSettlementReceipt {
            valid: group.game5Valid,
            settlementId: group.game5SettlementId,
            amountRaw: group.game5AmountRaw,
        };
    }
    return NativeSettlementReceipt {
        valid: group.game6Valid,
        settlementId: group.game6SettlementId,
        amountRaw: group.game6AmountRaw,
    };
}

fun NativeSettlementReceipts.set(
    mutate self,
    gameId: int,
    settlementId: uint64,
    amountRaw: uint128,
): void {
    assert (gameId >= 0 && gameId < 7 && amountRaw > 0) throw 0xFFFF;
    if (gameId <= 2) {
        var group = self.receipts012.load();
        if (gameId == 0) {
            group.game0Valid = true;
            group.game0SettlementId = settlementId;
            group.game0AmountRaw = amountRaw;
        } else if (gameId == 1) {
            group.game1Valid = true;
            group.game1SettlementId = settlementId;
            group.game1AmountRaw = amountRaw;
        } else {
            group.game2Valid = true;
            group.game2SettlementId = settlementId;
            group.game2AmountRaw = amountRaw;
        }
        self.receipts012 = group.toCell();
        return;
    }
    if (gameId <= 4) {
        var group = self.receipts34.load();
        if (gameId == 3) {
            group.game3Valid = true;
            group.game3SettlementId = settlementId;
            group.game3AmountRaw = amountRaw;
        } else {
            group.game4Valid = true;
            group.game4SettlementId = settlementId;
            group.game4AmountRaw = amountRaw;
        }
        self.receipts34 = group.toCell();
        return;
    }
    var group = self.receipts56.load();
    if (gameId == 5) {
        group.game5Valid = true;
        group.game5SettlementId = settlementId;
        group.game5AmountRaw = amountRaw;
    } else {
        group.game6Valid = true;
        group.game6SettlementId = settlementId;
        group.game6AmountRaw = amountRaw;
    }
    self.receipts56 = group.toCell();
}
