import "@stdlib/gas-payments"
import "@stdlib/strings"
import "@gen/JettonWallet.code"
import "@gen/YekaClassicCollection.code"
import "@gen/YekaNftItem.code"
import "NftMessages"
import "NftTypes"
import "YekaClassicCollectionMessages"
import "YekaClassicControllerHelpers"
import "YekaClassicControllerPolicy"
import "YekaClassicControllerState"
import "YekaClassicPrimaryCommission"
import "YekaClassicTypes"
import "YekaClassicUpgradeableMessages"
import "YekaConstants"
import "YekaJettonAck"
import "YekaMintMessages"
import "YekaStickerCollectionMessages"
import "YekaStickerControllerMessages"
import "YekaStickerControllerMint"
import "YekaStickerControllerRegistry"
import "YekaStickerControllerState"
import "YekaStickerControllerUpgrade"
import "YekaStickerMintMessages"
import "YekaStickerRuntimePolicy"
import "YekaStickerVerifierPolicy"
import "jetton-utils"
import "messages"

contract YekaClassicUpgradeableController {
    author: "YekaCoin"
    version: "3.0.0-candidate"
    description: "Isolated Classic-only upgradeable Controller candidate; do not deploy"
    // Legacy genesis wrapper only; runtime uses the dual-schema boundary.
    storage: UpgradeableClassicSaleStorage
    incomingMessages: UpgradeableClassicSaleMessage
}

