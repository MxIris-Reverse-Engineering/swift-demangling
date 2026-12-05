import Testing
@_spi(Internals) @testable import Demangling
import DemanglingTestingSupport

/// Places where upstream's demangler or printer (`swift-6.4.0-RELEASE`) carries
/// a guard or a rule this port had dropped, found by the 2026-12-05 codebase
/// audit (`Documentations/Reviews/CodebaseAudits/CodebaseAudit20261205.md`).
///
/// None of them shows up in the corpus oracle: every real symbol is well
/// formed, every real unmangled suffix is ASCII, and no real resolver hands
/// back a type symbolic reference under a nested generic. Each expectation is
/// therefore taken from upstream's source, and — where the toolchain's C entry
/// points can express the input — checked against `libswiftDemangle.dylib`
/// itself.
@Suite
struct UpstreamGuardParityTests {
    // MARK: - Symbols the toolchain rejects

    /// Each of these is a symbol `swift_demangle_getDemangledName` refuses and
    /// this library used to accept, printing a tree the toolchain never builds.
    static let symbolsTheToolchainRejects: [String] = [
        // A key path getter thunk with no type before it. Upstream requires the
        // first node it pops to be a type (`case 'K'` in `demangleThunkOrSpecialization`).
        "$s4main3fooyyFTK",
        // A constant-propagated key path argument missing both of its types,
        // and missing one: upstream's `addChild` fails on a null child.
        "$s1t1fyyFSiAA3StrVcs7KeyPathCyADSiGcfu_SiADcfu0_33_556644b740b1b333fecb81e55a7cce98Tf3npk_n",
        "$s1t1fyyFSiAA3StrVcs7KeyPathCyADSiGcfu_SiADcfu0_33_556644b740b1b333fecb81e55a7cce98SiTf3npk_n",
        // A constant-propagated struct argument missing its type.
        "$s3fooTf3npSi3_n",
        // Naturals past `INT_MAX`: upstream's `demangleNatural` accumulates in
        // a 32-bit `int` and fails on overflow.
        "$s4main3fooyyFTv3000000000_",
        "$s4main3fooyyFTv2147483648_",
        "$s4main1xSivpq3000000000_",
        // `INT_MAX` itself where an index is read: `demangleIndex` returns
        // `num + 1`, which no longer fits.
        "$s4main3fooyyFTv2147483647_",
        "$sBi2147483647_",
    ]

