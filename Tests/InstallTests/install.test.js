const assert = require("node:assert/strict");
const { spawn, spawnSync } = require("node:child_process");
const { setTimeout: delay } = require("node:timers/promises");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const repo = path.resolve(__dirname, "../..");
const metalFile = "mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib";
const marker = "# Managed by LocalTranslate";
const targetNames = ["runtime", "local-translate"];
const fakeBinary = `#!/bin/sh
root="$(cd -P "$(dirname "$0")" && pwd)"
printf '%s\n' "$root" "$@"
cat "$root/${metalFile}"
`;

function write(file, data, mode) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data, { mode });
}

function snapshot(root) {
  const stat = fs.lstatSync(root);
  if (stat.isSymbolicLink()) return fs.readlinkSync(root);
  return {
    mode: stat.mode,
    value: stat.isDirectory()
      ? Object.fromEntries(fs.readdirSync(root).map(name => [name, snapshot(path.join(root, name))]))
      : fs.readFileSync(root),
  };
}

function fixture(context, old = [], { empty = false } = {}) {
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "chii-install-test-"));
  context.after(() => fs.rmSync(scratch, { recursive: true, force: true }));
  const home = path.join(scratch, "isolated HOME");
  const source = path.join(scratch, "fixture repo");
  const shim = path.join(scratch, "shim");
  const data = path.join(home, ".local/share/local-translate");
  const bin = path.join(home, ".local/bin");
  const runtime = path.join(data, "runtime");
  const launcher = path.join(bin, "local-translate");
  const lock = path.join(data, ".install-lock");
  const sentinel = path.join(home, "outside target", "keep");
  write(sentinel, "outside\n");
  if (!empty) {
    for (const directory of [data, bin]) {
      write(path.join(directory, "unrelated", "keep"), "keep\n");
    }
  }
  if (old.includes("runtime")) {
    write(path.join(runtime, "local-translate"), fakeBinary, 0o751);
    write(path.join(runtime, metalFile), "old metal\n");
    write(path.join(runtime, "old-only"), "keep on failure\n");
  }
  if (old.includes("local-translate")) {
    write(launcher, `#!/bin/sh\n${marker}\nexec "$HOME/.local/share/local-translate/runtime/local-translate" "$@"\n`, 0o751);
  }
  for (const name of ["Makefile", "scripts/install.sh"]) {
    write(path.join(source, name), fs.readFileSync(path.join(repo, name)));
  }

  write(path.join(shim, "make"), `#!/bin/bash
set -eu
source "$HOOKS"
[[ "$1" == --no-print-directory && "$2" == -C && "$4" == build && "$5" == OUTPUT=* ]]
set -- "\${5#OUTPUT=}"
event build
printf 'fake build\n' >> "$BUILD_LOG"
if [[ "$BUILD_MODE" != missing-binary ]]; then
  /bin/cat > "$1/local-translate" <<'BINARY'
${fakeBinary}BINARY
  if [[ "$BUILD_MODE" != non-executable ]]; then
    chmod 755 "$1/local-translate"
  fi
fi
mkdir -p "$1/mlx-swift_Cmlx.bundle/Contents/Resources" "$1/other.bundle"
printf 'not the required library\n' > "$1/other.bundle/default.metallib"
if [[ "$BUILD_MODE" == empty-metal ]]; then
  touch "$1/${metalFile}"
elif [[ "$BUILD_MODE" != missing-metal ]]; then
  printf 'new metal\n' > "$1/${metalFile}"
fi
if [[ "$BUILD_MODE" == late-launcher ]]; then
  printf 'external launcher\n' > "$LAUNCHER"
fi
if [[ "$BUILD_MODE" == fail ]]; then
  exit 23
fi
if [[ "$BUILD_MODE" == linked-bundle ]]; then
  /bin/mv "$1/mlx-swift_Cmlx.bundle" "$BUILD_LOG.bundle"
  ln -s "$BUILD_LOG.bundle" "$1/mlx-swift_Cmlx.bundle"
fi
`, 0o755);

  write(path.join(shim, "hooks"), `
event() {
  if [[ "$1" == "$INJECT_AT" ]]; then
    echo "$1" > "$EVENT_LOG"
    case "$INJECT_ACTION" in
      pause)
        until [[ -f "$EVENT_LOG.resume" ]]; do sleep 0.02; done
        ;;
      group-*) kill -"\${INJECT_ACTION#group-}" 0 ;;
      HUP|INT|TERM) kill -"$INJECT_ACTION" "$PPID" ;;
      ENOSPC) echo "injected ENOSPC: $1" >&2; exit 28 ;;
      collision-file) echo "foreign" > "$COLLISION_TARGET" ;;
      collision-directory)
        /bin/mkdir "$COLLISION_TARGET"
        echo "foreign" > "$COLLISION_TARGET/keep"
        ;;
      collision-link) ln -s "$COLLISION_REFERENT" "$COLLISION_TARGET" ;;
    esac
  fi
}

before_move() {
  local operation="$1"
  event "before:$operation"
  printf '%s\\n' "$operation" >> "$MOVE_LOG"
  if [[ "$BUILD_MODE" == launcher-collision && "$operation" == publish:local-translate ]]; then
    mkdir "$LAUNCHER"
    printf 'foreign directory\\n' > "$LAUNCHER/keep"
  fi
  if [[ "$BUILD_MODE" == backup-race && "$operation" == backup:local-translate ]]; then
    printf 'external replacement\\n' > "$LAUNCHER.foreign"
    /bin/mv -f "$LAUNCHER.foreign" "$LAUNCHER"
  fi
  case ",$FAIL_MOVES," in
    *,"$operation",*)
      if ! grep -Fxq "$operation" "$FAIL_LOG"; then
        printf '%s\\n' "$operation" >> "$FAIL_LOG"
        printf 'injected %s\\n' "$operation" >&2
        exit 91
      fi
      ;;
  esac
}
`);

  write(path.join(shim, "mv"), `#!/bin/bash
set -eu
source "$HOOKS"
[[ $# == 3 && "$1" == -n ]]
name="$(basename "$2")"
case "$2" in
  */previous/*) phase=restore ;;
  *)
    case "$3" in
      */previous/) phase=backup ;;
      */.runtime.*/|*/.local-translate.*//) phase=retract ;;
      *) phase=publish ;;
    esac
    ;;
esac
operation="$phase:$name"
before_move "$operation"
/bin/mv "$@"
event "after:$operation"
`, 0o755);

  write(path.join(shim, "ln"), `#!/bin/bash
set -eu
source "$HOOKS"
if [[ "$1" != -P ]]; then exec /bin/ln "$@"; fi
case "$2" in
  */previous/*) phase=restore ;;
  *) phase=publish ;;
esac
operation="$phase:$(basename "$2")"
before_move "$operation"
/bin/ln "$@"
event "after:$operation"
`, 0o755);

  write(path.join(shim, "mkdir"), `#!/bin/bash
set -eu
source "$HOOKS"
/bin/mkdir "$@"
if [[ "$#" == 1 && "$1" == */.install-lock ]]; then
  event after:lock
  if [[ "$BUILD_MODE" == cancel-lock ]]; then kill -TERM "$PPID"; fi
fi
`, 0o755);

  write(path.join(shim, "mktemp"), `#!/bin/bash
set -eu
source "$HOOKS"
name="$(basename "\${@: -1}")"
point="mktemp:\${name%.XXXXXX}"
event "before:$point"
work="$(/usr/bin/mktemp "$@")"
event "after:$point"
echo "$work"
`, 0o755);

  write(path.join(shim, "cat"), `#!/bin/bash
set -eu
source "$HOOKS"
if [[ $# == 0 && "$INJECT_AT" == wrapper ]]; then
  echo '#!partial write'
  event wrapper
fi
exec /bin/cat "$@"
`, 0o755);

  write(path.join(shim, "rm"), `#!/bin/bash
set -eu
source "$HOOKS"
if [[ "$1" == -f && "$2" == */local-translate ]]; then
  before_move retract:local-translate
  /bin/rm "$@"
  event after:retract:local-translate
  exit
fi
if [[ -n "$INJECT_AT" ]]; then event "remove:$(basename "\${@: -1}" | sed -E 's/\\.[^.]+$//')"; fi
exec /bin/rm "$@"
`, 0o755);

  const env = {
    HOME: home,
    PATH: [shim, path.dirname(process.execPath), "/usr/bin", "/bin"].join(path.delimiter),
    BUILD_LOG: path.join(scratch, "build.log"),
    MOVE_LOG: path.join(scratch, "move.log"),
    FAIL_LOG: path.join(scratch, "fail.log"),
    LAUNCHER: launcher,
    HOOKS: path.join(shim, "hooks"),
    EVENT_LOG: path.join(scratch, "event.log"),
  };
  write(env.FAIL_LOG, "");
  const log = file => fs.existsSync(file) ? fs.readFileSync(file, "utf8").trim().split("\n").filter(Boolean) : [];

  function invocation({ fail = "", build = "", args = [], at = "", action = "", cwd = source, entry, extra = {} } = {}) {
    const installer = entry ?? path.join(source, "scripts/install.sh");
    const command = [installer, ...args];
    return [command, {
      cwd,
      env: { ...env, FAIL_MOVES: fail, BUILD_MODE: build, INJECT_AT: at, INJECT_ACTION: action, ...extra },
    }];
  }

  function run(options) {
    const [args, settings] = invocation(options);
    const result = spawnSync("/bin/bash", args, {
      ...settings,
      encoding: "utf8",
      timeout: 15000,
    });
    assert.ifError(result.error);
    assert.equal(result.signal, null);
    return result;
  }

  function start(options) {
    const [args, settings] = invocation(options);
    const child = spawn("/bin/bash", args, { ...settings, detached: true, stdio: ["ignore", "pipe", "pipe"] });
    const result = { stdout: "", stderr: "" };
    for (const stream of ["stdout", "stderr"]) {
      child[stream].setEncoding("utf8").on("data", chunk => { result[stream] += chunk; });
    }
    const killGroup = () => {
      try { process.kill(-child.pid, "SIGKILL"); }
      catch (error) { if (error.code !== "ESRCH") throw error; }
    };
    const done = new Promise((resolve, reject) => {
      child.on("error", reject);
      child.on("close", (status, signal) => resolve({ ...result, status, signal }));
    });
    const deadline = setTimeout(killGroup, 15000);
    done.then(() => clearTimeout(deadline), () => clearTimeout(deadline));
    context.after(async () => {
      if (child.exitCode === null && child.signalCode === null) killGroup();
      await done;
    });
    return { done, signal: signal => process.kill(-child.pid, signal) };
  }

  return {
    scratch, home, source, shim, env, data, bin, runtime, launcher, lock, sentinel, run, start,
    event: () => log(env.EVENT_LOG),
    resume: () => write(`${env.EVENT_LOG}.resume`, ""),
    builds: () => log(env.BUILD_LOG), moves: () => log(env.MOVE_LOG),
    faults: () => log(env.FAIL_LOG),
    execute(file) {
      const result = spawnSync(file, ["zh", "two words"], { env, encoding: "utf8", timeout: 5000 });
      assert.ifError(result.error);
      assert.equal(result.status, 0, result.stderr);
      assert.equal(result.stdout, `${fs.realpathSync(runtime)}\nzh\ntwo words\nnew metal\n`);
    },
  };
}

