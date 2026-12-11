# 代码库体检 2026-12-05

- **分支与提交**: `next` @ `0d5ce10`（工作树干净）
- **范围**: 首次体检。改动集取近 30 天（2026-11-07 至 2026-11-30）的 20 个提交，即 `c5ad610^..HEAD`：7 个源码文件和 4 个测试文件。轮转深审 Demangle、Enums、Store、Utils、Node、Printer，约 16,500 行。全仓做了机械扫描。
- **降级**:
  - 项目没有 `.swiftlint.yml`，没跑 lint。
  - 本机没装 `jscpd` / `pmd cpd`，重复代码全靠人工判断。
  - 复核全程只读：没有构建，也没有运行任何复现。下文的「CONFIRMED」是从代码推导出来的，不是实测结果。
  - 子 agent 预算（8 个）用完后，补漏由主线程完成：对打印器与 Demangler 的调用图做了环检测。这一步没有另外复核。
  - Demangler 的 Swift 3 段（约 3254–4233 行）只扫读了风险模式。
- **对照已裁决清单**（`KnownIssues.md`）: 有 1 条候选与 N2 沾边，但 N2 的理由覆盖不到它的场景，保留为待确认。没有与其他条目重复的候选。被复核驳回的 6 条（REFUTED，以及不够严重的 PLAUSIBLE）不进本报告。

## 总评

库的核心路径（store、线程池、`NodeCache`、`NodeBuilder`）经得起逐行推演，没有找到竞态、悬垂指针或读错子树的路径。问题集中在两处。

第一处是**对构造输入的栈安全**。近一个月新加的 `.useExistentialAny` 打印路径引入了一组绕开深度上限的互递归，并且已经随 0.7.4 发布（#1）。Demangler 里还有一处初始提交就有的线性递归，用默认入口就能触发（#2）。两者都违反「新增递归必须汇聚到有深度检查的入口或改成迭代」这条规则。

第二处是**与上游的细节偏离**：拒绝守卫漏移植（#4）、symbolic reference 的两处（#3、#6）、后缀转义（#5）。真实语料碰不到，语料 oracle 也覆盖不到。

建议先修 #2 和 #1。Remangler 里有约 10 个零调用的私有函数，其中两份是「一份在用、一份已死」的重复表，删掉成本低。

## 严重 bug

### 1. 开启 `.useExistentialAny` 时，existential 打印的互递归绕开了深度上限

- **位置**:
  - `Sources/Demangling/Node/Printer/NodePrinter.swift:1287`：`printExistentialMetatype` 调 `printExistentialConstraint`
  - `:1372`：再调回 `printExistentialMetatype`
  - `:2159` 与 `:1368`：`printConstrainedExistential` 与 `printExistentialConstraint` 互调
  - `:1898`：extended existential shape 也从这里进入同一组递归
- **判定**: CONFIRMED（两条递归边都从代码证明，未运行）
- **失败场景**: 构造 `"$sSi" + "Xp"×N + "D"`，N 取几万到几十万，用 `.default.union(.useExistentialAny)` 打印，结果是无界递归、栈溢出崩溃。关闭这个选项时，同一棵树在第 768 层输出 `<<too complex>>`。`XP` 嵌套同理：把 `manglings.txt:457` 里的 `x1TRts_XP` 重复多次即可。
- **能复现吗**:
  - demangler 能解析出任意深的链：`Demangler.swift:2464` 的 `Xp` 分支只是出栈再入栈，`XP` 不检查 base 的种类。
  - 打印器里只有 `printName` 递增 `printDepth`（`:175`），而这三个函数之间的调用不经过它。
  - 复现测试：在 8MB 线程上打印上面的符号，期望输出 `<<too complex>>` 而不是崩溃。
