// A nominal compute-gas type prevents accidental use of nanoton amounts. It occupies
// one TVM integer and does not appear in storage or message schemas.
struct GasUnits {
    value: int
}

fun GasUnits.add(self, other: GasUnits): GasUnits {
    return { value: self.value + other.value };
}

fun GasUnits.multiplyBy(self, count: int): GasUnits {
    return { value: self.value * count };
}