function assertFailed(result, message) {
  assert.notEqual(result.status, 0, result.stdout);
  assert.match(result.stderr, message);
  assert.doesNotMatch(result.stdout, /installed /);
}

function assertClean(install) {
  assert.deepEqual(fs.readdirSync(install.data), ["runtime", "unrelated"]);
  assert.deepEqual(fs.readdirSync(install.bin), ["local-translate", "unrelated"]);
  assert.equal(fs.readFileSync(install.sentinel, "utf8"), "outside\n");
}

async function waitAt(install, point) {
  for (let attempt = 0; attempt < 250 && !install.event().length; attempt += 1) await delay(20);
  assert.deepEqual(install.event(), [point]);
}

for (const old of [[], targetNames]) {
  test(old.length ? "upgrade publishes a runnable CLI" : "first install publishes a runnable CLI", context => {
    const install = fixture(context, old);
    const result = install.run();
    assert.equal(result.status, 0, result.stderr);
    assertClean(install);
    assert.equal(fs.statSync(install.runtime).mode & 0o777, 0o700);
    assert.equal(fs.existsSync(path.join(install.runtime, "old-only")), false);
    install.execute(install.launcher);
  });
}

test("first install creates missing parents", context => {
  const install = fixture(context, [], { empty: true });
  const result = install.run();
  assert.equal(result.status, 0, result.stderr);
  install.execute(install.launcher);
});

