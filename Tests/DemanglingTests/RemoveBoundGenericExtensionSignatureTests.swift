import Testing
@_spi(Internals) @testable import Demangling

/// `removeBoundGeneric` prints a type's name without generic clauses, and an
/// extension context's generic signature is one: a type declared in
/// `extension Optional where Wrapped: Content` printed as
/// `Swift.Optional<A>.Child` from its symbol, and as `Swift.Optional<>.Child`
/// from a tree built from its context descriptors — whose signature carries
/// the extension's requirements but no parameter count, so with the where
/// clause hidden nothing was left between the brackets. MachOSwiftSection
/// names types and extension headers with `.interfaceTypeBuilderOnly`, so
/// SwiftUI's interface read `extension Swift.Optional<>.ChildTableColumn: …`.
///
/// The option is no upstream one, so `.default` and `.simplified` — which the
/// corpus oracle compares with the toolchain — are pinned unchanged here.
@Suite
struct RemoveBoundGenericExtensionSignatureTests {
    /// `nominal type descriptor for (extension in Main):Swift.Optional<A where A: Main.Content>.Child`.
    private static let childDescriptorSymbol = "$sSq4MainAA7ContentRzlE5ChildVMn"

    private static func childType() throws -> Node {
        try #require(try demangleAsNode(childDescriptorSymbol).first(of: .type))
    }

    private static func text(_ contents: String, kind: Node.Kind) -> Node {
        Node.createTransient(kind: kind, contents: .text(contents))
    }

    /// The tree MachOSwiftSection builds from the type's context descriptors:
    /// the extension's signature holds its requirement and no parameter count.
    private static let childTypeFromContextDescriptors: Node = {
        let genericParameter = Node.createTransient(kind: .type, child: Node.createTransient(kind: .dependentGenericParamType, children: [
            Node.createTransient(kind: .index, index: 0),
            Node.createTransient(kind: .index, index: 0),
        ]))
        let content = Node.createTransient(kind: .type, child: Node.createTransient(kind: .protocol, children: [
            text("Main", kind: .module),
            text("Content", kind: .identifier),
        ]))
        let signature = Node.createTransient(kind: .dependentGenericSignature, children: [
            Node.createTransient(kind: .dependentGenericConformanceRequirement, children: [genericParameter, content]),
        ])
        let optional = Node.createTransient(kind: .enum, children: [
            text("Swift", kind: .module),
            text("Optional", kind: .identifier),
        ])
        let extensionContext = Node.createTransient(kind: .extension, children: [text("Main", kind: .module), optional, signature])
        return Node.createTransient(kind: .type, child: Node.createTransient(kind: .structure, children: [
            extensionContext,
            text("Child", kind: .identifier),
        ]))
    }()

    @Test func aSymbolsExtensionSignatureIsNotPrintedUnderRemoveBoundGeneric() throws {
        #expect(try Self.childType().print(using: .interfaceTypeBuilderOnly) == "Swift.Optional.Child")
        #expect(try Self.childType().print(using: .interfaceType) == "Swift.Optional.Child")
    }

    @Test func aDescriptorBuiltExtensionSignatureIsNotPrintedAsEmptyBrackets() {
        #expect(Self.childTypeFromContextDescriptors.print(using: .interfaceTypeBuilderOnly) == "Swift.Optional.Child")
    }

    @Test func theSignatureIsStillPrintedWithoutRemoveBoundGeneric() throws {
        #expect(try Self.childType().print(using: .interface) == "Swift.Optional<A>.Child")
        #expect(try Self.childType().print(using: .default.union(.synthesizeSugarOnTypes)) == "(extension in Main):Swift.Optional<A where A: Main.Content>.Child")
        #expect(try Self.childType().print(using: .simplified) == "Optional<A>.Child")
    }
}