- **新的还是旧的**: 引入于 `eeff4d8`（2026-11-11，feat(NodePrinter): spell existentials with any on request，提案 0020），属于本轮改动集。已在 `main` 上，随 **0.7.4 发布**。用 `tsort` 对改动前后的打印函数调用图做环检测：改动前不存在绕开 `printName` 的环，改动后只有这一组。
- **值不值得修**: 只有开启这个 opt-in 选项的调用方（生成 interface 文本的下游）遇到构造输入时才会踩到，但它是已发布版本里的崩溃，并且打破了库明文写下的栈安全契约。**建议修**：给这三个函数之间的递归加上深度计数，比如经一个只计深度、不进 `printCache` 的入口；也可以在三个函数入口检查 `printDepth`。
- **以前修过吗**: 这处没有修过。同族问题（递归绕开深度检查）修过两批：remangler 里的 6 个环（记录在 `StackSafety.md`），以及 PR #1 修的打印器栈溢出。这次是新代码没有按「新增递归」做调用图审计。
- **同类实例**: 打印器内没有别的（主线程做了环检测，未复核）。Demangler 侧见 #2。

### 2. `popTopLevelChildren` 每遇到一个 partial-apply forwarder 就递归一层，没有上限

- **位置**: `Sources/Demangling/Main/Demangle/Demangler.swift:106`
- **判定**: CONFIRMED（未运行）
- **失败场景**: `demangleAsNode("$s" + String(repeating: "TA", count: 200_000))` 走的是默认入口，约 400KB 的输入就会栈溢出崩溃。`StackSafeExecutor` 最多保证 8MB 栈，拦不住线性深度。
- **能复现吗**: `TA` 直接返回单例 `NodeFactory.partialApplyForwarder`（`:1761`），不 pop 任何东西，中途没有别处会拒绝这个输入。上游 `Demangler.cpp:790-795` 用的是 while 循环。复现测试：把上面的输入放进 exit test，期望抛错或成功，而不是 SIGSEGV。
- **新的还是旧的**: 初始提交 `6036eaa`（2026-03-19）就有，`main` 上一直存在。
- **值不值得修**: 默认的 demangle 入口吃的是不可信输入，任何调用方都能被一个构造字符串打崩。修法是改成循环，和上游同形。**建议修，优先级最高。**
- **以前修过吗**: 没有记录。它不在 `CLAUDE.md` 的「Still recursive and deliberately so」清单里，`KnownIssues.md` 也没有。`StackSafety.md` 的调用图审计漏了它：它是自递归，不汇聚到任何有深度检查的入口。
- **同类实例**: Demangler 里其余的自递归（`demangleBoundGenericArgs`、`setParentForOpaqueReturnTypeNodesImpl`、`demangleSwift3*`）都在已裁决清单里（主线程环检测，未复核）。

### 3. `demangleBoundGenericArgs` 在 symbolic reference 分支挂上了全部 type list

- **位置**: `Sources/Demangling/Main/Demangle/Demangler.swift:1265`
- **判定**: CONFIRMED
- **失败场景**: resolver 对 `\u{1}` 返回 `.typeSymbolicReference` 时，`demangleAsNode("\u{1}4InnerVySS_SiG", isType: true)` 给外层节点挂上 `[String, Int]`，内层已经消费的实参又被挂了一次。上游只挂 `[String]`，所以树和打印都错了。本库还缺上游的 `TypeListIdx >= size` 守卫。
- **能复现吗**: 上游 `Demangler.cpp:2197` 只取 `i >= TypeListIdx` 的列表，本库的 `array.reversed().flatMap` 没有用 `index`。
- **新的还是旧的**: `6036eaa`，在 `main` 上。
- **值不值得修**: 只影响 resolver 返回 `typeSymbolicReference` 的消费方，而且是静默的错误结果。MachOSwiftSection 的 resolver 返回展开后的 context 树，不受影响。改动约一行，**建议修**。
- **以前修过吗**: 没有记录，`AlignmentGaps.md` 也没登记。

### 4. 漏移植了上游的拒绝守卫，接受工具链会拒绝的畸形输入