for (const [mode, names] of [["standalone", targetNames]]) {
  for (let mask = 0; mask < 2 ** names.length; mask += 1) {
    const old = names.filter((name, index) => mask & (1 << index));
    for (const point of names) {
      test(`${mode}: publish failure at ${point} with old ${old.join(", ") || "none"}`, context => {
        const install = fixture(context, old);
        const before = snapshot(install.home);
        const fault = `publish:${point}`;
        assertFailed(install.run({ fail: fault }), /Could not publish/);
        assert.deepEqual(install.faults(), [fault]);
        const expected = [];
        const attempted = names.slice(0, names.indexOf(point) + 1);
        for (const name of attempted) {
          if (old.includes(name)) expected.push(`backup:${name}`);
          expected.push(`publish:${name}`);
        }
        for (const name of attempted.reverse()) {
          if (name !== point) expected.push(`retract:${name}`);
          if (old.includes(name)) expected.push(`restore:${name}`);
        }
        assert.deepEqual(install.moves(), expected);
        assert.deepEqual(snapshot(install.home), before);
      });
    }
  }
}

for (const point of targetNames) {
  test(`install: backup failure at ${point} preserves the old installation`, context => {
    const install = fixture(context, targetNames);
    const before = snapshot(install.home);
    const fault = `backup:${point}`;
    assertFailed(install.run({ fail: fault }), /Could not back up/);
    assert.deepEqual(install.faults(), [fault]);
    assert.deepEqual(snapshot(install.home), before);
  });
}


