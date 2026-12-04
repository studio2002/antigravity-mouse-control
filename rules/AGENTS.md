# Computer Use 桌面操控规范

当用户要求操控本机 Mac 桌面软件、点击界面、移动/拖拽鼠标、跨应用操作或执行桌面 GUI 流程时，使用已安装的 `computer-use` 插件（优先读取并遵循 `computer-use` 技能说明）：

- **模式选择**：单应用软件操作优先使用 `computer_use_get_app_state`（按窗口元素编号 `element_index` 或窗口 1:1 坐标操作）；涉及系统菜单栏、Dock、跨软件拖拽或全局接管时使用 `computer_use_get_desktop_state`。
- **安全与中断**：执行发送外部消息、付款、删除数据等不可逆点击前先向用户确认；若工具返回用户按 `Esc` 中断（`aborted: true`），立即停止后续动作并询问用户；操控结束后调用 `computer_use_finish` 收起底部悬浮提示条。