- **位置与判定**（同一机制，四处）:
  - a. `Demangler.swift:148-152` `demangleType()`：只 pop 栈顶就返回，不检查栈上是否恰好剩一个节点；栈空时造一个 `.suffix` 节点。`demangleAsNode("SiSS", isType: true)` 返回 `Swift.String`，`demangleAsNode("", isType: true)` 不抛错。上游是 `Demangler.cpp:815-829`。**CONFIRMED**
  - b. `Demangler.swift:1833-1839`：`K`/`k` keypath thunk 允许零个类型。`$s4main3fooyyFTK` 本库会产出节点，上游拒绝（`Demangler.cpp:3075-3077`）。**CONFIRMED**
  - c. `Demangler.swift:2124-2125`：`Tf` 的 `constantPropKeyPath` 缺类型时用 `if let` 跳过，上游直接失败（`Demangler.cpp:3451-3466`）。**CONFIRMED**（需要手工构造输入）
  - d. `Demangler.swift:3209-3251` `conditionalInt`：上游 6.4 的 `demangleNatural` 仍是 32 位 `int`，超过 `INT_MAX` 就失败；本库能接受到 `UInt64.max`。例子：`$s4main3fooyyFTv3000000000_`。**PLAUSIBLE（待确认）**：用 Xcode 27 的 `swift-demangle` 跑一下即可证实。另外 `:308` 的注释「conditionalInt deliberately wraps」在 `05915dd` 之后已经过时。
- **能复现吗**: a、b、c 都能从代码对照上游证明。d 还缺一次工具链实测。
- **新的还是旧的**: a 来自 `6036eaa`，suffix 那一行在 `ec3769a`（2026-08-07）重写过。b、d 来自 `6036eaa`；d 拒绝溢出的那一行是 `05915dd`（2026-08-16）加的。c 来自 `2ff3767`（2026-03-29，对齐 6.3）。四处都在 `main` 上。
- **值不值得修**: 契约是「工具链拒绝的，本库也拒绝」。后果是把畸形或截断的输入（尤其是 `isType: true` 的 metadata 名）当成合法结果返回，而不是报错。真实语料碰不到（oracle 差异为 0）。**建议修 a**，因为 `isType` 是下游常用入口；b、c 顺手修；d 先确认再说。
- **以前修过吗**: 2026-08-09 修过 Demangler 的十处整数环绕，当时的排查特征是「吃解析出的数字的算术」，所以覆盖不到「漏守卫」这一类。这四处都没有记录。
- **同类实例**: 复核还核对了 attached macro 缺 `attachedName` 这一处，结论是与上游一致，不算。

### 5. `quotedString` 的转义规则与上游不同，控制字符会打出 `Optional(…)`

- **位置**: `Sources/Demangling/Node/Printer/NodePrinter.swift:2715-2727`
- **判定**: CONFIRMED
- **失败场景**:
  - `$sSiN.\u{01}` 打印成 `… with unmangled suffix "\xOptional("1")"`，上游是 `"\x01"`。
  - `$sSiN.é` 打印成 `"é"`，上游是 `"\xC3\xA9"`。
- **能复现吗**: `UnicodeScalar(c.value + …)` 用的是可失败的 `init?(_: UInt32)`，结果经 `String(describing:)` 写出了 `Optional`。另外它只写一位十六进制，只转义 `0x7F`，`>= 0x80` 原样写出。上游 `NodePrinter.cpp:88-95` 按 UTF-8 字节把 `< 0x20` 和 `>= 0x7F` 都写成 `\xHH`。
- **新的还是旧的**: `6036eaa`，在 `main` 上。
- **值不值得修**: 真实后缀（`.resume.0`、`.cold.1`）都是 ASCII，语料 oracle 和 `manglings.txt` 都覆盖不到，只有构造的输入会碰到。但打出 `Optional(…)` 是明确的 bug，修法是照抄上游几行。**建议修**。
- **以前修过吗**: 没有。

### 6. symbolic reference `0x0A` 的 directness 与上游相反

