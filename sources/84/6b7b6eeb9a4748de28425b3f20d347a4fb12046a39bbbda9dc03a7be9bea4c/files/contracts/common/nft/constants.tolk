// Allow conservative forwarding value because NFT implementations vary.
const NFT_TRANSFER_VALUE = grams("0.05")

const MAX_AUTOMATIC_NFT_DELIVERY_ATTEMPTS = 1

const UNEXPECTED_NFT_RECOVERY_DELAY = 604800

// Used to recognize bounced NFT transfers in onBouncedMessage.
const NFT_TRANSFER_OP = 0x5fcc3d14
