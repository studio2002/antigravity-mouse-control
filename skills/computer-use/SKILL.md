---
name: computer-use
description: Control macOS desktop apps and system UI through Computer Use (app-scoped Accessibility element indexing, 1:1 window & full-desktop screenshots, mouse click/move/drag/scroll, keyboard shortcuts, Unicode typing, and clipboard-preserving paste, with live HUD status bar and Esc to stop). Activate whenever the user asks to operate desktop software, click buttons, move/drag the mouse, fill native app forms, or automate GUI workflows on their Mac.
---

# Computer Use (macOS)

Use the `computer-use` MCP server tools (`computer_use_*`) to read and operate native macOS applications and system UI — with an app-scoped workflow and a live desktop preview.

## Core Principles

1. **Prefer App-Scoped Control (`computer_use_get_app_state`) First**:
   - Target a specific app by display name (`"Notes"`, `"备忘录"`, `"Safari"`, `"微信"`, `"Finder"`) or Bundle ID (`"com.apple.Notes"`).
   - `computer_use_get_app_state` automatically launches the app if needed, extracts an indexed Accessibility tree (`[1] Button ... @(x,y)`), computes compact diffs on subsequent reads, and captures a **1:1 logical-point window screenshot** where image pixel `(x, y)` maps directly to window-relative `(x, y)`.
   - Prefer `element_index` actions (`computer_use_click({ app, element_index })`, `computer_use_set_value({ app, element_index, value })`) whenever an element appears in `accessibilityTree`.
   - When an app uses custom canvas / Electron / unlabelled icons, pass `draw_elements: true` or read the window screenshot and pass window-relative `{ app, x, y }`.

2. **Use Full-Desktop Mode (`computer_use_get_desktop_state`) for Cross-App & System UI**:
   - Switch to `computer_use_get_desktop_state` (and omit `app` on `click` / `move` / `drag` / `scroll`) when interacting with the macOS Menu Bar, Dock, Spotlight, Control Center, system permission/file dialogs, or dragging items between two different applications.
   - Desktop screenshots are also scaled 1:1 to logical screen points (`originX, originY, width, height`), so image pixel `(x, y)` matches global `(x, y)` directly. Pass `draw_grid: true` when pinpoint coordinate reading is needed.

3. **Verify State After Actions & Clean Up HUD**:
   - Batch deterministic actions (e.g. click input -> type/paste -> press Return), then call `computer_use_get_app_state` to verify the UI actually reached the intended state before reporting completion.
   - If an MCP client does not display inline MCP images in your turn context, call `read_file` on `screenshot.path` to inspect the captured PNG visually.
   - Always call `computer_use_finish` once the GUI task is complete so the floating `"Antigravity 正在操控"` HUD pill dismisses immediately.

4. **Permissions & User Control (`Esc` Stop & Safety)**:
   - First-time use requires macOS **Accessibility (辅助功能)** and **Screen Recording (屏幕录制)** permissions for `Antigravity Computer Use.app`. If `computer_use_status` reports either is false, call `computer_use_status({ open_panel: true, prompt_permissions: true })` and guide the user to toggle the switches in System Settings.
   - If any tool returns `aborted: true` (the user pressed `Esc` or clicked `Esc 停止` on the HUD pill), **stop immediately** and ask the user how they would like to proceed.
   - Never click irreversible/high-risk buttons (e.g., final payment confirmation, permanent file deletion, sending messages/emails to external people) without explicit user confirmation.

## Fallback Direct CLI (Same Daemon)

If MCP tools have not yet loaded in an already-open conversation turn, invoke the exact same daemon via:
```bash
./scripts/run-mcp.sh --cli <method> '<json>'
```
where `<method>` is `status`, `list_apps`, `get_app_state`, `get_desktop_state`, `click`, `move`, `drag`, `scroll`, `type_text`, `set_value`, `paste`, `press_key`, `select_text`, `perform_action`, or `finish`.