for (const [build, message] of [
  ["fail", null], ["missing-binary", /Missing staged executable/], ["non-executable", /Missing staged executable/],
  ["missing-metal", /Missing staged Metal library/], ["empty-metal", /Missing staged Metal library/],
]) {
  test(`install: ${build} does not enter publication`, context => {
    const install = fixture(context, targetNames);
    const before = snapshot(install.home);
    const result = install.run({ build });
    if (message) assertFailed(result, message);
    else assert.equal(result.status, 23);
    assert.deepEqual(install.builds(), ["fake build"]);
    assert.deepEqual(install.moves(), []);
    assert.deepEqual(snapshot(install.home), before);
  });
}


for (const kind of ["file", "directory", "marked symlink target", "dangling symlink"]) {
  test(`refuses a foreign launcher (${kind}) without touching existing installations`, context => {
    const install = fixture(context, ["runtime"]);
    if (kind === "file") write(install.launcher, "foreign\n", 0o755);
    if (kind === "directory") write(path.join(install.launcher, "keep"), "foreign\n");
    if (kind === "marked symlink target") {
      write(install.sentinel, `${marker}\n`);
      fs.symlinkSync(install.sentinel, install.launcher);
    }
    if (kind === "dangling symlink") fs.symlinkSync(`${install.sentinel}-absent`, install.launcher);
    const before = snapshot(install.home);
    for (const mode of ["standalone"]) {
      assertFailed(install.run(), /unrelated command/);
      assert.deepEqual(snapshot(install.home), before);
    }
    assert.deepEqual(install.builds(), []);
    assert.deepEqual(install.moves(), []);
  });
}

test("foreign launcher created during preparation is not overwritten", context => {
  const install = fixture(context, ["runtime"]);
  const before = snapshot(install.runtime);
  assertFailed(install.run({ build: "late-launcher" }), /unrelated command/);
  assert.equal(fs.readFileSync(install.launcher, "utf8"), "external launcher\n");
  assert.deepEqual(snapshot(install.runtime), before);
  assert.deepEqual(install.moves(), ["backup:runtime", "publish:runtime", "retract:runtime", "restore:runtime"]);
  assertClean(install);
});

for (const managed of [false, true]) {
  test(`late launcher directory collision with ${managed ? "a backed up" : "no previous"} launcher`, context => {
    const old = managed ? targetNames : ["runtime"];
    const install = fixture(context, old);
    const runtimeBefore = snapshot(install.runtime);
    const launcherBefore = managed ? snapshot(install.launcher) : null;
    const result = install.run({ build: "launcher-collision" });
    assertFailed(result, /Could not publish/);
    assert.deepEqual(fs.readdirSync(install.launcher), ["keep"]);
    assert.equal(fs.readFileSync(path.join(install.launcher, "keep"), "utf8"), "foreign directory\n");
    assert.deepEqual(snapshot(install.runtime), runtimeBefore);
    const work = fs.readdirSync(install.bin).filter(name => name.startsWith("."));
    if (managed) {
      assert.equal(work.length, 1);
      const recovery = path.join(install.bin, work[0]);
      assert.ok(result.stderr.includes(fs.realpathSync(recovery)));
      assert.deepEqual(snapshot(path.join(recovery, "previous/local-translate")), launcherBefore);
    } else {
      assert.deepEqual(work, []);
    }
  });
}


test("busy lock and invalid internal paths are left untouched", context => {
  const install = fixture(context, targetNames);
  write(path.join(install.lock, "keep"), "other installer\n");
  const before = snapshot(install.home);
  assertFailed(install.run(), /Could not acquire installation lock/);
  assertFailed(install.run({ args: [path.dirname(install.sentinel), "unexpected"] }),
    /Usage: make install/);
  assert.deepEqual(install.builds(), []);
  assert.deepEqual(install.moves(), []);
  assert.deepEqual(snapshot(install.home), before);
});



