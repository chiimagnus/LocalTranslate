const React = require("react");
const { Action, ActionPanel, Clipboard, Detail, Icon, Keyboard, Toast, showToast } = require("@raycast/api");
const { execFile } = require("node:child_process");
const path = require("node:path");
const os = require("node:os");

const binary = path.join(os.homedir(), ".local", "bin", "local-translate");
const h = React.createElement;

function Result({ text }) {
  const [state, setState] = React.useState({ loading: true });
  const [speaking, setSpeaking] = React.useState(null);
  const speech = React.useRef(null);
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
    return () => {
      active = false;
      child.kill();
      const current = speech.current;
      speech.current = null;
      current?.child.kill();
    };
  }, [text]);

  const copy = async (label, value) => {
    await Clipboard.copy(value);
    await showToast({ style: Toast.Style.Success, title: "已复制" + label });
  };

  function toggleSpeech(label, value) {
    const previous = speech.current;
    speech.current = null;
    previous?.child.kill();
    if (previous?.label === label) {
      setSpeaking(null);
      return;
    }

    const current = { label, child: null };
    speech.current = current;
    setSpeaking(label);
    // Use the installed macOS voices for the plugin's Chinese/English workflow.
    // Send the literal text through stdin, never shell arguments or disk.
    const voice = /\p{Script=Han}/u.test(value) ? "Tingting" : "Samantha";
    current.child = execFile("/usr/bin/say", ["-v", voice, "-f", "-"], {
      input: value, encoding: "utf8",
    }, (error, stdout, stderr) => {
      if (speech.current !== current) return;
      speech.current = null;
      setSpeaking(null);
      if (error) {
        void showToast({
          style: Toast.Style.Failure, title: "朗读失败",
          message: String(stderr || "").trim() || error.message,
        });
      }
    });
  }

  const sourceShortcut = key => ({ modifiers: ["cmd", "shift", "opt"], key });
  const speechAction = (label, value, shortcut) => h(Action, {
    title: (speaking === label ? "停止朗读" : "朗读") + label,
    icon: speaking === label ? Icon.Stop : Icon.Speaker,
    shortcut,
    onAction: () => toggleSpeech(label, value),
  });
  const copyAction = (label, value, shortcut) => h(Action, {
    title: "复制" + label, icon: Icon.CopyClipboard, shortcut,
    onAction: () => copy(label, value),
  });
  // Both the selection and the translation are literal text, not Markdown.
  const literal = text => text.replace(/[!"#$%&'()*+,\-./:;<=>?@[\\\]^_`{|}~]/g, "\\$&").replace(/\n/g, "  \n");
  const actions = h(ActionPanel, null,
    state.text !== undefined ? copyAction("译文", state.text, Keyboard.Shortcut.Common.Copy) : null,
    copyAction("原文", text, sourceShortcut("c")),
    state.text !== undefined ? speechAction("译文", state.text, { modifiers: ["cmd", "shift"], key: "r" }) : null,
    speechAction("原文", text, sourceShortcut("r")),
  );
  return h(Detail, {
    isLoading: state.loading === true,
    markdown: "## 原文\n\n" + literal(text) + "\n\n## 译文\n\n"
      + (state.loading ? "正在进行本地翻译…"
        : state.error !== undefined ? "**翻译失败**\n\n" + literal(state.error)
        : literal(state.text)),
    actions,
  });
}

function Translate({ launchContext } = {}) {
  const text = launchContext?.text;
  if (typeof text !== "string" || !text.trim()) {
    return h(Detail, { markdown: "请在其他 App 中选中文字，再运行「本地翻译」。" });
  }
  return h(Result, { text, key: text });
}

module.exports.default = Translate;
