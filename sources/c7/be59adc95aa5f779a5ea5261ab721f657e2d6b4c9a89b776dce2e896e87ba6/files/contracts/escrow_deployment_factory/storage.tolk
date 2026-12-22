struct EscrowDeploymentFactoryStorage {
    publisher: address
    codeCount: uint16 = 0
    // Cached size: exact when a bounded publication-time recount fits, otherwise
    // a conservative upper bound. Ordinary deployments never traverse the catalog.
    catalogCells: uint32 = 0
    catalogBits: uint64 = 0
    codes: map<uint256, cell> = []
}

fun EscrowDeploymentFactoryStorage.load(): EscrowDeploymentFactoryStorage {
    return EscrowDeploymentFactoryStorage.fromCell(contract.getData());
}

fun EscrowDeploymentFactoryStorage.save(self) {
    contract.setData(self.toCell());
}
