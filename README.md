# LocalTranslate

使用 Hy-MT3-1.8B 与 MLX Swift 在 Apple Silicon 上离线翻译。
独立 Swift CLI，支持术语、上下文、风格、自定义指令和结构化翻译。

## 安装

需要 Apple Silicon、macOS 26 或更新版本、当前 Xcode 和 SwiftPM 依赖。
先将 [Hy-MT3-1.8B-MLX-4bit 模型](https://huggingface.co/Xylolabs/Hy-MT3-1.8B-MLX-4bit)
下载至 `~/.local/share/models/Hy-MT3-1.8B-MLX-4bit/`，再运行：

```bash
make install
local-translate --help
```

安装不会自动下载模型。唯一命令位于 `~/.local/bin/local-translate`（该目录需在 PATH 中），
程序和 Metal/SwiftPM 资源位于 `~/.local/share/local-translate/runtime/`。
运行无须 Tinycast、Python、Node.js、网络或常驻服务，不记录翻译历史。
需要划词翻译时，另行安装 [Tinycast 插件](extensions/tinycast/README.md)：`make install-tinycast`。

开发入口为 `make help`；模块和测试详见 [开发与验收](docs/development.md)。

## CLI

```bash
printf '%s' 'root cause' | local-translate zh
printf '%s' '鲁棒性' | local-translate en
local-translate --to ja < article.txt
local-translate --languages
local-translate --version
```

原文从 stdin 读取 UTF-8；译文输出到 stdout，错误输出到 stderr 并以非零状态退出。
不指定目标语言时为 `auto`：含汉字译为英文，否则译为中文。
其他语种或混合语种请明确指定目标语言；`--languages` 列出官方 102 种语言代码，
另支持 `zh-CN` / `zh-Hans` 和 `zh-TW` / `zh-Hant` 别名。

### 自定义术语、风格与上下文

术语文件为 UTF-8 TSV，每行原文、译文两个字段，以 Tab 分隔。
可选首行 `source<TAB>target`；忽略空行和完全重复的映射，拒绝冲突译法。
术语映射有方向，不会自动反转；只有原文匹配的词条加入提示词。

```bash
printf 'strain rate\t应变率\nloading rate\t加载率\n' > terms.tsv
local-translate zh --glossary terms.tsv --style academic \
  --context "岩石动力学学术论文" \
  --instruction "保留数值、单位和逻辑限定" < article.txt
```

完整参数以实际安装版本的 `local-translate --help` 为准。

风格预设：`academic`、`formal`、`technical`、`literal`、`business`、
`conversational`、`storytelling`、`elegant`、`humorous`。
也可直接传入自然语言风格描述。

### 保留分隔符与 JSON 结构

```bash
printf '%s' 'Start|||Pause|||Stop' | local-translate zh --delimiter '|||'
printf '%s' '{"id":"save","label":"Save {name}","count":2}' | \
  local-translate zh --format json --json-path /label
```

分隔符按字面匹配，重叠时最长优先。Swift 将原文拆成独立文本片段，保留原始
分隔符、空段以及片段边缘的空白；模型只翻译各片段。同一次请求只加载一次模型，
相同的完整提示词在请求内只推理一次，其他片段独立推理。跨片段语义不保证一致，
可用上下文参数提供共同背景。请求完成后不保留译文缓存。
JSON 模式在解码后的字符串值中匹配分隔符，而不是在 JSON 语法中匹配。

JSON 模式仅将字符串值交给模型翻译，由 Swift 回填原始 JSON 字节骨架，保留
键名、键顺序、层级、非字符串数据、原始缩进及未选中字段。
指定 `--json-path` 后，只翻译对应字符串值。路径遵循 RFC 6901，
例如 `/items/0/label`，`~0` 表示波浪号，`~1` 表示斜线，
`--json-path=` 表示根字符串。不指定路径时翻译全部非空字符串值；
对 ID、URL 等要求不变的字段，请显式指定待译路径。
Swift 将 HTML/XML 标签及实体保留在推理之外，并检查常见变量占位符（含 printf
宽度、精度和长度修饰）及新增分隔符，拒绝损坏结构的结果。不会把部分结果当作
成功输出。标签间文本分别翻译，可能影响跨标签语序；不宣称支持完整 ICU MessageFormat
或所有模板语法。JSON 解析受系统 Foundation 的嵌套深度限制。

### 长期偏好

可在 `~/.config/local-translate/config.json` 中维护常用配置，文件不存在时使用默认翻译。
例如：

```json
{
  "target": "zh",
  "glossary": "terms.tsv",
  "context_file": "background.txt",
  "style": "academic",
  "instructions": ["保留数字与单位"]
}
```

配置还支持 `context`（与 `context_file` 二选一）、`delimiters`（数组）、
`format` 和 `json_paths`（数组）。配置中的相对路径以配置文件所在目录为准，
命令行中的路径以当前工作目录为准。命令行优先于配置，重复传入的列表参数整体替换配置列表。
`--config` 选用另一个配置，`--no-config` 忽略配置并回到基础模式。
不存在的显式配置、不可读取的配置、非法 JSON、重复键、null、未知配置项或冲突参数
都会报错，而不是静默回到默认配置。

## 模型能力与限制

依据 [Hy-MT3 官方七种翻译任务](https://github.com/Tencent-Hunyuan/Hy-MT3#hy-mt3-translation-task-instruction-examples-chinese-english-comparison)，
普通翻译的原始提示词和采样参数保持不变，分隔符和结构化数据由 Swift 保留结构。
组合使用高级选项时，将术语、背景、风格和要求放在原文之前，减少模型误译指令的情况。
自定义要求宜简短明确。术语、语义与个性化要求仍依赖模型遵循；即使结构校验通过，
也可能漏译、误译、复述指令或改变数字写法。102 种语言代码不等于每种语言均达到可靠质量，
重要文档仍需对照原文审校。
每个待译片段输入上限 4096 tokens（含指令和背景），生成上限为自适应的 8192 tokens；
普通文本不会自动拆分长篇文档，也没有宣称支持配置声明的 256K 上下文。
批量翻译可将独立段落作为 JSON 字符串数组传入；Markdown 文档须先提取正文并保留
代码、链接及格式结构，不能直接视为普通文本。超限、未正常停止、结构校验失败均返回错误。

## 许可

本项目采用 [GNU AGPL v3](LICENSE)（AGPL-3.0-only）。模型和第三方依赖保留各自的许可。
