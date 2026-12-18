# 0021 - 打印选项：写出特化的泛型实参与 one-time init 所属的上下文

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-19
- **最后更新**: 2026-12-19
- **关联提案**: 下游 swift-disassembler 提案 `swift-function-names`（函数的显示名建在本提案的两个选项之上）
- **实现分支 / PR**: `feature/function-name-print-options`（快进合入 `next`）

## 摘要

反汇编工具按函数名区分函数，用的是接近 `.simplified` 的写法。这种写法丢掉了两样能把函数分开的东西：泛型特化只写 `specialized`，不说特化给了哪些类型；one-time init（`…WZ` / `…Wz`）只写变量名，不说是哪个类型的变量。macOS 27.2 的 SwiftUICore 里，952 个函数都叫 `specialized closure #1 in closure #1 in AttributeGraph.Attribute.init<A>(_:)`，310 个 one-time init 因为都叫 `one-time initialization function for defaultValue` 之类而重名。上游 demangler 只有两个极端：`.displayGenericSpecializations` 打开时写 `generic specialization <…> of`、`function signature specialization <Arg[0] = Dead> of` 这样的长前缀，关掉就只剩 `specialized`；one-time init 在任何选项下都不写上下文，工具链的 `swift-demangle` 也一样。本提案加两个默认关闭的选项补上这两样。

## 方案

新增两个选项，都不进任何预设，关闭时输出逐字节不变（`1 << 27` 已被 `useExistentialAny` 占用，依次取 `1 << 28`、`1 << 29`）：

- **`displayGenericSpecializationArguments`（`1 << 28`）**：在 `.displayGenericSpecializations` 关闭、特化只写 `specialized` 的地方，接着写出泛型实参：`specialized <SwiftUI.Gradient.Stop> Swift.Array<A>.hash(into:)`、`specialized <Int, Any> _NativeDictionary._insert(at:key:value:)`。
  - 只写每个特化参数的类型，不写长格式里跟在类型后面的 conformance。
  - 嵌在别的名字里的特化同样写，最常见的是 partial apply 转发的那个：`partial apply for specialized <StaticLayoutComputer<GeometryReaderLayout>> closure #1 in …`。
  - 函数签名特化（function signature specialization）没有泛型实参，仍只写 `specialized`；它与泛型特化叠在一起时（`…Tg5Tf4…`），`specialized` 照旧只写一次，后面跟泛型特化的实参。
  - 部分特化（partial specialization）唯一的参数是一个泛型签名，不是实参，也只写 `specialized`。
  - 与 `.displayGenericSpecializations` 同开时不起作用，长格式优先。
- **`qualifyGlobalVariableOnceDeclarations`（`1 << 29`）**：one-time initialization function / token 写出变量所属的上下文：`one-time initialization function for SwiftUI.DynamicStackOrientation.defaultValue`。
  - 上下文的写法与别处的上下文一样受 `qualifyEntities`、`displayModuleNames`、`displayStdlibModule`、`displayExtensionContexts`、`useModuleSelectors` 等选项管：`.simplified` 下是 `DynamicStackOrientation.defaultValue`，模块被隐藏的全局变量仍是 `a`，开模块选择器时是 `main::a`。
  - 私有变量的判别符照 `showPrivateDiscriminators` 写在变量名上：`SwiftUI.HitTestingCacheFeature.(userDefaultsValue in _F6D1…)`。
  - 一个 pattern binding 声明的几个变量各自带上下文：`(main.a, main.b)`。
  - 上下文与变量之间的分隔符与 `printEntity` 写成员时相同：模块后面是 `.`（开模块选择器时 `::`），类型后面的 `.` 放在类型引用作用域之外，富目标照常拿到上下文里类型的作用域。

不做：嵌套名（特化参数里嵌的符号名、宏名）用的 `nestedNameOptions` 不透传这两个选项。嵌套名按 `.default` 打印，特化本来就是长格式；一个嵌套名也不会是 one-time init。

**测试**：`FunctionNamePrintOptionTests`。每个用例同时钉住不开选项时的写法，并走 `Node` 与 store 两条打印路径：

- 一个、两个泛型实参，实参的模块跟随模块选项，函数签名特化叠在泛型特化上，预特化（pre-specialization）；
- partial apply 里的特化；只有函数签名特化时不变；与长格式同开时不变；
- one-time init 函数的八种形状（类型的静态变量、`.simplified`、私有变量、扩展里的变量、全局变量、模块被隐藏的全局变量、多个变量、模块选择器）；one-time init token；
- 两个选项不在任何预设里、各占一个未被占用的位，以及不开选项时预设的输出与工具链相同。

## 决策日志

| 日期 | 决定 | 理由 |
|------|------|------|
| 2026-12-19 | Created，直接进入 In Progress | 下游 swift-disassembler 的 `swift-function-names` 提案已经用户批准，本提案是它的第一步，两个选项的方案在那份提案里定下 |
| 2026-12-19 | 两个选项都不进任何预设 | 预设的输出要与官方 demangler 逐字节对齐（corpus oracle），上游没有这两个选项 |
| 2026-12-19 | raw value 取 `1 << 28`、`1 << 29` | 下游提案写的 `1 << 27` 已被 `useExistentialAny` 占用；取接下来空着的两位 |
| 2026-12-19 | 特化实参只写类型，不写 conformance；部分特化不写 | 下游要的是能把同一函数的不同特化分开的最短写法；部分特化的参数是签名而不是实参 |
| 2026-12-19 | one-time init 的多个变量各自带上下文，而不是 `Context.(a, b)` | 每一项都是能独立读懂的限定名，与源码里引用这些变量的写法一致 |
| 2026-12-19 | `nestedNameOptions` 不透传两个选项 | 嵌套名按 `.default` 打印，前一个选项在那里不起作用；嵌套名不会是 one-time init |
| 2026-12-19 | 验证 | 在 JHs-Mac-Studio-Ultra 上以 Xcode 27.3 的 `libswiftDemangle.dylib` 为基准：`FunctionNamePrintOptionTests` 在只声明选项、未接行为时 28 处失败，实现后全过；全量 `swift test` 683 个测试 / 50 个套件通过，原始退出码 0，与官方 demangler 逐字节对照的语料测试 5,970,696 个符号零差异，证明选项关闭时输出不变。下游探针按 `swift-function-names` 的写法重跑 macOS 27.2 SwiftUICore 的 84,377 个有名函数：修饰名不同却同名的从 19,788 降到 1,426，其中 one-time init 剩 2 个、`partial apply for specialized` 剩 6 个；952 个 `Attribute.init` 闭包分成 951 个名字 |
| 2026-12-19 | 实现完成，待用户决定发版。配套文档：README 一段与示例、`AGENTS.md` 的 `DemangleOptions` 一条，不另写实现说明；新术语：无 | 与 0017、0020 同样的处理 |
| 2026-12-19 | Implemented，取号 0021，随 0.7.6 发布 | 用户批准发版 |