fun onInternalMessage(in: InMessage) {
    if (in.body.isEmpty()) {
        return;
    }
    // The new administrative opcode is separate from the frozen Classic union.
    var prefix = in.body;
    val opcode = prefix.loadUint(32);
    if (opcode == 0x79535408) {
        recoverAtomicStickerMint(in.senderAddress, in.valueCoins, in.body);
        return;
    }
    if (opcode == 0xF9535404 || opcode == 0xF9535405) {
        acceptAtomicStickerReceipt(in.senderAddress, in.valueCoins, in.body, opcode == 0xF9535404);
        return;
    }
    if (opcode == 0x79535404) {
        admitStickerMint(in.senderAddress, in.valueCoins, in.body);
        return;
    }
    if (opcode == 0xF9535402 || opcode == 0xF9535403) {
        // Old experimental terminal bodies lack original-recipient binding.
        throw 926;
    }
    if (opcode == 0x79535402) {
        configureStickerVerifier(in.senderAddress, in.valueCoins, in.body);
        return;
    }
    if (opcode == 0x79535403) {
        createRegisteredStickerCollection(in.senderAddress, in.valueCoins, in.body);
        return;
    }
    if (opcode == 0xF9535401) {
        acceptStickerCollectionReady(in.senderAddress, in.valueCoins, in.body);
        return;
    }
    if (opcode == 0x7953540C) {
        configureStickerRuntime(in.senderAddress, in.valueCoins, in.body);
        return;
    }
    if (opcode == 0x7953540B) {
        upgradeStickerController(in.senderAddress, in.valueCoins, in.body);
        return;
    }
    if (opcode == 0x79535401) {
        initializeStickerController(in.senderAddress, in.valueCoins, in.body);
        return;
    }
    val msg = lazy UpgradeableClassicSaleMessage.fromSlice(in.body);
    var storage = StickerStorageView.load();
    var governance = lazy storage.classic.governance.load();
    var registry = lazy storage.classic.registry.load();
    var market = lazy registry.market.load();

    match (msg) {
        ControllerCodeUpgrade => {
            // MultisigV2 Order execution must emit an internal message whose *sender*
            // is the actual, pinned Multisig contract, not an individual signer.
            var upgrade = storage.classic.upgrade.load();
            assert (in.senderAddress == upgrade.authority) throw 890;
            assert (msg.proposalId > upgrade.lastProposalId) throw 891;
            assert (msg.validUntil > blockchain.now()) throw 892;
            assert (upgrade.schemaVersion == 1) throw 899;
            assert (msg.expectedVersion == upgrade.codeVersion) throw 893;
            assert (msg.nextVersion == upgrade.codeVersion + 1) throw 894;
            assert (msg.newCode.hash() == msg.newCodeHash) throw 895;

            // Bind signed code to the exact current Classic governance and registry.
            // These checks prevent an order approved against a *different* snapshot
            // from silently replacing code after sales/admin state has changed.
            assert (storage.classic.registry.hash() == msg.expectedRegistryHash) throw 896;
            assert (storage.classic.governance.hash() == msg.expectedGovernanceHash) throw 897;
            assert (upgrade.unresolvedSales == 0) throw 898;
            assert (registry.activeCollectionSales.isEmpty()) throw 898;
            assert (market.bestBids.isEmpty()) throw 898;

            // No arbitrary replacement data is accepted. Upgrades are code-only.
            // This preliminary gate is NOT proof that every asynchronous message
            // or historical owed payout is reconciled; require emulation + review.
            upgrade.codeVersion = msg.nextVersion;
            upgrade.lastProposalId = msg.proposalId;
            storage.classic.upgrade = upgrade.toCell();
            storage.save();
            contract.setCodePostponed(msg.newCode);
        }

        ClaimClassicJettonAdmin => {
            assert (in.senderAddress == governance.admin1) throw 760;
            assert (in.valueCoins >= grams("0.1")) throw 771;
            reserveBalanceBeforeIncoming(in.valueCoins);
            val claim = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                dest: storage.classic.jettonMaster,
                value: grams("0.05"),
                body: ClaimMinterAdmin { queryId: msg.queryId },
            });
            claim.send(SEND_MODE_PAY_FEES_SEPARATELY);
            refundAllUnreserved(in.senderAddress, msg.queryId);
        }

        ProposeClassicCreator => {
            val bit = classicAdminBit(governance, in.senderAddress);
            assert (bit != 0) throw 760;
            assert (msg.validUntil > blockchain.now()) throw 761;
            assert (!governance.proposals.exists(msg.proposalId)) throw 762;
            governance
                .proposals
                .set(
                    msg.proposalId,
                    ClassicSaleProposal {
                        action: SALE_ACTION_CREATOR,
                        collection: msg.creatorAddress,
                        allowed: msg.allowed,
                        maxItems: 0,
                        validUntil: msg.validUntil,
                        approvalsMask: bit,
                        approvalsCount: 1,
                        executed: false,
                    },
                );
            storage.classic.governance = governance.toCell();
            storage.save();
            refundInboundExcess(in.senderAddress, msg.proposalId);
        }

        CreateClassicCollection => {
            assert (registry.approvedCreators.exists(in.senderAddress)) throw 781;
            assert (msg.queryId > 0) throw 782;
            assert (msg.maxItems > 0) throw 783;
            assert (
                msg.royaltyDenominator > 0 && msg.royaltyNumerator < msg.royaltyDenominator
            ) throw 784;
            assert (in.valueCoins >= SALE_COLLECTION_DEPLOY_MIN) throw 785;

            val deployment = buildCreatorClassicCollection(
                in.senderAddress,
                msg.queryId,
                msg.maxItems,
                msg.royaltyNumerator,
                msg.royaltyDenominator,
                msg.collectionMetadataUri,
            );
            val collectionAddress = deployment.calculateAddress();
            assert (!market.allowedCollections.exists(collectionAddress)) throw 786;
            market.allowedCollections.set(collectionAddress, true);
            market.collectionCreators.set(collectionAddress, in.senderAddress);
            registry.market = market.toCell();
            storage.classic.registry = registry.toCell();
            storage.save();

            val deploy = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                // Match Acton's generated deploy wrapper exactly: deployment requires
                // an explicit StateInit in the outbound message, not only its address.
                dest: { stateInit: deployment.stateInit },
                value: 0,
                body: InitializeClassicCollection { collectionId: msg.queryId },
            });
            deploy.send(SEND_MODE_CARRY_ALL_REMAINING_MESSAGE_VALUE);
        }

        UpdateClassicEditionPrice => {
            assert (market.allowedCollections.exists(msg.collectionAddress)) throw 763;
            val creatorResult = market.collectionCreators.get(msg.collectionAddress);
            assert (creatorResult.isFound) throw 781;
            assert (creatorResult.loadValue() == in.senderAddress) throw 781;
            assert (!registry.activeCollectionSales.exists(msg.collectionAddress)) throw 768;
            assert (msg.price > 0) throw 770;
            assert (in.valueCoins >= PRICE_UPDATE_RESERVE) throw 771;

            reserveBalanceBeforeIncoming(in.valueCoins);
            val updatePrice = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                dest: msg.collectionAddress,
                value: 0,
                body: SetClassicEditionPrice {
                    queryId: msg.queryId,
                    itemIndex: msg.itemIndex,
                    expectedVersion: msg.expectedVersion,
                    price: msg.price,
                },
            });
            updatePrice.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }

        PlaceClassicBid => {
            assert (market.allowedCollections.exists(msg.collectionAddress)) throw 763;
            assert (!registry.activeCollectionSales.exists(msg.collectionAddress)) throw 768;
            assert (msg.bidId > 0 && msg.bidAmount > 0) throw 770;
            assert (msg.validUntil > blockchain.now()) throw 761;
            assert (
                in.valueCoins == msg.bidAmount + SALE_EXECUTION_RESERVE + BID_ACTION_RESERVE
            ) throw 771;

            val previousResult = market.bestBids.get(msg.collectionAddress);
            if (previousResult.isFound) {
                val previous = previousResult.loadValue();
                val previousExpired = previous.validUntil < blockchain.now();
                assert (
                    previousExpired ||
                    (previous.itemIndex == msg.itemIndex && msg.bidAmount > previous.amount)
                ) throw 787;
                val oldEscrow = previous.amount + SALE_EXECUTION_RESERVE;
                val priorBalance = contract.getOriginalBalance() - in.valueCoins;
                assert (priorBalance >= oldEscrow) throw 789;
                reserveGramsOnBalance(
                    priorBalance - oldEscrow + msg.bidAmount + SALE_EXECUTION_RESERVE,
                    RESERVE_MODE_EXACT_AMOUNT,
                );
                market.bestBids.delete(msg.collectionAddress);
                sendClassicBidRefund(previous);
            } else {
                val priorBalance = contract.getOriginalBalance() - in.valueCoins;
                reserveGramsOnBalance(
                    priorBalance + msg.bidAmount + SALE_EXECUTION_RESERVE,
                    RESERVE_MODE_EXACT_AMOUNT,
                );
            }

            market
                .bestBids
                .set(
                    msg.collectionAddress,
                    ClassicBid {
                        binding: ClassicEditionBinding {
                            version: msg.expectedVersion,
                            contentHash: msg.contentHash,
                        }.toCell(),
                        bidId: msg.bidId,
                        bidder: in.senderAddress,
                        amount: msg.bidAmount,
                        itemIndex: msg.itemIndex,
                        validUntil: msg.validUntil,
                    },
                );
            registry.market = market.toCell();
            storage.classic.registry = registry.toCell();
            storage.save();
            refundAllUnreserved(in.senderAddress, msg.bidId);
        }

        CancelClassicBid => {
            val bidResult = market.bestBids.get(msg.collectionAddress);
            assert (bidResult.isFound) throw 788;
            val bid = bidResult.loadValue();
            assert (bid.bidder == in.senderAddress) throw 775;
            assert (in.valueCoins >= BID_ACTION_RESERVE) throw 771;
            reserveBalanceBeforeIncoming(
                in.valueCoins,
                bid.amount + SALE_EXECUTION_RESERVE,
            );
            market.bestBids.delete(msg.collectionAddress);
            registry.market = market.toCell();
            storage.classic.registry = registry.toCell();
            storage.save();
            refundAllUnreserved(bid.bidder, bid.bidId);
        }

        AcceptClassicBid => {
            assert (market.allowedCollections.exists(msg.collectionAddress)) throw 763;
            assert (!registry.sales.exists(msg.queryId)) throw 767;
            assert (!registry.activeCollectionSales.exists(msg.collectionAddress)) throw 768;
            val creatorResult = market.collectionCreators.get(msg.collectionAddress);
            assert (creatorResult.isFound) throw 781;
            assert (creatorResult.loadValue() == in.senderAddress) throw 781;
            assert (in.valueCoins >= BID_ACTION_RESERVE) throw 771;

            val bidResult = market.bestBids.get(msg.collectionAddress);
            assert (bidResult.isFound) throw 788;
            val bid = bidResult.loadValue();
            assert (msg.queryId > 0 && msg.queryId <= 4611686018427387903) throw 769;
            assert (bid.bidId == msg.expectedBidId && bid.amount == msg.expectedAmount) throw 790;
            assert (bid.validUntil >= blockchain.now()) throw 761;

            val record = ClassicSaleRecord {
                buyer: bid.bidder,
                collection: msg.collectionAddress,
                price: bid.amount,
                itemIndex: bid.itemIndex,
                binding: bid.binding,
                source: SALE_SOURCE_BID,
                editionId: 0,
                state: SALE_AWAIT_QUOTE,
                ackMask: 0,
                failedMask: 0,
                creatorRetries: 0,
                buyerRetries: 0,
                ecosystemRetries: 0,
                settlement: ClassicSaleSettlement {
                    creator: in.senderAddress,
                    projectWallet: storage.classic.projectTreasury,
                    creatorShare: 0,
                    creatorOwed: 0,
                    projectOwed: 0,
                    content: "",
                }.toCell(),
            };
            market.bestBids.delete(msg.collectionAddress);
            registry.sales.set(msg.queryId, record);
            registry.activeCollectionSales.set(msg.collectionAddress, msg.queryId);
            var upgrade = storage.classic.upgrade.load();
            upgrade.unresolvedSales += 1;
            storage.classic.upgrade = upgrade.toCell();
            registry.market = market.toCell();
            storage.classic.registry = registry.toCell();
            storage.save();

            val priorBalance = contract.getOriginalBalance() - in.valueCoins;
            assert (priorBalance >= SALE_EXECUTION_RESERVE) throw 789;
            reserveGramsOnBalance(
                priorBalance - SALE_EXECUTION_RESERVE,
                RESERVE_MODE_EXACT_AMOUNT,
            );
            val quote = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                dest: msg.collectionAddress,
                value: SALE_EXECUTION_RESERVE,
                body: RequestPreparedClassicEdition {
                    queryId: msg.queryId,
                    itemIndex: bid.itemIndex,
                },
            });
            quote.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
            refundAllUnreserved(in.senderAddress, msg.queryId);
        }

        ProposeClassicCapacity => {
            val bit = classicAdminBit(governance, in.senderAddress);
            assert (bit != 0) throw 760;
            assert (msg.validUntil > blockchain.now()) throw 761;
            assert (!governance.proposals.exists(msg.proposalId)) throw 762;
            assert (market.allowedCollections.exists(msg.collectionAddress)) throw 763;
            governance
                .proposals
                .set(
                    msg.proposalId,
                    ClassicSaleProposal {
                        action: SALE_ACTION_CAP,
                        collection: msg.collectionAddress,
                        allowed: true,
                        maxItems: msg.maxItems,
                        validUntil: msg.validUntil,
                        approvalsMask: bit,
                        approvalsCount: 1,
                        executed: false,
                    },
                );
            storage.classic.governance = governance.toCell();
            storage.save();
            refundInboundExcess(in.senderAddress, msg.proposalId);
        }

        ApproveClassicProposal => {
            val bit = classicAdminBit(governance, in.senderAddress);
            assert (bit != 0) throw 760;
            val proposalResult = governance.proposals.get(msg.proposalId);
            assert (proposalResult.isFound) throw 764;
            var proposal = proposalResult.loadValue();
            assert (!proposal.executed) throw 765;
            assert (proposal.validUntil >= blockchain.now()) throw 761;
            assert ((proposal.approvalsMask & bit) == 0) throw 766;
            proposal.approvalsMask |= bit;
            proposal.approvalsCount += 1;
            if (proposal.approvalsCount == 2) {
                proposal.executed = true;
                if (proposal.action == SALE_ACTION_CREATOR) {
                    if (proposal.allowed) {
                        registry.approvedCreators.set(proposal.collection, true);
                    } else {
                        registry.approvedCreators.delete(proposal.collection);
                    }
                } else {
                    assert (proposal.action == SALE_ACTION_CAP) throw 764;
                    assert (in.valueCoins >= grams("0.1")) throw 771;
                    reserveBalanceBeforeIncoming(in.valueCoins);
                    val cap = createMessage({
                        bounce: BounceMode.Only256BitsOfBody,
                        dest: proposal.collection,
                        value: grams("0.05"),
                        body: SetClassicMaxItems {
                            queryId: msg.proposalId,
                            maxItems: proposal.maxItems,
                        },
                    });
                    cap.send(SEND_MODE_PAY_FEES_SEPARATELY | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
                }
            }
            governance.proposals.set(msg.proposalId, proposal);
            storage.classic.governance = governance.toCell();
            storage.classic.registry = registry.toCell();
            storage.save();
            if (proposal.action == SALE_ACTION_CAP && proposal.executed) {
                refundAllUnreserved(in.senderAddress, msg.proposalId);
            } else {
                refundInboundExcess(in.senderAddress, msg.proposalId);
            }
        }

        PurchaseClassicEdition => {
            assert (market.allowedCollections.exists(msg.collectionAddress)) throw 763;
            assert (!registry.sales.exists(msg.queryId)) throw 767;
            assert (!registry.activeCollectionSales.exists(msg.collectionAddress)) throw 768;
            assert (msg.queryId > 0 && msg.queryId <= 4611686018427387903) throw 769;
            assert (msg.expectedPrice > 0) throw 770;
            assert (msg.validUntil >= blockchain.now()) throw 761;
            assert (in.valueCoins == msg.expectedPrice + SALE_EXECUTION_RESERVE) throw 771;

            val record = ClassicSaleRecord {
                buyer: in.senderAddress,
                collection: msg.collectionAddress,
                price: msg.expectedPrice,
                itemIndex: msg.itemIndex,
                binding: ClassicEditionBinding {
                    version: msg.expectedVersion,
                    contentHash: msg.contentHash,
                }.toCell(),
                source: SALE_SOURCE_BUY_NOW,
                editionId: 0,
                state: SALE_AWAIT_QUOTE,
                ackMask: 0,
                failedMask: 0,
                creatorRetries: 0,
                buyerRetries: 0,
                ecosystemRetries: 0,
                settlement: ClassicSaleSettlement {
                    creator: in.senderAddress,
                    projectWallet: storage.classic.projectTreasury,
                    creatorShare: 0,
                    creatorOwed: 0,
                    projectOwed: 0,
                    content: "",
                }.toCell(),
            };
            registry.sales.set(msg.queryId, record);
            registry.activeCollectionSales.set(msg.collectionAddress, msg.queryId);
            var upgrade = storage.classic.upgrade.load();
            upgrade.unresolvedSales += 1;
            storage.classic.upgrade = upgrade.toCell();
            storage.classic.registry = registry.toCell();
            storage.save();

            reserveGramsOnBalance(
                contract.getOriginalBalance() - SALE_EXECUTION_RESERVE,
                RESERVE_MODE_EXACT_AMOUNT,
            );
            val quote = createMessage({
                bounce: BounceMode.Only256BitsOfBody,
                dest: msg.collectionAddress,
                value: 0,
                body: RequestPreparedClassicEdition {
                    queryId: msg.queryId,
                    itemIndex: msg.itemIndex,
                },
            });
            quote.send(SEND_MODE_CARRY_ALL_BALANCE | SEND_MODE_BOUNCE_ON_ACTION_FAIL);
        }

        ResponsePreparedClassicEdition => {
            val saleResult = registry.sales.get(msg.queryId);
            assert (saleResult.isFound) throw 772;
            var record = saleResult.loadValue();
            assert (in.senderAddress == record.collection) throw 773;
            if (record.state != SALE_AWAIT_QUOTE) {
                refundInboundExcess(record.buyer, msg.queryId);
                return;
            }
            val prepared = msg.preparedEdition.load();
            val royalty = msg.royaltyParams.load();
            val valid = prepared.creatorApproved && msg.itemIndex == record.itemIndex &&
                msg.nextItemIndex == record.itemIndex &&
                msg.maxItems > record.itemIndex &&
                (record.source == SALE_SOURCE_BID || prepared.price == record.price) &&
                prepared.version == record.binding.load().version &&
                OffchainMetadataReply { string: prepared.content }.toCell().hash() ==
                    record.binding.load().contentHash &&
                msg.adminAddress == contract.getAddress() &&
                royalty.denominator > 0 &&
                royalty.numerator <
                royalty.denominator;
            if (!valid) {
                failUnmintedClassicSale(storage, registry, msg.queryId, record, in.valueCoins);
                return;
            }

            storage.classic.nextEditionId += 1;
            record.editionId = storage.classic.nextEditionId;
            record.state = SALE_AWAIT_NFT;
            record.settlement = ClassicSaleSettlement {
                creator: royalty.royaltyAddress,
                projectWallet: storage.classic.projectTreasury,
                creatorShare: classicPrimaryCreatorProceeds(record.price),
                creatorOwed: 0,
                projectOwed: 0,
                content: prepared.content,
            }.toCell();
            registry.sales.set(msg.queryId, record);
            storage.classic.registry = registry.toCell();
            storage.save();
            reserveBalanceBeforeIncoming(in.valueCoins);
            sendClassicNft(record, msg.queryId);
        }

        CancelClassicQuote => {
            val saleResult = registry.sales.get(msg.queryId);
            assert (saleResult.isFound) throw 772;
            val record = saleResult.loadValue();
            assert (record.buyer == in.senderAddress) throw 775;
            assert (record.source == SALE_SOURCE_BUY_NOW) throw 778;
            assert (record.state == SALE_AWAIT_QUOTE) throw 778;
            failUnmintedClassicSale(storage, registry, msg.queryId, record, in.valueCoins);
        }

        ClassicItemDeploymentFailed => {
            val saleResult = registry.sales.get(msg.queryId);
            assert (saleResult.isFound) throw 772;
            val record = saleResult.loadValue();
            assert (in.senderAddress == record.collection) throw 773;
            if (record.state != SALE_AWAIT_NFT) {
                refundInboundExcess(record.buyer, msg.queryId);
                return;
            }
            assert (msg.itemIndex == record.itemIndex) throw 774;
            failUnmintedClassicSale(storage, registry, msg.queryId, record, in.valueCoins);
        }

        MintLegAcknowledgement => {
            val saleResult = registry.sales.get(msg.queryId);
            if (!saleResult.isFound) {
                return;
            }
            var record = saleResult.loadValue();
            assert (in.senderAddress == record.collection) throw 773;
            assert (msg.leg == 0 && msg.itemIndex == record.itemIndex) throw 774;
            if (record.state != SALE_AWAIT_NFT) {
                refundInboundExcess(record.buyer, msg.queryId);
                return;
            }
            var settlement = record.settlement.load();
            record.ackMask = 1;
            record.state = SALE_AWAIT_YEKA;
            record.settlement = settlement.toCell();
            registry.sales.set(msg.queryId, record);
            registry.activeCollectionSales.delete(record.collection);
            var standingBidRefund: coins = 0;
            val standingBidResult = market.bestBids.get(record.collection);
            if (standingBidResult.isFound) {
                val standingBid = standingBidResult.loadValue();
                if (standingBid.itemIndex == record.itemIndex) {
                    standingBidRefund = standingBid.amount + SALE_EXECUTION_RESERVE;
                    market.bestBids.delete(record.collection);
                    registry.market = market.toCell();
                }
            }
            storage.classic.registry = registry.toCell();
            storage.save();

            reserveBalanceBeforeIncoming(
                in.valueCoins,
                record.price + standingBidRefund,
            );
            if (standingBidRefund != 0) {
                sendClassicBidRefund(standingBidResult.loadValue());
            }
            sendClassicPayout(
                settlement.creator,
                settlement.creatorShare,
                msg.queryId,
                SALE_CREATOR_PAYOUT,
            );
            sendClassicPayout(
                settlement.projectWallet,
                record.price - settlement.creatorShare,
                msg.queryId,
                SALE_PROJECT_PAYOUT,
            );
            sendClassicYeka(storage.classic, record, msg.queryId, LEG_CREATOR, record.buyer);
            sendClassicYeka(storage.classic, record, msg.queryId, LEG_OWNER, record.buyer);
            sendClassicYeka(storage.classic, record, msg.queryId, LEG_ECOSYSTEM, record.buyer);
            refundAllUnreserved(record.buyer, msg.queryId);
        }

        YekaJettonMintAcknowledgement => {
            val queryId = msg.queryId / 4;
            val saleResult = registry.sales.get(queryId as uint64);
            if (!saleResult.isFound) {
                return;
            }
            var record = saleResult.loadValue();
            if (record.state != SALE_AWAIT_YEKA && record.state != SALE_YEKA_FAILED) {
                return;
            }
            val leg = msg.leg;
            assert (leg >= LEG_CREATOR && leg <= LEG_ECOSYSTEM) throw 724;
            assert ((msg.queryId % 4) == leg) throw 726;
            val settlement = record.settlement.load();
            val expectedOwner = leg == LEG_CREATOR
                ? settlement.creator
                : (leg == LEG_OWNER ? record.buyer : storage.classic.ecosystemAddress);
            val expectedWallet = calcAddressOfJettonWallet(
                expectedOwner,
                storage.classic.jettonMaster,
                jettonWalletCompiledCode(),
            );
            assert (in.senderAddress == expectedWallet) throw 721;
            val expectedAmount = leg == LEG_CREATOR
                ? YEKA_CREATOR
                : (leg == LEG_OWNER ? YEKA_OWNER : YEKA_ECOSYSTEM);
            assert (msg.amount == expectedAmount) throw 725;
            record.ackMask |= (1 << leg);
            record.failedMask &= ~(1 << leg);
            if (record.ackMask == 15) {
                record.state = SALE_COMPLETE;
                var upgrade = storage.classic.upgrade.load();
                assert (upgrade.unresolvedSales > 0) throw 898;
                upgrade.unresolvedSales -= 1;
                storage.classic.upgrade = upgrade.toCell();
            }
            registry.sales.set(queryId as uint64, record);
            storage.classic.registry = registry.toCell();
            storage.save();
            refundInboundExcess(record.buyer, queryId as uint64);
        }

        RetryFailedClassicYeka => {
            val saleResult = registry.sales.get(msg.queryId);
            assert (saleResult.isFound) throw 772;
            var record = saleResult.loadValue();
            assert (record.state == SALE_YEKA_FAILED) throw 779;
            assert (msg.leg >= LEG_CREATOR && msg.leg <= LEG_ECOSYSTEM) throw 724;
            val bit = 1 << msg.leg;
            assert ((record.failedMask & bit) != 0) throw 780;
            assert ((record.ackMask & bit) == 0) throw 780;
            assert (in.senderAddress == record.buyer) throw 775;
            assert (in.valueCoins >= grams("0.4")) throw 771;
            val retries = msg.leg == LEG_CREATOR
                ? record.creatorRetries
                : (msg.leg == LEG_OWNER ? record.buyerRetries : record.ecosystemRetries);
            assert (retries < 3) throw 780;
            if (msg.leg == LEG_CREATOR) {
                record.creatorRetries += 1;
            } else if (msg.leg == LEG_OWNER) {
                record.buyerRetries += 1;
            } else {
                record.ecosystemRetries += 1;
            }
            record.failedMask &= ~bit;
            if (record.failedMask == 0) {
                record.state = SALE_AWAIT_YEKA;
            }
            registry.sales.set(msg.queryId, record);
            storage.classic.registry = registry.toCell();
            storage.save();

            reserveBalanceBeforeIncoming(in.valueCoins);
            sendClassicYeka(storage.classic, record, msg.queryId, msg.leg, in.senderAddress);
            refundAllUnreserved(in.senderAddress, msg.queryId);
        }

        ClaimClassicPayout => {
            val saleResult = registry.sales.get(msg.queryId);
            assert (saleResult.isFound) throw 772;
            var record = saleResult.loadValue();
            var settlement = record.settlement.load();
            var owed: coins = 0;
            if (msg.role == SALE_CREATOR_PAYOUT) {
                assert (in.senderAddress == settlement.creator) throw 775;
                owed = settlement.creatorOwed;
                settlement.creatorOwed = 0;
            } else {
                assert (msg.role == SALE_PROJECT_PAYOUT) throw 776;
                assert (in.senderAddress == settlement.projectWallet) throw 775;
                owed = settlement.projectOwed;
                settlement.projectOwed = 0;
            }
            assert (owed > 0) throw 777;
            record.settlement = settlement.toCell();
            registry.sales.set(msg.queryId, record);
            storage.classic.registry = registry.toCell();
            storage.save();

            reserveBalanceBeforeIncoming(in.valueCoins, owed);
            sendClassicPayout(in.senderAddress, owed, msg.queryId, msg.role);
            refundAllUnreserved(in.senderAddress, msg.queryId);
        }

        else => {
            throw 63;
        }
    }
}

