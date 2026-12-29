// Standalone pure primary-sale arithmetic for the corrected Classic protocol.
// This module does not alter the frozen deployed Classic controller.
// Primary-mint platform fee is a FIXED 2% of the actual settled sale price.
// TEP-66 secondary royalty MUST NOT enter this calculation.
// All values are integer nanoton. The project fee is rounded down, with the
// rounding remainder retained by the Creator; the entire price is conserved.

const CLASSIC_PRIMARY_PROJECT_FEE_NUMERATOR = 2
const CLASSIC_PRIMARY_PROJECT_FEE_DENOMINATOR = 100

fun classicPrimaryProjectFee(actualSalePrice: coins): coins {
    return (actualSalePrice * CLASSIC_PRIMARY_PROJECT_FEE_NUMERATOR) /
        CLASSIC_PRIMARY_PROJECT_FEE_DENOMINATOR;
}

fun classicPrimaryCreatorProceeds(actualSalePrice: coins): coins {
    return actualSalePrice - classicPrimaryProjectFee(actualSalePrice);
}
