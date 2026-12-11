# 与上游 Swift 编译器的对齐缺口（Alignment Gaps）

> 内部对齐追踪文档。记录本 port（`Demangling` 库）相对官方 Swift 编译器
> `Demangling` 源码的差异，供后续逐项跟进修复。

## 对齐基准

- **上游版本**：`swift-6.4.0-RELEASE`（`/Volumes/SwiftProjects/swift-project/swift`，commit `b8189d766d8`）。
  6.3.2 → 6.4.0 的增量审计见文末「6.3.2 → 6.4.0 增量」一节（2026-09-16，对照 `next`，evolution 0015）；
  下面 Part A / Part B 是 2026-06-20 对 `swift-6.3.2-RELEASE` 的审计，作为历史记录原样保留。
- **Ground truth 是 Apple 工具链**：本机 `Xcode-27.0.app` 是 Apple Swift 6.4（`swiftlang-6.4.0.34.1`），
  语料 oracle 与 `AppleAlignmentTests` 的 6.4 期望均以它的 `swift-demangle` / `libswiftDemangle.dylib` 为准。
  `Xcode.app`（26.6）是 Apple Swift 6.3.3，对 6.4 的每一种新 mangling 都拒绝、dump 仍写 `Read2Accessor`——
  用它跑 oracle 会在所有带 `vy` / `vx` accessor 的符号上 mismatch。
- **关键事实（6.3 系列）**：上游 `swift-6.3-RELEASE` → `6.3.1` → `6.3.2` 之间，`lib/Demangling/` 与
  `include/swift/Demangling/` **0 次提交**，三个 tag 的 demangling 源码逐字节相同。
- **6.3.2 审计日期**：2026-06-20。标 ✓ 的条目已逐行复核上游原文 / 当时的 main 代码。

---

## ⚠️ 0. 仓库状态背景：Group A 改动已被维护者有意从 main 移除

2026-04-18 的 PR #2（`fix/alignment-gaps-group-a`）曾标记 MERGED，但其全部修复 commit
（`4888a6e`/`0e8e26b`/`7eaf080`/`fde5c7a`/`f168266`/`7beb685`/`005ca33`/`b8b4171`/`18d7c73`…）
**均不是当前 main 的祖先**；merge-base(`main`, group-a) = `6b05bc6`，main 之后走了独立的 14 commit
重构线。

**定性（已由维护者确认）**：这**不是 force-push 意外丢失，而是被有意移除**——group-a 的实现存在问题，
破坏了之前正常的功能。因此 `fix/alignment-gaps-group-a`（HEAD `d3fc911`）**已被否决，不可作为
cherry-pick 来源**，也不要照搬其 diff。

下表仅记录这些点上 **当前 main 与上游的客观差异**（与 group-a 的具体实现无关，是我对照上游原文复核得到的）。
要修其中任何一项，都必须 **重新独立设计实现、并用现有测试套件守护**，先逐项判断「到底是上游对、还是当前
main 的行为可接受」——group-a 的教训说明，盲目对齐上游可能引入 regression。其中 A12（Sq/Sa/Sp）已由
`091e15c` 用另一种方式独立修复。

### 实证：为什么 group-a 破坏了实现（dyld cache 全量测试）

`DyldCacheSymbolDemanglingTests.main` 遍历本机 dyld shared cache 全部 Swift 符号，用**系统 runtime
demangler**（`swift_demangle`）作 ground truth，逐个 demangle→remangle 比对。2026-06-21 实测：

| 分支 | 符号总数 | Passed | Demangle 失败 | NodeTree mismatch | Remangle mismatch |
|---|---|---|---|---|---|
| **main（基线）** | 4,522,605 | **4,522,605（100%）** | 0 | 0 | 0 |
| **重放 group-a** | 4,522,605 | 4,457,099 | **65,506** | 0 | 0 |

把 group-a 的 8 个代码改动 cherry-pick 到当前 main（A12 因已修而跳过冲突），引入 **65,506 个 demangle
失败**，精确拆分为 **32,753 个 `…MR` + 32,753 个 `…Md`**，其它为 0。**唯一根因是 A8**——`4888a6e`
删除了 metatype 的 `case "R"` 与 `case "d"`：

- `case "R"`（`typeMetadataMangledNameRef`）处理 **32,753 个真实 `MR` 符号**（如 `_$s5ARKit12DataProvider_pMR`）；
- `case "d"`（小写变体 `typeMetadataDemanglingCache`）处理 **32,753 个真实 `Md` 符号**（基线里它们靠
  `Md`→`MD` 豁免计入 known issues；删 case 后直接 demangle 失败，known issues 同步归 0）。

其余 7 个 group-a 改动在本测试中**零 regression**（零失败、零 mismatch）——但本测试覆盖不到某些路径
（如 `'D'` 顶层 type-mangling 符号不出现在 dyld cache），不能据此断定它们全部正确。

**核心教训**：对齐的 ground truth 是 **Apple 工具链的 demangler + 真实符号**，不是开源 `Demangler.cpp`
文本。实测系统为 **Apple Swift 6.3.2（`swiftlang-6.3.2.1.108`，Xcode 26.5）——与开源 `swift-6.3.2-RELEASE`
同一版本号 6.3.2**，但 Apple 闭源构建的 demangler 含开源 `lib/Demangling` 里没有的扩展（`MR`、小写 `Md`）。
这不是版本新旧，而是 **Apple 闭源工具链 vs swiftlang 开源仓库** 的差异。port 为对齐 Apple 工具链而实现的
`typeMetadataMangledNameRef` 与保留的小写 `'d'`（系统 `swift-demangle` 确认是真实 node kind）正是为此。
group-a 严格照搬开源源码删掉它们，正是其破坏功能的根因——**开源源码只是参考，最终基准是 Apple 工具链**。

### 逆向 Apple swift-demangle 验证（2026-06-21）

用 IDA 逆向 Apple `swift-demangle`（Apple Swift 6.3.2，静态链接、符号未 strip），反编译三个分发函数：

