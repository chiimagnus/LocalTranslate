# 开发与验收

## 模块职责

| 模块 | 职责 |
| --- | --- |
| `TranslationCore` | 翻译请求、语言、术语匹配、提示词、结构拆分与回填；仅依赖 Foundation。 |
| `TranslationEngine` | 本地 tokenizer、MLX 模型加载与推理；依赖 Core。 |
| `LocalTranslate` | CLI 参数、配置、标准流、原生取词、朗读和进程生命周期；调用 Core 与 Engine。 |
| `extensions/tinycast` | 宿主交互、结果展示、复制与任务管理；通过 CLI 调用原生功能。 |

跨 SwiftPM target 使用 `package` 可见性，不发布额外的 Swift library。

### 翻译与结构保真

Core 参照 [Hy-MT3 翻译任务示例](https://github.com/Tencent-Hunyuan/Hy-MT3#hy-mt3-translation-task-instruction-examples-chinese-english-comparison)
构造提示，将组合约束放在原文前，避免模型误译指令。
Engine 使用模型自带 chat template，先校验全部不同提示的实际 token 数，再加载权重。
完全相同的 UTF-8 提示在同次请求中仅推理一次，不跨请求缓存。
生成正常结束、结构校验通过后才输出完整译文。

JSON 仅重新编码发生变化的字符串值；共享字面区间扫描器保护配对反引号、HTML/XML 标签及实体。
用户可见的格式约束与质量限制见 [CLI 使用说明](../README.md#翻译界面字符串与分隔文本)。

### 原生取词与朗读

Tinycast 提供来源 App 标识，Swift 通过辅助功能接口读取选区，并核对进程、窗口和焦点。
查询 App 角色以触发浏览器按需初始化辅助功能树；拒绝歧义选区。
不模拟复制、不读取旧剪贴板、不强制开启屏幕阅读器。结果页只使用已捕获的文本。
宿主没有触发时的窗口与焦点快照，同一 App 在取词前切窗仍有竞争。

朗读由 `SpeechPlayback` 通过 AVSpeechSynthesizer 和明确的 Premium 音色标识实现，
不再调用外部 `say` 进程。音色和使用方法见[朗读](../README.md#朗读)。

### 进程生命周期

插件取词、翻译与朗读统一由 [managed-process.js](../extensions/tinycast/managed-process.js) 启动独立 CLI 任务。
结果页可同时翻译和朗读；切换或停止朗读时取消原任务。

- 宿主以 `--managed`（首个参数）启动 CLI，每 750 毫秒发送 SIGURG 续约。
  [ManagedLifetime](../Sources/LocalTranslate/ManagedLifetime.swift) 在 4 秒未收到续约或父进程退出时终止进程，退出码 125。
- 任务结束或取消时停止续约；取消时发送终止信号，结果页在同步布局卸载时取消所拥有的任务。
  普通 CLI 不使用续约机制。

旧版插件在 Tinycast 中关窗后曾继续推理，因此不能只依赖 React 清理回调。
续约机制能处理失联，但不能识别仍在续约的隐藏页面；4 秒不是实时退出保证，宿主长时间卡顿也可能中断任务。
宿主采用 Raycast API 兼容层，不等同于 Node.js；修改进程、信号或页面生命周期时必须在真实宿主复验。
macOS 共享的语音和音频服务由系统管理，不属于插件子进程，不应清理。

## 构建与安装

使用 `make help` 查询命令，`make doctor` 检查工具链。
CLI 依赖以 Package.swift 与 Package.resolved 为准，Metal 资源由 Xcode 构建。
`make build` 默认输出到 `.build/runtime`，可指定 `OUTPUT`，目标须为空目录且不是软链接。
`make clean` 删除仓库内 `.build`（含依赖缓存），不删除已安装程序、模型或配置。

CLI 与插件独立安装，共用 `~/.local/share/local-translate/.install-lock`。
安装器在目标文件系统内准备并校验产物，再发布；普通失败或可捕获信号会回滚未完成的发布。
插件只安装 manifest 声明的命令、图标及共用运行模块。
SIGKILL、断电、外部修改或回滚失败可能留下锁和恢复文件。
先确认安装任务已结束，核对目标及备份后恢复，不盲目删除。

## 验收

`make test` 运行 Swift 宿主、安装事务与插件逻辑测试，不包含真实进程生命周期测试。
后者使用现有 Release 构建运行 `make test-lifetime`（未构建时先执行 `make build`），
也可指定已安装 CLI：

```bash
LOCAL_TRANSLATE_TEST_BINARY="$HOME/.local/bin/local-translate" make test-lifetime
```

按改动覆盖全部适用的环境、输入、异常、边界和可行组合：

- CLI：帮助、版本、语言查询、参数与配置、UTF-8 标准流、术语、结构、tokenizer 上限、实际翻译和朗读；
  核对输出、退出码与语义。
- 安装：隔离 HOME 验证首次安装、升级、资源完整性、冲突、权限、并发与失败回滚；核对实际安装产物。
- 真实宿主：可读及不可读选区、来源变化、辅助功能权限、受保护输入、快捷键、复制、朗读和关窗；
  使用临时文档，不影响用户剪贴板和窗口。
- 生命周期：正常结束、失败、取消、连续触发、切换朗读、翻译与朗读并行、失联、宿主退出和睡眠唤醒；
  核对实际 PID、退出状态及资源回收。

自动测试不能替代真实推理、系统权限、GUI 或扬声器验收。
性能比较使用相同机器、模型、输入及冷／热状态。
实际结果与未验条件记录在对应 Git 提交或 PR，不把历史数字当作长期保证。

### 当前宿主验证边界

Tinycast Beta 0.19.1-beta.153：已实测划词、翻译、返回按钮及 Esc 取消、翻译与朗读并行时关窗、
停止及再次启动朗读，相关任务进程退出。
父进程强制退出和续约中断由独立 Release CLI 测试验证。
尚未逐项实测所有结果操作快捷键及复制、扬声器实际播放、真实宿主强制退出、睡眠唤醒和 Raycast 原生宿主。
历史验证证据见提交 `1af7bce`。
