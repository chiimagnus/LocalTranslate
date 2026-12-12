# LocalTranslate 开发约定

本项目是 Apple Silicon Mac 上的离线翻译 CLI 与划词插件。
先读 [README.md](README.md) 和[开发与验收](docs/development.md)；修改 CLI 时核对实际 `local-translate --help`。

## 不可破坏的边界

- Swift 6、SwiftPM、MLX Swift；最低 macOS 26、arm64。优先复用原生框架与现有实现，
  不引入 HTTP 服务、常驻进程、Python/Node 推理层或另一套模型引擎。
- 翻译不联网、不自动下载模型、不写翻译历史；模型和配置由用户管理。
  不提交权重、用户原文、译文、凭据或构建产物。
- 保持 Core → Foundation、Engine → Core、CLI → Core/Engine 的单向依赖。
  插件仅负责宿主交互，通过 CLI 调用原生功能，不内嵌模型、运行库或重复翻译规则。
- 插件任务使用[统一生命周期](docs/development.md#进程生命周期)，不得让已结束、取消或失联的任务继续运行。
- 保持原始 UTF-8、结构保真和 stdout/stderr/退出码契约。
  生成不完整、超限或结构损坏时失败，不输出部分成功结果。
- 原生选区读取只接受可确认的来源 App、窗口与焦点；不读取密码框、
  不模拟复制、不使用旧剪贴板、不主动申请额外权限。

## 实现与验收

- 仅在真实复用、依赖隔离或实测收益明确时新增 target、协议或依赖；
  按实际 actor 隔离及资源生命周期使用 Swift 并发，不用不安全注解掩盖竞态。
- 帮助、版本和语言查询不加载模型、不读取配置；参数或输出变更同步帮助与测试。
  不维护平行命令注册表；插件 manifest 是命令身份真源。
- 构建和安装以 `Package.swift`、`Package.resolved`、`Makefile` 为准。
  保留完整 Metal 资源、安装事务和失败恢复，不覆盖非本项目的命令或扩展。
- 先用 CodeGraph 定位，再复现并修复根因。按[验收规范](docs/development.md#验收)覆盖受影响场景，
  报告实际结果和未测原因。
- 修改功能时同步相应文档；按功能原子提交，不直接推送已有主分支。