test("launcher replaced just before backup is restored without overwrite", context => {
  const install = fixture(context, targetNames);
  const beforeRuntime = snapshot(install.runtime);
  assertFailed(install.run({ build: "backup-race" }), /unrelated command/);
  assert.equal(fs.readFileSync(install.launcher, "utf8"), "external replacement\n");
  assert.deepEqual(snapshot(install.runtime), beforeRuntime);
  assertClean(install);
});

for (const mode of ["standalone"]) {
  test(`${mode}: cancellation during lock acquisition releases the owned lock`, context => {
    const install = fixture(context, targetNames);
    const before = snapshot(install.home);
    const result = install.run({ build: "cancel-lock" });
    assert.equal(result.status, 143, result.stderr);
    assert.equal(fs.existsSync(install.lock), false);
    assert.deepEqual(snapshot(install.home), before);
    assert.deepEqual(install.builds(), []);
  });
}

for (const owner of ["standalone"]) {
  for (const contender of ["standalone"]) {
    test(`lock: ${owner} excludes ${contender} until publication finishes`, async context => {
      const install = fixture(context, targetNames);
      const before = snapshot(install.home);
      const first = install.start({ at: "build", action: "pause" });
      await waitAt(install, "build");
      const held = snapshot(install.home);
      assert.ok(fs.lstatSync(install.lock).isDirectory());
      assertFailed(install.run(), /Could not acquire installation lock/);
      assert.deepEqual(snapshot(install.home), held);
      install.resume();
      const result = await first.done;
      assert.equal(result.status, 0, result.stderr);
      assert.deepEqual(install.builds(), ["fake build"]);
      assert.notDeepEqual(snapshot(install.home), before);
      assertClean(install);
      install.execute(install.launcher);
      assert.equal(install.run().status, 0);
    });
  }
}


test("lock: a contender is excluded during rollback, then can publish", async context => {
  const install = fixture(context, targetNames);
  const before = snapshot(install.home);
  const at = "before:restore:local-translate";
  const first = install.start({ fail: "publish:local-translate", at, action: "pause" });
  await waitAt(install, at);
  assert.equal(fs.existsSync(install.launcher), false);
  const held = snapshot(install.home);
  assertFailed(install.run(), /Could not acquire installation lock/);
  assert.deepEqual(snapshot(install.home), held);
  first.signal("SIGTERM");
  install.resume();
  assertFailed(await first.done, /Could not publish/);
  assert.deepEqual(snapshot(install.home), before);
  assert.equal(install.run().status, 0);
  install.execute(install.launcher);
});

test("lock: SIGKILL leaves the owner lock and backups for manual recovery", async context => {
  const install = fixture(context, targetNames);
  const before = snapshot(install.launcher);
  const at = "after:backup:local-translate";
  const first = install.start({ at, action: "pause" });
  await waitAt(install, at);
  first.signal("SIGKILL");
  assert.equal((await first.done).signal, "SIGKILL");
  const work = fs.readdirSync(install.bin).find(name => name.startsWith(".local-translate."));
  assert.ok(work);
  assert.equal(fs.existsSync(install.launcher), false);
  assert.deepEqual(snapshot(path.join(install.bin, work, "previous/local-translate")), before);
  const interrupted = snapshot(install.home);
  assertFailed(install.run(), /Could not acquire installation lock/);
  assert.deepEqual(snapshot(install.home), interrupted);
});

for (const [mode, at] of [
  ["standalone", "after:lock"],
  ["standalone", "after:mktemp:.runtime"],
  ["standalone", "after:mktemp:.local-translate"],
  ["standalone", "build"],
]) {
  for (const [signal, status] of [["HUP", 129], ["INT", 130], ["TERM", 143]]) {
    test(`${mode}: process-group ${signal} at ${at} leaves no work or lock`, async context => {
      const install = fixture(context, targetNames);
      const before = snapshot(install.home);
      const result = await install.start({ at, action: `group-${signal}` }).done;
      assert.deepEqual(install.event(), [at]);
      assert.equal(result.status, status, JSON.stringify(result));
      assert.doesNotMatch(result.stdout, /installed /);
      assert.deepEqual(snapshot(install.home), before);
      assert.deepEqual(install.moves(), []);
    });
  }
}

