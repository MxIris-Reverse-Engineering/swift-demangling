import Testing
@testable import Demangling

/// `DemangleOptions.displayGenericSpecializationArguments` and
/// `DemangleOptions.qualifyGlobalVariableOnceDeclarations` put back two parts
/// of a function's name that tell functions apart — a specialization's generic
/// arguments and the context of the variables a one-time initializer
/// initializes — which the toolchain's simplified spelling leaves off
/// (evolution proposal `function-name-print-options`).
///
/// Each case pins the spelling without the option beside the spelling with
/// it, and prints both through the `Node` path and the store path.
@Suite
struct FunctionNamePrintOptionTests {
    struct SpellingCase: Sendable, CustomTestStringConvertible {
        let summary: String
        let mangledName: String
        let options: DemangleOptions
        let spellingWithoutOption: String
        let spellingWithOption: String

        var testDescription: String { summary }
    }

    /// Prints `spellingCase` without and with `option`, through both
    /// representations.
    private static func expectSpellings(of spellingCase: SpellingCase, adding option: DemangleOptions) throws {
        let node = try demangleAsNode(spellingCase.mangledName)
        let reference = NodeReference(interning: node)
        #expect(node.print(using: spellingCase.options) == spellingCase.spellingWithoutOption, "\(spellingCase.summary)")
        #expect(node.print(using: spellingCase.options.union(option)) == spellingCase.spellingWithOption, "\(spellingCase.summary)")
        #expect(reference.print(using: spellingCase.options) == spellingCase.spellingWithoutOption, "\(spellingCase.summary), store")
        #expect(reference.print(using: spellingCase.options.union(option)) == spellingCase.spellingWithOption, "\(spellingCase.summary), store")
    }

    // MARK: - displayGenericSpecializationArguments

    static let specializationCases: [SpellingCase] = [
        SpellingCase(
            summary: "one generic argument",
            mangledName: "$sSasSHRzlE4hash4intoys6HasherVz_tF7SwiftUI8GradientV4StopV_Tg5",
            options: .simplified,
            spellingWithoutOption: "specialized Array<A>.hash(into:)",
            spellingWithOption: "specialized <Gradient.Stop> Array<A>.hash(into:)"
        ),
        SpellingCase(
            summary: "the arguments follow the module options",
            mangledName: "$sSasSHRzlE4hash4intoys6HasherVz_tF7SwiftUI8GradientV4StopV_Tg5",
            options: DemangleOptions.simplified.union(.displayModuleNames),
            spellingWithoutOption: "specialized Swift.Array<A>.hash(into:)",
            spellingWithOption: "specialized <SwiftUI.Gradient.Stop> Swift.Array<A>.hash(into:)"
        ),
        SpellingCase(
            summary: "two generic arguments",
            mangledName: "$ss17_NativeDictionaryV7_insert2at3key5valueys10_HashTableV6BucketV_xnq_ntFSi_ypTg5",
            options: .simplified,
            spellingWithoutOption: "specialized _NativeDictionary._insert(at:key:value:)",
            spellingWithOption: "specialized <Int, Any> _NativeDictionary._insert(at:key:value:)"
        ),
        SpellingCase(
            summary: "a function signature specialization of a generic specialization",
            mangledName: "$s7SwiftUI23UserDefaultKeyedFeaturePAAE9isEnabledSbvgZAA24PersistentLazyStackCacheV_Tg5Tf4d_n",
            options: .simplified,
            spellingWithoutOption: "specialized static UserDefaultKeyedFeature.isEnabled.getter",
            spellingWithOption: "specialized <PersistentLazyStackCache> static UserDefaultKeyedFeature.isEnabled.getter"
        ),
        SpellingCase(
            summary: "a pre-specialization",
            mangledName: "$s4main1fyyxlFSi_Ts5",
            options: .simplified,
            spellingWithoutOption: "specialized f<A>(_:)",
            spellingWithOption: "specialized <Int> f<A>(_:)"
        ),
    ]

    @Test(arguments: specializationCases)
    func specializedPrintsItsGenericArgumentsWhenAsked(_ spellingCase: SpellingCase) throws {
        try Self.expectSpellings(of: spellingCase, adding: .displayGenericSpecializationArguments)
    }

