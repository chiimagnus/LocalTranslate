const { getFrontmostApplication, launchCommand, LaunchType, showHUD } = require("@raycast/api");
const { runManaged, processError } = require("./managed-process");

function readNativeSelection(bundleId) {
  return new Promise((resolve, reject) => {
    runManaged(["--capture-selection", bundleId], {
      encoding: "utf8", timeout: 8000,
    }, (error, stdout, stderr) => {
      if (error) reject(new Error(processError(error, stderr, "无法读取选区。")));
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
