// ST01 D3b compact authorization codec; no storage or mint side effects.
// Signed context is reconstructed, never supplied by an untrusted caller.
import "@stdlib/exotic-cells"

const STICKER_MINT_OPCODE = 0x79535404

// TVM GLOBALID reads network ConfigParam 19; never accept it from a message.
fun stickerGrantNetworkId(): int
    asm "GLOBALID"

struct StickerGrantAddresses {
    controller: address
    collection: address
    recipient: address
}

struct (0x59475302) StickerMintGrant {
    network: int32
    keyVersion: uint32
    templateId: uint32
    validUntil: uint64
    itemIndex: uint64
    requestId: uint64
    contentHash: uint256
    addresses: Cell<StickerGrantAddresses>
}

struct StickerGrantContext {
    publicKey: uint256
    keyVersion: uint32
    controller: address
    collection: address
    sender: address
    templateId: uint32
    nextItemIndex: uint64
    lastRequestId: uint64
    now: uint64
}

struct CompactStickerMint {
    requestId: uint64
    templateId: uint32
    validUntil: uint64
    signature: slice
    content: cell
}

// Strict shape; signature is inline, content is the only ref.
fun parseCompactStickerMint(body: slice): CompactStickerMint? {
    if (body.remainingBitsCount() != 704 || body.remainingRefsCount() != 1) {
        return null;
    }
    if (body.loadUint(32) != STICKER_MINT_OPCODE) {
        return null;
    }
    return {
        requestId: body.loadUint(64),
        templateId: body.loadUint(32),
        validUntil: body.loadUint(64),
        signature: body.loadBits(512),
        content: body.loadRef(),
    };
}

// Existing IPFS provider profile: baf[a-z2-7]{20,120}.
// A standalone metadata CID or the first metadata file of a single-edition
// directory (/0.json). Provider validates actual CID and pinned bytes;
// this cheap bounded syntax check is not a CID decoder.
// Eight independent byte lanes. Setting each lane's high bit prevents
// inter-byte borrow when comparing the low 7 bits to ASCII boundaries.
fun isStickerBase32Chunk(x: uint64): bool {
    val high = 0x8080808080808080;
    if ((x & high) != 0) {
        return false;
    }
    val y = x | high;
    val letters = (y - 0x6161616161616161) & ~(y - 0x7b7b7b7b7b7b7b7b);
    val digits = (y - 0x3232323232323232) & ~(y - 0x3838383838383838);
    return ((letters | digits) & high) == high;
}

fun isCompactStickerContent(content: cell): bool {
    var (s, exotic) = content.beginParseSpecial();
    val bits = s.remainingBitsCount();
    if (exotic || s.remainingRefsCount() != 0 || bits < 184 || bits > 1016 || bits % 8 != 0) {
        return false;
    }
    if (s.loadUint(24) != 0x626166) {
        return false;
    }
    var n = s.remainingBitsCount() / 8;
    var tail = s;
    tail.skipBits(tail.remainingBitsCount() - 56);
    if (tail.preloadUint(56) == 0x2f302e6a736f6e) {
        n -= 7;
    }
    if (n < 20 || n > 120) {
        return false;
    }
    while (n >= 8) {
        if (!isStickerBase32Chunk(s.loadUint(64))) {
            return false;
        }
        n -= 8;
    }
    while (n > 0) {
        val b = s.loadUint(8);
        if (!((b >= 97 && b <= 122) || (b >= 50 && b <= 55))) {
            return false;
        }
        n -= 1;
    }
    return true;
}

fun stickerMintGrantCell(msg: CompactStickerMint, ctx: StickerGrantContext): cell {
    return StickerMintGrant {
        network: stickerGrantNetworkId(),
        keyVersion: ctx.keyVersion,
        templateId: msg.templateId,
        validUntil: msg.validUntil,
        itemIndex: ctx.nextItemIndex,
        requestId: msg.requestId,
        contentHash: msg.content.hash(),
        addresses: StickerGrantAddresses {
            controller: ctx.controller,
            collection: ctx.collection,
            recipient: ctx.sender,
        }.toCell(),
    }.toCell();
}

fun verifyCompactStickerMint(msg: CompactStickerMint, ctx: StickerGrantContext): bool {
    if (
        ctx.publicKey == 0 || ctx.keyVersion == 0 || ctx.templateId == 0 ||
        msg.templateId != ctx.templateId ||
        msg.validUntil <= ctx.now ||
        ctx.lastRequestId == 0xffffffffffffffff ||
        msg.requestId != ctx.lastRequestId + 1 ||
        ctx.sender.getWorkchain() != BASECHAIN ||
        msg.signature.remainingBitsCount() != 512 ||
        msg.signature.remainingRefsCount() != 0
    ) {
        return false;
    }
    val network = stickerGrantNetworkId();
    if (network != -3 && network != -239) {
        return false;
    }
    if (!isSignatureValid(stickerMintGrantCell(msg, ctx).hash(), msg.signature, ctx.publicKey)) {
        return false;
    }
    return isCompactStickerContent(msg.content);
}
