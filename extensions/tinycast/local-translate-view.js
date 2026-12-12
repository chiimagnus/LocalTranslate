const React = require("react");
const { Action, ActionPanel, Clipboard, Detail, Icon, Toast, showToast } = require("@raycast/api");
const { runManaged, processError } = require("./managed-process");
const h = React.createElement;

function Result({ text }) {
  const [state, setState] = React.useState({ loading: true });
  const [speaking, setSpeaking] = React.useState(null);
  const speech = React.useRef(null);
  React.useLayoutEffect(() => {
    // Text travels through stdin, not the process arguments or a temporary file.
    const job = runManaged(["--no-config", "auto"], {
      input: text, encoding: "utf8", timeout: 240000,
    }, (error, stdout, stderr) => {
      setState(error
        ? { error: processError(error, stderr, "本地翻译失败") }
        : { text: String(stdout).replace(/\n$/, "") });
    });
    return () => {
      job.cancel();
      const current = speech.current;
      speech.current = null;
      current?.job.cancel();
    };
  }, [text]);

  const copy = async (label, value) => {
    await Clipboard.copy(value);
    await showToast({ style: Toast.Style.Success, title: "已复制" + label });
  };

  function toggleSpeech(label, value) {
    const previous = speech.current;
    speech.current = null;
    previous?.job.cancel();
    if (previous?.label === label) {
      setSpeaking(null);
      return;
    }

    const current = { label, job: null };
    speech.current = current;
    setSpeaking(label);
    current.job = runManaged(["--speak"], { input: value, encoding: "utf8" }, (error, stdout, stderr) => {
      if (speech.current !== current) return;
      speech.current = null;
      setSpeaking(null);
      if (error) {
        void showToast({
          style: Toast.Style.Failure, title: "朗读失败",
          message: processError(error, stderr, "本地朗读失败"),
        });
      }
    });
  }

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
    state.text !== undefined ? copyAction("译文", state.text, { modifiers: ["cmd"], key: "c" }) : null,
    copyAction("原文", text, { modifiers: ["cmd"], key: "d" }),
    state.text !== undefined ? speechAction("译文", state.text, { modifiers: ["cmd"], key: "r" }) : null,
    speechAction("原文", text, { modifiers: ["cmd"], key: "l" }),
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