- **位置**: `Sources/Demangling/Enums/SymbolicReference.swift:25-26`
- **判定**: CONFIRMED
- **失败场景**: 每个 `\u{A}`（unique extended existential type shape）都把 `.indirect` 交给 resolver。如果 resolver 按 directness 解引用，就会多解一层指针，读错 shape 甚至越界。上游 `Demangler.cpp:958-960` 是 `Direct`。其余控制字符的映射都和上游一致。
- **新的还是旧的**: `6036eaa`，在 `main` 上。
- **值不值得修**: MachOSwiftSection 处理这个 kind 时不看 directness，所以目前没有受影响的调用方；但交给公开 resolver 的数据是错的，修起来只是改一个枚举值。**建议修**，同时订正 `AlignmentGaps.md` 里「`Directness` 已确认无差异」的说法。
- **以前修过吗**: 没有。`AlignmentGaps.md` 记为已核对，说明核对时漏了。

### 7.（待确认）`executeAsync` 提交时不带溢出额度，可能与阻塞等待形成死锁

- **位置**: `Sources/Demangling/Utils/StackSafeExecutor.swift:125`，配合 `:704-708`
- **判定**: PLAUSIBLE
- **失败场景**: 同一 QoS 类里，稳态数量的池 worker 都在 `withLargeStack { 用信号量同步等某个 Task }` 里。被等的那个 Task 在协作线程上 `await node.print()`，栈不够，需要换到大栈线程。`trySubmit(allowingOverflow: false)` 因为 worker 数已达稳态上限而不建新 worker，这个打印任务只能排在被阻塞的 worker 后面，形成永久死锁。
- **能复现吗**: 机制真实存在，还缺实测：在一条小栈线程上并发 `max(2, 核数)` 个 `withLargeStack { semaphore 等 Task { await node.print(...) } }`，看会不会挂住。
- **新的还是旧的**: `7718889`（2026-07-29），在 `main` 上。
- **值不值得修**: 前提是「在同步代码里阻塞等 async」这种反模式，少见，但后果是卡死。KnownIssues N2 的理由是「挂起的任务不占线程」，这里的等待环来自用户自己的阻塞，那个理由覆盖不到。**待确认**：先写复现，变红再决定是修，还是在文档里把它列为调用方契约。
- **以前修过吗**: N2（2026-08-02 裁决，2026-10-27 对 task executor 的池重新裁决）讨论的是 `executeAsync` 自身不会造成等待环，没有讨论与用户阻塞等待组合的情形。

## 规则

### 新增违规（本轮改动集）

| 规则 | 位置 | 说明 |
|------|------|------|
| 项目 `CLAUDE.md`：「Adding a new recursion: it must either converge on a depth-checked entry point or be iterative」 | `NodePrinter.swift:1287`、`:1372`、`:1368`、`:2159` | 即严重 bug #1 |

机械检查式在改动集的新增行里（库代码）零命中。

### 存量计数

首次体检，没有上轮数据。检查式见账本。

| 规则 | 模块 | 本轮 | 上轮 | 变化 |
|------|------|------|------|------|
| 单字母泛型参数 | Demangle | 1 | — | — |
| 1–2 字母的局部变量 / 循环变量 | Demangle 68、Remangle 13、TypeDecoder 7、Node 34、Printer 21、Utils 17、Tests 1 | 161 | — | — |
| `lhs` / `rhs` 参数名（行数） | Remangle 17、Node 23、Store 2、TestingSupport 3 | 45 | — | — |
| `print(` 当日志 | TestingSupport 15、RetainCountVerification 10、Tests 20（库本体 0） | 45 | — | — |
| `@unchecked Sendable` | Store 5、Utils 1、TestingSupport 3、Tests 30 | 39 | — | — |
| 手写锁 | Utils 1（`NSCondition`，项目规则点名的例外）、TestingSupport 2、Tests 5 | 8 | — | — |
| 无类型 `throws`（不含 `rethrows`） | Node 1（`Codable` 的 `init(from:)`）、Store 5（`rethrows` 函数的闭包参数）、TestingSupport 14、Tests 249 | 269 | — | — |
| Demangler 经复制式 helper 走 `Node.init`（绕开 `createNode`） | Demangle | 24 | — | — |
| `Int(UInt32.max)` 一类常量写法 | — | 0 | — | — |
| Demangler 里直接调 `Node.create(` | — | 0 | — | — |
| `Demangler` / `Remangler` 保持 `~Copyable` | — | 2（应为 2） | — | — |

