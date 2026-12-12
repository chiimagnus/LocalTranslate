const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const { once } = require("node:events");
const { setTimeout: delay } = require("node:timers/promises");
const path = require("node:path");
const test = require("node:test");

const binary = process.env.LOCAL_TRANSLATE_TEST_BINARY || path.resolve(".build/runtime/local-translate");

// Use the real compiled CLI blocked on stdin: no model, speech, or fixture
// server is needed to test process lifetime.
function worker(t, args = ["--managed", "--speak"]) {
  const child = spawn(binary, args, { stdio: ["pipe", "pipe", "pipe"] });
  const exit = once(child, "exit");
  t.after(() => { if (child.exitCode === null && child.signalCode === null) child.kill("SIGKILL"); });
  return { child, exit };
}

test("managed CLI exits after the owner stops renewing its lease", { timeout: 12000 }, async t => {
  const { child, exit } = worker(t);
  await once(child, "spawn");
  for (let i = 0; i < 8; i++) {
    await delay(600);
    assert.equal(child.exitCode, null);
    assert.equal(child.kill("SIGURG"), true);
  }
  assert.deepEqual(await exit, [125, null]);
});

test("managed CLI exits promptly when its parent dies, even with open stdin", { timeout: 10000 }, async t => {
  const owner = spawn(process.execPath, ["-e", `
    const { spawn } = require("node:child_process");
    const worker = spawn(process.argv[1], ["--managed", "--speak"], {
      stdio: ["inherit", "ignore", "ignore"]
    });
    worker.once("spawn", () => console.log(worker.pid));
  `, binary], { stdio: ["pipe", "pipe", "pipe"] });
  const ownerExit = once(owner, "exit");
  t.after(() => { if (owner.exitCode === null && owner.signalCode === null) owner.kill("SIGKILL"); });
  const [data] = await once(owner.stdout, "data");
  const pid = Number(String(data).trim());
  assert.ok(Number.isInteger(pid) && pid > 1);
  await delay(250);
  process.kill(pid, 0);
  owner.kill("SIGKILL");
  await ownerExit;
  const deadline = Date.now() + 3000;
  for (;;) {
    try { process.kill(pid, 0); }
    catch (error) {
      if (error.code === "ESRCH") break;
      throw error;
    }
    assert.ok(Date.now() < deadline, "worker survived owner termination");
    await delay(50);
  }
});

test("ordinary CLI retains stdin behavior without a lease", { timeout: 8000 }, async t => {
  const { child, exit } = worker(t, ["--speak"]);
  await once(child, "spawn");
  await delay(4500);
  assert.equal(child.exitCode, null);
  child.stdin.end();
  assert.deepEqual(await exit, [0, null]);
});

test("managed CLI can be stopped explicitly and can finish normally", { timeout: 8000 }, async t => {
  const first = worker(t);
  await once(first.child, "spawn");
  await delay(200);
  first.child.kill("SIGTERM");
  assert.deepEqual(await first.exit, [null, "SIGTERM"]);
  const second = worker(t);
  second.child.stdin.end();
  assert.deepEqual(await second.exit, [0, null]);
});
