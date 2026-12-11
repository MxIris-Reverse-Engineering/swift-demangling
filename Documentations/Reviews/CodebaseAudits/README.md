# 代码库体检账本

由 `audit-codebase` 维护。每轮体检先读它决定范围，跑完再更新。

## 模块表

| 模块 | 路径 | 源码行数 | 最近深审 | 深审时的提交 | 未结的严重问题 |
|------|------|---------|---------|-------------|---------------|
| Demangle | `Sources/Demangling/Main/Demangle/` | 4,854 | 2026-12-05 | `0d5ce10` | 0（#2、#3、#4 已于 2026-12-05 修复） |
| Enums | `Sources/Demangling/Enums/` | 403 | 2026-12-05 | `0d5ce10` | 0（#6 已于 2026-12-05 修复） |
| Store | `Sources/Demangling/Store/` | 3,659 | 2026-12-05 | `0d5ce10` | 0 |
| Utils | `Sources/Demangling/Utils/` | 1,511 | 2026-12-05 | `0d5ce10` | 1（线程池丢唤醒：成因未定位，已加兜底，KnownIssues 第 7 条） |
| Node | `Sources/Demangling/Node/`（不含 `Printer/`） | 3,146 | 2026-12-05 | `0d5ce10` | 0 |
| Printer | `Sources/Demangling/Node/Printer/` | 2,925 | 2026-12-05 | `0d5ce10` | 0（#1、#5 已于 2026-12-05 修复） |
| Remangle | `Sources/Demangling/Main/Remangle/` | 6,534 | 从未（2026-12-05 只审了改动集） | — | — |
| TypeDecoder | `Sources/Demangling/Main/TypeDecoder/` | 2,680 | 从未 | — | — |
| TestingSupport | `Sources/DemanglingTestingSupport/`、`Sources/DemanglingTestingSupportC/` | 1,039 | 从未 | — | — |
| RetainCountVerification | `Sources/RetainCountVerification/`、`Scripts/RetainCounter/` | 205 | 从未 | — | — |
| Tests | `Tests/DemanglingTests/`（不含 `Resources/`） | 13,485 | 从未 | — | — |
| Manifest | `Package.swift` | 218 | 2026-12-05（改动集） | `0d5ce10` | 0 |

严重问题的编号指 [CodebaseAudit20261205.md](CodebaseAudit20261205.md) 里的条目。

**不审**：
- `Derived/`：Tuist 生成的 Info.plist 与 modulemap，未纳入版本控制。
- `Tests/DemanglingTests/Resources/manglings.txt`：上游 `swift-6.4.0-RELEASE` 的 vendored 测试数据。
- `.build/`、`.swiftpm/`：构建产物。

## 规则检查式

检查式都在仓库根运行，范围是 `Sources` 与 `Tests`（`manglings.txt` 不是 `.swift`，自然排除在外）。按模块计数时，把路径换成对应目录。

| 规则 | 来源 | 检查式 | 2026-12-05 |
|------|------|--------|-----------|
| 单字母泛型参数 | 全局指令「编码风格」 | `rg --pcre2 -c '^(?!\s*//)[^"]*\b(func\|struct\|class\|enum\|init\|typealias)\b[^"(=]*<([^>"]*,\s*)?[A-Z]\s*[:,>]' -g '*.swift' Sources Tests` | 1 |
| 1–2 字母的局部变量 / 循环变量 | 全局指令「编码风格」 | `rg --pcre2 -c '^(?!\s*//).*(\b(let\|var)\s+[a-z][a-z0-9]?\s*[=:,]\|\bfor\s+[a-z][a-z0-9]?\s+in\b\|\bfor\s+\([a-z][a-z0-9]?,)' -g '*.swift' Sources Tests` | 161 |
| `lhs` / `rhs` 参数名（行数） | 全局指令「编码风格」 | `rg -c -w 'lhs\|rhs' -g '*.swift' Sources Tests` | 45 |
| `print(` 当日志 | 全局指令「编码风格」（日志用 FrameworkToolbox 宏） | `rg --pcre2 -c '^\s*(Swift\.)?print\(' -g '*.swift' Sources Tests` | 45（库本体 0） |
| 手写 `os.Logger` / `OSSignposter` | 全局指令「编码风格」 | `rg -c 'os\.Logger\(\|Logger\(subsystem\|OSSignposter\(\|os_log\(\|NSLog\(' -g '*.swift' Sources Tests` | 0 |
| `@unchecked Sendable` | 项目 `CLAUDE.md`「Conventions」 | `rg --pcre2 -c '^[^/]*@unchecked Sendable' -g '*.swift' Sources Tests` | 39（库本体 6） |
| 手写锁 | 项目 `CLAUDE.md`「Conventions」 | `rg --pcre2 -c '^[^/]*(NSLock\|NSRecursiveLock\|os_unfair_lock\|pthread_mutex_t\|NSCondition)\b' -g '*.swift' Sources Tests` | 8（库本体 1，规则点名的例外） |
| 无类型 `throws`（不含 `rethrows`） | 项目 `CLAUDE.md`「Typed throws throughout」 | ``rg --pcre2 -c '^[^/"]*\bthrows\b(?!\s*\()(?!`)' -g '*.swift' Sources Tests`` | 269（库本体 6） |
| Demangler 经复制式 helper 走 `Node.init` | 项目 `CLAUDE.md`「`Demangler` construction seam」 | `rg -o --pcre2 '\.(changeKind\|addingChild\|addingChildren\|reversingChildren\|withChild\|withChildren\|removingChild\|changingChild)\(' Sources/Demangling/Main/Demangle/Demangler.swift` 的行数 | 24 |
| Demangler 里直接调 `Node.create(` | 项目 `CLAUDE.md`「`Demangler` construction seam」 | `rg --pcre2 -c '^[^/]*Node\.create\(' Sources/Demangling/Main/Demangle -g '!Demangler+NodeCreation.swift'` | 0 |
| `Int(UInt32.max)` 一类常量写法 | 项目 `CLAUDE.md`「Conventions」 | `rg --pcre2 -c '^[^/]*\bInt\(UInt(32\|64)?\.max\)' -g '*.swift' Sources` | 0 |
| `Demangler` / `Remangler` 保持 `~Copyable`（应为 2） | 项目 `CLAUDE.md`「Conventions」 | `rg -c 'struct (Demangler\|Remangler)\b[^{]*~Copyable' Sources` | 2 |

表格里的 `\|` 是 Markdown 转义，复制到 shell 时写成 `|`。只保留最近 6 轮的计数列。规则改了就新增一行；旧行保留到计数归零或规则作废，作废时在「规则」栏注明。

## 运行记录

| 日期 | 分支 | 提交 | 范围 | 严重 bug | 结构类 | 报告 |
|------|------|------|------|---------|--------|------|
| 2026-12-05 | `next` | `0d5ce10` | 首次。改动集 `c5ad610^..HEAD`（7 个源码文件、4 个测试文件）+ 轮转 Demangle、Enums、Store、Utils、Node、Printer | 7（1 待确认） | 15 | [CodebaseAudit20261205.md](CodebaseAudit20261205.md) |
