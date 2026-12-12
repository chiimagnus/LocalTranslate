const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const source = fs.readFileSync(path.join(__dirname, "local-translate-view.js"), "utf8");
const binaryPath = path.join(require("node:os").homedir(), ".local", "bin", "local-translate");
const selectionSource = fs.readFileSync(path.join(__dirname, "local-translate.js"), "utf8");
const managedSource = fs.readFileSync(path.join(__dirname, "managed-process.js"), "utf8");

function fakeTimers() {
  const pending = new Map();
  let next = 0;
  return {
    pending,
    setInterval(callback, delay) {
      assert.equal(delay, 750);
      const id = ++next;
      pending.set(id, callback);
      return id;
    },
    clearInterval(id) { pending.delete(id); },
    tick() { for (const callback of [...pending.values()]) callback(); },
  };
}

function loadModule(source, requireModule, timers = fakeTimers()) {
  const module = { exports: {} };
  vm.runInNewContext(source, {
    module, __dirname, setInterval: timers.setInterval, clearInterval: timers.clearInterval,
    require(name) {
      if (name === "./managed-process") return loadModule(managedSource, requireModule, timers);
      return requireModule(name);
    },
  });
  return module.exports;
}

async function capture(text = "", options = {}) {
  const launches = [];
  const reads = [];
  const messages = [];
  const command = loadModule(selectionSource, name => {
      if (name === "@raycast/api") return {
        getFrontmostApplication: async () => {
          if (options.sourceError) throw options.sourceError;
          return options.source === undefined ? { bundleId: "fixture.app" } : options.source;
        },
        LaunchType: { UserInitiated: "userInitiated" },
        launchCommand: async options => { launches.push(options); },
        showHUD: async message => { messages.push(message); },
      };
      if (name === "node:child_process") return {
        execFile(binary, args, opts, callback) {
          reads.push({ binary, args, opts });
          callback(options.error || null, text, options.stderr || "");
        },
      };
      return require(name);
  });
  await command.default();
  assert.equal(launches.length + messages.length, 1);
  if (launches.length) {
    assert.equal(launches[0].name, "local-translate-view");
    assert.equal(launches[0].type, "userInitiated");
  }
  return { context: launches[0]?.context, reads, messages };
}

function setup(launchContext) {
  let current;
  const calls = [], copied = [], toasts = [];
  const timers = fakeTimers();
  const api = {
    Action: "Action", Detail: "Detail", ActionPanel: "ActionPanel",
    Clipboard: { copy: async text => copied.push(text) },
    Icon: { CopyClipboard: "copy", Speaker: "speaker", Stop: "stop" },
    Toast: { Style: { Success: "success", Failure: "failure" } }, showToast: async toast => { toasts.push(toast); },
  };
  const react = {
    createElement: (type, props, ...children) => ({ type, props: props || {}, children }),
    useState(initial) {
      const { states } = current;
      const index = current.index++;
      if (!(index in states)) states[index] = initial;
      return [states[index], next => { states[index] = next; }];
    },
    useRef(initial) {
      const { states } = current;
      const index = current.index++;
      if (!(index in states)) states[index] = { current: initial };
      return states[index];
    },
    useLayoutEffect(effect) {
      if (!current.rendered) current.effects.push(effect);
    },
  };
  const command = loadModule(source, name => {
      if (name === "react") return react;
      if (name === "@raycast/api") return api;
      if (name === "node:child_process") return {
        execFile(binary, args, options, callback) {
          const call = { binary, args, options, callback, killed: false, signals: [] };
          calls.push(call);
          return { kill(signal = "SIGTERM") {
            call.signals.push(signal);
            if (signal === "SIGTERM") call.killed = true;
            return true;
          } };
        },
      };
      return require(name);
  }, timers);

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
  return { root: mount(command.default, { launchContext }), mount, calls, copied, toasts, api, timers };
}

for (const text of ["root cause", "  First line.\nSecond line.\n\n第三行。  "]) {
  test("划词直接启动翻译，完整保留选区：" + JSON.stringify(text), async () => {
    const { context, reads } = await capture(text);
    assert.equal(reads.length, 1);
    assert.equal(reads[0].binary, binaryPath);
    assert.equal(reads[0].args.join(" "), "--managed --capture-selection fixture.app");
    const { root, mount, calls, copied, api } = setup(context);
    const selection = root.render();
    assert.equal(selection.props.text, text);

    const result = mount(selection.type, selection.props);
    const loading = result.render();
    assert.equal(loading.props.isLoading, true);
    assert.ok(loading.props.markdown.indexOf("## 原文") < loading.props.markdown.indexOf("## 译文"));
    assert.equal(calls.length, 1);
    assert.equal(calls[0].binary, binaryPath);
    assert.equal(calls[0].args.join(), "--managed,--no-config,auto");
    assert.equal(calls[0].options.input, text);
    calls[0].callback(null, "第一行\n第二行\n", "");
    const detail = result.render();
    assert.equal(detail.props.isLoading, false);
    assert.match(detail.props.markdown, /第一行  \n第二行/);
    assert.ok(detail.props.markdown.indexOf("## 原文") < detail.props.markdown.indexOf("## 译文"));
    const copy = detail.props.actions.children.find(item => item?.props.title === "复制译文");
    await copy.props.onAction();
    assert.deepEqual(copied, ["第一行\n第二行"]);
    const original = detail.props.actions.children.find(item => item?.props.title === "复制原文");
    await original.props.onAction();
    assert.deepEqual(copied, ["第一行\n第二行", text]);
    assert.equal(detail.props.actions.children.filter(Boolean).length, 4);
    assert.equal(detail.props.actions.children[0].props.title, "复制译文");
    result.unmount();
    assert.equal(calls[0].killed, false);
  });
}