// No arbitrary replacement storage, key material, or activation is accepted.
// An operator must drain all liabilities (including any owed Classic payouts)
// before requesting this separate snapshot-bound Multisig migration.
fun initializeStickerController(sender: address, value: coins, body: slice) {
    val msg = InitializeStickerStorage.fromSlice(body);
    val root = contract.getData();
    val view = decodeStickerStorage(root);
    val upgrade = view.classic.upgrade.load();
    assert (sender == upgrade.authority) throw 890;
    assert (msg.proposalId > upgrade.lastProposalId) throw 891;
    assert (msg.validUntil > blockchain.now()) throw 892;
    assert (upgrade.codeVersion == 3 && msg.expectedVersion == 3) throw 893;
    assert (view.extension == null && upgrade.schemaVersion == 1) throw 899;
    assert (root.hash() == msg.expectedDataHash) throw 896;
    val registry = view.classic.registry.load();
    assert (upgrade.unresolvedSales == 0) throw 898;
    assert (registry.activeCollectionSales.isEmpty()) throw 898;
    assert (registry.market.load().bestBids.isEmpty()) throw 898;
    // Use the existing reserve/refund helpers; no borrowing from prior balance.
    reserveBalanceBeforeIncoming(value);
    contract.setData(initializeDisabledStickerStorage(root, msg.proposalId));
    refundAllUnreserved(sender, msg.proposalId);
}

