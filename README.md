# LocalTranslate

在 Apple Silicon Mac 上离线翻译和朗读文字。支持多语言翻译、术语库、个性化指令及 JSON 字符串翻译。
可直接使用命令行，也可安装 [Tinycast 划词插件](extensions/tinycast/README.md)。

## 安装

需要 macOS 26 或更新版本、Apple Silicon，以及支持 Swift 6.2 和 Metal 编译的 Xcode。
首次构建需要获取 SwiftPM 依赖；模型须另行下载。

1. 下载 [Hy-MT3-1.8B-MLX-4bit 模型文件](https://huggingface.co/Xylolabs/Hy-MT3-1.8B-MLX-4bit/tree/main)（约 1 GB），
   将文件直接放在 `~/.local/share/models/Hy-MT3-1.8B-MLX-4bit/`。
   所需文件为 `model.safetensors`、`model.safetensors.index.json`、`config.json`、
   `generation_config.json`、`tokenizer.json`、`tokenizer_config.json`、`chat_template.jinja`；
   同时保留 `LICENSE.txt` 和 `NOTICE`，不要多套一层目录。
2. 在已检出的 LocalTranslate 仓库根目录执行：

   ```bash
   make install
   ~/.local/bin/local-translate --version
   ```

将 `~/.local/bin` 加入 PATH 后即可直接使用 `local-translate`。
升级时重新运行 `make install`，不会下载或删除模型，也不会修改用户配置。
程序及 Metal 资源安装在 `~/.local/share/local-translate/runtime/`。

CLI 运行时无需 Python、Node.js 或 Tinycast。翻译不联网、不保存历史；
每次调用按需加载模型，任务结束后释放，不运行常驻服务。

## 开始翻译

原文从标准输入（stdin）读入，译文写到 stdout。以下示例使用 `--no-config` 忽略个人配置。

```bash
printf '%s' 'root cause' | local-translate --no-config zh
printf '%s' '应变率' | local-translate --no-config en
local-translate --no-config --to ja < article.txt
```

未指定目标语言且没有配置时，默认 `auto`：待译内容含汉字则译成英文，否则译成中文。
整个请求使用同一个目标语言；混合语言、其他语种请明确指定。
`local-translate --languages` 列出语言代码与名称，也接受 `zh-CN` / `zh-Hans`（简体中文）、
`zh-TW` / `zh-Hant`（繁体中文）。

完整参数及输入上限见 `local-translate --help`。
在终端按 Ctrl+C 可中断当前翻译。

## 朗读

在 macOS「系统设置 → 无障碍 → 阅读与朗读 → 系统声音」中下载普通话黎潋（Lilian (Premium)）
和美式英语 Ava (Premium)。文本含汉字时使用黎潋，否则使用 Ava；不自动下载或降级音色。

```bash
printf '%s' 'Hello world.' | local-translate --speak
local-translate --speak < article.txt
```

朗读直接播放声音，不加载翻译模型、不读取翻译配置、不保存音频文件。按 Ctrl+C 停止。
本项目不提供听写、录音或麦克风采集。

## 个性化翻译

术语库是 UTF-8 TSV 文件，每行两个非空字段：原文、译文，以 Tab 分隔。
可选首行 `source<TAB>target`；忽略空行及重复映射，拒绝冲突译法。
映射有方向，不会自动反转；只将匹配当前原文的词条加入翻译提示。

例如，在新的工作目录创建术语库并翻译：

```bash
printf 'strain rate\t应变率\nloading rate\t加载率\n' > terms.tsv
printf '%s' 'The strain rate increases.' | \
  local-translate --no-config zh --glossary terms.tsv \
  --style academic --context "岩石动力学论文" \
  --instruction "保留数字、单位与逻辑限定"
```

风格可使用 `academic`、`formal`、`technical`、`literal`、`business`、
`conversational`、`storytelling`、`elegant`、`humorous`，也可直接描述所需风格。
背景可由 `--context-file` 从 UTF-8 文件读取，与 `--context` 二选一。

### 保存常用偏好

在 `~/.config/local-translate/config.json` 中设置配置，例如：

```json
{
  "target": "zh",
  "glossary": "terms.tsv",
  "context_file": "background.txt",
  "style": "academic",
  "instructions": ["保留数字与单位"]
}
```

上述两个文件放在配置文件旁。其他可选字段为 `context`、`format`、
`delimiters`（数组）及 `json_paths`（数组）。

命令行优先于配置，指定的列表整体替换对应配置列表；
显式指定 `--format text` 时忽略配置中的 JSON 路径。
配置内的相对路径以配置目录为准，命令行路径以当前目录为准。
`--config` 选择另一份配置，`--no-config` 忽略配置，两者不能同时使用。
默认配置文件可以不存在；显式指定的配置缺失、格式错误、未知或重复键、null 和冲突选项均会报错。

## 翻译界面字符串与分隔文本

```bash
printf '%s' 'Start|||Pause|||Stop' | \
  local-translate --no-config zh --delimiter '|||'
printf '%s' '{"id":"save","label":"Save {name}","count":2}' | \
  local-translate --no-config zh --format json --json-path /label
```

- 分隔符按字面匹配，重叠时最长优先；每个指定分隔符都必须出现。
  保留分隔符、空段和片段两端的空白。
- JSON 仅翻译字符串值，保留键名、顺序、层级、非字符串数据、未选中字段及其原始格式。
  不指定路径时会翻译所有非空白字符串值，因此 ID、URL 等字段应通过明确的待译路径排除。
  路径遵循 RFC 6901，例如 `/items/0/label`；`~0` 表示波浪号，`~1` 表示斜线，
  `--json-path=` 表示根字符串。路径须唯一指向字符串，可重复指定不同路径。
- JSON 字符串中的常见变量（如 `{name}`、`%d`）受到结构校验。
  配对反引号括起的代码、可识别的 HTML/XML 标签及实体作为原样保留的区间，不送入模型。
  分隔符在解码后的字符串内匹配，不能跨越这些区间的边界。
  区间两侧分别翻译，可能影响句子连贯性；不保证完整 HTML/XML、ICU MessageFormat 或 Markdown 的格式保真。

输出到文件时，使用不同于原文件的路径。普通文本输出追加换行，JSON 和分隔文本不追加换行。
参数、输入、推理或结构校验失败时，stderr 给出错误，返回非零退出码；未完成整次翻译不输出译文。

## 使用限制

长文需先按语义分段，可将各段作为 JSON 字符串数组一次提交。
每段输入上限以帮助为准，包含模型模板、术语及上下文，不是字符数。
生成上限也会随输入长度调整，最多 8192 tokens；超限或未正常结束时失败。
独立片段的术语和语序可能不一致，可提供共同背景。

Markdown、PDF 和其他富文档须先提取正文，翻译后按原结构回填。
Markdown 回填按项目规范语义换行，保留段落、列表缩进、代码、链接和表格。
JSON 模式不负责文档排版或界面字符串换行。
结构校验不能证明语义正确；模型仍可能漏译、误译或改变数字写法，重要内容需审校。
语言列表不代表每种语言都达到相同质量。

模型来自 [腾讯 Hy-MT3](https://github.com/Tencent-Hunyuan/Hy-MT3)，MLX 量化由 Xylolabs 提供。
模型包采用 Apache-2.0 许可，使用或分发时遵守随附的许可与署名要求。

## 开发

使用 `make help` 查看构建、安装与测试命令；
模块职责、安装恢复及验收标准见[开发与验收](docs/development.md)。

## 许可

本项目采用 [GNU AGPL v3](LICENSE)（AGPL-3.0-only）。模型和第三方依赖保留各自的许可。