- **`demangleMetatype`（'M' 前缀）**：Apple 的 case 集合与 port `Demangler.swift:1398-1444` **逐 case 完全一致**（36 个），
  含开源 `lib/Demangling` 没有的两个 Apple 扩展——`R` → `TypeMetadataMangledNameRef`（kind 256）、小写 `d`
  （与 `D` 合并）→ `TypeMetadataDemanglingCache`（kind 255），以及 `X`→privateContextDescriptor、`z`→
  canonicalPrespecializedGenericTypeCachingOnceToken。port 全部覆盖，**metatype 零遗漏**。group-a 删 `R`/`d`
  与 Apple 工具链直接冲突。
- **`demangleBuiltinType`（'B' 前缀）**：Apple case = `A B D I O P T V b c d e f i j o p t v w`，**无 `'W'`**。
  port 多出的 `W`→`builtinBorrow`（`Demangler.swift:965-967`）是 Apple 不认的自创节点（系统对 `…BW` 返回
  `<<NULL>>` 印证）。无害（真实符号不出现）但非 Apple 行为。
- **`demangleImplResultConvention`**：Apple 用 bitmask `0x125C49`（基 `'a'`）允许 9 个字符 `a d g k l m o r u`
  （含 `l`=@guaranteed_address、`g`=@guaranteed、`m`=@inout）。port 仅 6 个 → **确认 B-H4 是真实 gap**，
  且 Apple 工具链确实需要这三个。
- **`demangleImplParamConvention`（13 case，含 `X`=@in_cxx）、`demangleSpecialType`（含 `x`/`X` SILBox）、
  `demangleThunkOrSpecialization`（partial-apply / reabstraction 全系 / keyPath equals+hash thunk / prespecialized
  等，port 以合并 `case "R","r"` / `"K","k"` / `"H","h"` 等覆盖）**：逐 case 与 port **完全一致**，无遗漏。

**结论**：port 的 metatype 分发与 Apple 工具链逐 case 一致（含 Apple 私有扩展），从代码层面解释了 dyld 测试
100% pass。逆向暴露的唯一真实 gap 是 `demangleImplResultConvention` 缺 `l/g/m`（B-H4，dyld cache 里大概率
无 SIL impl 函数符号故未触发）；`builtinBorrow` 是 port 多余项。

### Part A — group-a 改动的最终裁决（已处理，2026-06-21）

逐项对照 Apple（IDA 逆向 `swift-demangle`）+ 开源源码 + 测试后，group-a 的 11 个改动 **8 个正确、3 个是 bug**。
**正确的 8 个已 squash-merge 到 main**（commit `8d0b396`），3 个 bug 全部排除。守护：dyld 测试 4,522,605 符号
0 失败 + 374 单测全绿。

| # | 改动 | 裁决 | 依据 |
|---|---|---|---|
| A2 | `NegativeInteger` remangle `mangleIndex(index)` 而非 `0 &- index` | ✅ 已合并 | dyld 0 mismatch |
| A3 | keyPath `H/h` `isSerialized` 消费 `'q'` 字节 | ✅ 已合并 | dyld 0 mismatch |
| A4 | `demangleWitness` O/B 停止重复 pop NoValueWitness | ✅ 已合并 | dyld 0 mismatch |
| A5 | `NativePinningMutableAddressor` 字符 `p`→`P` | ✅ 已合并 | 开源 `Demangler.cpp:4140` |
| A6 | `globalVariableOnceDeclList` 子节点 `.reverse()` | ✅ 已合并 | dyld 0 mismatch |
| A7 | `$e`/`_$e` 设 `.embedded` flavor（+ EmbeddedFlavorTests） | ✅ 已合并 | 开源 `Demangler.cpp:759` |
| A9 | `0xFF` 对齐填充字节跳过 | ✅ 已合并；**2026-08 字节化回归，2026-08-09 复修** | 开源 `Demangler.cpp:1029`。当年只修行为未留针对性测试（语料全 ASCII 覆盖不到），扫描器字节化（0008 的 `ec3769a`）后 scalar 比较静默变死代码——String 输入的 U+00FF 以 UTF-8 双字节 `C3 BF` 到达字节扫描器。复修改在字节域跳过（raw `FF` 与 `C3 BF` 两种拼写），针对性测试 `AppleAlignmentTests.alignmentPaddingBeforeOperatorIsSkipped` 永久入库；group-a 其余 7 项经横向排查均为 ASCII 域比较或不经扫描器，字节化不影响（全 Demangler 唯一的非 ASCII scalar 比较就是本项）。 |
| A10 | concrete conformance 间距 `#N `（trailing space） | ✅ 已合并 | 开源 `NodePrinter.cpp:3264` |
| **A1** | `'D'` typeMangling 走 `popFunctionParamLabels`（`[labelList, type]`） | ❌ **bug 排除** | 破坏 `functionTypes` 测试（main 通过、A1 失败 9 例 `.unexpected`）；下游 2-child 也不完整 |
| **A8** | 删 metatype `case "d"`/`case "R"` | ❌ **bug，保留 d/R** | Apple 工具链发出，65,506 真实符号依赖（实证 + 逆向） |
| **A11** | `globalVariableOnceToken` 走 `printEntity` | ❌ **bug 排除** | 偏离 Apple（上游 `NodePrinter.cpp:3386` 合并处理 + 三元文案） |
| A12 | `Sq`/`Sa`/`Sp` element type 子节点 | ✅ 早已修 | 独立 commit `091e15c` |

> **教训**：group-a 是 subagent 生成的低质量批次，11 个改动含 **3 个 bug**（A1/A8/A11）。合并前必须逐项对照
> Apple（逆向）+ 开源 + 测试守护，不能整体信任“已 review 的 PR”。A1 的下游隐患（`.typeMangling` 2-child）随
> A1 一并排除，不复存在。`typeMetadataMangledNameRef`('MR') 与小写 `'d'` 是 Apple 6.3.2 工具链的真实扩展，
> **必须保留**。

---

## Part B — 新增 6.3 对齐 gap（Group A 未覆盖）

