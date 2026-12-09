const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const source = fs.readFileSync(path.join(__dirname, "local-translate-view.js"), "utf8");
const binaryPath = path.join(require("node:os").homedir(), ".local", "bin", "local-translate");
const selectionSource = fs.readFileSync(path.join(__dirname, "local-translate.js"), "utf8");

async function capture(getSelectedText, options = {}) {
  const launches = [];
  const fallback = [];
  const messages = [];
  const module = { exports: {} };
  vm.runInNewContext(selectionSource, {
    module, __dirname,
    require(name) {
      if (name === "@raycast/api") return {
        getSelectedText,
        getFrontmostApplication: async () => ({ bundleId: "fixture.app" }),
        LaunchType: { UserInitiated: "userInitiated" },
        launchCommand: async options => { launches.push(options); },
        showHUD: async message => { messages.push(message); },
      };
      if (name === "node:child_process") return {
        execFile(binary, args, opts, callback) {
          fallback.push({ binary, args, opts });
          callback(options.fallbackError || null, options.fallbackText || "", options.fallbackStderr || "");
        },
      };
      return require(name);
    },
  });
  await module.exports.default();
  assert.equal(launches.length + messages.length, 1);
  if (launches.length) {
    assert.equal(launches[0].name, "local-translate-view");
    assert.equal(launches[0].type, "userInitiated");
  }
  return { context: launches[0]?.context, fallback, messages };
}

function setup(launchContext) {
  let current;
  const calls = [], copied = [];
  const api = {
    Action: "Action", Detail: "Detail", ActionPanel: "ActionPanel",
    getSelectedText: () => assert.fail("翻译页面不得重新读取选区"),
    Clipboard: { copy: async text => copied.push(text) },
    Keyboard: { Shortcut: { Common: { Copy: "cmd-shift-c" } } },
    Toast: { Style: { Success: "success" } }, showToast: async () => {},
  };
  const react = {
    createElement: (type, props, ...children) => ({ type, props: props || {}, children }),
    useState(initial) {
      const { states } = current;
      const index = current.index++;
      if (!(index in states)) states[index] = initial;
      return [states[index], next => { states[index] = next; }];
    },
    useEffect(effect) {
      if (!current.rendered) current.effects.push(effect);
    },
  };
  const module = { exports: {} };
  vm.runInNewContext(source, {
    module, __dirname,
    require(name) {
      if (name === "react") return react;
      if (name === "@raycast/api") return api;
      if (name === "node:child_process") return {
        execFile(binary, args, options, callback) {
          const call = { binary, args, options, callback, killed: false };
          calls.push(call);
          return { kill: () => { call.killed = true; } };
        },
      };
      return require(name);
    },
  });

  function mount(component, props) {
    const hooks = { states: [], index: 0, rendered: false, effects: [], cleanups: [] };
    return {
      render() {
        current = hooks;
        hooks.index = 0;
        const view = component(props);
        if (!hooks.rendered) {
          hooks.rendered = true;
          hooks.cleanups = hooks.effects.map(effect => effect());
        }
        return view;
      },
      unmount() { hooks.cleanups.forEach(cleanup => cleanup?.()); },
    };
  }
  return { root: mount(module.exports.default, { launchContext }), mount, calls, copied, api };
}