for (const mode of ["standalone"]) {
  const names = mode === "full" ? targetNames : targetNames.slice(0, 2);
  for (const point of names) {
    for (const phase of ["backup", "publish"]) {
      for (const when of ["before", "after"]) {
        for (const [signal, status] of [["HUP", 129], ["INT", 130], ["TERM", 143]]) {
          const at = `${when}:${phase}:${point}`;
          test(`${mode}: ${signal} ${at} rolls the transaction back`, async context => {
            const install = fixture(context, targetNames);
            const before = snapshot(install.home);
            const result = await install.start({ at, action: `group-${signal}` }).done;
            assert.deepEqual(install.event(), [at]);
            assert.equal(result.status, status, JSON.stringify(result));
            assert.doesNotMatch(result.stdout, /installed /);
            assert.deepEqual(snapshot(install.home), before);
          });
        }
      }
    }
  }
  for (let mask = 0; mask < (1 << names.length) - 1; mask += 1) {
    const old = names.filter((name, index) => mask & (1 << index));
    test(`${mode}: late TERM restores the partial layout ${old.join(", ") || "none"}`, async context => {
      const install = fixture(context, old);
      const before = snapshot(install.home);
      const at = `after:publish:${names.at(-1)}`;
      const result = await install.start({ at, action: "group-TERM" }).done;
      assert.deepEqual(install.event(), [at]);
      assert.equal(result.status, 143, JSON.stringify(result));
      assert.doesNotMatch(result.stdout, /installed /);
      assert.deepEqual(snapshot(install.home), before);
    });
  }
}


for (const [at, builds] of [
  ["before:mktemp:.runtime", 0], ["before:mktemp:.local-translate", 0], ["wrapper", 1],
]) {
  test(`install: ENOSPC at ${at} leaves all original targets and no temp files`, context => {
    const install = fixture(context, targetNames);
    const before = snapshot(install.home);
    assertFailed(install.run({ at, action: "ENOSPC" }), /injected ENOSPC/);
    assert.deepEqual(install.event(), [at]);
    assert.equal(install.builds().length, builds);
    assert.deepEqual(install.moves(), []);
    assert.deepEqual(snapshot(install.home), before);
  });
}

for (const parent of ["data", "bin"]) {
  test(`install: a non-writable ${parent} aborts with original targets intact`, context => {
    const install = fixture(context, targetNames);
    fs.chmodSync(install[parent], 0o500);
    try {
      const before = snapshot(install.home);
      assertFailed(install.run(), /Permission denied/);
      assert.deepEqual(snapshot(install.home), before);
      assert.deepEqual(install.moves(), []);
      assert.deepEqual(install.builds(), []);
    } finally {
      fs.chmodSync(install[parent], 0o755);
    }
  });
}

for (const [name, point, parent] of [
  ["runtime", "runtime", "data"], ["launcher", "local-translate", "bin"],
]) {
  for (const kind of ["file", "directory", "valid link", "dangling link"]) {
    test(`install: late foreign ${kind} at ${point} is neither overwritten nor entered`, context => {
      const install = fixture(context, targetNames);
      const before = Object.fromEntries(["runtime", "launcher"].map(target =>
        [target, snapshot(install[target])]));
      const referent = kind === "valid link" ? path.dirname(install.sentinel) : `${install.sentinel}.absent`;
      const at = `before:publish:${point}`;
      const result = install.run({
        at,
        action: `collision-${kind.endsWith("link") ? "link" : kind}`,
        extra: { COLLISION_TARGET: install[name], COLLISION_REFERENT: referent },
      });
      assertFailed(result, /Could not publish/);
      assert.deepEqual(install.event(), [at]);
      assert.match(result.stderr, /Rollback failed/);
      if (kind.endsWith("link")) {
        assert.equal(fs.readlinkSync(install[name]), referent);
      } else if (kind === "directory") {
        assert.deepEqual(fs.readdirSync(install[name]), ["keep"]);
        assert.equal(fs.readFileSync(path.join(install[name], "keep"), "utf8"), "foreign\n");
      } else {
        assert.equal(fs.readFileSync(install[name], "utf8"), "foreign\n");
      }
      const work = fs.readdirSync(install[parent]).filter(entry => entry.startsWith("."));
      assert.equal(work.length, 1);
      assert.deepEqual(snapshot(path.join(install[parent], work[0], "previous", point)), before[name]);
      for (const target of Object.keys(before).filter(target => target !== name)) {
        assert.deepEqual(snapshot(install[target]), before[target]);
      }
      assert.equal(fs.existsSync(install.lock), false);
      assert.deepEqual(fs.readdirSync(path.dirname(install.sentinel)), ["keep"]);
    });
  }
}


test("install: refuses publication into a parent nested inside another target", context => {
  const install = fixture(context, targetNames);
  const actualBin = path.join(install.runtime, "legacy-bin");
  fs.renameSync(install.bin, actualBin);
  fs.symlinkSync(actualBin, install.bin, "dir");
  const before = snapshot(install.home);
  assertFailed(install.run(), /Overlapping installation paths/);
  assert.deepEqual(snapshot(install.home), before);
  assert.deepEqual(install.builds(), []);
  assert.deepEqual(install.moves(), []);
});