    @Test(arguments: symbolsTheToolchainRejects)
    func symbolTheToolchainRejectsIsRejected(_ mangledName: String) throws {
        try ToolchainDemangler.requireLoadedLibrary()
        #expect(ToolchainDemangler.demangledName(for: mangledName) == nil, "premise: the toolchain rejects the symbol")
        #expect(throws: DemanglingError.self) {
            _ = try demangleAsNode(mangledName)
        }
    }

    /// The largest index upstream reads: `INT_MAX - 1`, plus one.
    @Test func largestIndexTheToolchainAcceptsStillDemangles() throws {
        let mangledName = "$s4main3fooyyFTv2147483646_"
        try ToolchainDemangler.requireLoadedLibrary()
        let printed = try demangleAsNode(mangledName).print(using: .default.union(.synthesizeSugarOnTypes))
        #expect(printed == "outlined variable #2147483647 of main.foo() -> ()")
        #expect(printed == ToolchainDemangler.demangledName(for: mangledName))
    }

    /// Each partial-apply forwarder at the front of a symbol nests the rest of
    /// it, as upstream's `demangleSymbol` builds the tree. Pinned beside the
    /// loop that replaced `popTopLevelChildren`'s recursion
    /// (`StackSafetyTests.longRunOfPartialApplyForwardersDemanglesWithoutOverflowing`).
    @Test(arguments: ["$sTATA", "$s4main3fooyyFTATA", "$s4main3fooyyFTATa"])
    func partialApplyForwardersNestAsTheToolchainNestsThem(_ mangledName: String) throws {
        try ToolchainDemangler.requireLoadedLibrary()
        let toolchainTree = try #require(ToolchainDemangler.nodeTree(for: mangledName))
        #expect(try demangleAsNode(mangledName).description + "\n" == toolchainTree)
    }

    // MARK: - Type manglings

    /// A type mangling is valid only when its operators leave exactly one node
    /// on the stack (upstream `Demangler::demangleType`). Two leftover types are
    /// a malformed name, not its last type; no node at all is a failure, not an
    /// empty suffix.
    @Test(arguments: ["SiSS", "", "\u{0}Si"])
    func typeManglingThatDoesNotLeaveExactlyOneNodeIsRejected(_ mangledType: String) {
        #expect(throws: DemanglingError.self) {
            _ = try demangleAsNode(mangledType, isType: true)
        }
    }

    /// A NUL where an operator is expected ends the name successfully, as
    /// upstream's `parseAndPushNodes` does for names looked up with an
    /// excessive length.
    @Test func typeManglingEndsAtANul() throws {
        let node = try demangleAsNode("Si\u{0}SS", isType: true)
        #expect(node.print(using: .default) == "Swift.Int")
    }

    // MARK: - Symbolic references

    /// A type symbolic reference takes only the generic argument lists its
    /// inner types left over (upstream `demangleBoundGenericArgs`: lists from
    /// `TypeListIdx` on). In `Outer<String>.Inner<Int>`, `Inner` consumes the
    /// innermost list, so the reference gets `String` alone.
    @Test func typeSymbolicReferenceTakesOnlyTheArgumentListsItsInnerTypesLeft() throws {
        let resolver: DemangleSymbolicReferenceResolver = { _, _, _ in
            Node.create(kind: .typeSymbolicReference, index: 0)
        }
        let node = try demangleAsNode("\u{1}5InnerVySS_SiG", isType: true, symbolicReferenceResolver: resolver)
        let outerType = try #require(node.first(of: .boundGenericOtherNominalType))
        let outerArguments = try #require(outerType.children.at(1))
        #expect(outerArguments.children.map { $0.print(using: .default) } == ["Swift.String"])
    }

    struct SymbolicReferenceEncoding: Sendable, CustomTestStringConvertible {
        let rawValue: UInt8
        let kind: SymbolicReferenceKind
        let directness: Directness

        var testDescription: String { "0x0\(String(rawValue, radix: 16, uppercase: true))" }
    }

    /// Upstream's table in `Demangler::demangleSymbolicReference`.
    @Test(arguments: [
        SymbolicReferenceEncoding(rawValue: 0x01, kind: .context, directness: .direct),
        SymbolicReferenceEncoding(rawValue: 0x02, kind: .context, directness: .indirect),
        SymbolicReferenceEncoding(rawValue: 0x09, kind: .accessorFunctionReference, directness: .direct),
        SymbolicReferenceEncoding(rawValue: 0x0A, kind: .uniqueExtendedExistentialTypeShape, directness: .direct),
        SymbolicReferenceEncoding(rawValue: 0x0B, kind: .nonUniqueExtendedExistentialTypeShape, directness: .direct),
        SymbolicReferenceEncoding(rawValue: 0x0C, kind: .objectiveCProtocol, directness: .direct),
    ])
    func symbolicReferenceEncodingMatchesUpstream(_ encoding: SymbolicReferenceEncoding) throws {
        let decoded = try #require(SymbolicReference.symbolicReference(for: encoding.rawValue))
        #expect(decoded.kind == encoding.kind)
        #expect(decoded.directness == encoding.directness)
    }

    // MARK: - Unmangled suffix

    /// Upstream's `QuotedString` escapes byte by byte: every control or
    /// high-bit byte becomes `\xHH`, so a non-ASCII character spells each of
    /// its UTF-8 bytes.
    @Test(arguments: [
        ("$sSiN.\u{01}", #"type metadata for Swift.Int with unmangled suffix ".\x01""#),
        ("$sSiN.\u{1F}", #"type metadata for Swift.Int with unmangled suffix ".\x1F""#),
        ("$sSiN.\u{7F}", #"type metadata for Swift.Int with unmangled suffix ".\x7F""#),
        ("$sSiN.é", #"type metadata for Swift.Int with unmangled suffix ".\xC3\xA9""#),
    ])
    func unmangledSuffixEscapesControlAndNonASCIIBytes(mangledName: String, expectedText: String) throws {
        try ToolchainDemangler.requireLoadedLibrary()
        let printed = try demangleAsNode(mangledName).print(using: .default.union(.synthesizeSugarOnTypes))
        #expect(printed == expectedText)
        #expect(printed == ToolchainDemangler.demangledName(for: mangledName))
    }
}