for (const text of ["root cause", "  First line.\nSecond line.\n\n第三行。  "]) {
  test("划词直接启动翻译，完整保留选区：" + JSON.stringify(text), async () => {
    let reads = 0;
    const { context, fallback } = await capture(async () => { reads++; return text; });
    assert.equal(reads, 1);
    assert.equal(fallback.length, 0);
    const { root, mount, calls, copied, api } = setup(context);
    const selection = root.render();
    assert.equal(selection.props.text, text);

    const result = mount(selection.type, selection.props);
    const loading = result.render();
    assert.equal(loading.props.isLoading, true);
    assert.match(loading.props.markdown, /## 原文/);
    assert.equal(calls.length, 1);
    assert.equal(calls[0].binary, binaryPath);
    assert.equal(calls[0].args.join(), "--no-config,auto");
    assert.equal(calls[0].options.input, text);
    calls[0].callback(null, "第一行\n第二行\n", "");
    const detail = result.render();
    assert.equal(detail.props.isLoading, false);
    assert.match(detail.props.markdown, /第一行  \n第二行/);
    assert.match(detail.props.markdown, /## 原文/);
    const copy = detail.props.actions.children.find(item => item?.props.title === "复制译文");
    await copy.props.onAction();
    assert.deepEqual(copied, ["第一行\n第二行"]);
    assert.equal(detail.props.actions.children.length, 1);
    assert.equal(detail.props.actions.children[0].props.title, "复制译文");
    result.unmount();
    assert.equal(calls[0].killed, true);
  });
}

for (const [selection, expected] of [
  ["", "没有读取到选中文字"], [" \n\t", "没有读取到选中文字"],
  [null, "没有读取到选中文字"],
  [new Error("getSelectedText (no selection) is not supported in Tinycast extensions."), "来源 App 未提供可读取的选区"],
  [new Error("getSelectedText (no target application) is not supported in Tinycast extensions."), "没有可读取的来源 App"],
  [new Error("getSelectedText without the Accessibility permission is not supported in Tinycast extensions."), "Tinycast 的权限状态"],
  [new Error("host unavailable"), "读取选区失败：host unavailable"],
]) {
  test("没有可读选区时仅显示 HUD，不打开翻译窗口：" + String(selection), async () => {
    const { context, messages } = await capture(async () => {
      if (selection instanceof Error) throw selection;
      return selection;
    });
    assert.equal(context, undefined);
    assert.equal(messages.length, 1);
    assert.ok(messages[0].includes(expected));
  });
}

test("网页宿主接口失败后由原生读取恢复选区", async () => {
  const text = "  Web selection.\nSecond line.  ";
  const { context, fallback } = await capture(async () => {
    throw new Error("getSelectedText (no selection) is not supported in Tinycast extensions.");
  }, { fallbackText: text });
  assert.equal(context.text, text);
  assert.equal(fallback.length, 1);
  assert.equal(fallback[0].binary, binaryPath);
  assert.equal(fallback[0].args.join(" "), "--capture-selection fixture.app");
  const { root } = setup(context);
  assert.equal(root.render().props.text, text);
});

test("来源 App 改变时不自动翻译其他选区", async () => {
  const { context, fallback, messages } = await capture(async () => "", {
    fallbackError: new Error("exit 1"),
    fallbackStderr: "来源 App 已改变，请在原 App 中重新触发。",
  });
  assert.equal(fallback.length, 1);
  assert.equal(context, undefined);
  assert.match(messages[0], /来源 App 已改变/);
});

test("权限与宿主错误不会触发原生回退", async () => {
  for (const reason of ["getSelectedText without the Accessibility permission", "no target application", "host unavailable"]) {
    const { context, fallback, messages } = await capture(async () => { throw new Error(reason); });
    assert.equal(context, undefined);
    assert.equal(messages.length, 1);
    assert.equal(fallback.length, 0);
  }
});

test("无有效原文的结果入口仅提示划词，不读取选区或启动推理", () => {
  for (const context of [undefined, null, {}, { text: "" }, { text: " \n\t" }, { text: 123 }]) {
    const { root, api, calls } = setup(context);
    const detail = root.render();
    assert.equal(detail.type, api.Detail);
    assert.match(detail.props.markdown, /请在其他 App 中选中文字/);
    assert.equal(detail.props.actions, undefined);
    assert.equal(calls.length, 0);
  }
});

test("连续触发分别传递各自的原文", async () => {
  const first = await capture(async () => "first");
  const second = await capture(async () => "second");
  assert.equal(setup(first.context).root.render().props.text, "first");
  assert.equal(setup(second.context).root.render().props.text, "second");
});

test("推理失败时保留原文和错误，不展示输入表单或复制按钮", async () => {
  const { context } = await capture(async () => "root cause");
  const { root, mount, calls, api } = setup(context);
  const selection = root.render();
  const result = mount(selection.type, selection.props);
  assert.equal(result.render().props.actions, undefined);
  calls[0].callback(new Error("exit 1"), "", "原文超出输入限制");
  const detail = result.render();
  assert.equal(detail.type, api.Detail);
  assert.equal(detail.props.isLoading, false);
  assert.match(detail.props.markdown, /原文超出输入限制/);
  assert.match(detail.props.markdown, /root cause/);
  assert.equal(detail.props.actions, undefined);
  result.unmount();
});

test("空白 stderr 仍显示有效的推理错误", async () => {
  const { context } = await capture(async () => "root cause");
  const { root, mount, calls } = setup(context);
  const selection = root.render();
  const result = mount(selection.type, selection.props);
  result.render();
  calls[0].callback(new Error("exit 1"), "", " \n");
  const detail = result.render();
  assert.match(detail.props.markdown, /exit 1/);
  assert.match(detail.props.markdown, /root cause/);
  assert.equal(detail.props.actions, undefined);
  result.unmount();
});

test("取消翻译时终止推理进程", async () => {
  const { context } = await capture(async () => "hello");
  const { root, mount, calls } = setup(context);
  const selection = root.render();
  const result = mount(selection.type, selection.props);
  result.render();
  result.unmount();
  assert.equal(calls[0].killed, true);
});


test("独立 CLI 未安装时显示安装提示", async () => {
  const missing = Object.assign(new Error("spawn failed"), { code: "ENOENT" });
  const captured = await capture(async () => "", { fallbackError: missing });
  assert.match(captured.messages[0], /请先安装独立的 LocalTranslate CLI/);
  const { root, mount, calls } = setup({ text: "hello" });
  const selection = root.render();
  const result = mount(selection.type, selection.props);
  result.render();
  calls[0].callback(missing, "", "");
  assert.match(result.render().props.markdown, /请先安装独立的 LocalTranslate CLI/);
});