> 进度（2026-06-21）：**Part B 已完全清零。**
> - **已修复并合并**：B-H4、B-H1 extension `'e'`（`04dc0b4`）；B-H5、B-H2、B-H3、B-M1、B-M2、B-M3、
>   B-M4、B-M5、B-M6、B-L4（`2099541`）；B-H1 preamble `'q'` + B-H6 `PreambleAttachedMacroExpansion`
>   node kind 全套 demangle/remangle/print（`ae500e2`）。每项均逐项对照 Apple（IDA 逆向 + `swift-demangle`）
>   验证 + 对抗式复核 + 新增回归测试，并由 dyld 4,522,605 符号 0 失败 + 381 单测守护。
> - **撤销（经验证非 bug）**：B-L1（ValueWitnessKind 编号——Apple 把 node index 当 opaque token，用同一
>   enum 读回，port 输出已与 Apple 一致）。

### 🔴 High

#### B-H1. Demangler 漏 `@attached(extension)` 与 preamble 宏解析 ✓
- **PORT**：`Demangler.swift:2652`（`demangleMacroExpansion` switch 只有 `a/r/m/p/c/b/f/u/X`）
- **UPSTREAM**：`Demangler.cpp:4549-4561`（`#include MacroRoles.def` 展开全部 role）
- **权威字符表**（`MacroRoles.def`）：`Accessor=a` / `MemberAttribute=r` / `Member=m` / `Peer=p`
  / `Conformance=c` / `Extension=e` / `Preamble=q`(experimental) / `Body=b` / `Freestanding=f`
- **差异**：缺 `'e'`(extension) 与 `'q'`(preamble)。`extensionAttachedMacroExpansion` node 已存在、
  remangler 也有 `fMe`，但 demangler 无法解析 `…fMe…` → `throw failure`（demangle/remangle 不对称）。
- **修复**：✅ extension `'e'` 已合并（`04dc0b4`，demangle + 既有 remangle `fMe` 对称）；preamble `'q'` 未做（experimental，不在本次范围，随 B-H6）。

#### B-H2. Remangler memberAttribute 字符错误：`fMA` 应为 `fMr` ✓
- **PORT**：`Remangler.swift:3609`（append `"fMA"`）
- **UPSTREAM**：`MacroRoles.def:55`（`r`）→ `Remangler.cpp:3256`
- port demangler 解析的是 `'r'`（`Demangler.swift:2654`），自身 demangle→remangle 都无法 round-trip。

#### B-H3. Remangler 全部 7 个 attached macro 子节点顺序错误 ✓
- **PORT**：`Remangler.swift:3602-3635`（均 `mangleChildNodes(全部)` 再 `append` code）
- **UPSTREAM**：`Remangler.cpp:3250-3258`（宏：`mangle child 0,1,2` → `"fM"+char` → `mangle child 3`）
- 子节点布局两侧一致 `[context, attachedName, macroName, discriminator]`（port `Demangler.swift:2678-2687`）。
  port 把 discriminator mangle 进 code **之前**，应在之后。`accessor/memberAttribute/member/peer/
  conformance/extension/body` 七个全部 round-trip 破坏。参照 `mangleObjCAsyncCompletionHandlerImpl`
  （`Remangler.swift:4113`）写法。
- **旁注**：freestanding `fMf` 上游顺序更特殊（`Remangler.cpp:3242-3246`），需一并复核。

#### B-H4. `demangleImplResultConvention` 缺 `l`/`g`/`m` ✓ — ✅ 已修（`04dc0b4`）
- **PORT**：`Demangler.swift:1210-1224`（只有 `r/o/d/u/a/k`）
- **UPSTREAM**：`Demangler.cpp:2290`（额外 `l`=@guaranteed_address、`g`=@guaranteed、`m`=@inout）
- 含上述 result 约定的 SIL `I…` impl 函数类型（read/modify coroutine、borrow 返回）会失败。
- **修复**：✅ demangle 补 `l/g/m` + remangler result 反向映射（`@guaranteed_address/@guaranteed/@inout`），已合并（`04dc0b4`）。

#### B-H5. TypeDecoder differentiability 解码恒为 `nonDifferentiable`
- **PORT**：`TypeDecoder+Types.swift:741-754`（按 `1/2/3/4` 映射）；调用点 `TypeDecoder.swift:379`
- **UPSTREAM**：`TypeDecoder.h:1006-1028`（把 child index 当 char 值 `'f'/'r'/'d'/'l'` switch）
- demangler 存 char 值（`'d'=100/'l'=108/'f'=102/'r'=114`），TypeDecoder 按 1/2/3/4 读 → 全落 default。
  经 TypeDecoder 的 `@differentiable` 函数类型全部丢失可微性（NodePrinter/Remangler 路径正确）。
- **修复**：`init(from:)` 改按 char 值映射，与 `Differentiability`（char-based）对齐。

#### B-H6.（关联 B-H1）补 `PreambleAttachedMacroExpansion` node kind
- **PORT**：缺失（node kind + demangle `q` + remangle `fMq` + print introducer `"preamble"` 全缺）
- **UPSTREAM**：`DemangleNodes.def:211`；`NodePrinter.cpp:1591-1598` 区域
- experimental，本身 Low，但与 macro 批同源，建议一起补全。

### 🟡 Medium

| 项 | 位置 | 问题 |
|---|---|---|
| B-M1 `popAnyProtocolConformance` 漏 opaque | `Demangler.swift:529-540` | 缺 `.dependentProtocolConformanceOpaque`（**勿动** `popDependentProtocolConformance`，那个与上游一致） |
| B-M2 `displayLocalNameContexts` flag 缺失 | `DemangleOptions.swift` | 上游公共 flag（默认 true），NodePrinter 消费于 `NodePrinter.cpp:1693/3576/3639`，门控 local context 显示 |
| B-M3 `showClosureSignature` 定义未接线 | `NodePrinter.swift:245/304` | 闭包签名实际挂在 `showFunctionArgumentTypes`，该 flag 永远无效（上游 `shouldShowEntityType` `NodePrinter.cpp:1410`） |
| B-M4 `DependentProtocolConformanceOpaque` 文案 | `NodePrinter.swift:1058` | `"dependent result conformance"` 应为 `"opaque result conformance"` |
| B-M5 `uniqueExtendedExistential…` 复制粘贴 | `NodePrinter.swift:513-515` | unique 引用错打成 `"non-unique existential shape…"` |
| B-M6 `ProtocolListWithAnyObject` 前缀门控 | `NodePrinter.swift:996-999` | 只判 `qualifyEntities`，上游还需 `displayStdlibModule`（`NodePrinter.cpp:2740`） |

