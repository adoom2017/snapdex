# Snapdex（瞬索）需求分析与系统架构设计

> 本文档基于 [prd.md](file:///Users/shendongchun/Documents/home/snapdex/docs/prd.md) 编制，定义 **Snapdex（瞬索）** macOS 原生高速检索应用的四层流水线架构、核心数据结构、工程防抖/去重/懒加载/降级策略及视觉交互规范。

---

## 1. 需求拆解与核心指标

Snapdex 采用 **“快慢双引擎 + 路由分发 + 流式融合”** 混合架构，兼顾毫秒级文件名检索与全量富元数据/全文检索能力：

| 维度 | 目标指标 | 实现保障 |
| :--- | :--- | :--- |
| **快引擎响应** | **1 ~ 10 ms** | 自建轻量内存索引（`DirectoryPool` + `ExtensionPool` 驻留 + UTF-8 3-gram 倒排表 + 扩展名桶），每次击键同步响应 |
| **慢引擎响应** | **50 ~ 300 ms** | CoreServices C API `MDQuery` 流式返回；130ms 防抖 + 最小字符门控 + 即时 `MDQueryStop()` 销毁 |
| **内存占用预算** | **~64–96 Bytes/条目** | 仅存文件名、父目录指针、大小、修改时间、扩展名指针、`(st_dev, st_ino)`；绝不缓存分辨率、页数、正文、标签 |
| **界面零抖动** | **流式融合追加** | 快引擎结果先行上屏保持相对位置；慢引擎异步结果原地富化（`.merged`）或平滑追加到列表底部 |
| **权限零阻塞** | **无 FDA 优雅降级** | 未授予完全磁盘访问权限时自动由 Spotlight 兜底可用，顶部轻量引导授权，授权切回即后台静默建库接管 |

---

## 2. 四层流水线整体架构

```mermaid
flowchart TD
    Input["用户输入 / 快捷键触发"] --> Parser["1. 查询解析层 (QueryParser)"]
    Parser --> AST["结构化 QueryAST (keywords + fastFilters + slowFilters)"]
    AST --> Router["路由分发层 (QueryRouter)"]

    Router -->|fastOnly / fastPrimary / dualIntersection| FastEngine["2. 快引擎 (FastIndexEngine)"]
    Router -->|slowOnly / fastPrimary可选 / dualIntersection| Debounce["防抖与门控 (130ms + 最小字符数)"]

    FastEngine -->|1~10ms 同步结果| Merger["4. 融合与去重层 (ResultMergerRanker)"]
    Debounce -->|取消旧查询 MDQueryStop| SlowEngine["3. 慢引擎 (SpotlightSlowEngine / MDQuery)"]
    SlowEngine -->|50~300ms 流式批次| Merger

    Merger -->|双键去重: st_dev+st_ino / 归一化路径| UI["SwiftUI 虚拟列表 (LazyVStack)"]
    UI -->|仅可视行 20~30 条 + 选中预览项| Hydrator["懒加载元数据层 (MetadataHydrator)"]
    Hydrator -->|O(1) 命中| LRU["LRUCache (容量 512)"]
    Hydrator -->|未命中| MDItem["CoreServices MDItemCreateWithURL"]
```

### 流式融合时序

```mermaid
sequenceDiagram
    participant U as 用户输入
    participant C as SearchCoordinator
    participant F as FastIndexEngine
    participant S as SpotlightSlowEngine (MDQuery)
    participant M as ResultMergerRanker
    participant H as MetadataHydrator (MDItem)

    U->>C: 键入 "report" (开启同时搜内容)
    C->>S: cancelCurrentQuery() + MDQueryStop(prev)
    C->>F: search(ast) [同步]
    F-->>C: 2ms 返回文件名命中集
    C->>M: rankFast(fastItems)
    M-->>U: 10ms 内首屏渲染
    C->>S: executeQuery(debounce: 130ms)
    Note over S: 130ms 内无新击键 -> MDQueryExecute
    S-->>C: Progress 批次 / DidFinish 批次
    C->>M: mergeStreaming(fastItems, slowBatch)
    M-->>U: 原地升级 .merged + 平滑追加新正文命中
    U->>H: LazyVStack 可视行 .task(id:) 懒加载标签/分辨率
    H-->>U: LRUCache / MDItemCopyAttributes 异步填充
```

---

## 3. 查询语法与路由策略

### 3.1 查询语法规范（EBNF 概览）

```text
query      := token ( WS token )*
token      := quoted | filter | keyword
quoted     := '"' [^"]* '"'
filter     := key ':' value
key        := 'ext' | 'size' | 'modified' | 'date' | 'path' | 'in' | 'kind' | 'content' | 'tag'
size_expr  := ( 'greater than' | 'more than' | 'larger than' | 'less than' | 'smaller than'
              | 'at least' | 'at most' | '>=' | '<=' | '>' | '<' | '=' )? size_val
              | size_val ( '..' | '-' ) size_val
size_val   := NUMBER ( 'b' | 'kb' | 'mb' | 'gb' | 'tb' )?
```

### 3.2 精细路由决策表

| 用户输入示例 | 解析 AST | 路由策略 (`RouteStrategy`) | 执行逻辑 |
| :--- | :--- | :--- | :--- |
| `report` | `keywords: ["report"]` | `.fastPrimary` | 立即走自建索引出文件名结果；仅当开启“同时搜内容”且长度达标时，130ms 防抖后异步走 `MDQuery` 补充正文命中 |
| `ext:pdf size:greater than 10mb` | `fastFilters: [.extensions(["pdf"]), .size(.greaterThan(10MB))]` | `.fastOnly` | 扩展名与大小均在自建内存索引内，**< 1ms** 直接返回，不惊动 Spotlight |
| `content:季度总结` | `slowFilters: [.content("季度总结")]` | `.slowOnly` | 编译为 `kMDItemTextContent == "*季度总结*"cd`，防抖后由 `MDQuery` 流式返回 |
| `report tag:重要` | `keywords: ["report"]`, `slowFilters: [.tag("重要")]` | `.dualIntersection` | 快引擎筛出含 `report` 候选集，同时慢引擎查 `kMDItemUserTags == "重要"cd \|\| kMDItemUserTags == "重要\n*"cd`，在融合层双键求交集 |
| *（无 FDA 权限且快索引为空）* | 任意非空 AST | `.slowOnly(fullSpotlightQuery)` | 将全部关键词与过滤器编译为完整 Spotlight 谓词，无阻塞兜底工作 |

---

## 4. 核心数据结构与关键工程细节

### 4.1 紧凑内存索引（`CompactIndexStore`）
- **字符串驻留池**：`DirectoryPool` 将父目录映射为 `UInt32` ID，`ExtensionPool` 将小写扩展名映射为 `UInt16` ID（`0` 代表无扩展名），消除海量重复目录路径前缀的内存浪费。
- **文件记录结构（`CompactFileRecord`）**：存储 `id: UInt32`、`parentID: UInt32`、`extID: UInt16`、`flags: UInt8`（目录/隐藏/包标志）、`name`、`lowerName`、`size: Int64`、`modifiedAt: Int64`、`dev: Int32`、`ino: UInt64`。
- **UTF-8 3-gram 倒排表 + 扩展名桶**：
  - 将小写文件名转换为 UTF-8 字节序列，滑动提取 3 字节 `UInt32` trigram（天然覆盖 3 字母英文词与单字 3 字节中文汉字），构建 `trigramMap: [UInt32: [UInt32]]`。
  - 同时维护 `extBuckets: [UInt16: [UInt32]]`，使 `ext:pdf size:greater than 10mb` 等纯属性查询无需全表扫描。
- **二进制快照与增量同步**：
  - 使用自定义紧凑二进制格式（Magic `SDX1`）持久化至 `~/Library/Application Support/Snapdex/index.snap`，冷启动毫秒级恢复。
  - 通过 POSIX `fts_open`（使用 `ent.pointee.fts_path` 规避柔性数组截断）高速全盘扫描，并跳过 `.git`、`node_modules`、`Library/Caches` 与 `.app`/`.framework` 包内部文件；通过 `FSEventStream` 实时增量更新。

### 4.2 双键去重与路径归一化
- **路径归一化（`PathNormalizer`）**：剥离 macOS APFS Data 卷挂载前缀 `/System/Volumes/Data`（`/System/Volumes/Data/Users/...` -> `/Users/...`），统一尾部斜杠。
- **双键主键（`FileIdentifier` + `normalizedPath`）**：在 `ResultMergerRanker` 中同时维护 `fileIDToIndex: [FileIdentifier: Int]`（`st_dev` + `st_ino`）和 `pathToIndex: [String: Int]`，确保同一文件绝不在合并列表中重复出现。

### 4.3 懒加载元数据（`MetadataHydrator` + `LRUCache`）
- 仅在 SwiftUI `LazyVStack` 行进入可视区（`.task(id: item.id)`）或用户选中右侧详情预览时，才在受限并发后台队列调用 `MDItemCreateWithURL` 与 `MDItemCopyAttributes` 拉取 `kMDItemUserTags`（自动剥离 `\n<颜色编号>`）、`kMDItemPixelWidth/Height`、`kMDItemDurationSeconds`、`kMDItemNumberOfPages`、`kMDItemKind`，并缓存至容量 512 的 O(1) `LRUCache`。

### 4.4 权限检测与优雅降级（`PermissionManager`）
- 以非侵入方式检查用户受保护目录（`~/Library/Safari`、`~/Library/Mail`、`~/Library/Messages`）的可读性及 `FTSFileScanner` 返回的 `EACCES`/`EPERM` 统计，不访问系统私有 `TCC.db`。
- 未授权时，界面顶部展示轻量引导横幅（附一键打开系统设置隐私面板按钮），同时保持搜索可用（Spotlight 兜底）；当用户授权并切回应用（`NSApplication.didBecomeActiveNotification`）时自动静默重建全量内存索引。

---

## 5. 视觉与图标规范

- **应用图标**：深空灰垂直微渐变底板（`#1C1C1E` -> `#2C2C2E`）；居中倾斜 `15°` 的半透明磨砂放大镜与拉丝银高光边框及柔和内发光；镜片内透出 3 条极细水平内存索引横线，中央嵌有电光青（`#00E5FF`）与琥珀橙（`#FF9F0A`）辉光的锐利闪电折线（Snap）。
- **UI 交互**：支持 `Cmd+F` 聚焦、上下方向键切换选中、`Return` 打开、`Cmd+Return` 在 Finder 中显示、`Cmd+Y` 切换原生 QuickLook 预览、跨应用拖拽及菜单栏常驻快捷面板。