fun onBouncedMessage(in: InMessageBounced) {
    if (in.bouncedBody.preloadUint(32) == 0xfffffffe) {
        val rich = RichBounceBody.fromSlice(in.bouncedBody);
        if (rich.originalBody.beginParse().preloadUint(32) == 0x79535409) {
            refundAtomicRecoveryBounce(in.senderAddress, in.valueCoins, rich.originalBody);
        }
        return;
    }
    in.bouncedBody.skipBouncedPrefix();
    val opcode = in.bouncedBody.loadUint(32);
    val downstream = in.bouncedBody.loadUint(64);
    if (opcode == 0x79535405) {
        if (in.bouncedBody.remainingBitsCount() >= 64) {
            settleStickerMint(
                in.senderAddress,
                in.valueCoins,
                downstream,
                in.bouncedBody.loadUint(64),
                false,
            );
        }
        return;
    }
    if (opcode == 0x79535406) {
        if (in.bouncedBody.remainingBitsCount() >= 64) {
            val collectionId = in.bouncedBody.loadUint(64);
            settleRegisteredStickerCollection(
                in.senderAddress,
                in.valueCoins,
                downstream,
                collectionId,
                false,
            );
        }
        return;
    }
    var storage = StickerStorageView.load();
    var registry = lazy storage.classic.registry.load();
    var market = lazy registry.market.load();

    if (opcode == 0x79444d06) {
        val creatorResult = market.collectionCreators.get(in.senderAddress);
        if (creatorResult.isFound) {
            refundInboundExcess(creatorResult.loadValue(), downstream as uint64);
        }
        return;
    }

    if (opcode == 0x7944530d) {
        if (market.allowedCollections.exists(in.senderAddress)) {
            market.allowedCollections.delete(in.senderAddress);
            market.collectionCreators.delete(in.senderAddress);
            market.bestBids.delete(in.senderAddress);
            registry.market = market.toCell();
            storage.classic.registry = registry.toCell();
            storage.save();
        }
        return;
    }

    if (opcode == 0x79445312) {
        val payoutResult = registry.sales.get(downstream as uint64);
        if (!payoutResult.isFound) {
            return;
        }
        var payoutRecord = payoutResult.loadValue();
        var settlement = payoutRecord.settlement.load();
        val role = in.bouncedBody.loadUint(8);
        if (role == SALE_CREATOR_PAYOUT && in.senderAddress == settlement.creator) {
            settlement.creatorOwed += in.valueCoins;
        } else if (role == SALE_PROJECT_PAYOUT && in.senderAddress == settlement.projectWallet) {
            settlement.projectOwed += in.valueCoins;
        } else {
            return;
        }
        payoutRecord.settlement = settlement.toCell();
        registry.sales.set(downstream as uint64, payoutRecord);
        storage.classic.registry = registry.toCell();
        storage.save();
        return;
    }

    val isQuote = opcode == 0x79444d04;
    val isNft = opcode == 0x79444d07;
    val isYeka = opcode == 0x642b7d07;
    if (!isQuote && !isNft && !isYeka) {
        return;
    }
    val queryId = isQuote ? downstream : downstream / 4;
    val saleResult = registry.sales.get(queryId as uint64);
    if (!saleResult.isFound) {
        return;
    }
    var record = saleResult.loadValue();
    if (isQuote && record.state == SALE_AWAIT_QUOTE && in.senderAddress == record.collection) {
        failUnmintedClassicSale(storage, registry, queryId as uint64, record, in.valueCoins);
        return;
    }
    if (isNft && record.state == SALE_AWAIT_NFT && in.senderAddress == record.collection) {
        failUnmintedClassicSale(storage, registry, queryId as uint64, record, in.valueCoins);
        return;
    }
    if (
        !isYeka || (record.state != SALE_AWAIT_YEKA && record.state != SALE_YEKA_FAILED) ||
        in.senderAddress != storage.classic.jettonMaster
    ) {
        return;
    }
    val leg = downstream % 4;
    if (leg < LEG_CREATOR || leg > LEG_ECOSYSTEM || (record.ackMask & (1 << leg)) != 0) {
        return;
    }
    record.failedMask |= 1 << leg;
    record.state = SALE_YEKA_FAILED;
    registry.sales.set(queryId as uint64, record);
    storage.classic.registry = registry.toCell();
    storage.save();
    refundInboundExcess(record.buyer, queryId as uint64);
}