### 🟢 Low

- **B-L1 `ValueWitnessKind` rawValue 互换** ✓：`ValueWitnessKind.swift:7-8`（`destroyArray=5`/`destroyBuffer=6`），
  上游 `ValueWitnessMangling.def` 为 `DestroyBuffer=5`/`DestroyArray=6`。`code` 字符映射正确、内部
  round-trip 自洽，仅外部把 `.index` 当 canonical 编号比对时有影响。
- **B-L2 `demangleDependentConformanceIndex` 缺 `index<=0` 拒绝**：`Demangler.swift:595-601`（上游 `Demangler.cpp:2062`）。
- **B-L3 `builtinBorrow`('BW')（逆向确认 Apple `demangleBuiltinType` 无 `'W'`——是 port 多余的自创节点，非 Apple 扩展）**：`Demangler.swift:965-967` 等。上游无 `'W'` builtin 分支，不撞车，
  6.3.2 不产生，属向前兼容隐患。（`typeMetadataMangledNameRef`/'MR' **必须保留**——见 A8 实证，处理 32,753 个真实 Apple 符号；勿当 stale 删除。）
- **B-L4 `SpecializationPass` 缺 4 个 case**：`SpecializationPass.swift`（上游 `Demangle.h:158-170`）。该 enum
  当前未被引用（demangler 用裸数字 `0...9` 校验），纯前瞻。
- **B-L5 公共便利 API 未提供**：`isAlias/isClass/isEnum/isProtocol/isStruct/isObjCSymbol`、
  `Context.getModuleName/getThunkTarget/isThunkSymbol/hasSwiftCallingConvention` 等，视 RE 工具需求。
- **B-L6 无 OldDemangler / OldRemangler**：已知设计取舍（`_T` 无 `0` 旧 mangling 的 remangle 未实现；
  `_Tt` 经 `demangleObjCTypeName` 处理）。非 6.3.2 增量。

---

## Node Kind 层结论

- port 的 `Node.Kind` 现已与上游 `DemangleNodes.def` 完全对齐（`PreambleAttachedMacroExpansion` 已于 `ae500e2` 补齐，见 B-H6）。
- `weak`/`unowned`/`unmanaged` 来自上游 `REF_STORAGE` 宏展开（`DemangleNodes.def:286-287`），保留正确。
- `typeMetadataMangledNameRef`('MR')、小写 `Md`：开源 `lib/Demangling` 无，但 Apple 6.3.2 工具链有（系统 `swift-demangle` 解析为真实 node kind，port 已对齐）；`builtinBorrow`('BW') 同类，待真实样本实证。见 A8 / B-L3。

## 已确认无差异（覆盖良好）

Pack/SILPackDirect/Indirect/PackExpansion、`Integer`、Inverse requirement、`Isolated`/`Sending`、
`BuiltinFixedArray`、`ConstrainedExistential`、`borrow`/`mutate` accessor、`RepresentationChanged`（仅解析与
remangle；它的打印一直与上游不同，2026-10-27 才修正，见文末「打印文本对齐」）、
`ConstValue`、`CoroFunctionPointer`、`DefaultOverride`、`DependentGenericParamValueMarker`、
StandardTypes 替换表（含 `TaskExecutor`/`UnownedJob`/`MainActor`/`CancellationError` 等）、
`SymbolicReferenceKind`、`Directness`（**2026-12-05 订正**：控制字符 `0x0A` 的 directness 一直与上游
相反，当年的核对漏了，见文末「代码库体检」）、`FunctionSigSpecializationParamKind`（含 bitmask）、
`ManglingFlavor`、`ManglingError`、function-type flags 打印、sugar、generic signature `each`/`let`/`where`。

---

## 建议修复路线

1. **Part B 是更安全的切入点**——group-a 从未触碰，与被否决的改动无关。先做 macro 批
   （B-H1/B-H2/B-H3/B-H6）→ B-H4（impl result 约定）→ B-H5（TypeDecoder 可微性）。
2. **Part B Medium**：B-M4/B-M5（文案，秒修）→ B-M1（opaque）→ B-M2/B-M3/B-M6（选项语义）。
3. **Part A 谨慎、逐项重做（不要 cherry-pick group-a）**：每项先确认「上游对、还是当前 main 行为可接受」，
   再设计不破坏现有测试的实现；改 A1 时务必同步其下游消费方（NodePrinter/TypeDecoder）。
4. **Low**：按需。
5. **测试守护**：任何改动前后跑全套 `swift test`，确保通过数不下降——group-a 正是因破坏既有功能而被移除。

---

## 审计范围补正：工具函数层也有对齐缺口（2026-08-16）

本文件 2026-06-20 的审计沿 `Node.Kind` 表和 `Demangler` / `NodePrinter` / `TypeDecoder`
的结构逐项对照，**没有覆盖 `Utils/` 下的工具函数**。2026-08-16 发现 `Punycode.swift` 的
解码路径与上游有三处偏离，全部属于「本库接受上游拒绝的输入」——比 Node Kind 缺口更难
察觉，因为它不体现为打印差异，而体现为**接受集差异**：两边都能解出的符号输出逐字节相同，
差异只在「该不该拒绝」上。

成因是移植时的**层合并**：上游把解码分成 `decodePunycode`（产出 code point）和
`encodeToUTF8`（校验并编码）两层，本库合并成一个返回 `String` 的函数，**两层各自的守卫
都在合并中丢失**：

