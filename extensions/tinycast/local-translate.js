const { getFrontmostApplication, launchCommand, LaunchType, showHUD } = require("@raycast/api");
const { execFile } = require("node:child_process");
const path = require("node:path");
const os = require("node:os");
const binary = path.join(os.homedir(), ".local", "bin", "local-translate");

function readNativeSelection(bundleId) {
  return new Promise((resolve, reject) => {
    execFile(binary, ["--capture-selection", bundleId], {
      encoding: "utf8", timeout: 8000,
    }, (error, stdout, stderr) => {
      if (error) reject(new Error(error.code === "ENOENT" ? "请先安装独立的 LocalTranslate CLI。" : (String(stderr || "").trim() || error.message)));
      else resolve(String(stdout));
    });
  });
}

// Tinycast supplies the source identity; the native CLI owns selection capture.
module.exports.default = async function translateSelection() {
  const source = await getFrontmostApplication().catch(() => null);
  if (!source?.bundleId) {
    await showHUD("没有可读取的来源 App，请在原 App 中选中文字后直接按快捷键。");
    return;
  }

  let text;
  try {
    text = await readNativeSelection(source.bundleId);
    if (!text.trim()) throw new Error("没有读取到选中文字。");
  } catch (error) {
    await showHUD(error.message);
    return;
  }

  await launchCommand({
    name: "local-translate-view",
    type: LaunchType.UserInitiated,
    context: { text },
  });
};