计数说明：

- **单字母泛型**：唯一一处是 `Demangler.swift:4226` 的 `reduceThrowable<Result, E: Error>`。2026-10-27 那次泛型改名（`3ae1933`）漏了它。这个函数本身零调用（见死代码 D4），删掉即可归零。
- **复制式 helper 走 `Node.init`**：24 处中只有 `popModule` 里的 `ident.changeKind(.module)`（`:691`）和 Swift 3 路径 `:2924`、`:2932` 有可观察后果。在 `internsLeaves: true, internsSubtrees: false` 下，它们产出的 `.module` 叶子不是规范实例，与「叶子从创建起就规范」的说法不符。因为 `Node.==` 是结构比较，这只影响 `===` 比较和实例共享。
- **规则文本过时**（不是代码违规）：`CLAUDE.md` / `AGENTS.md` 把 `hasChildren` 列为「只在 `DemanglingNode` 扩展上、不得在 `Node` 上加副本」的派生 helper，但它从 `b26ebe4`（2026-08-16）起已经是协议 requirement，`Node+Conversions.swift:90` 是合法的 witness。应把 `hasChildren` 移出这份清单。

## 代码异味与层次

**S1. `printCache` 的正确性靠逐个追加的绕过条件维持**

- **位置**: `NodePrinter.swift:59–76`、`:160–200`
- **问题**: `asPrefixContext`、`dependentMemberTypeDepth`（`a556766`，2026-05-16）、`truncationCount`、`specializationPrefixVisitCount`（`7b86137`，07-29）、`optionsOverrideDepth`（`0a1a9af`，07-30）、`identifierParentKind`（`35d550a`，09-25）是分四次、每次作为修复加上去的。这次的 `useExistentialAny` 又靠「专门绕开 `printName`」来避开缓存，顺带造成了 #1。
- **代价**: 每多一种「输出取决于位置」的状态，就要再加一个计数器。漏掉一处，就会静默回放错误的片段。
- **更简单的形状**: 让所有「位置相关的读」都经一个登记点，片段读过位置状态就不缓存；或者把这些状态折成一个上下文值，放进缓存键。
- **四问**: 能复现（`git log -S` 证实是分四次追加的）；早已存在；KnownIssues #3 是同一机制的反方向缺口，处于暂缓状态；建议在修 #1 时一起评估，不单独立项。

**S2. 「写不写 `any`」的判定写了两遍**

- **位置**: `spellsExistentialWithAnyKeyword`（`NodePrinter.swift:1399-1413`）与 `printProtocolList`（`:1302-1305`）、`printProtocolListWithAnyObject`（`:1324-1328`）里的空列表判断
- **问题**: 两边各自判断 lone `Any` / `AnyObject` 不写关键字，将来可能漂移。
- **更简单的形状**: 打印函数直接调 `spellsExistentialWithAnyKeyword`。
- **四问**: 引入于 `eeff4d8`（2026-11-11）；修改成本低；可以和 #1 同批处理。

**S3. 子节点编辑 API 语义重叠**

- **位置**: `Node.swift:259-268` 的 `changeChild(_:at:)` 与公开层的 `changingChild`
- **问题**: 传非 nil 时等于 `withChild`，传 nil 时等于 `removingChild`，一个操作有两套入口。（`NodeBuilder` 的公开方法只是转发，不算平行实现。）
- **四问**: 引入于 `6036eaa`；改公开 API 会破坏源码兼容，可以考虑把重叠的那组标成 `deprecated`；不急。