| 上游守卫 | 所在层 | 本库状态（修复前） |
|---|---|---|
| 分隔符前 `c > 0x7f` → 拒绝 | `decodePunycode` | 缺 |
| `digit_index` 仅收 `a`-`z` / `A`-`J`，其余 -1 → 拒绝 | `decodePunycode` | 缺上界 |
| `isValidUnicodeScalar(S)` → 拒绝 | `encodeToUTF8` | 缺（改用 `.` 顶替） |

均已修复，详见
[`Evolutions/0013`](../Evolutions/0013-punycode-upstream-parity-and-review-round-four-fixes.md)。

**对后续审计的两条指引**：

1. **审计范围要含 `Utils/`**：`Punycode.swift`、`Extensions.swift`、`Common` 常量都有上游
   对应物，本文件此前一处都没对过。
2. **对齐检查要看接受集，不只看输出**：`main` 与工具链在这 2582 个符号上输出没有任何差
   异——因为工具链**根本不输出**，它拒绝。只比对「双方都成功时的输出」的审计方法对这
   一整类缺口结构性失明；需要的是差分 fuzz（构造语料 → 比对 accept/reject 两侧）。

---

## 6.3.2 → 6.4.0 增量（2026-09-16，evolution 0015）

依据 `git diff swift-6.3.2-RELEASE swift-6.4.0-RELEASE -- include/swift/Demangling lib/Demangling
docs/ABI/Mangling.rst` 的**内容比对**（不是 commit 列表——`git log 6.3.2..6.4.0` 会把 main 上的
cherry-pick 源也列进来）。每一项都用 Xcode 27.0 的 `swift-demangle` 逐条确认过期望值。

| 上游改动 | 状态 | 本仓库落点 |
|---|---|---|
| `DemangleNodes.def` 新增 `BuiltinBorrow` | ✅ 早已有（B-L3 关闭，见下） | `Demangler.swift` `case "W"`、`NodePrinter`、`Remangler`、`TypeDecoder`（本批补 `createBuiltinBorrowType`） |
| `DemangleNodes.def` 新增 `ImplNonisolatedNonsendingIsolation` | ✅ 本批 | `Node.Kind` 新 case、`NodeFactory` 单例、`Demangler` 在 `A` 之后 `N`、`NodePrinter` `@caller_isolated`、`Remangler` `N`、`TypeDecoder` `withNonisolatedNonsendingIsolation()` |
| `Read2Accessor` → `YieldingBorrowAccessor`、`Modify2Accessor` → `YieldingMutateAccessor`（SE-0474；字符 `y` / `x` 不变） | ✅ 本批 | `Node.Kind` 改名，旧名保留为 deprecated 静态别名，`init(from:)` 接受旧 rawValue；打印 `yielding_borrow` / `yielding_mutate` |
| `FunctionSigSpecializationParamKind::EscapingClosureProp = 12`，ARG-SPEC-KIND `E` | ✅ 本批 | enum case + 描述 "Escaping Closure Propagated"；demangler / printer 与 `closureProp` 同分支；remangler 写 `E` |
| `demangleGenericRequirement` 新 case `j`（Inverse, Assoc）/ `J`（Inverse, CompoundAssoc） | ✅ 本批 | 同。`Rj` / `RJ` 在 6.3.2 的 Mangling.rst 里就已文档化（1079–1080 行），是 demangler 补实现 |
| `popAssociatedConformanceWitnessAccessorSubject`：`Tn` / `TN` 的 subject 可以是泛型参数（`type type protocol 'Tn'`） | ✅ 本批 | 同名方法 + `Node.isGenericParamType`（与 `isProtocol` 同款有界循环） |
| `Remangler::mangleAttachedMacro`：attached macro 3 或 4 个子节点，discriminator 永远最后且在操作符之后（4542ea9904f） | ✅ 本批 | `mangleAttachedMacroExpansion` 改为可变子节点。3 子节点形状是「peer 展开自身作为另一次展开的 context」；Apple 6.4 的 printer 对它会崩溃，本仓库 printer 用 `.at()` 安全索引不崩，但输出不可信，只固化 remangle 往返 |
| `TypeDecoder.h`：`ImplFunctionIsolation` 三值枚举替换 erased 位，删 `hasErasedIsolation()` | ✅ 本批（保留兼容面） | `ImplFunctionTypeFlags` 内部改存 `ImplFunctionIsolation`；`hasErasedIsolation()`、Bool 版 init 保留，新增 `getIsolation()` / `hasNonisolatedNonsendingIsolation()` / `withNonisolatedNonsendingIsolation()` / isolation 版 init |
| `TypeDecoder.h`：`Builder.createBuiltinBorrowType` | ✅ 本批 | `TypeBuilder.createBuiltinBorrowType(referent:)` 协议要求，**无默认实现**（下游 MachOSwiftSection 要求：不要返回假 metadata 的静默默认） |
| `TypeDecoder.h`：值泛型加固——`allowValue`、`decodeMangledGenericArgument`、`isConcreteIntegerValue` + `Builder.isValueGenericParameter`，拒绝把整数绑到非值泛型参数（`Optional<99>`） | ⏸ **推迟**（C-1） | 见下 |
| `DemangleInitRAII` 保存 / 恢复 `Words[MaxNumWords]`（嵌套 demangle 的 use-after-free，e3ae0756a1c） | ➖ 不适用 | 本仓库的 `symbolicReferenceResolver` 是纯闭包，拿不到 Demangler；`Demangler` 是每次调用新建的 `~Escapable` 结构体，新 mangling 路径上没有同实例嵌套。唯一的同实例「入口再入」在 `_T` 旧 mangling 里，是另一个 bug（C-2） |
| `OldRemangler` 三处 | ➖ 不适用 | 本仓库无 OldRemangler（B-L6） |
| `Errors.cpp` 改名 `DemanglingErrorHandling.cpp`、删 `Punycode.h` include、`StringSwitch.Cases({...})` | ➖ 纯上游工程 | — |
| 2abf087e71f（checked ObjC async completion handler 的 `TZ`） | ✅ 早已有（kind 与子节点顺序）；打印文字 2026-10-27 才修正 | 该 commit 早于 6.3.2，两个 tag 都是 `CheckedObjCAsyncCompletionHandlerImpl`；本仓库已有对应 kind 与 `TZ` 子节点顺序（0、1、[3]、`TZ`、2）。remangler 函数仍叫 `manglePredefinedObjCAsyncCompletionHandlerImpl`，纯命名遗留。**本行当时只核了 kind 与子节点顺序**：printer 仍打印旧的 `predefined `，上游自该 commit 起打印 `checked `，见文末「打印文本对齐」 |

