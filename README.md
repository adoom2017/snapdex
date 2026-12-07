# Snapdex（瞬索）

**Snapdex（瞬索）** 是一款原生 macOS 极速文件与内容混合检索引擎，基于 **“快慢双引擎 + 路由分发 + 流式融合”** 四层流水线架构设计。

详细架构分析与设计参见 [docs/architecture.md](file:///Users/shendongchun/Documents/home/snapdex/docs/architecture.md)，产品需求参见 [docs/prd.md](file:///Users/shendongchun/Documents/home/snapdex/docs/prd.md)。

## 核心特性

1. **查询解析与精细路由（Query Parser & Router）**：
   - 支持纯关键词、双引号短语、`ext:`、`size:`（含 `size:greater than 10mb` 等自然语言）、`date:`/`modified:`、`path:`/`in:`、`kind:`、`content:`、`tag:`。
   - 按查询意图精确调度：仅快引擎 / 快主慢辅 / 仅慢引擎 / 双引擎交集。
2. **快引擎（Fast Path，1~10ms）**：
   - `DirectoryPool` + `ExtensionPool` 字符串驻留与轻量 `CompactFileRecord`。
   - UTF-8 3-gram 倒排索引（兼容英文子串与中文汉字）+ 扩展名桶 + POSIX `fts_open` 扫描器 + `FSEventStream` 实时增量更新 + 二进制快照持久化。
3. **慢引擎（Rich Path — CoreServices `MDQuery`）**：
   - 直接调用底层 `MDQueryCreate` / `MDQueryExecute` / `MDQueryStop`，具备 130ms 防抖、最小字符门控与继续输入即时销毁机制。
4. **融合去重与懒加载（Merger & Lazy Hydration）**：
   - 以 `(st_dev, st_ino)` 与剥离 `/System/Volumes/Data` 前缀的归一化路径双键去重，流式原地升级 `.merged` 与平滑追加。
   - 仅对可视列表行与选中预览项异步调用 `MDItemCreateWithURL` 拉取 Finder 标签、图片分辨率、PDF 页数与正文摘要，并缓存于 O(1) `LRUCache`。
5. **优雅降级**：
   - 未授予完全磁盘访问权限时自动由 Spotlight 兜底工作，顶部展示轻量引导，授权后自动静默建库接管。
6. **全局唤起快捷键（默认 `⌥ Space`）**：
   - 基于 Carbon `RegisterEventHotKey` 实现系统级全局热键（无需辅助功能权限），任意应用下按 `⌥ Space` 即可唤起或隐藏主窗口并聚焦搜索框；可在「设置（`⌘,`）」中通过交互式录制器或预设自由自定义。

## 构建、测试与打包

```bash
# 运行全部单元测试与 50,000 条记录毫秒级基准测试
swift test

# 生成应用图标、使用 Developer ID 正式签名并打包 build/Snapdex.app 与 build/Snapdex-1.0.0.dmg
chmod +x scripts/build_app.sh && ./scripts/build_app.sh

# 可选：指定版本、强制 ad-hoc 签名、仅构建 App 或提交 Apple 公证
./scripts/build_app.sh --version 1.0.1 --build-number 2
./scripts/build_app.sh --adhoc --no-dmg
./scripts/build_app.sh --notarize --notary-profile "AC_PASSWORD"
```