**S4. 五个 `…Unsafe` 公开方法与非 Unsafe 版本逐字相同，又没标 deprecated**

- **位置**: `NodeFactory.swift:250-288`
- **问题**: 名字暗示「不加锁」，实际也加锁。注释（`:240-247`）说只为源码兼容保留，仓库内和 MachOSwiftSection 里都没有调用方。
- **更简单的形状**: 改成 `@available(*, deprecated, renamed:)` 转发。
- **四问**: 引入于 `3b5f5f3`（2026-07-31）；成本很低，建议做。

## 重复代码

**D1. 嵌套名打印的同一段代码复制了三份**

- **位置**: `NodePrinter.swift:445`、`:1053`、`:1067`
- **重复了什么**: 都是「`demangleAsNodeTransient(text)` → `print(using: nestedNameOptions)` → 结果为空就写原文」。
- **合并到哪里**: 抽成一个 `writeNestedName(_:)`。行为不变（`:1067` 写空串与不写等效）。
- **四问**: 引入于 `5e6effb`（2026-10-27）；下次改嵌套名规则时要同步改三处；建议合并。

**D2. 两张相同的运算符映射表 `translateOperatorChar`**

- **位置**: `Remangler.swift:271`（实例版）与 `:5577`（静态版）
- **重复了什么**: 16 项完全相同。哈希走实例版，`translateOperator` 和 `SubstitutionEntry.identifierEquals` 走静态版。
- **代价**: 两表一旦漂移，哈希与相等判断就对不上，替换会静默失配，输出的 mangling 变长。
- **合并到哪里**: 删掉实例版，`:165` 改调 `Self.translateOperatorChar`，行为不变。
- **四问**: `6036eaa`；现在两表一致；建议合并。

**D3. 两份标准类型替换表**

- **位置**: `Remangler.swift:5653` 的 `static getStandardTypeSubst`（约 110 行，零调用）与 `:1423` 在用的 `getStandardTypeSubstitution`
- **代价**: 上游新增标准替换时只会改到一份。
- **合并到哪里**: 删掉死的那份。
- **四问**: `6036eaa`；建议删。

**D4. 泛型参数名算法写了两份**

- **位置**: `Demangler.swift:4212` 的文件级 `archetypeName`（零调用）与 `Utils/Extensions.swift:128` 的 `genericParameterName(depth:index:)`
- **四问**: `6036eaa`；删掉死的那份，同时消掉 `reduceThrowable` 所在的那段死代码。

## 死代码

以下全部来自初始提交 `6036eaa`，都在 `main` 上，都不是 `public` / `@_spi`。复核在 `Sources` 与 `Tests`（含 `@testable` 用法）里 `rg` 过，没有发现动态引用。建议整批删除。

| # | 位置 | 内容 |
|---|------|------|
| X1 | `Remangler.swift:6040,6045,6050` | `SubstitutionEntry.empty`、`isEmpty`、`matches(node:treatAsIdentifier:)`。改动集把哈希缓存换成 `HashCacheSlot` 后最后一个调用方消失；`:506` 的 `.empty` 属于 `HashCacheSlot`。 |
| X2 | `Enums/SpecializationPass.swift` | 整个 internal `enum SpecializationPass`（Remangler 里的命中都是 `SpecializationPassID`）。 |
| X3 | `NodePrinter.swift:1707`、`:1725` | `printImplInvocationsSubstitutions`（与在用的 `:1951` 逐字相同，名字多一个 s）、`printImplDifferentiability`（dispatch 走 `printImplDifferentiabilityKind`）。 |
| X4 | `Demangler.swift:2248,4212,4226` | `addFuncSpecParamNumber`、`archetypeName`、`String.UnicodeScalarView.reduceThrowable`（全库唯一的单字母泛型就在这里）。 |
| X5 | `Utils/Extensions.swift:53,123` | `UnicodeScalar.isInRange`、`String.capitalizeFirstLetter()`；`:50` 那条说「extension 是 fileprivate」的注释也已失实。 |
| X6 | `Remangler.swift:458,463,5441,5459,5465,5471,5477,5542` | `Character` 版的 `isWordStart`/`isWordEnd`（实例版与静态版）、`isHexDigit`、`isIdentifierChar`、`isStartOfIdentifier`、`isNonAscii`，以及只被它们调用的 `isAlpha`（在用的是 `UInt8` 重载）。 |
| X7 | `Remangler.swift:395,484` | `substitutionCount`、`clearSubstWordsInIdent()`（`getStandardTypeSubst` 见 D3）。 |