### B-L3 关闭：`builtinBorrow`（`BW`）从「port 自创」变成上游节点

2026-06-21 逆向 Apple 6.3.2 `swift-demangle` 时 `demangleBuiltinType` 无 `'W'`，本项被记为 port 多余项。
上游 bc166d5a8c8 在 6.4.0 加入了完全相同的形状（pop 一个 Type 作 referent，`createType` 包裹），
Apple 6.4 的 dump 为 `Global → BuiltinBorrow → Type → Structure(Swift.Int)`，与本仓库一致；
`$sSiBW` 在 Apple 6.4 打印 `Builtin.Borrow<Swift.Int>`，在 Apple 6.3.3 原样返回。
下游实测：swift-section 0.19.0（依赖本库 0.6.3）dump macOS 27.0 cache 的 libswiftCore，`Swift.Ref` 打出
`let builtin: Builtin.Borrow<A>`。

### Mangling.rst 的一处上游文档自相矛盾（勿「修正」本仓库）

6.4.0 的 Mangling.rst 把 ACCESSOR `'y'` 注释改为 `'yielding borrow' (formerly read)`、`'z'` 改为
`'yielding modify' (formerly mutate)`，但 `DemangleNodes.def` / `Demangler.cpp` 实际改名的是 `'y'`
（Read2 → YieldingBorrow）与 `'x'`（Modify2 → YieldingMutate）；`'z'` 仍是 `MutateAccessor`、打印
`mutate`，`'b'` 仍是 `BorrowAccessor`。以代码与 Apple 工具链输出为准。

### 新登记

- **C-1 TypeDecoder 值泛型加固（推迟）**：上游 `TypeDecoder.h` 在 `decodeMangledType` 加 `allowValue`
  （根层默认允许、递归默认拒绝），`Integer` / `NegativeInteger` 出现在「必须是类型」的位置时报错
  `integer value where a type is required`；泛型实参位置改走 `decodeMangledGenericArgument`；
  `BoundGeneric*` 分支用 `isConcreteIntegerValue` + `Builder.isValueGenericParameter(typeDecl, i)` 拒绝
  `Optional<99>`。动机是 runtime 把整数当 metadata 指针解引用崩溃。它改变本库 `TypeDecoder` 的接受集，
  与 6.4 新 kind 无关，单独审。需要新增 `TypeBuilder.isValueGenericParameter(typeDecl:index:) -> Bool?`
  （可给返回 `nil` 的默认实现——下游已确认可接受）。
- **C-2 `_T` 旧 mangling 的 `XB` 分支再入 package 入口（Low）**：`Demangler.swift` 的 Swift 3 SILBox-with-layout
  分支（`case "X"` → `"B"`）对每个 field / generic arg 调用的是会 `reset()` 整个扫描器与栈的 package 入口
  `demangleType()`，而不是 `demangleSwift3Type()`，是移植笔误（上游 `OldDemangler` 调用的是它自己的
  `demangleType`）。`_T` 前缀已基本绝迹（CLAUDE.md 记录决定不移植 `OldDemangler` 的 `MaxDepth`），
  不在 0015 批次内修。

### 验收：语料 oracle（2026-09-16，Xcode 27.0 的 `libswiftDemangle.dylib`，`DEVELOPER_DIR` 指向它）

| 语料 | 符号总数 | Passed | Known issues（`Md`/`MD`） | Demangle 失败 | NodeTree mismatch | Remangle mismatch |
|---|---|---|---|---|---|---|
| 本机 macOS 26.6 cache（`.current`） | 4,530,817 | 4,530,817 | 32,804 | 0 | 0 | 0 |
| macOS 27.0 cache（`DEMANGLING_DYLD_CACHE=macOS_27_0`，Swift 6.4 编译） | 5,774,625 | 5,774,625 | 43,238 | 0 | 0 | 0 |

同一次运行的全套单测：615 条 / 40 个 suite 全绿（`swift test` 原始退出码 0）。

---

## 打印文本对齐（2026-10-27，全项目 review）

### 盲区：语料 oracle 此前不比打印文字

语料 oracle（`DemanglingTestingSupport/DemanglingTests.swift`）此前每个符号只比两样：节点树 dump
与 remangle 结果。树对了、打印错了，它看不见——上一节 6.4 增量的验收表报告 0 mismatch，同时下面
三处打印差异已随 0.7.x 发布。现在每个符号还比两份打印文字：`.default.union(.synthesizeSugarOnTypes)`
对 `swift_demangle_getDemangledName`，`.simplified` 对 `swift_demangle_getSimplifiedDemangledName`
（工具链 `libswiftDemangle.dylib` 导出的 C API，由 `ToolchainDemangler` 加载）。另加
`UpstreamManglingsTests`：把上游 `manglings.txt`（swift-6.4.0-RELEASE，vendored 在
`Tests/DemanglingTests/Resources/`）512 条逐条打印比对；此前只有其中 286 条以单测形式钉住，
下面第一处差异的符号就在没钉住的那批里。

同批修掉 oracle 自身两处「什么都没比却报通过」的失效：

- `DEVELOPER_DIR` 指向的 Xcode 里没有这个库时，不再静默退回 `/Applications/Xcode.app`。那是
  Xcode 26.6 的库，拒绝全部 6.4 mangling，于是相关符号的树比对被整批跳过。库加载失败时 oracle
  直接失败，不再把每个符号都当作「双方都拒绝」计为通过（三个 parity sweep 同理）。
