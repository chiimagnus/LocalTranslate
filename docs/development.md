# 开发与验收

## 依赖方向

```text
LocalTranslate (CLI + Selection)
     ├── TranslationCore (Foundation)
     └── TranslationEngine (MLX / Tokenizers)
                └── TranslationCore
```

Core 的请求将原文拆成可独立翻译的片段，生成提示词并校验回填结果。
Engine 使用模型目录中的真实 chat template，先校验全部 distinct prompt 的 token 数，
再加载权重、按请求内唯一提示词推理并交回 Core。
CLI 解析参数和配置、执行只读查询或业务操作；原生选区读取不需要模型。
`extensions/tinycast/` 是通过标准流调用 CLI 的独立集成，不参与 SwiftPM 构建。

SwiftPM target 限制依赖方向，跨 target 的内部契约使用 Swift 的 package 可见性；
不额外发布公共 Swift library。测试按模块归属组织，纯逻辑测试不依赖已加载模型。

## 构建与安装

以 `make help` 为入口。Xcode 构建负责 MLX Metal 资源；
安装器在目标文件系统上准备完整新运行目录、验证二进制和资源后发布。
同一安装位置以锁串行，普通失败或可捕获信号在提交前回滚，回滚失败保留恢复文件。
SIGKILL、断电或外部修改导致的残余备份需要人工核对，禁止盲目删除锁或恢复文件。
本地模型及配置由用户管理，安装不会下载、复制或清除它们。

## 验收

- `make test` 运行 Swift 宿主测试、隔离 HOME 的安装事务测试和插件调用测试。
  验证语言解析、配置、术语及提示词、JSON/占位符/分隔符保真、Unicode、tokenizer 上下限，
  安装资源、首次安装/升级、冲突、权限、信号、并发和失败回滚。
- `make install` 后用实际安装的程序核对 `--help`、`-h`、`--version`、
  `--languages`、空输入、未知选项、混合帮助与业务参数、stdin/stdout/stderr 与退出状态。
  查询应在模型不可用时仍然工作；正常翻译使用本地 4-bit 模型，
  测试中英互译、个性化提示和结构输入，检查数字、语义和完整性。
- 涉及 macOS 选区时，使用实际来源 App、权限、焦点变化、空选区和受保护输入进行验证；
  不为测试读取用户敏感内容。使用临时文档并恢复原窗口及剪贴板状态。
- 真实调用方单独验收（如 Tinycast 的快捷键、结果窗口与取消）。
  CLI 测试不等同于调用方 UI 验收。

只使用隔离测试夹具；以当前构建和完整退出状态为证据。
性能比较使用相同机器、模型、输入和冷/热状态。尽可能覆盖所有适用边界；
无法测试的系统、权限、调用方版本或语言质量须明确报告。
