import Foundation
import Testing
@_spi(Storage) import Demangling

/// The `@_spi(Storage)` raw value of `NodeStore.NodeIndex`: a consumer that
/// keeps indices in its own compact storage (a `[UInt32]` with `UInt32.max`
/// for "no index", as MachOSwiftSection's symbol index does) takes
/// `rawValue` on the way in and `init(rawValue:)` on the way out, and the
/// restored index must be indistinguishable from the original in the store
/// that issued it — in Debug as well, where the original carries an issuance
/// tag that a `UInt32` cannot hold.
///
/// Imports only the SPI, not `@testable`, so the suite sees exactly the
/// surface a downstream package gets.
@Suite struct NodeIndexRawValueTests {
    private static let sampleSymbols = [
        "$s7SwiftUI18DynamicViewContentPAAE8onDelete7performQrys8IndexSetVcSg_tF",
        "$s7SwiftUI4ViewPAAE7paddingyQrAA4EdgeO3SetV_12CoreGraphics7CGFloatVSgtF",
        "$s10Foundation4DataV15withUnsafeBytesyxxSWKXEKlF",
        "$s7SwiftUI15ModifiedContentVyxq_GAA0D0AAMc",
        "$s11ExampleBase0A4TextV0A6AddonsE9formatter7subjectAcA0A5StyleV_xtcSyRzlufC",
        "$sSo8NSObjectCMa",
    ]

    private static let absentRawValue = UInt32.max

    private static func makeStore() throws -> (store: NodeStore, rootIndices: [NodeStore.NodeIndex]) {
        var builder = NodeStoreBuilder()
        var rootIndices: [NodeStore.NodeIndex] = []
        for mangledSymbol in sampleSymbols {
            rootIndices.append(try builder.demangle(mangledSymbol))
        }
        return (builder.freeze(), rootIndices)
    }

    @Test func rawValueRoundTripRestoresAnEqualIndex() throws {
        let (store, rootIndices) = try Self.makeStore()
        withExtendedLifetime(store) {
            for rootIndex in rootIndices {
                let restoredIndex = NodeStore.NodeIndex(rawValue: rootIndex.rawValue)
                #expect(restoredIndex == rootIndex)
                #expect(restoredIndex.hashValue == rootIndex.hashValue)
                #expect(restoredIndex.rawValue == rootIndex.rawValue)
            }
            #expect(Set(rootIndices.map { NodeStore.NodeIndex(rawValue: $0.rawValue) }) == Set(rootIndices))
        }
    }

    @Test func distinctIndicesHaveDistinctRawValues() throws {
        let (store, rootIndices) = try Self.makeStore()
        withExtendedLifetime(store) {
            let distinctIndexCount = Set(rootIndices).count
            #expect(distinctIndexCount == rootIndices.count)
            #expect(Set(rootIndices.map(\.rawValue)).count == distinctIndexCount)
        }
    }

    @Test func restoredIndexReadsTheSameNodeInItsStore() throws {
        let (store, rootIndices) = try Self.makeStore()
        for (rootIndex, mangledSymbol) in zip(rootIndices, Self.sampleSymbols) {
            let originalReference = store.reference(at: rootIndex)
            let restoredReference = store.reference(at: NodeStore.NodeIndex(rawValue: rootIndex.rawValue))
            #expect(restoredReference == originalReference)
            #expect(restoredReference.kind == originalReference.kind)
            #expect(restoredReference.structurallyEquals(originalReference))
            #expect(restoredReference.print(using: .default) == originalReference.print(using: .default))
            #expect(restoredReference.print(using: .default) == (try demangleAsNode(mangledSymbol).print(using: .default)))
        }
    }

    @Test func restoredChildIndicesReadTheSameNodes() throws {
        let (store, rootIndices) = try Self.makeStore()
        for rootIndex in rootIndices {
            var pendingReferences = [store.reference(at: rootIndex)]
            while let originalReference = pendingReferences.popLast() {
                let restoredReference = store.reference(
                    at: NodeStore.NodeIndex(rawValue: originalReference.nodeIndex.rawValue)
                )
                #expect(restoredReference == originalReference)
                #expect(restoredReference.kind == originalReference.kind)
                #expect(restoredReference.text == originalReference.text)
                #expect(restoredReference.index == originalReference.index)
                #expect(restoredReference.children.count == originalReference.children.count)
                pendingReferences.append(contentsOf: originalReference.children)
            }
        }
    }

    /// The downstream shape: indices stored as `[UInt32]` with a sentinel
    /// for rows that have none, read back as `NodeIndex?`.
    @Test func indicesSurviveCompactUInt32Storage() throws {
        let (store, rootIndices) = try Self.makeStore()
        let optionalRootIndices: [NodeStore.NodeIndex?] = rootIndices.flatMap { [$0, nil] }
        let storedRawValues: [UInt32] = optionalRootIndices.map { $0?.rawValue ?? Self.absentRawValue }
        let restoredRootIndices: [NodeStore.NodeIndex?] = storedRawValues.map { storedRawValue in
            storedRawValue == Self.absentRawValue ? nil : NodeStore.NodeIndex(rawValue: storedRawValue)
        }
        #expect(restoredRootIndices == optionalRootIndices)
        for (restoredRootIndex, originalRootIndex) in zip(restoredRootIndices, optionalRootIndices) {
            guard let restoredRootIndex, let originalRootIndex else { continue }
            #expect(
                store.reference(at: restoredRootIndex).print(using: .default)
                    == store.reference(at: originalRootIndex).print(using: .default)
            )
        }
    }

    @Test func restoredIndexReadsTheSameNodeInASharedStore() throws {
        let sharedStore = SharedNodeStore()
        for mangledSymbol in Self.sampleSymbols {
            let originalReference = try sharedStore.demangle(mangledSymbol)
            let restoredReference = originalReference.store.reference(
                at: NodeStore.NodeIndex(rawValue: originalReference.nodeIndex.rawValue)
            )
            #expect(restoredReference == originalReference)
            #expect(restoredReference.print(using: .default) == originalReference.print(using: .default))
        }
    }

    @Test func restoredIndexIsAcceptedAsAChildByItsBuilder() throws {
        var builder = NodeStoreBuilder()
        let identifierIndex = builder.intern(kind: .identifier, text: "Element")
        let restoredIdentifierIndex = NodeStore.NodeIndex(rawValue: identifierIndex.rawValue)
        let fromOriginalIndex = builder.intern(kind: .type, children: [identifierIndex])
        let fromRestoredIndex = builder.intern(kind: .type, children: [restoredIdentifierIndex])
        #expect(fromRestoredIndex == fromOriginalIndex)
        let store = builder.freeze()
        #expect(store.reference(at: fromRestoredIndex).children.first?.text == "Element")
    }
}