get fun sale_state(queryId: uint64): uint8 {
    val registry = StickerStorageView.load().classic.registry.load();
    val result = registry.sales.get(queryId);
    if (!result.isFound) {
        return 0;
    }
    return result.loadValue().state;
}

get fun sale_ack_mask(queryId: uint64): uint8 {
    val registry = StickerStorageView.load().classic.registry.load();
    val result = registry.sales.get(queryId);
    assert (result.isFound) throw 772;
    return result.loadValue().ackMask;
}

get fun sale_edition_id(queryId: uint64): uint64 {
    val registry = StickerStorageView.load().classic.registry.load();
    val result = registry.sales.get(queryId);
    assert (result.isFound) throw 772;
    return result.loadValue().editionId;
}

get fun is_classic_collection_allowed(collectionAddress: address): bool {
    return StickerStorageView
        .load()
        .classic
        .registry
        .load()
        .market
        .load()
        .allowedCollections
        .exists(collectionAddress);
}

get fun sale_failed_yeka_mask(queryId: uint64): uint8 {
    val registry = StickerStorageView.load().classic.registry.load();
    val result = registry.sales.get(queryId);
    assert (result.isFound) throw 772;
    return result.loadValue().failedMask;
}

get fun sale_payout_owed(queryId: uint64, role: uint8): coins {
    val registry = StickerStorageView.load().classic.registry.load();
    val result = registry.sales.get(queryId);
    assert (result.isFound) throw 772;
    val settlement = result.loadValue().settlement.load();
    if (role == SALE_CREATOR_PAYOUT) {
        return settlement.creatorOwed;
    }
    assert (role == SALE_PROJECT_PAYOUT) throw 776;
    return settlement.projectOwed;
}