test("install: rollback uses physical paths when an installation parent traverses the old runtime", context => {
  const install = fixture(context, targetNames);
  const external = path.join(install.scratch, "actual bin");
  const relay = path.join(install.runtime, "bin-relay");
  fs.renameSync(install.bin, external);
  fs.symlinkSync(external, relay, "dir");
  fs.symlinkSync(relay, install.bin, "dir");
  const before = snapshot(install.home);
  const externalBefore = snapshot(external);
  assertFailed(install.run(), /Installation parent path no longer resolves/);
  assert.deepEqual(snapshot(install.home), before);
  assert.deepEqual(snapshot(external), externalBefore);
});

for (const name of ["runtime"]) {
  test(`install: refuses a foreign regular file at the ${name} path`, context => {
    const install = fixture(context);
    write(install[name], "not an installation");
    const before = snapshot(install.home);
    assertFailed(install.run(), /unrelated file/);
    assert.deepEqual(snapshot(install.home), before);
    assert.deepEqual(install.builds(), []);
    assert.deepEqual(install.moves(), []);
  });
}

test("install: a Metal bundle symlink cannot satisfy the staged runtime check", context => {
  const install = fixture(context, targetNames);
  const before = snapshot(install.home);
  assertFailed(install.run({ build: "linked-bundle" }), /Invalid staged runtime entry/);
  assert.deepEqual(snapshot(install.home), before);
  assert.deepEqual(install.moves(), []);
});

test("install: cleanup failure reports committed targets without claiming success", context => {
  const install = fixture(context, targetNames);
  const before = snapshot(install.runtime);
  const at = "remove:.runtime";
  assertFailed(install.run({ at, action: "ENOSPC" }), /Could not clean up/);
  assert.deepEqual(install.event(), [at]);
  const work = fs.readdirSync(install.data).find(name => name.startsWith(".runtime."));
  assert.ok(work);
  assert.deepEqual(snapshot(path.join(install.data, work, "previous", "runtime")), before);
  assert.equal(fs.existsSync(install.lock), false);
  install.execute(install.launcher);
});

for (const signal of ["HUP", "INT", "TERM"]) {
  test(`install: ${signal} after commit does not interrupt cleanup`, async context => {
    const install = fixture(context, targetNames);
    const at = "remove:.runtime";
    const result = await install.start({ at, action: `group-${signal}` }).done;
    assert.deepEqual(install.event(), [at]);
    assert.equal(result.status, 0, JSON.stringify(result));
    assertClean(install);
    install.execute(install.launcher);
  });
}


function fakeXcode(install) {
  fs.unlinkSync(path.join(install.shim, "make"));
  const stale = path.join(install.source, ".build/xcode/Build/Products/Release");
  write(path.join(stale, "local-translate"), fakeBinary, 0o755);
  write(path.join(stale, metalFile), "stale metal\n");
  write(path.join(stale, "stale.bundle/keep"), "stale resource\n");
  write(path.join(install.shim, "xcodebuild"), `#!/bin/bash
set -eu
source "$HOOKS"
while [[ "$1" != -derivedDataPath ]]; do shift; done
echo "$2" >> "$BUILD_LOG"
event xcode
products="$2/Build/Products/Release"
if [[ "$BUILD_MODE" == no-products ]]; then exit 0; fi
if [[ "$BUILD_MODE" != no-binary ]]; then
  mkdir -p "$products"
  /bin/cat > "$products/local-translate" <<'BINARY'
${fakeBinary}BINARY
  chmod 755 "$products/local-translate"
fi
mkdir -p "$products/$(dirname "${metalFile}")" "$products/new.bundle"
if [[ "$BUILD_MODE" != no-metal ]]; then
  echo "new metal" > "$products/${metalFile}"
fi
echo "current resource" > "$products/new.bundle/resource"
`, 0o755);
  return stale;
}

for (const build of ["", "no-products", "no-binary", "no-metal"]) {
  test(`build: a fresh product directory isolates ${build || "new products"} from stale bundles`, context => {
    const install = fixture(context, targetNames);
    const stale = fakeXcode(install);
    const sourceBefore = snapshot(stale);
    const homeBefore = snapshot(install.home);
    const result = install.run({ build });
    assert.deepEqual(snapshot(stale), sourceBefore);
    assert.equal(install.builds().length, 1);
    assert.notEqual(install.builds()[0], path.resolve(stale, "../../.."));
    if (build) {
      assert.notEqual(result.status, 0, result.stdout);
      assert.deepEqual(snapshot(install.home), homeBefore);
      assert.deepEqual(install.moves(), []);
    } else {
      assert.equal(result.status, 0, result.stderr);
      assert.equal(fs.existsSync(path.join(install.runtime, "stale.bundle")), false);
      assert.equal(fs.existsSync(path.join(install.runtime, ".xcode")), false);
      assert.equal(fs.readFileSync(path.join(install.runtime, "new.bundle/resource"), "utf8"), "current resource\n");
      install.execute(install.launcher);
    }
  });
}

