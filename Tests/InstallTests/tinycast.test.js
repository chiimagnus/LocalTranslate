const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const repo = path.resolve(__dirname, "../..");
const source = path.join(repo, "extensions/tinycast");

function fixture(t) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "localtranslate-plugin-"));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const extensions = path.join(home, "Library/Application Support/com.abueammar.tinycast.beta/extensions");
  const target = path.join(extensions, "local-translate");
  const cli = path.join(home, ".local/bin/local-translate");
  const runtime = path.join(home, ".local/share/local-translate/runtime");

  function run(extra = {}, root = repo) {
    const result = spawnSync("/usr/bin/make", ["--no-print-directory", "-C", root, "install-tinycast"], {
      env: { ...process.env, ...extra, HOME: home },
      encoding: "utf8", timeout: 15000,
    });
    assert.ifError(result.error);
    return result;
  }
  function oldInstall() {
    fs.mkdirSync(target, { recursive: true });
    fs.cpSync(path.join(source, "package.json"), path.join(target, "package.json"));
    fs.writeFileSync(path.join(target, "old-only"), "old plugin");
    fs.mkdirSync(runtime, { recursive: true });
    fs.mkdirSync(path.dirname(cli), { recursive: true });
    fs.writeFileSync(cli, "independent CLI");
    fs.writeFileSync(path.join(runtime, "keep"), "model runtime");
  }
  function assertCLI() {
    assert.equal(fs.readFileSync(cli, "utf8"), "independent CLI");
    assert.equal(fs.readFileSync(path.join(runtime, "keep"), "utf8"), "model runtime");
  }
  function assertPlugin() {
    assert.deepEqual(fs.readdirSync(target).sort(), ["assets", "local-translate-view.js", "local-translate.js", "managed-process.js", "package.json"]);
    for (const name of ["package.json", "local-translate.js", "local-translate-view.js", "managed-process.js", "assets/local-translate.png"]) {
      assert.deepEqual(fs.readFileSync(path.join(target, name)), fs.readFileSync(path.join(source, name)));
    }
  }
  return { home, extensions, target, cli, runtime, run, oldInstall, assertCLI, assertPlugin };
}

test("plugin installs independently without building or installing a CLI", t => {
  const f = fixture(t);
  const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  f.assertPlugin();
  assert.equal(fs.existsSync(f.cli), false);
  assert.equal(fs.existsSync(f.runtime), false);
  assert.deepEqual(fs.readdirSync(f.extensions), ["local-translate"]);
});

test("upgrade replaces only the owned plugin", t => {
  const f = fixture(t);
  f.oldInstall();
  const sibling = path.join(f.extensions, "chii-tools");
  fs.mkdirSync(sibling);
  fs.writeFileSync(path.join(sibling, "keep"), "unrelated");
  const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  f.assertPlugin();
  f.assertCLI();
  assert.equal(fs.readFileSync(path.join(sibling, "keep"), "utf8"), "unrelated");
  assert.deepEqual(fs.readdirSync(f.extensions), ["chii-tools", "local-translate"]);
});

test("foreign extension at the target is not overwritten", t => {
  const f = fixture(t);
  fs.mkdirSync(f.target, { recursive: true });
  fs.writeFileSync(path.join(f.target, "package.json"), '{"name":"other","author":"other"}');
  const result = f.run();
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Refusing to overwrite an unrelated extension/);
  assert.deepEqual(fs.readdirSync(f.target), ["package.json"]);
});

test("a staged plugin missing an icon preserves the old installation", t => {
  const f = fixture(t);
  f.oldInstall();
  const copy = path.join(f.home, "source");
  fs.mkdirSync(copy);
  for (const name of ["Makefile", "scripts", "extensions"]) {
    fs.cpSync(path.join(repo, name), path.join(copy, name), { recursive: true });
  }
  fs.unlinkSync(path.join(copy, "extensions/tinycast/assets/local-translate.png"));
  const result = f.run({}, copy);
  assert.notEqual(result.status, 0);
  assert.equal(fs.readFileSync(path.join(f.target, "old-only"), "utf8"), "old plugin");
  f.assertCLI();
  assert.deepEqual(fs.readdirSync(f.extensions), ["local-translate"]);
});

test("publication failure restores the previous plugin", t => {
  const f = fixture(t);
  f.oldInstall();
  const shim = path.join(f.home, "shim");
  fs.mkdirSync(shim);
  fs.writeFileSync(path.join(shim, "mv"), [
    "#!/bin/bash",
    'if [[ "$1" == -n && "$2" == */.local-translate.*/local-translate && "$2" != */previous/local-translate && "$3" == */extensions/ ]]; then',
    '  echo "injected publish failure" >&2; exit 91',
    "fi",
    'exec /bin/mv "$@"',
    ""
  ].join("\n"), { mode: 0o755 });
  const result = f.run({ PATH: shim + ":" + process.env.PATH });
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Could not publish/);
  assert.equal(fs.readFileSync(path.join(f.target, "old-only"), "utf8"), "old plugin");
  f.assertCLI();
  assert.deepEqual(fs.readdirSync(f.extensions), ["local-translate"]);
});

test("CLI and plugin installers share the existing installation lock", t => {
  const f = fixture(t);
  f.oldInstall();
  const lock = path.join(path.dirname(f.runtime), ".install-lock");
  fs.mkdirSync(lock);
  const result = f.run();
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Could not acquire installation lock/);
  assert.equal(fs.readFileSync(path.join(f.target, "old-only"), "utf8"), "old plugin");
  f.assertCLI();
  assert.ok(fs.statSync(lock).isDirectory());
});