get fun is_classic_creator_approved(creator: address): bool {
    return StickerStorageView.load().classic.registry.load().approvedCreators.exists(creator);
}

get fun has_classic_bid(collectionAddress: address): bool {
    return StickerStorageView
        .load()
        .classic
        .registry
        .load()
        .market
        .load()
        .bestBids
        .exists(collectionAddress);
}

get fun best_classic_bid_amount(collectionAddress: address): coins {
    val result = StickerStorageView
        .load()
        .classic
        .registry
        .load()
        .market
        .load()
        .bestBids
        .get(collectionAddress);
    assert (result.isFound) throw 788;
    return result.loadValue().amount;
}

get fun best_classic_bidder(collectionAddress: address): address {
    val result = StickerStorageView
        .load()
        .classic
        .registry
        .load()
        .market
        .load()
        .bestBids
        .get(collectionAddress);
    assert (result.isFound) throw 788;
    return result.loadValue().bidder;
}

get fun best_classic_bid_item_index(collectionAddress: address): uint64 {
    val result = StickerStorageView
        .load()
        .classic
        .registry
        .load()
        .market
        .load()
        .bestBids
        .get(collectionAddress);
    assert (result.isFound) throw 788;
    return result.loadValue().itemIndex;
}

get fun best_classic_bid_valid_until(collectionAddress: address): uint64 {
    val result = StickerStorageView
        .load()
        .classic
        .registry
        .load()
        .market
        .load()
        .bestBids
        .get(collectionAddress);
    assert (result.isFound) throw 788;
    return result.loadValue().validUntil;
}

