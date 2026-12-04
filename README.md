# antigravity-mouse-control · macOS 原生鼠标与 Computer Use 插件 for Google Antigravity

[中文](#中文) · [English](#english)

## 中文

这是面向 **Google Antigravity** 的社区开源插件。它通过本地 MCP 和原生 Swift App 操控 macOS 的鼠标、键盘和桌面应用。

- **120Hz 科幻流光鼠标轨迹**：鼠标平滑移动，带可切换的流光主题。显示效果取决于屏幕刷新率。
- **GPT 风格无边框实时画中画**：在悬浮小窗里查看目标应用或桌面操作。
- **无障碍元素编号点击**：读取窗口元素，按编号点击；也可用窗口或全屏坐标点击、输入、拖拽和滚动。按实体键盘的 `Esc` 可中断操作。
- **最高 120fps 硬件录屏**：通过 ScreenCaptureKit 输出 H.264 MP4，实际帧率取决于显示器、分辨率和硬件负载。

### 安装

需要 macOS 15 或更新版本、包含 macOS 15 或更新 SDK 的 Xcode / Command Line Tools、Node.js 22+，以及支持本地插件的 Google Antigravity。以下步骤使用 Antigravity CLI 的 `agy` 命令。[Google Antigravity 插件文档](https://antigravity.google/docs/build-plugins/)

```sh
git clone https://github.com/studio2002/antigravity-mouse-control.git
cd antigravity-mouse-control
./install.sh
agy plugin install .
```

`install.sh` 调用 `swiftc` 编译并临时签名，把 App 安装到 `/Applications/Antigravity Computer Use.app`。仅构建时可运行 `./install.sh --build-only`，App 会生成在 `build/`。升级前请从菜单栏退出旧版 App，更新后按系统提示重新授权。

首次打开 App，在「系统设置 → 隐私与安全性」中授予「辅助功能」和「屏幕与系统音频录制」权限。重新打开 Antigravity，启用 Computer Use 插件，然后尝试「检查 Computer Use 的权限状态」。也可在仓库目录运行 `./scripts/run-mcp.sh --cli status '{}'`。

截图和录像会留在本机 `~/.gemini/antigravity/scratch/` 下的 `computer-use-shots/` 和 `computer-use-recordings/`。工具会把截图返回给当前 MCP 客户端。

## English

An open-source community plugin for **Google Antigravity** that controls the native macOS mouse, keyboard, and desktop through local MCP and a Swift app.

- **120 Hz sci-fi cursor trails** with smooth pointer motion and selectable themes. Visual smoothness depends on the display refresh rate.
- **GPT-style borderless live picture-in-picture** for monitoring the active app or desktop.
- **Click numbered Accessibility elements**, or use window or desktop coordinates for clicks, typing, dragging, and scrolling. Press the physical `Esc` key to interrupt an operation.
- **Hardware screen recording at up to 120 fps** with ScreenCaptureKit and H.264 MP4 output. Actual frame rate depends on the display, resolution, and system load.

### Installation

Requires macOS 15+, Xcode or Command Line Tools with the macOS 15 SDK or newer, Node.js 22+, and Google Antigravity with local plugin support. The commands below use the Antigravity CLI (`agy`). [Google Antigravity plugin documentation](https://antigravity.google/docs/build-plugins/)

```sh
git clone https://github.com/studio2002/antigravity-mouse-control.git
cd antigravity-mouse-control
./install.sh
agy plugin install .
```

The installer compiles with `swiftc`, ad-hoc signs the app, and copies it to `/Applications/Antigravity Computer Use.app`. Run `./install.sh --build-only` to build the app under `build/`. When upgrading, quit the previous app from its menu bar menu and regrant permissions if macOS prompts you.

Open the app and grant **Accessibility** and **Screen & System Audio Recording** permissions in **System Settings → Privacy & Security**. Reopen Antigravity, enable the Computer Use plugin, and ask it to check Computer Use permissions. You can also run `./scripts/run-mcp.sh --cli status '{}'` from this directory.

Screenshots and recordings are stored locally under `~/.gemini/antigravity/scratch/` in `computer-use-shots/` and `computer-use-recordings/`. The screenshot tool also returns images to the active MCP client.

## License / 许可证

[MIT](LICENSE)
