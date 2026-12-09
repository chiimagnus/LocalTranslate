# 开发与验收

## 模块职责

| 模块 | 唯一职责 |
| --- | --- |
| `Sources/TranslationCore` | 语言、术语匹配、提示词、结构拆分与回填；仅依赖 Foundation。 |
| `Sources/TranslationEngine` | 本地 tokenizer、MLX 模型加载与生成，依赖 Core。 |
| `Sources/LocalTranslate` | 参数、配置、标准流、macOS 原生选区读取，调用 Core 与 Engine。 |
| `extensions/tinycast` | 选区快照、结果展示、复制和取消；通过标准流调用 CLI，不参与 SwiftPM 构建。 |

跨 SwiftPM target 使用 `package` 可见性，不发布额外的 Swift library。
测试按模块归属组织。

### 推理与结构保真

Core 参照 [Hy-MT3 翻译任务示例](https://github.com/Tencent-Hunyuan/Hy-MT3#hy-mt3-translation-task-instruction-examples-chinese-english-comparison)
构造提示。组合选项时将要求放在原文前，避免模型把后置指令当作待译正文。
Engine 使用模型自带 chat template，先校验所有不同提示的实际 token 数，再加载权重；
完全相同的 UTF-8 提示仅推理一次，按原位置回填。请求间不缓存译文。
生成须以正常停止结束，结构校验通过后才一次性输出。
JSON 只重新编码发生变化的字符串值，保留其余原始字节。统一的字面区间扫描器保护配对反引号代码、HTML/XML 标签及实体；代码中的尖括号不单独解析为标签。
数值型字段原样保留，但字符串中的数值和术语仍需语义审查。

### 插件与选区

插件调用宿主 `getSelectedText`，仅在没有可用选区且有来源 App 标识时调用原生读选区入口。
权限、无来源 App 及其它宿主错误直接反馈，不回退。结果页只使用已捕获的文本，
不会在打开窗口后重新读取当前选区。原生回退核对读取前后的进程、窗口和焦点，
拒绝无法唯一确认的网页选区。

Tinycast 使用 Raycast API 的宿主实现，不等同于 Node.js；
先核对实际宿主版本的行为，再更改子进程调用和 UI。
宿主未提供触发时的窗口与焦点快照，同一 App 在取词前切窗仍可能有竞争；
关闭结果页时插件请求终止自身进程，不能据此保证宿主退出时同步回收全部子进程。

## 构建与安装

以 `make help` 为入口，`make doctor` 检查 Xcode 与 Node.js。
CLI 构建使用锁定的 SwiftPM 依赖和 Xcode 生成 Metal 资源；
Node.js 只用于插件安装及 JavaScript 测试，不是 CLI 推理依赖。
`make build` 默认输出到 `.build/runtime`，也可指定 `OUTPUT`，目标必须为空目录且不是软链接。
`make clean` 删除仓库的 `.build`（包括依赖缓存），不清除已安装程序或用户模型。

CLI 与插件独立安装，共用 `~/.local/share/local-translate/.install-lock`。
安装器在目标文件系统内准备新产物，验证完整后发布，仅发布插件 manifest 声明的运行文件。
普通失败或可捕获信号在发布事务完成前回滚；无法回滚时保留恢复文件。
遇到 SIGKILL、断电或外部修改留下的锁和备份，先确认没有安装任务运行，
核对当前目标与备份内容再恢复；不要盲目删除锁或备份。

## 验收

`make test` 运行 Swift 宿主、隔离 HOME 的安装事务及插件逻辑测试。
修改后按影响范围选择测试；尽可能覆盖所有适用条件及其组合。

- CLI：用实际构建或安装的程序验证帮助、版本、语言查询、参数互斥、
  UTF-8 stdin、stdout/stderr 与退出码。验证配置、术语、结构、tokenizer 边界、
  长度超限和真实中英互译；检查完整性、数字、术语及语义。
- 安装：使用隔离目录验证首次安装、升级、资源完整性、冲突、权限、并发、
  失败和信号回滚；实际安装后核对执行版本及资源。
- 选区与宿主：在临时文档中验证可读选区、空选区、来源变化、权限拒绝、
  受保护输入，以及快捷键、结果窗口、复制与取消；保护用户原有剪贴板和窗口。
  JavaScript 模拟宿主测试不能代替真实 GUI、权限或进程回收验收。

性能比较使用相同机器、模型、输入和冷/热状态。
报告实际退出状态及未测系统、权限、调用方版本或语言质量的限制；
不将单次性能测量写成永久保证。