get fun project_treasury(): address {
    return StickerStorageView.load().classic.projectTreasury;
}

get fun protocol_version(): int {
    return CLASSIC_PROTOCOL_VERSION;
}

get fun get_sale(queryId: uint64): ClassicSaleRecord {
    val result = StickerStorageView.load().classic.registry.load().sales.get(queryId);
    assert (result.isFound) throw 772;
    return result.loadValue();
}

get fun controller_configuration(): (
    address,
    address,
    address,
    address,
    address,
    address,
) {
    val storage = StickerStorageView.load();
    val gov = storage.classic.governance.load();
    return (
        storage.classic.jettonMaster,
        storage.classic.ecosystemAddress,
        storage.classic.projectTreasury,
        gov.admin1,
        gov.admin2,
        gov.admin3,
    );
}

// Read-only, versioned governance discovery. No arbitrary write or Master access.
get fun get_upgrade_config(): (address, uint32, uint32, uint64) {
    val upgrade = StickerStorageView.load().classic.upgrade.load();
    return (upgrade.authority, upgrade.codeVersion, upgrade.schemaVersion, upgrade.lastProposalId);
}

get fun get_upgrade_code_version(): uint32 {
    return StickerStorageView.load().classic.upgrade.load().codeVersion;
}

get fun get_upgrade_last_proposal_id(): uint64 {
    return StickerStorageView.load().classic.upgrade.load().lastProposalId;
}

get fun get_upgrade_authority(): address {
    return StickerStorageView.load().classic.upgrade.load().authority;
}

get fun upgrade_registry_hash(): uint256 {
    return StickerStorageView.load().classic.registry.hash();
}

get fun upgrade_governance_hash(): uint256 {
    return StickerStorageView.load().classic.governance.hash();
}

get fun upgrade_unresolved_sales(): uint64 {
    return StickerStorageView.load().classic.upgrade.load().unresolvedSales;
}

get fun sticker_collection_registration(templateId: uint32): cell? {
    val view = StickerStorageView.load();
    if (view.extension == null) {
        return null;
    }
    val registry = loadStickerRegistry(view.extension!);
    val record = registry.collections.get(templateId);
    if (!record.isFound) {
        return null;
    }
    return record.loadValue().toCell();
}

get fun sticker_verifier_policy(): (uint32, uint256) {
    val view = StickerStorageView.load();
    if (view.extension == null) {
        return (0, 0);
    }
    val verifier = loadStickerVerifierPolicy(view.extension!);
    return (verifier.keyVersion, verifier.publicKey);
}

// Read-only signing frontier; no pending wallet history.
get fun sticker_mint_frontier(templateId: uint32): cell? {
    return readStickerMintRuntime(templateId);
}