test("build: concurrent installers from the same checkout use different product directories", async context => {
  const first = fixture(context);
  const other = fixture(context);
  fakeXcode(first);
  fakeXcode(other);
  const entry = path.join(first.source, "scripts/install.sh");
  const pending = first.start({ entry, at: "xcode", action: "pause" });
  await waitAt(first, "xcode");
  const result = other.run({ entry });
  assert.equal(result.status, 0, result.stderr);
  assert.notEqual(first.builds()[0], other.builds()[0]);
  first.resume();
  const completed = await pending.done;
  assert.equal(completed.status, 0, completed.stderr);
  first.execute(first.launcher);
  other.execute(other.launcher);
  for (const install of [first, other]) {
    assertClean(install);
    assert.equal(fs.existsSync(install.builds()[0]), false);
  }
});

for (const location of ["checkout", "elsewhere"]) {
  test("make build: relative destination from " + location, context => {
    const install = fixture(context);
    fakeXcode(install);
    const cwd = location === "checkout" ? install.source : install.scratch;
    const destination = "结果 dir/[release] #1";
    const result = spawnSync("/usr/bin/make", ["--no-print-directory", "-C", install.source, "build", "OUTPUT=" + destination], {
      cwd, env: { ...install.env, BUILD_MODE: "", INJECT_AT: "", CDPATH: install.scratch }, encoding: "utf8", timeout: 15000,
    });
    assert.ifError(result.error);
    assert.equal(result.status, 0, result.stderr);
    const built = path.join(install.source, destination);
    assert.equal(fs.readFileSync(path.join(built, metalFile), "utf8"), "new metal\n");
    assert.ok(fs.statSync(path.join(built, "local-translate")).mode & 0o111);
    assert.deepEqual(fs.readdirSync(built), ["local-translate", "mlx-swift_Cmlx.bundle", "new.bundle"]);
  });
}

test("make build: populated and linked output directories are not overwritten", context => {
  const install = fixture(context);
  fakeXcode(install);
  const linked = path.join(install.scratch, "linked");
  fs.symlinkSync(path.dirname(install.sentinel), linked, "dir");
  const before = snapshot(install.home);
  for (const [destination, message] of [[linked + "/", /must not be a symlink/],
    [path.dirname(install.sentinel), /must be empty/]]) {
    const result = spawnSync("/usr/bin/make", ["--no-print-directory", "-C", install.source, "build", "OUTPUT=" + destination], {
      env: { ...install.env, BUILD_MODE: "", INJECT_AT: "" }, encoding: "utf8", timeout: 15000,
    });
    assert.ifError(result.error);
    assertFailed(result, message);
    assert.deepEqual(snapshot(install.home), before);
    assert.deepEqual(install.builds(), []);
  }
});


for (const mode of ["standalone"]) {
  const names = mode === "full" ? targetNames : targetNames.slice(0, 2);
  for (let mask = 1; mask < (1 << names.length) - 1; mask += 1) {
    const old = names.filter((name, index) => mask & (1 << index));
    test(`${mode}: completes an interrupted layout with only ${old.join(", ")}`, context => {
      const install = fixture(context, old);
      const recovery = path.join(install.data, ".runtime.manual/previous/runtime/keep");
      write(recovery, "previous recovery\n");
      const result = install.run();
      assert.equal(result.status, 0, result.stderr);
      install.execute(install.launcher);
      assert.equal(fs.readFileSync(recovery, "utf8"), "previous recovery\n");
      assert.deepEqual(fs.readdirSync(install.data), [".runtime.manual", "runtime", "unrelated"]);
      assert.deepEqual(fs.readdirSync(install.bin), ["local-translate", "unrelated"]);
    });
  }
}


test("make install publishes the standalone CLI", context => {
  const install = fixture(context);
  fakeXcode(install);
  const result = spawnSync("/usr/bin/make", ["--no-print-directory", "-C", install.source, "install"], {
    env: { ...install.env, BUILD_MODE: "", INJECT_AT: "", FAIL_MOVES: "", INJECT_ACTION: "" },
    encoding: "utf8", timeout: 15000,
  });
  assert.ifError(result.error);
  assert.equal(result.status, 0, result.stderr);
  assertClean(install);
  install.execute(install.launcher);
});