    @Test func aSpecializationInsideAPartialApplyPrintsItsArguments() throws {
        try Self.expectSpellings(
            of: SpellingCase(
                summary: "a partial apply forwarder of a specialized closure",
                mangledName: "$sSo11AGAttributea14AttributeGraphE10mutateBody2as12invalidating_yxm_SbyxzXEtlFySvXEfU_7SwiftUI20StaticLayoutComputer33_A7DFBD5AC47BCDAAE5525781FBD33CF6LLVyAG014GeometryReaderK033_7D6D22DF7076CCC1FC5284D8E2D1B049LLVG_Tg5TA",
                options: .simplified,
                spellingWithoutOption: "partial apply for specialized closure #1 in AGAttribute.mutateBody<A>(as:invalidating:_:)",
                spellingWithOption: "partial apply for specialized <StaticLayoutComputer<GeometryReaderLayout>> closure #1 in AGAttribute.mutateBody<A>(as:invalidating:_:)"
            ),
            adding: .displayGenericSpecializationArguments
        )
    }

    @Test func aFunctionSignatureSpecializationStaysSpecialized() throws {
        try Self.expectSpellings(
            of: SpellingCase(
                summary: "a function signature specialization has no generic arguments",
                mangledName: "$s7SwiftUI16DynamicContainerV8ItemInfoC3foryAC01_eF0Cy_xGxmAA0cD7AdaptorRzlFTf4nn_g",
                options: .simplified,
                spellingWithoutOption: "specialized DynamicContainer.ItemInfo.for<A>(_:)",
                spellingWithOption: "specialized DynamicContainer.ItemInfo.for<A>(_:)"
            ),
            adding: .displayGenericSpecializationArguments
        )
    }

    @Test func theLongSpecializationFormWinsWhenBothAreAsked() throws {
        let longForm = "generic specialization <SwiftUI.Gradient.Stop> of (extension in Swift):Swift.Array<A where A: Swift.Hashable>.hash(into: inout Swift.Hasher) -> ()"
        try Self.expectSpellings(
            of: SpellingCase(
                summary: "the default options print the long form",
                mangledName: "$sSasSHRzlE4hash4intoys6HasherVz_tF7SwiftUI8GradientV4StopV_Tg5",
                options: .default,
                spellingWithoutOption: longForm,
                spellingWithOption: longForm
            ),
            adding: .displayGenericSpecializationArguments
        )
    }

    // MARK: - qualifyGlobalVariableOnceDeclarations

    static let oneTimeInitializationFunctionCases: [SpellingCase] = [
        SpellingCase(
            summary: "a static variable of a type",
            mangledName: "$s7SwiftUI23DynamicStackOrientationV12defaultValue_WZ",
            options: .default,
            spellingWithoutOption: "one-time initialization function for defaultValue",
            spellingWithOption: "one-time initialization function for SwiftUI.DynamicStackOrientation.defaultValue"
        ),
        SpellingCase(
            summary: "the context follows the module options",
            mangledName: "$s7SwiftUI23DynamicStackOrientationV12defaultValue_WZ",
            options: .simplified,
            spellingWithoutOption: "one-time initialization function for defaultValue",
            spellingWithOption: "one-time initialization function for DynamicStackOrientation.defaultValue"
        ),
        SpellingCase(
            summary: "a private variable keeps its discriminator where the options show it",
            mangledName: "$s7SwiftUI22HitTestingCacheFeatureO17userDefaultsValue33_F6D1A431863F43388D4EE2C23CEB0B7ALL_WZ",
            options: .default,
            spellingWithoutOption: "one-time initialization function for (userDefaultsValue in _F6D1A431863F43388D4EE2C23CEB0B7A)",
            spellingWithOption: "one-time initialization function for SwiftUI.HitTestingCacheFeature.(userDefaultsValue in _F6D1A431863F43388D4EE2C23CEB0B7A)"
        ),
        SpellingCase(
            summary: "a variable declared in an extension",
            mangledName: "$ss17CodingUserInfoKeyV7SwiftUIE11environment_WZ",
            options: .default,
            spellingWithoutOption: "one-time initialization function for environment",
            spellingWithOption: "one-time initialization function for (extension in SwiftUI):Swift.CodingUserInfoKey.environment"
        ),
        SpellingCase(
            summary: "a global variable",
            mangledName: "$s4main1a_WZ",
            options: .default,
            spellingWithoutOption: "one-time initialization function for a",
            spellingWithOption: "one-time initialization function for main.a"
        ),
        SpellingCase(
            summary: "a global variable under options that hide its module",
            mangledName: "$s4main1a_WZ",
            options: .simplified,
            spellingWithoutOption: "one-time initialization function for a",
            spellingWithOption: "one-time initialization function for a"
        ),
        SpellingCase(
            summary: "every variable of a pattern binding",
            mangledName: "$s4main1a_1b_WZ",
            options: .default,
            spellingWithoutOption: "one-time initialization function for (a, b)",
            spellingWithOption: "one-time initialization function for (main.a, main.b)"
        ),
        SpellingCase(
            summary: "a global variable with module selectors",
            mangledName: "$s4main1a_WZ",
            options: DemangleOptions.default.union(.useModuleSelectors),
            spellingWithoutOption: "one-time initialization function for a",
            spellingWithOption: "one-time initialization function for main::a"
        ),
    ]