for (const text of ["", " \n\t"]) {
  test("空选区仅显示 HUD，不打开翻译窗口：" + JSON.stringify(text), async () => {
    const { context, reads, messages } = await capture(text);
    assert.equal(context, undefined);
    assert.equal(reads.length, 1);
    assert.match(messages[0], /没有读取到选中文字/);
  });
}

test("原生读取失败直接报告真实错误，不启动翻译", async () => {
  for (const reason of [
    "来源 App 未提供可读取的选区。",
    "来源 App 已改变，请在原 App 中重新触发。",
    "本地读取程序没有辅助功能权限。",
    "无法唯一确认当前网页的选区。",
  ]) {
    const { context, reads, messages } = await capture("", {
      error: new Error("exit 1"), stderr: reason,
    });
    assert.equal(context, undefined);
    assert.equal(reads.length, 1);
    assert.equal(messages[0], reason);
  }
});

test("原生读取超时且 stderr 为空白时仍报告错误", async () => {
  const { context, reads, messages } = await capture("", {
    error: new Error("selection timed out"), stderr: " \n",
  });
  assert.equal(context, undefined);
  assert.equal(reads.length, 1);
  assert.equal(messages[0], "selection timed out");
});

test("没有有效来源 App 时不启动原生读取", async () => {
  for (const options of [{ source: null }, { source: {} }, { sourceError: new Error("host unavailable") }]) {
    const { context, reads, messages } = await capture("", options);
    assert.equal(context, undefined);
    assert.equal(reads.length, 0);
    assert.match(messages[0], /没有可读取的来源 App/);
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
  const first = await capture("first");
  const second = await capture("second");
  assert.equal(setup(first.context).root.render().props.text, "first");
  assert.equal(setup(second.context).root.render().props.text, "second");
});

test("推理失败时保留原文操作，仅隐藏译文操作", async () => {
  const { context } = await capture("root cause");
  const { root, mount, calls, api } = setup(context);
  const selection = root.render();
  const result = mount(selection.type, selection.props);
  assert.equal(result.render().props.actions.children.filter(Boolean).length, 2);
  calls[0].callback(new Error("exit 1"), "", "原文超出输入限制");
  const detail = result.render();
  assert.equal(detail.type, api.Detail);
  assert.equal(detail.props.isLoading, false);
  assert.match(detail.props.markdown, /原文超出输入限制/);
  assert.match(detail.props.markdown, /root cause/);
  assert.deepEqual(Array.from(detail.props.actions.children.filter(Boolean), item => item.props.title), ["复制原文", "朗读原文"]);
  result.unmount();
});

test("空白 stderr 仍显示有效的推理错误", async () => {
  const { context } = await capture("root cause");
  const { root, mount, calls } = setup(context);
  const selection = root.render();
  const result = mount(selection.type, selection.props);
  result.render();
  calls[0].callback(new Error("exit 1"), "", " \n");
  const detail = result.render();
  assert.match(detail.props.markdown, /exit 1/);
  assert.match(detail.props.markdown, /root cause/);
  assert.deepEqual(Array.from(detail.props.actions.children.filter(Boolean), item => item.props.title), ["复制原文", "朗读原文"]);
  result.unmount();
});

test("取消翻译时终止推理进程", async () => {
  const { context } = await capture("hello");
  const { root, mount, calls, timers } = setup(context);
  const selection = root.render();
  const result = mount(selection.type, selection.props);
  result.render();
  timers.tick();
  assert.deepEqual(calls[0].signals, ["SIGURG"]);
  result.unmount();
  assert.equal(calls[0].killed, true);
  assert.equal(timers.pending.size, 0);
  timers.tick();
  assert.deepEqual(calls[0].signals, ["SIGURG", "SIGTERM"]);
  calls[0].callback(null, "late result", "");
  assert.equal(result.render().props.isLoading, true);
});


test("独立 CLI 未安装时显示安装提示", async () => {
  const missing = Object.assign(new Error("spawn failed"), { code: "ENOENT" });
  const captured = await capture("", { error: missing });
  assert.match(captured.messages[0], /请先安装独立的 LocalTranslate CLI/);
  const { root, mount, calls } = setup({ text: "hello" });
  const selection = root.render();
  const result = mount(selection.type, selection.props);
  result.render();
  calls[0].callback(missing, "", "");
  assert.match(result.render().props.markdown, /请先安装独立的 LocalTranslate CLI/);
});

test("四项操作均使用 Command 加单个字母，朗读可停止、切换、结束和关闭", async () => {
  const { root, mount, calls, toasts } = setup({ text: "Hello world." });
  const selection = root.render();
  const result = mount(selection.type, selection.props);
  function action(title) {
    const item = result.render().props.actions.children.find(item => item?.props.title === title);
    assert.ok(item, title);
    return item.props;
  }
  assert.equal(action("复制原文").shortcut?.key, "d");
  assert.equal(action("朗读原文").shortcut?.key, "l");
  async function start(title, input) {
    await action(title).onAction();
    const playback = calls.at(-1);
    assert.equal(playback.binary, binaryPath);
    assert.deepEqual(Array.from(playback.args), ["--managed", "--speak"]);
    assert.equal(playback.options.input, input);
    return playback;
  }

  const original = await start("朗读原文", "Hello world.");
  assert.equal(action("停止朗读原文").shortcut?.key, "l");
  await action("停止朗读原文").onAction();
  assert.equal(original.killed, true);
  original.callback(new Error("cancelled"), "", "");
  assert.equal(toasts.length, 0);
  calls[0].callback(null, "你好，世界。\n", "");
  const shortcuts = result.render().props.actions.children.filter(item => item?.props.shortcut).map(item => {
    const { modifiers, key } = item.props.shortcut;
    return [...modifiers].sort().join("+") + "+" + key;
  });
  assert.deepEqual(Array.from(shortcuts), ["cmd+c", "cmd+d", "cmd+r", "cmd+l"]);
  const previous = await start("朗读原文", "Hello world.");
  const translation = await start("朗读译文", "你好，世界。");
  assert.equal(previous.killed, true);
  previous.callback(new Error("cancelled"), "", "");
  action("停止朗读译文");
  translation.callback(null, "", "");
  action("朗读译文");
  const failed = await start("朗读译文", "你好，世界。");
  failed.callback(new Error("voice unavailable"), "", "missing voice");
  assert.equal(toasts[0].style, "failure");
  assert.match(toasts[0].message, /missing voice/);

  await action("朗读原文").onAction();
  const checking = calls.at(-1);
  await action("停止朗读原文").onAction();
  assert.equal(checking.killed, true);
  const count = calls.length;
  checking.callback(null, "", "");
  assert.equal(calls.length, count);
  assert.equal(toasts.length, 1);

  await action("朗读译文").onAction();
  const missing = calls.at(-1);
  const beforeMissing = calls.length;
  missing.callback(new Error("exit 1"), "", "请下载 Lilian Premium");
  assert.equal(calls.length, beforeMissing);
  assert.equal(toasts[1].style, "failure");
  assert.match(toasts[1].message, /Lilian.*Premium/);
  action("朗读译文");

  const last = await start("朗读原文", "Hello world.");
  result.unmount();
  assert.equal(last.killed, true);
  last.callback(new Error("cancelled"), "", "");
  assert.equal(toasts.length, 2);
});

test("进程正常结束、租约失联及主动取消均停止续约", () => {
  const timers = fakeTimers();
  let completion;
  const signals = [];
  const completed = [];
  const managed = loadModule(managedSource, name => name === "node:child_process" ? {
    execFile(binary, args, options, callback) {
      completion = callback;
      return { kill(signal = "SIGTERM") { signals.push(signal); return true; } };
    },
  } : require(name), timers);
  let job = managed.runManaged(["--speak"], { input: "hello" }, (...args) => completed.push(args));
  timers.tick();
  assert.deepEqual(signals, ["SIGURG"]);
  completion(null, "", "");
  assert.equal(timers.pending.size, 0);
  job.cancel();
  assert.deepEqual(signals, ["SIGURG"]);
  assert.equal(completed.length, 1);
  job = managed.runManaged(["--speak"], { input: "hello" }, (...args) => completed.push(args));
  const expired = Object.assign(new Error("exit 125"), { code: 125 });
  completion(expired, "", "");
  assert.equal(timers.pending.size, 0);
  assert.match(managed.processError(expired, "", ""), /失去连接/);
  assert.equal(completed.length, 2);
  job = managed.runManaged(["--speak"], { input: "hello" }, (...args) => completed.push(args));
  job.cancel();
  completion(null, "", "");
  assert.equal(timers.pending.size, 0);
  assert.equal(completed.length, 2);
  assert.equal(signals.at(-1), "SIGTERM");
});