## 建议不修（用户确认后登记进已裁决清单）

| 发现 | 理由 | 重新判断的条件 |
|------|------|---------------|
| `DemanglingNode+Sequence.swift:79` 的 `inorder()` 只访问前两个子节点，第三个及以后的子树被静默跳过（CONFIRMED，`6036eaa`） | 公开 API，但仓库内、MachOSwiftSection、RuntimeViewer 都没有调用方；n 叉树的中序遍历本来就没有定义 | 出现调用方，或要给遍历 API 写文档时：在文档注明它只对二叉节点有意义，或改为「首子树、自身、其余子树」 |

## 下一轮

- **轮转**: Remangle（6,534 行。本轮改动集只审了哈希缓存与 `~Copyable` 改造，死代码与重复是顺带看到的）、TypeDecoder（2,680 行）、TestingSupport（1,039 行）、RetainCountVerification（205 行）。
- **本轮没覆盖到**: Demangler 的 Swift 3 段只扫读过；`Tests/`（13,485 行）从未深审。

## 处理结果（2026-12-05，分支 `fix/codebase-audit-2026-12-05`）

用户决定：#1–#6 全修，#7 先写复现、复现后按「异步跳转也用突发额度」修，`inorder()` 登记为不修，死代码和重复随修复一起清理。每条修复都先写了测试，亲眼看它在修复前失败。

| 发现 | 结果 | 回归测试（修复前 → 修复后） |
|------|------|---------------------------|
| #1 existential 打印绕开深度上限 | 已修：`printExistentialConstraint` 自己检查并递增 `printDepth` | `StackSafetyTests.existentialSpellingsStopAtTheDepthLimit`（两种形状，修复前不出现 `<<too complex>>`） |
| #2 `popTopLevelChildren` 递归 | 已修：改为与上游相同的循环 | `StackSafetyTests.longRunOfPartialApplyForwardersDemanglesWithoutOverflowing`（修复前子进程 SIGBUS）；`UpstreamGuardParityTests.partialApplyForwardersNestAsTheToolchainNestsThem`（树形对照工具链） |
| #3 symbolic reference 挂全部实参表 | 已修 | `UpstreamGuardParityTests.typeSymbolicReferenceTakesOnlyTheArgumentListsItsInnerTypesLeft` |
| #4 漏移植的拒绝守卫（a–d 全部） | 已修；d 用工具链实测确认（`Tv3000000000_`、`Tv2147483647_` 被拒，`Tv2147483646_` 被接受） | `UpstreamGuardParityTests.symbolTheToolchainRejectsIsRejected`（9 个符号，每个同时断言工具链也拒绝）、`typeManglingThatDoesNotLeaveExactlyOneNodeIsRejected`、`largestIndexTheToolchainAcceptsStillDemangles`、`typeManglingEndsAtANul` |
| #5 后缀转义 | 已修：按 UTF-8 字节转义 | `UpstreamGuardParityTests.unmangledSuffixEscapesControlAndNonASCIIBytes`（同时对照工具链） |
| #6 `0x0A` 的 directness | 已修 | `UpstreamGuardParityTests.symbolicReferenceEncodingMatchesUpstream` |
| #7 阻塞等待与 async 跳转死锁 | 已修：`executeAsync` 的跳转改用突发额度 | `StackSafetyTests.blockedWorkersDoNotStrandTheAsyncPrintTheyWaitFor`（修复前子进程卡到 30 秒闹钟被 SIGALRM 杀掉） |
| `inorder()` 只走前两个子节点 | 不修，登记为 `KnownIssues.md` N25 | — |
| 死代码 X1–X7、重复 D1–D4 | 已删除或合并；连带删掉 `demangleType` 修复后不再有调用方的 `materializeWholeInput` | 行为不变，由全量测试与语料 oracle 覆盖 |

