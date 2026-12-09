const React = require("react");
const { Action, ActionPanel, Clipboard, Detail, Keyboard, Toast, showToast } = require("@raycast/api");
const { execFile } = require("node:child_process");
const path = require("node:path");
const os = require("node:os");

const binary = path.join(os.homedir(), ".local", "bin", "local-translate");
const h = React.createElement;

function Result({ text }) {
  const [state, setState] = React.useState({ loading: true });
  React.useEffect(() => {
    let active = true;
    // Text travels through stdin, not the process arguments or a temporary file.
    const child = execFile(binary, ["--no-config", "auto"], {
      input: text, encoding: "utf8", timeout: 240000,
    }, (error, stdout, stderr) => {
      if (!active) return;
      setState(error
        ? { error: (error.code === "ENOENT" ? "请先安装独立的 LocalTranslate CLI。" : String(stderr || "").trim() || String(error.message || error).trim()) || "本地翻译失败" }
        : { text: String(stdout).replace(/\n$/, "") });
    });
    return () => { active = false; child.kill(); };
  }, [text]);

  const copy = async () => {
    await Clipboard.copy(state.text);
    await showToast({ style: Toast.Style.Success, title: "已复制译文" });
  };
  // Both the selection and the translation are literal text, not Markdown.
  const literal = text => text.replace(/[!"#$%&'()*+,\-./:;<=>?@[\\\]^_`{|}~]/g, "\\$&").replace(/\n/g, "  \n");
  const actions = state.text !== undefined ? h(ActionPanel, null, h(Action, {
    title: "复制译文", shortcut: Keyboard.Shortcut.Common.Copy, onAction: copy,
  })) : undefined;
  return h(Detail, {
    isLoading: state.loading === true,
    markdown: (state.loading ? "## 译文\n\n正在进行本地翻译…"
      : state.error !== undefined ? "## 翻译失败\n\n" + literal(state.error)
      : "## 译文\n\n" + literal(state.text))
      + "\n\n## 原文\n\n" + literal(text),
    actions,
  });
}

function Translate({ launchContext } = {}) {
  const text = launchContext?.text;
  if (typeof text !== "string" || !text.trim()) {
    return h(Detail, { markdown: "请在其他 App 中选中文字，再运行「本地翻译」。" });
  }
  return h(Result, { text });
}

module.exports.default = Translate;
