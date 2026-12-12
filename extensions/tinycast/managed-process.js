const { execFile } = require("node:child_process");
const path = require("node:path");
const os = require("node:os");

const binary = path.join(os.homedir(), ".local", "bin", "local-translate");

// A native worker expires when its view/runtime stops renewing its lease.
// Do not rely solely on Tinycast running React's unmount cleanup.
function runManaged(args, options, callback) {
  let timer;
  let settled = false;
  let cancelled = false;
  const child = execFile(binary, ["--managed", ...args], options, (error, stdout, stderr) => {
    settled = true;
    clearInterval(timer);
    if (!cancelled) callback(error, stdout, stderr);
  });
  if (!settled) {
    timer = setInterval(() => {
      if (!child.kill("SIGURG")) clearInterval(timer);
    }, 750);
  }
  return {
    cancel() {
      cancelled = true;
      clearInterval(timer);
      if (!settled) child.kill();
    },
  };
}

function processError(error, stderr, fallback) {
  if (error.code === "ENOENT") return "请先安装独立的 LocalTranslate CLI。";
  if (error.code === 125 || error.status === 125) return "任务已取消或与宿主失去连接。";
  return String(stderr || "").trim() || String(error.message || "").trim() || fallback;
}

module.exports = { runManaged, processError };
