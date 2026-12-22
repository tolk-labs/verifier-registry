import "identity"
import "storage"

// Genesis is independent of every current and future escrow executable.
fun escrowDeploymentFactoryInit(factoryCode: cell): AutoDeployAddress {
    return {
        stateInit: {
            code: factoryCode,
            data: EscrowDeploymentFactoryStorage {
                publisher: address(ESCROW_FACTORY_PUBLISHER_RAW),
            }.toCell(),
        },
    };
}