**补漏时新发现、决定不修**：Swift 3 路径 `silBoxTypeWithLayout` 读字段类型时调的是新格式的 `demangleType()`（会重置整个 demangler），上游调的是 Swift 3 版。后果只是解析失败、不会崩溃，属于 Swift 3 旧格式路径。用户决定不修，已并入 `KnownIssues.md` N24。

**文档同步**：`KnownIssues.md`（2026-12-05 更新段与 N25）、`AlignmentGaps.md`（「代码库体检」一节，订正 `Directness` 的「已确认无差异」）、`StackSafety.md`（第九节）、`AGENTS.md`（`hasChildren` 的规则文本、`printExistentialConstraint` 的深度计数）。

**全量验证**：修复后的 `swift test` 全量（含语料 oracle）退出码 0，662 个测试通过；9 个已知问题是当时还未修的 #7 复现 1 个，加上 N24 早已登记的 Swift 3 行 8 个。#7 修复后再跑一次全量：退出码 0，662 个测试通过，剩下的 8 个已知问题都是 N24 的。#4d 让 `DefectRegressionTests.printerDiscriminatorIncrementsDoNotTrap` 原来的输入（接近 `UInt64.max` 的编号）不再能解析，测试改为解析 `_` 形式、再用 `Node.Rewriter` 把编号换成 `UInt64.max`。打印器的编号饱和保护现在只有调用方手工构造的树走得到，`NodePrinter.displayDiscriminator` 的注释和日志文案随之更新。

**验证时新发现、本轮没动：大栈线程池丢唤醒**。第一次全量运行在开头一两分钟内卡死，当时没有附加任何调试器，进程 CPU 为 0 持续 5 小时以上。用 lldb 读到的状态：

- 默认档类池（`swift-demangling.large-stack-worker.default`）的 `pendingWorkItems` 有 28 项，`nextWorkItemIndex` 为 0；`idleWorkerCount` 与 `workerCount` 都是 46，全部睡在 `runWorkerLoop` 的 `condition.wait()` 上。
- 28 个协作线程（语料 oracle 的 `mainTest`）在 `runOnLargeStack` 的信号量上等，正好对应这 28 项。其余各档池队列为空。
- 对这个池的 `NSCondition` 手动 `broadcast` 一次，进程立即恢复推进。条件变量本身可用，丢的是当时的唤醒。

按代码，入队、`signal()` 和 worker 的谓词检查都在同一把锁内，不应丢唤醒，所以成因未定位。之后的第二次停滞发生在 lldb 于一个 worker 线程上执行表达式之后，卡住的正是那个线程（停在 `condition.lock()`），视为调试干扰、不作证据。干净重跑一次没有复现。它属于 Utils 模块的严重问题：后果是调用方永久卡死。

**丢唤醒的后续**：按用户决定先找复现。按卡死时负载造的压力测试（默认档 3 倍核数的调用方高频跳转）跑 40 秒和 5 分钟都没卡；带卡死监视的全量测试循环又跑了 6 轮，也都没卡，累计全量 9 次只卡过第一次。没有能变红的复现，成因无法验证。用户随后决定加兜底并登记：同步跳转的等待改为每秒检查一次本档池「有排队、又有空闲 worker」，命中就 `broadcast` 并记日志。`LargeStackThreadPoolTests.aBlockedHopRecoversFromALostWakeup` 用测试开关丢掉每次 signal，修复前子进程卡到 30 秒闹钟，修复后约一秒完成。成因与未覆盖的异步路径登记为 `KnownIssues.md` 第 7 条。压力测试没有提交。
