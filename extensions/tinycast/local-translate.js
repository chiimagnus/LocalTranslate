const { getFrontmostApplication, getSelectedText, launchCommand, LaunchType, showHUD } = require("@raycast/api");
const { execFile } = require("node:child_process");
const path = require("node:path");
const os = require("node:os");
const binary = path.join(os.homedir(), ".local", "bin", "local-translate");

function readNativeSelection(bundleId) {
  return new Promise((resolve, reject) => {
    execFile(binary, ["--capture-selection", bundleId], {
      encoding: "utf8", timeout: 8000,
    }, (error, stdout, stderr) => {
      if (error) reject(new Error(error.code === "ENOENT" ? "请先安装独立的 LocalTranslate CLI。" : String(stderr || error.message).trim()));
      else resolve(String(stdout));
    });
  });
}

async function captureSelection() {
  let source;
  try {
    source = await getFrontmostApplication();
  } catch {
    // No usable bundle identity: the native reader cannot verify its target.
  }
  let issue = "没有读取到选中文字。";
  try {
    const text = await getSelectedText();
    if (typeof text === "string" && text.trim()) return { text };
  } catch (error) {
    const reason = String(error?.message || error);
    if (reason.includes("without the Accessibility permission")) {
      return { issue: "Tinycast 无法使用已有的辅助功能权限读取选区，请检查 Tinycast 的权限状态。" };
    }
    if (reason.includes("no target application")) {
      return { issue: "没有可读取的来源 App，请在原 App 中选中文字后直接按快捷键。" };
    }
    if (!reason.includes("no selection")) return { issue: "读取选区失败：" + reason };
    issue = "Tinycast 未能读取当前选区。没有选中文字，或来源 App 未提供可读取的选区。";
  }

  // The host only queries one focused node. Browser engines may expose the
  // selection on its containing web area instead. Read that window natively,
  // without simulating Copy, prompting for new permissions or opening the UI.
  if (source?.bundleId) {
    try {
      const text = await readNativeSelection(source.bundleId);
      if (text.trim()) return { text };
    } catch (error) {
      return { issue: issue + "\n" + error.message };
    }
  }
  return { issue };
}

// Read while the originating app still owns focus. The view receives an immutable
// snapshot; it never tries to discover the selection after the palette opens.
module.exports.default = async function translateSelection() {
  const selection = await captureSelection();
  if (!selection.text) {
    await showHUD(selection.issue);
    return;
  }
  await launchCommand({
    name: "local-translate-view",
    type: LaunchType.UserInitiated,
    context: selection,
  });
};