- `DEMANGLING_DYLD_CACHE` 的值对不上任何语料时报错，不再静默改用本机 cache。

### 已修（2026-10-27）

| 差异 | 来历 | 修法 |
|---|---|---|
| `printSpecializationPrefix`：`representation changed of ` 放在了「不显示泛型特化」分支。`.default` 打出 `function signature specialization <> of`，`.simplified` 反而打出 `representation changed of`；循环里跳过 `RepresentationChanged` 时也不像上游那样占一个参数编号（Arg[2]/[3] 打成 Arg[1]/[2]） | 2ff3767（3 月对齐 Swift 6.3）移植 4c09fa6805b 时放错分支 | 移到显示分支；跳过表去掉 `.representationChanged` |
| `RepresentationChanged` 节点单独打印时只写 `representation changed`，上游写 `representation changed of ` 再打印子节点 | 同一次提交。只有手工构造的树走得到 | `printFirstChild(prefix:)` |
| `TZ`（checked ObjC async completion handler）打印 `predefined `，上游 `checked ` | 2ff3767 改了 kind 名、没改打印文字；6.4 增量审计也只核了 kind 与子节点顺序（上表 2abf087e71f 行） | 改字 |
| closure-prop 的 `Argument Types` 在相邻类型之间写 `, `。上游只在下一个子节点带文本时写，类型节点从不带文本，所以工具链把类型连着打（`[Swift.StringSwift.Int]`） | 最初导入时「修正」了上游的怪癖 | 照抄上游判据。输出难看，但它是工具链的输出（KnownIssues N1 的先例：跟随上游，不抢先） |

回归测试：`AppleAlignmentTests` 末尾「Printed text that diverged while every tree matched」一节
（6 条，期望值是 Xcode 27.2 `swift-demangle` 的输出），以及 `UpstreamManglingsTests` 中
`$e4test4BaseCyxGAA1PA2aEP3fooyyFTWTfr9` 那一行。两个 cache 上 `.default` 的打印差异由此分别减少
865 与 896 处（见下方验收表），说明这几处在真实二进制里确实出现。

### 新 oracle 翻出的差异（2026-10-27 已处理）

上面四处修完后，带打印比对的 oracle 又翻出四类差异（P-1 至 P-4），根因都对读上游源码确认过。
维护者决定修 P-1 至 P-3、P-4 不修。修完这三类后再跑，又剩两类很小的差异（R-1、R-2），与 P 类
同属「打印与工具链不一致」，按同类问题一并修掉。

| 编号 | 差异 | 规模 | 根因 | 处理 |
|---|---|---|---|---|
| P-1 | 嵌套名：函数签名特化参数里嵌的符号名（`Constant Propagated Function / Global`、整数 / 浮点常量、`FunctionSignatureSpecializationParamPayload`）。工具链不加类型语法糖，也不受调用方选项影响（`Swift.Optional<X>`、`Swift.Dictionary<A, B>`）；本仓库按调用方选项打印（`X?`、`[A : B]`） | 前四处修完后 `.default` 剩余的 608 / 601 处 | 上游对嵌套名调用不带选项的 `demangleSymbolAsString(text)`，即默认 `DemangleOptions()` | 已修：嵌套名用 `nestedNameOptions`（`.default` 加上调用方的 `.useModuleSelectors`；上游没有这个选项，保留它是为了不让同一行里一半名字带 selector、一半不带）。横向排查补上同类的 attached macro 名：上游用 `nodeToString(Node->getChild(2))`，同样不带选项；demangle 出来的树里宏名总是裸标识符，只有手工构造的树看得出差别 |
| P-2 | `.simplified` 下的 thunk：工具链打印最后一个子节点，本仓库打印倒数第二个，两边的函数类型对不上 | `.simplified` 差异的主要形态 | 上游 `ShortenThunk` 分支 `print(Node->getChild(Node->getNumChildren() - 1))`；本仓库最初导入时写成 `children.count - 2` | 已修 |
| P-3 | `.simplified` 预设与上游 `SimplifiedUIDemangleOptions()` 不一致：缺 `displayLocalNameContexts`、`displayDebuggerGeneratedModule`、`displayStdlibModule`、`displayObjCModule`、`showClosureSignature`，以及本仓库自有的 `showModuleInDependentMemberType`（缺了它，dependent member type 里的上下文被省掉：`A.Text.Effect.Base.Timing` 打成 `A.Base.Timing`） | 与 P-2 计在同一个数里 | 上游从 `DemangleOptions()` 出发、只改列出的项；本仓库只收了显式设为 `true` 的项 | 已修：`.simplified` 改为从 `.default` 出发、逐项照抄上游的改动。**下游可见**：`.simplified` 的输出从此带局部名的 `#1 in …`、dependent member type 的完整上下文 |
| P-4 | `manglings.txt` 里 8 条 Swift 3 旧 mangling（`_T` 前缀、非 `_T0`）：7 条函数签名特化的参数打成空名，1 条超长泛型签名解析失败 | 8 / 512 | `demangleSwift3*` 路径 | 不修，见 `KnownIssues.md` N24；测试里以 `withKnownIssue` 标记 |
| R-1 | `.simplified` 下 back deployment fallback 丢了前缀 `back deployment fallback for ` | 22 / 4 处 | 上游只让 `BackDeploymentThunk` 受 `ShortenThunk` 控制，`BackDeploymentFallback` 总是打印；本仓库最初导入时两者都受控 | 已修 |
| R-2 | 值泛型参数的 `let` 标记：工具链打印 `<let A, B>`，本仓库打印 `<A, B>` | macOS 27.0 cache 2 处 | 上游从 value marker 的 `.type` 包装（只有一个子节点）读第二个子节点作值类型，是越界读，发布版工具链把它打印成空，于是只剩 `let A`；本仓库用安全下标，读不到值类型就整个跳过了这个 marker，连 `let` 也没打 | 已修：照工具链的实际输出打印 `let`，值类型照上游读法取（实际总是取不到），不另造上游没有的 `: Swift.Int` |