    @Test(arguments: oneTimeInitializationFunctionCases)
    func aOneTimeInitializationFunctionNamesItsVariablesContext(_ spellingCase: SpellingCase) throws {
        try Self.expectSpellings(of: spellingCase, adding: .qualifyGlobalVariableOnceDeclarations)
    }

    @Test func aOneTimeInitializationTokenNamesItsVariablesContext() throws {
        try Self.expectSpellings(
            of: SpellingCase(
                summary: "the token of a static variable",
                mangledName: "$s7SwiftUI23DynamicStackOrientationV12defaultValue_Wz",
                options: .default,
                spellingWithoutOption: "one-time initialization token for defaultValue",
                spellingWithOption: "one-time initialization token for SwiftUI.DynamicStackOrientation.defaultValue"
            ),
            adding: .qualifyGlobalVariableOnceDeclarations
        )
    }

    // MARK: - Presets

    /// The presets are what the corpus oracle compares byte for byte with the
    /// toolchain, which has neither option, so no preset may contain them —
    /// and their bits must be their own, or turning one on would turn on an
    /// option that is already there.
    @Test func theDefaultAndSimplifiedPresetsPrintAsBefore() throws {
        let newOptions: [DemangleOptions] = [.displayGenericSpecializationArguments, .qualifyGlobalVariableOnceDeclarations]
        let presets: [DemangleOptions] = [
            .default, .simplified, .interface, .interfaceType,
            .interfaceBuilderOnly, .interfaceTypeBuilderOnly, .opaqueTypeBuilderOnly,
        ]
        let existingOptions: [DemangleOptions] = (0..<28).map { DemangleOptions(rawValue: 1 << $0) }
        for newOption in newOptions {
            #expect(newOption.rawValue.nonzeroBitCount == 1)
            for preset in presets {
                #expect(preset.isDisjoint(with: newOption))
            }
            for existingOption in existingOptions {
                #expect(existingOption.isDisjoint(with: newOption))
            }
        }
        #expect(DemangleOptions.displayGenericSpecializationArguments != .qualifyGlobalVariableOnceDeclarations)
        #expect(DemangleOptions.useExistentialAny.rawValue == 1 << 27)

        // Without the options the presets print what the toolchain prints.
        let presetSpellings: [(mangledName: String, options: DemangleOptions, spelling: String)] = [
            ("$sSasSHRzlE4hash4intoys6HasherVz_tF7SwiftUI8GradientV4StopV_Tg5", .simplified, "specialized Array<A>.hash(into:)"),
            ("$s7SwiftUI23DynamicStackOrientationV12defaultValue_WZ", .simplified, "one-time initialization function for defaultValue"),
            ("$s7SwiftUI23DynamicStackOrientationV12defaultValue_WZ", .default, "one-time initialization function for defaultValue"),
            ("$s7SwiftUI23DynamicStackOrientationV12defaultValue_Wz", .default, "one-time initialization token for defaultValue"),
        ]
        for presetSpelling in presetSpellings {
            let node = try demangleAsNode(presetSpelling.mangledName)
            #expect(node.print(using: presetSpelling.options) == presetSpelling.spelling)
        }
    }
}
