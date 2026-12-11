import Foundation
import Testing
@_spi(Storage) @testable import Demangling

#if DEBUG
/// Debug-build validation of `NodeIndex` issuance tags (proposal 0009,
/// part B): an index minted by one builder must fail the tag precondition
/// deterministically when it crosses into another builder or store, instead
/// of silently resolving in-range — the worst of the three failure shapes
/// evolution 0001 recorded for foreign indices. Release builds compile the
/// tag out entirely, so this suite exists only in debug configurations
/// (release behavior is covered by the pre-0009 suites, which are unchanged).
@Suite struct NodeIndexProvenanceTests {
    @Test func indicesRemainValidAcrossFreeze() throws {
        var builder = NodeStoreBuilder()
        let rootIndex = try builder.demangle("$s10Foundation4DataV15withUnsafeBytesyxxSWKXEKlF")
        let store = builder.freeze()
        #expect(store.reference(at: rootIndex).kind == .global)
    }

    @Test func crossBuilderChildIndexTraps() async {
        await #expect(processExitsWith: .failure) {
            var foreignBuilder = NodeStoreBuilder()
            let foreignIndex = foreignBuilder.intern(kind: .identifier, text: "foreign")
            var localBuilder = NodeStoreBuilder()
            _ = localBuilder.intern(kind: .identifier, text: "occupant of index zero")
            // In range for localBuilder (raw index 0 < 1 node), so only the
            // issuance-tag check can catch it.
            _ = localBuilder.intern(kind: .type, children: [foreignIndex])
        }
    }

    @Test func crossStoreReferenceTraps() async {
        await #expect(processExitsWith: .failure) {
            var foreignBuilder = NodeStoreBuilder()
            let foreignIndex = foreignBuilder.intern(kind: .identifier, text: "foreign")
            var localBuilder = NodeStoreBuilder()
            _ = localBuilder.intern(kind: .identifier, text: "occupant of index zero")
            let localStore = localBuilder.freeze()
            // In range for localStore, so only the issuance-tag check can
            // catch it.
            _ = localStore.reference(at: foreignIndex)
        }
    }

    /// An index restored from its raw value has no issuer on record: it
    /// carries the unattributed tag, the tag check passes it, and it reads
    /// the node the original did.
    @Test func restoredIndexCarriesTheUnattributedTagAndPassesTheCheck() throws {
        var builder = NodeStoreBuilder()
        let rootIndex = try builder.demangle("$s10Foundation4DataV15withUnsafeBytesyxxSWKXEKlF")
        let store = builder.freeze()
        let restoredIndex = NodeStore.NodeIndex(rawValue: rootIndex.rawValue)
        #expect(restoredIndex.storeTag == NodeStore.NodeIndex.unattributedStoreTag)
        #expect(rootIndex.storeTag != NodeStore.NodeIndex.unattributedStoreTag)
        #expect(restoredIndex == rootIndex)
        #expect(store.reference(at: restoredIndex) == store.reference(at: rootIndex))
    }

    /// The price of the raw-value path: the issuance check cannot see where
    /// a restored index came from, so a foreign one that lands in range is
    /// accepted, as in release — keeping the index with its store is the
    /// caller's job there.
    @Test func restoredForeignIndexIsCheckedAgainstTheBoundOnly() {
        var foreignBuilder = NodeStoreBuilder()
        let foreignIndex = foreignBuilder.intern(kind: .identifier, text: "foreign")
        var localBuilder = NodeStoreBuilder()
        _ = localBuilder.intern(kind: .identifier, text: "occupant of index zero")
        let localStore = localBuilder.freeze()
        let restoredForeignIndex = NodeStore.NodeIndex(rawValue: foreignIndex.rawValue)
        #expect(localStore.reference(at: restoredForeignIndex).text == "occupant of index zero")
    }

    /// Builders never mint the unattributed tag, so the check stays in force
    /// for every index a builder hands out — across a full wrap of the
    /// counter, whatever its random starting point.
    @Test func buildersNeverMintTheUnattributedTag() {
        let buildersCoveringEveryTag = Int(UInt16.max) + 2
        for _ in 0 ..< buildersCoveringEveryTag {
            let builder = NodeStoreBuilder()
            if builder.issuedStoreTag == NodeStore.NodeIndex.unattributedStoreTag {
                Issue.record("A builder minted the unattributed tag")
                return
            }
        }
    }
}
#endif
