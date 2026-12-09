# Tinycast 插件

基于 Raycast API 的 Tinycast 集成；仅负责选区、结果展示和复制。
独立 CLI 的安装与配置见 [LocalTranslate](../../README.md)。

在仓库根目录运行：

```bash
make install
make install-tinycast
```

插件安装不重新编译 CLI，不复制模型或运行库。
当前仅验收 Tinycast Beta，不宣称已支持 Raycast 原生运行时。

## 划词翻译

在 Tinycast Beta 的 Settings → Extensions → Local Translate 中，
为「本地翻译」设置全局快捷键。插件标识已独立，旧 Chii Tools 快捷键需要重新绑定。在其他 App 中选中单词、一行或多行文字，
按快捷键即可自动翻译，按 ⇧⌘C 复制译文。

先获取选区，再打开结果窗口。优先使用 Tinycast 的原生接口，失败时由 Swift
尝试读取来源 App 的焦点元素及可唯一确认的网页区域。回退程序核对读取前后的
进程、窗口和焦点，拒绝不明确的选区；不主动请求额外权限、不模拟复制、不读取旧剪贴板。
Tinycast 自身在缺少辅助功能权限时可能显示系统授权提示。Tinycast 始终使用普通中英互译，
不受 CLI 的个性化配置影响。

目前宿主未向插件提供触发时的窗口及焦点快照，也未保证停止命令时同步回收所有子进程。
因此取词开始前的同 App 切窗竞争、宿主关闭时的进程生命周期仍受 Tinycast 实现限制。