回归测试：`AppleAlignmentTests` 末尾「Differences the printed-text oracle found in real binaries」
一节（P 类与 R 类共 7 条），以及 `UpstreamManglingsTests` 里 P-4 的 8 条已知问题。

### 验收：语料 oracle（2026-10-27，Xcode 27.2 的 `libswiftDemangle.dylib`）

| 语料 | 阶段 | 符号总数 | 工具链接受 | NodeTree / Remangle mismatch | 打印 mismatch `.default` | 打印 mismatch `.simplified` |
|---|---|---|---|---|---|---|
| 本机 macOS 26.6 cache | 本轮开始时 | 4,530,817 | 4,528,955 | 0 / 0 | 1,473 | 14,351 |
| | 修完前四处 | | | 0 / 0 | 608 | 14,319 |
| | 修完 P-1 至 P-3 | | | 0 / 0 | 0 | 22（R-1） |
| | 修完 R-1、R-2 | | | 0 / 0 | **0** | **0** |
| macOS 27.0 cache | 本轮开始时 | 5,774,625 | 5,772,690 | 0 / 0 | 1,497 | 30,191 |
| | 修完前四处 | | | 0 / 0 | 601 | 30,142 |
| | 修完 P-1 至 P-3 | | | 0 / 0 | 2（R-2） | 4（R-1） |
| | 修完 R-1、R-2 | | | 0 / 0 | **0** | **0** |

`UpstreamManglingsTests`：本轮开始时 503 / 512 通过，现在 504 / 512 通过、剩下 8 条（P-4）以已知问题
标记。同一次运行的全套单测：645 条 / 45 个 suite 通过、8 个已知问题（`swift test` 原始退出码 0）；
用 Xcode 26.6 的默认工具链也能完整编译。带打印比对后，本机 cache 上整个 oracle 用时约 9 分钟，
macOS 27.0 cache 约 12 分钟。

## 代码库体检（2026-12-05）

首次代码库体检（报告在 [Reviews/CodebaseAudits/](Reviews/CodebaseAudits/README.md)）逐行对照上游
`swift-6.4.0-RELEASE` 读了 Demangle 与 Printer 模块，找到下面几处偏离。**语料 oracle 一处也看不见**：
真实符号都是良构的，真实的 unmangled suffix 都是 ASCII，真实的 resolver 也不在嵌套泛型下交回 type
symbolic reference。所以每条都以上游源码为准写成回归测试（`UpstreamGuardParityTests`），能用工具链 C 接口
表达的输入同时对照 Xcode 27.2 的 `libswiftDemangle.dylib`。

| 偏离 | 例子 | 上游 | 来历 | 修法 |
|---|---|---|---|---|
| type mangling 只取栈顶、不要求「恰好剩一个节点」；栈空时造一个 `.suffix`（整串）而不报错 | `demangleAsNode("SiSS", isType: true)` 得到 `Swift.String`；`""` 不抛错 | `Demangler::demangleType`：`if (popNode()) return nullptr;` | `6036eaa`；suffix 那一行 `ec3769a` 重写过 | 照上游：取一个、栈须为空 |
| `K` / `k` key path thunk 允许零个类型 | `$s4main3fooyyFTK` | 第一个 pop 出的必须是 `Type` | `6036eaa` | `require` 第一个类型 |
| `Tf` 的 constant-propagated key path / struct 缺类型时跳过 | `$s3fooTf3npSi3_n` | `addChild` 遇到 null 即失败 | `2ff3767`（对齐 6.3） | 两处都 `require` |
| 新格式的自然数按 64 位读，接受到 `UInt64.max` | `$s4main3fooyyFTv3000000000_` | `demangleNatural` 是 32 位 `int`，溢出即失败；`demangleIndex` 返回 `num + 1`，`INT_MAX` 也被拒 | `6036eaa` | 上限放在新格式的 `demangleNatural` / `demangleIndex` 上；Swift 3 路径与上游的 `OldDemangler` 一样仍按 64 位读，所以共用的 `conditionalInt` 不动 |
| type symbolic reference 挂上**全部**泛型实参表，内层类型已用掉的实参被重复挂到外层 | resolver 交回 type symbolic reference 时，`"\u{1}5InnerVySS_SiG"` 的外层实参成了 `[String, Int]` | 只取 `TypeListIdx` 起的表；`TypeListIdx >= size` 时失败 | `6036eaa` | `array[index...]`，并补上越界守卫 |
| 控制字符 `0x0A`（unique extended existential type shape）的 directness 写成 `.indirect` | 交给 resolver 的 directness 错了 | `Direct` | `6036eaa` | 改为 `.direct`。MachOSwiftSection 处理这个 kind 时不看 directness，所以下游没有踩到 |
| unmangled suffix 的引号转义：按 Unicode 标量走，非 ASCII 原样写出，控制字符写成 `\xOptional("1")` | `$sSiN.é` 打印 `"é"`，`$sSiN.\u{01}` 打印 `"\xOptional("1")"` | `QuotedString` 按 UTF-8 字节走，`< 0x20` 与 `>= 0x7F` 都写 `\xHH` | `6036eaa` | 照上游按字节转义 |

另有一处与上游形状不同、但输出一致的：`popTopLevelChildren` 每个 partial-apply forwarder 递归一层，
上游是循环。它是栈安全问题（几十万个 `TA` 即崩），记在 [StackSafety.md 第九节](StackSafety.md)；改成循环后，
`UpstreamGuardParityTests.partialApplyForwardersNestAsTheToolchainNestsThem` 确认树形仍与工具链逐字节一致。

**补漏时看到、本轮没动的一处**：Swift 3 路径的 `silBoxTypeWithLayout`（`B` 分支）读字段类型时调的是新格式的
`demangleType()`。那个函数会重置整个 demangler、从头重新解析，上游 `OldDemangler` 这里调的是它自己的
Swift 3 版 `demangleType`。结果只是这类符号解析失败，不会崩溃。它属于 Swift 3 旧格式路径，维护者决定
不修，已并入 `KnownIssues.md` N24。
