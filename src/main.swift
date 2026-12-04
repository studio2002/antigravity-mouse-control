import Cocoa
import ApplicationServices
import CoreGraphics
import Foundation

// MARK: - Constants & Paths

let AGY_EVENT_TAG: Int64 = 0x4147_5943 // "AGYC"
let RUN_DIR = "/tmp/antigravity-cua-\(getuid())"
let SOCK_PATH = (RUN_DIR as NSString).appendingPathComponent("cua.sock")
let SHOTS_DIR = (NSHomeDirectory() as NSString).appendingPathComponent(".gemini/antigravity/scratch/computer-use-shots")

// MARK: - Coordinate Helpers (Top-Left CoreGraphics <-> Bottom-Left AppKit)

import QuartzCore

func primaryScreenHeight() -> CGFloat {
    let h = CGDisplayBounds(CGMainDisplayID()).height
    return h > 0 ? h : 1080
}

func cgPointToAppKit(_ pt: CGPoint) -> NSPoint {
    let h = primaryScreenHeight()
    return NSPoint(x: pt.x, y: h - pt.y)
}

func appKitRectToCG(_ rect: NSRect) -> CGRect {
    let h = primaryScreenHeight()
    return CGRect(x: rect.origin.x, y: h - rect.origin.y - rect.size.height, width: rect.size.width, height: rect.size.height)
}

func currentCursorCG() -> CGPoint {
    if let ev = CGEvent(source: nil) {
        return ev.location
    }
    let ns = NSEvent.mouseLocation
    let h = primaryScreenHeight()
    return CGPoint(x: ns.x, y: h - ns.y)
}

// MARK: - Floating HUD Pill & Click Ripple

final class HUDController {
    private var hudPanel: NSPanel?
    private var statusLabel: NSTextField?
    private var dotView: NSView?
    private var hideWorkItem: DispatchWorkItem?
    private(set) var isActive: Bool = false
    var onStopClicked: (() -> Void)?

    func showActive(targetName: String) {
        let showBar = VisualConfig.load().showBottomHud
        DispatchQueue.main.async {
            self.isActive = true
            self.scheduleAutoHide(seconds: 8.0)
            guard showBar else {
                self.hudPanel?.orderOut(nil)
                return
            }
            self.ensurePanel()
            self.dotView?.layer?.backgroundColor = NSColor(calibratedRed: 0.20, green: 0.84, blue: 0.48, alpha: 1.0).cgColor
            let cleanTarget = targetName.isEmpty ? "桌面" : targetName
            self.statusLabel?.stringValue = "Antigravity 正在操控 · \(cleanTarget)"
            self.repositionPanel()
            self.hudPanel?.orderFrontRegardless()
        }
    }

    func showAborted() {
        DispatchQueue.main.async {
            self.ensurePanel()
            self.isActive = false
            self.dotView?.layer?.backgroundColor = NSColor(calibratedRed: 0.96, green: 0.36, blue: 0.32, alpha: 1.0).cgColor
            self.statusLabel?.stringValue = "已按 Esc 停止 Computer Use 操控"
            self.repositionPanel()
            self.hudPanel?.orderFrontRegardless()
            self.scheduleAutoHide(seconds: 2.6)
        }
    }

    func hideNow() {
        DispatchQueue.main.async {
            self.hideWorkItem?.cancel()
            self.isActive = false
            self.hudPanel?.orderOut(nil)
        }
    }

    private func scheduleAutoHide(seconds: Double) {
        hideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.isActive = false
            self?.hudPanel?.orderOut(nil)
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func ensurePanel() {
        if hudPanel != nil { return }
        let width: CGFloat = 380
        let height: CGFloat = 40
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false

        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        effect.material = .hudWindow
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .vibrantDark)
        effect.wantsLayer = true
        effect.layer?.cornerRadius = height / 2
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1.0
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let dot = NSView(frame: NSRect(x: 16, y: (height - 10) / 2, width: 10, height: 10))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        dot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        effect.addSubview(dot)
        self.dotView = dot

        let label = NSTextField(labelWithString: "Antigravity 正在操控")
        label.frame = NSRect(x: 34, y: (height - 18) / 2, width: 244, height: 18)
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = NSColor.white
        label.lineBreakMode = .byTruncatingTail
        effect.addSubview(label)
        self.statusLabel = label

        let stopBtn = NSButton(frame: NSRect(x: width - 92, y: 6, width: 82, height: 28))
        stopBtn.title = "Esc 停止"
        stopBtn.bezelStyle = .inline
        stopBtn.isBordered = false
        stopBtn.wantsLayer = true
        stopBtn.layer?.cornerRadius = 14
        stopBtn.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        stopBtn.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        stopBtn.contentTintColor = .white
        stopBtn.target = self
        stopBtn.action = #selector(handleStopBtn)
        effect.addSubview(stopBtn)

        panel.contentView = effect
        self.hudPanel = panel
    }

    private func repositionPanel() {
        guard let panel = hudPanel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let targetScreen = screen else { return }
        let vf = targetScreen.visibleFrame
        let w = panel.frame.width
        let h = panel.frame.height
        // Bottom-center above Dock so it never collides with top notch / menu bar utilities
        let x = vf.origin.x + (vf.width - w) / 2
        let y = vf.origin.y + 14
        panel.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
    }

    @objc private func handleStopBtn() {
        onStopClicked?()
    }

    func showClickRipple(at cgPoint: CGPoint, isRightClick: Bool = false) {
        DispatchQueue.main.async {
            let size: CGFloat = 38
            let nsPt = cgPointToAppKit(cgPoint)
            let rect = NSRect(x: nsPt.x - size / 2, y: nsPt.y - size / 2, width: size, height: size)
            let ripple = NSPanel(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            ripple.level = .screenSaver
            ripple.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            ripple.isOpaque = false
            ripple.backgroundColor = .clear
            ripple.ignoresMouseEvents = true
            ripple.hasShadow = false

            let view = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
            view.wantsLayer = true
            let color = isRightClick
                ? NSColor(calibratedRed: 0.98, green: 0.56, blue: 0.20, alpha: 0.92)
                : NSColor(calibratedRed: 0.25, green: 0.62, blue: 1.0, alpha: 0.92)
            view.layer?.cornerRadius = size / 2
            view.layer?.borderWidth = 3.0
            view.layer?.borderColor = color.cgColor
            view.layer?.backgroundColor = color.withAlphaComponent(0.18).cgColor
            ripple.contentView = view
            ripple.orderFrontRegardless()

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
                ripple.orderOut(nil)
            }
        }
    }
}

// MARK: - Permissions & Control Panel Window

final class PermissionsPanelController: NSObject {
    private var window: NSWindow?
    private var axStatusLabel: NSTextField?
    private var scStatusLabel: NSTextField?
    private var refreshTimer: Timer?

    func showWindow() {
        DispatchQueue.main.async {
            if self.window == nil {
                self.buildWindow()
            }
            self.refreshStatus()
            NSApp.activate(ignoringOtherApps: true)
            self.window?.center()
            self.window?.makeKeyAndOrderFront(nil)
            if self.refreshTimer == nil {
                self.refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
                    self?.refreshStatus()
                }
            }
        }
    }

    private func buildWindow() {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 300),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        w.title = "Antigravity Computer Use 设置与权限"
        w.isReleasedWhenClosed = false

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 470, height: 300))

        let title = NSTextField(labelWithString: "Antigravity Computer Use")
        title.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        title.frame = NSRect(x: 24, y: 252, width: 420, height: 26)
        content.addSubview(title)

        let subtitle = NSTextField(wrappingLabelWithString: "像 GPT Computer Use 一样让 Antigravity 直接识别并操控 Mac 桌面应用。首次使用请在「系统设置 → 隐私与安全性」中开启以下两项权限（操控期间随时可按 Esc 立即中断）：")
        subtitle.font = NSFont.systemFont(ofSize: 12.5)
        subtitle.textColor = .secondaryLabelColor
        subtitle.frame = NSRect(x: 24, y: 196, width: 422, height: 48)
        content.addSubview(subtitle)

        // Accessibility Row
        let axTitle = NSTextField(labelWithString: "1. 辅助功能 (Accessibility) — 点击、输入、读取按钮")
        axTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        axTitle.frame = NSRect(x: 24, y: 156, width: 320, height: 20)
        content.addSubview(axTitle)

        let axStatus = NSTextField(labelWithString: "检测中...")
        axStatus.font = NSFont.systemFont(ofSize: 12)
        axStatus.frame = NSRect(x: 24, y: 134, width: 280, height: 18)
        content.addSubview(axStatus)
        self.axStatusLabel = axStatus

        let axBtn = NSButton(title: "开启辅助功能...", target: self, action: #selector(requestAccessibility))
        axBtn.bezelStyle = .rounded
        axBtn.frame = NSRect(x: 316, y: 136, width: 130, height: 32)
        content.addSubview(axBtn)

        // Screen Recording Row
        let scTitle = NSTextField(labelWithString: "2. 屏幕录制 (Screen Recording) — 获取窗口与桌面画面")
        scTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        scTitle.frame = NSRect(x: 24, y: 92, width: 320, height: 20)
        content.addSubview(scTitle)

        let scStatus = NSTextField(labelWithString: "检测中...")
        scStatus.font = NSFont.systemFont(ofSize: 12)
        scStatus.frame = NSRect(x: 24, y: 70, width: 280, height: 18)
        content.addSubview(scStatus)
        self.scStatusLabel = scStatus

        let scBtn = NSButton(title: "开启屏幕录制...", target: self, action: #selector(requestScreenRecording))
        scBtn.bezelStyle = .rounded
        scBtn.frame = NSRect(x: 316, y: 72, width: 130, height: 32)
        content.addSubview(scBtn)

        // Reveal in Finder button
        let revealBtn = NSButton(title: "在访达中定位此应用（方便拖入权限列表）", target: self, action: #selector(revealAppInFinder))
        revealBtn.bezelStyle = .rounded
        revealBtn.frame = NSRect(x: 24, y: 20, width: 270, height: 30)
        content.addSubview(revealBtn)

        w.contentView = content
        self.window = w
    }

    func refreshStatus() {
        let ax = AXIsProcessTrusted()
        let sc = CGPreflightScreenCaptureAccess()
        axStatusLabel?.stringValue = ax ? "✅ 已授权（可操控鼠标、键盘与界面元素）" : "⚠️ 未授权 — 请点击右侧按钮并在系统设置中勾选"
        axStatusLabel?.textColor = ax ? .systemGreen : .systemOrange
        scStatusLabel?.stringValue = sc ? "✅ 已授权（可截取应用窗口与屏幕画面）" : "⚠️ 未授权 — 请点击右侧按钮并在系统设置中勾选"
        scStatusLabel?.textColor = sc ? .systemGreen : .systemOrange
    }

    @objc func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        refreshStatus()
    }

    @objc func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        refreshStatus()
    }

    @objc func revealAppInFinder() {
        let bundleURL = Bundle.main.bundleURL
        NSWorkspace.shared.activateFileViewerSelecting([bundleURL])
    }
}

// MARK: - Accessibility Element Store & Diff Engine

struct CachedAXElement {
    let index: Int
    let ref: AXUIElement
    let role: String
    let subrole: String
    let title: String
    let value: String
    let desc: String
    let frameCG: CGRect
    let actions: [String]
    let enabled: Bool
    let focused: Bool
    let editable: Bool
}

final class AppAXSession {
    var nextIndex: Int = 1
    var keyToIndex: [String: Int] = [:]
    var elementsByIndex: [Int: CachedAXElement] = [:]
    var lastTreeLines: [String] = []
    var lastWindowBounds: CGRect = .zero
    var lastWindowID: CGWindowID = 0
}

final class AXEngine {
    private var sessions: [pid_t: AppAXSession] = [:]

    func getSession(for pid: pid_t, reset: Bool = false) -> AppAXSession {
        if reset || sessions[pid] == nil {
            let s = AppAXSession()
            sessions[pid] = s
            return s
        }
        return sessions[pid]!
    }

    func lookupElement(pid: pid_t, index: Int) -> CachedAXElement? {
        return sessions[pid]?.elementsByIndex[index]
    }

    private func axString(_ el: AXUIElement, _ attr: String) -> String {
        var val: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(el, attr as CFString, &val)
        guard err == .success, let v = val else { return "" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private func axBool(_ el: AXUIElement, _ attr: String, default defVal: Bool = false) -> Bool {
        var val: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(el, attr as CFString, &val)
        guard err == .success, let v = val as? NSNumber else { return defVal }
        return v.boolValue
    }

    private func axFrame(_ el: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let pVal = posRef, let sVal = sizeRef,
              CFGetTypeID(pVal) == AXValueGetTypeID(),
              CFGetTypeID(sVal) == AXValueGetTypeID()
        else { return nil }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        AXValueGetValue(pVal as! AXValue, .cgPoint, &pt)
        AXValueGetValue(sVal as! AXValue, .cgSize, &sz)
        if sz.width <= 1 || sz.height <= 1 { return nil }
        return CGRect(origin: pt, size: sz)
    }

    private func axActions(_ el: AXUIElement) -> [String] {
        var namesRef: CFArray?
        guard AXUIElementCopyActionNames(el, &namesRef) == .success,
              let names = namesRef as? [String] else { return [] }
        return names.filter { $0 != "AXScrollToVisible" }
    }

    private func axChildren(_ el: AXUIElement, attr: String = kAXChildrenAttribute as String) -> [AXUIElement] {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &val) == .success,
              let arr = val as? [AXUIElement] else { return [] }
        return arr
    }

    private let interactiveRoles: Set<String> = [
        "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXSearchField",
        "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXComboBox",
        "AXMenuButton", "AXMenuItem", "AXMenuBarItem", "AXTabGroup", "AXTab",
        "AXSlider", "AXIncrementor", "AXDisclosureTriangle", "AXColorWell",
        "AXCell", "AXRow", "AXOutlineRow", "AXStaticText", "AXImage", "AXHeading"
    ]

    private let editableRoles: Set<String> = [
        "AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"
    ]

    func captureAppTree(pid: pid_t, windowOrigin: CGPoint, disableDiff: Bool) -> (text: String, elements: [CachedAXElement], focusedSummary: String?) {
        let session = getSession(for: pid, reset: disableDiff)
        session.elementsByIndex.removeAll()

        let appRef = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appRef, 1.2)

        var roots: [AXUIElement] = []
        var focusedWinRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appRef, kAXFocusedWindowAttribute as CFString, &focusedWinRef) == .success,
           let fw = focusedWinRef {
            roots.append(fw as! AXUIElement)
        }
        for w in axChildren(appRef, attr: kAXWindowsAttribute as String) {
            if !roots.contains(where: { CFEqual($0, w) }) {
                roots.append(w)
            }
        }
        if roots.isEmpty {
            roots.append(appRef)
        }

        var collected: [CachedAXElement] = []
        var lines: [String] = []
        var focusedLine: String? = nil
        var visitedCount = 0
        let maxVisited = 650
        let maxElements = 220

        func clean(_ s: String, limit: Int = 80) -> String {
            let single = s.replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if single.count <= limit { return single }
            return String(single.prefix(limit)) + "…"
        }

        func roleShort(_ r: String) -> String {
            return r.hasPrefix("AX") ? String(r.dropFirst(2)) : r
        }

        func visit(_ el: AXUIElement, depth: Int, siblingOrd: Int) {
            if visitedCount >= maxVisited || collected.count >= maxElements || depth > 13 { return }
            visitedCount += 1

            let role = axString(el, kAXRoleAttribute as String)
            if role.isEmpty { return }
            let subrole = axString(el, kAXSubroleAttribute as String)
            let title = clean(axString(el, kAXTitleAttribute as String))
            let desc = clean(axString(el, kAXDescriptionAttribute as String))
            let rawVal = clean(axString(el, kAXValueAttribute as String), limit: 90)
            let domId = axString(el, "AXDOMIdentifier")
            let enabled = axBool(el, kAXEnabledAttribute as String, default: true)
            let focused = axBool(el, kAXFocusedAttribute as String, default: false)
            let frame = axFrame(el)
            let actions = axActions(el)

            let hasLabel = !title.isEmpty || !desc.isEmpty || !rawVal.isEmpty
            let isActionable = !actions.filter({ $0 != "AXCancel" }).isEmpty || editableRoles.contains(role)
            let shouldInclude: Bool = {
                guard let f = frame else { return false }
                if f.width < 3 || f.height < 3 { return false }
                if role == "AXStaticText" || role == "AXImage" {
                    return hasLabel && (role == "AXStaticText" || isActionable)
                }
                if interactiveRoles.contains(role) {
                    return hasLabel || isActionable
                }
                if isActionable && hasLabel && f.width < 900 && f.height < 300 {
                    return true
                }
                return false
            }()

            if shouldInclude, let f = frame {
                let relX = Int((f.midX - windowOrigin.x).rounded())
                let relY = Int((f.midY - windowOrigin.y).rounded())
                let approxBucketX = Int((f.midX - windowOrigin.x) / 24.0)
                let approxBucketY = Int((f.midY - windowOrigin.y) / 24.0)
                let stableKey = "\(role)|\(title)|\(desc)|\(domId)|\(approxBucketX),\(approxBucketY)|\(siblingOrd)"
                let idx: Int
                if let existing = session.keyToIndex[stableKey], session.elementsByIndex[existing] == nil {
                    idx = existing
                } else {
                    idx = session.nextIndex
                    session.nextIndex += 1
                    session.keyToIndex[stableKey] = idx
                }

                var isSettable: DarwinBoolean = false
                let settableErr = AXUIElementIsAttributeSettable(el, kAXValueAttribute as CFString, &isSettable)
                let editable = editableRoles.contains(role) || (settableErr == .success && isSettable.boolValue)

                let cached = CachedAXElement(
                    index: idx,
                    ref: el,
                    role: role,
                    subrole: subrole,
                    title: title,
                    value: rawVal,
                    desc: desc,
                    frameCG: f,
                    actions: actions,
                    enabled: enabled,
                    focused: focused,
                    editable: editable
                )
                session.elementsByIndex[idx] = cached
                collected.append(cached)

                let indent = String(repeating: "  ", count: min(depth, 6))
                let displayLabel = !title.isEmpty ? title : (!desc.isEmpty ? desc : "")
                var parts: [String] = ["\(indent)[\(idx)] \(roleShort(role))"]
                if !displayLabel.isEmpty { parts.append("\"\(displayLabel)\"") }
                if !rawVal.isEmpty && rawVal != displayLabel { parts.append("val=\"\(rawVal)\"") }
                parts.append("@(\(relX),\(relY))")
                var flags: [String] = []
                if focused { flags.append("focused") }
                if editable { flags.append("editable") }
                if !enabled { flags.append("disabled") }
                let secondary = actions.filter { $0 != "AXPress" }.map { $0.hasPrefix("AX") ? String($0.dropFirst(2)) : $0 }
                if !secondary.isEmpty { flags.append("actions:[\(secondary.joined(separator: ","))]") }
                if !flags.isEmpty { parts.append(flags.joined(separator: " ")) }
                let line = parts.joined(separator: " ")
                lines.append(line)
                if focused { focusedLine = line.trimmingCharacters(in: .whitespaces) }
            }

            let children = axChildren(el)
            for (i, ch) in children.enumerated() {
                visit(ch, depth: shouldInclude ? depth + 1 : depth, siblingOrd: i)
            }
        }

        for (i, root) in roots.prefix(3).enumerated() {
            visit(root, depth: 0, siblingOrd: i)
        }

        let prev = session.lastTreeLines
        session.lastTreeLines = lines

        if lines.isEmpty {
            if !AXIsProcessTrusted() {
                return ("(辅助功能权限未开启：目前无法读取界面元素编号，仅可使用窗口/全屏坐标点击。请在 Antigravity Computer Use 面板中开启辅助功能权限。)", collected, nil)
            }
            return ("(当前窗口未暴露可交互的无障碍元素，请结合窗口截图使用 (x, y) 坐标操控。)", collected, nil)
        }

        if disableDiff || prev.isEmpty {
            return (lines.joined(separator: "\n"), collected, focusedLine)
        }

        if prev == lines {
            return ("(界面无障碍树无变化；共 \(lines.count) 个元素，原编号继续有效。如需完整列表请传 disable_diff: true)", collected, focusedLine)
        }

        let prevSet = Set(prev)
        let currSet = Set(lines)
        let added = lines.filter { !prevSet.contains($0) }
        let removed = prev.filter { !currSet.contains($0) }

        // If >60% changed, return full tree directly for clarity
        if added.count + removed.count > max(10, Int(Double(lines.count) * 0.6)) {
            return (lines.joined(separator: "\n"), collected, focusedLine)
        }

        var diffOut: [String] = ["[AX Diff 更新 — 未列出的元素编号保持不变]"]
        for r in removed.prefix(25) { diffOut.append("- " + r.trimmingCharacters(in: .whitespaces)) }
        for a in added.prefix(60) { diffOut.append("+ " + a.trimmingCharacters(in: .whitespaces)) }
        return (diffOut.joined(separator: "\n"), collected, focusedLine)
    }
}

// MARK: - Screenshot & Image Annotation

final class ScreenCapturer {
    init() {
        try? FileManager.default.createDirectory(atPath: SHOTS_DIR, withIntermediateDirectories: true)
    }

    private func makeShotPath(prefix: String) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmmss_SSS"
        let name = "\(prefix)_\(fmt.string(from: Date())).png"
        return (SHOTS_DIR as NSString).appendingPathComponent(name)
    }

    func captureWindow(windowID: CGWindowID, logicalBounds: CGRect, elements: [CachedAXElement], drawElements: Bool, drawCursor: Bool) -> (path: String?, width: Int, height: Int, error: String?) {
        let outPath = makeShotPath(prefix: "win_\(windowID)")
        let rawPath = outPath + ".raw.png"
        defer { try? FileManager.default.removeItem(atPath: rawPath) }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        proc.arguments = ["-x", "-o", "-l", "\(windowID)", rawPath]
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return (nil, 0, 0, "screencapture 启动失败: \(error.localizedDescription)")
        }

        guard proc.terminationStatus == 0,
              FileManager.default.fileExists(atPath: rawPath),
              let srcImage = NSImage(contentsOfFile: rawPath) else {
            let hint = CGPreflightScreenCaptureAccess() ? "窗口可能已最小化或处于其他桌面空间" : "尚未授予「屏幕录制 (Screen Recording)」权限"
            return (nil, 0, 0, "窗口截图失败（\(hint)）")
        }

        let targetW = max(1, Int(logicalBounds.width.rounded()))
        let targetH = max(1, Int(logicalBounds.height.rounded()))
        guard let pngData = renderLogicalImage(
            source: srcImage,
            targetWidth: targetW,
            targetHeight: targetH,
            originCG: logicalBounds.origin,
            elements: drawElements ? elements : [],
            drawCursor: drawCursor,
            drawGrid: false
        ) else {
            return (nil, 0, 0, "图像缩放编码失败")
        }

        do {
            try pngData.write(to: URL(fileURLWithPath: outPath))
            return (outPath, targetW, targetH, nil)
        } catch {
            return (nil, 0, 0, "写入截图失败: \(error.localizedDescription)")
        }
    }

    func captureDesktop(displayIndex: Int, drawCursor: Bool, drawGrid: Bool) -> (path: String?, originX: Int, originY: Int, width: Int, height: Int, error: String?) {
        var idx = 1
        var cgBounds = CGDisplayBounds(CGMainDisplayID())
        let readScreen = {
            let screens = NSScreen.screens
            idx = max(1, min(displayIndex, max(1, screens.count)))
            cgBounds = appKitRectToCG(screens[idx - 1].frame)
        }
        if Thread.isMainThread { readScreen() } else { DispatchQueue.main.sync(execute: readScreen) }

        let outPath = makeShotPath(prefix: "desktop_\(idx)")
        let rawPath = outPath + ".raw.png"
        defer { try? FileManager.default.removeItem(atPath: rawPath) }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        proc.arguments = ["-x", "-D", "\(idx)", rawPath]
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return (nil, 0, 0, 0, 0, "screencapture 启动失败: \(error.localizedDescription)")
        }

        guard proc.terminationStatus == 0,
              FileManager.default.fileExists(atPath: rawPath),
              let srcImage = NSImage(contentsOfFile: rawPath) else {
            let hint = CGPreflightScreenCaptureAccess() ? "screencapture 返回非零状态" : "尚未授予「屏幕录制 (Screen Recording)」权限"
            return (nil, 0, 0, 0, 0, "全屏截图失败（\(hint)）")
        }

        let targetW = max(1, Int(cgBounds.width.rounded()))
        let targetH = max(1, Int(cgBounds.height.rounded()))
        guard let pngData = renderLogicalImage(
            source: srcImage,
            targetWidth: targetW,
            targetHeight: targetH,
            originCG: cgBounds.origin,
            elements: [],
            drawCursor: drawCursor,
            drawGrid: drawGrid
        ) else {
            return (nil, 0, 0, 0, 0, "图像缩放编码失败")
        }

        do {
            try pngData.write(to: URL(fileURLWithPath: outPath))
            return (outPath, Int(cgBounds.origin.x.rounded()), Int(cgBounds.origin.y.rounded()), targetW, targetH, nil)
        } catch {
            return (nil, 0, 0, 0, 0, "写入截图失败: \(error.localizedDescription)")
        }
    }

    private func renderLogicalImage(
        source: NSImage,
        targetWidth: Int,
        targetHeight: Int,
        originCG: CGPoint,
        elements: [CachedAXElement],
        drawCursor: Bool,
        drawGrid: Bool
    ) -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetWidth,
            pixelsHigh: targetHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high

        source.draw(
            in: NSRect(x: 0, y: 0, width: targetWidth, height: targetHeight),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )

        // Helper to convert image top-left (x, y) -> bitmap bottom-left NSPoint
        func imgPt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            return NSPoint(x: x, y: CGFloat(targetHeight) - y)
        }

        if drawGrid {
            let linePath = NSBezierPath()
            linePath.lineWidth = 1.0
            NSColor(calibratedRed: 0.15, green: 0.55, blue: 1.0, alpha: 0.25).setStroke()
            let labelAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold),
                .foregroundColor: NSColor.white,
                .backgroundColor: NSColor.black.withAlphaComponent(0.55)
            ]
            var x = 100
            while x < targetWidth {
                linePath.move(to: imgPt(CGFloat(x), 0))
                linePath.line(to: imgPt(CGFloat(x), CGFloat(targetHeight)))
                let str = NSString(string: "\(Int(originCG.x) + x)")
                str.draw(at: NSPoint(x: CGFloat(x) + 2, y: CGFloat(targetHeight) - 14), withAttributes: labelAttrs)
                x += 100
            }
            var y = 100
            while y < targetHeight {
                linePath.move(to: imgPt(0, CGFloat(y)))
                linePath.line(to: imgPt(CGFloat(targetWidth), CGFloat(y)))
                let str = NSString(string: "\(Int(originCG.y) + y)")
                str.draw(at: NSPoint(x: 2, y: CGFloat(targetHeight - y) + 2), withAttributes: labelAttrs)
                y += 100
            }
            linePath.stroke()
        }

        if !elements.isEmpty {
            let tagAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold),
                .foregroundColor: NSColor.white
            ]
            for el in elements.prefix(120) {
                let rx = el.frameCG.origin.x - originCG.x
                let ry = el.frameCG.origin.y - originCG.y
                if rx < 0 || ry < 0 || rx >= CGFloat(targetWidth) || ry >= CGFloat(targetHeight) { continue }
                let boxRect = NSRect(
                    x: rx,
                    y: CGFloat(targetHeight) - ry - el.frameCG.height,
                    width: el.frameCG.width,
                    height: el.frameCG.height
                )
                NSColor(calibratedRed: 0.95, green: 0.24, blue: 0.28, alpha: 0.65).setStroke()
                let bp = NSBezierPath(rect: boxRect)
                bp.lineWidth = 1.0
                bp.stroke()

                let tag = " \(el.index) " as NSString
                let sz = tag.size(withAttributes: tagAttrs)
                let badgeRect = NSRect(
                    x: max(0, min(CGFloat(targetWidth) - sz.width, rx)),
                    y: max(0, min(CGFloat(targetHeight) - sz.height, CGFloat(targetHeight) - ry - sz.height)),
                    width: sz.width,
                    height: sz.height
                )
                NSColor(calibratedRed: 0.85, green: 0.14, blue: 0.20, alpha: 0.88).setFill()
                NSBezierPath(roundedRect: badgeRect, xRadius: 3, yRadius: 3).fill()
                tag.draw(in: badgeRect, withAttributes: tagAttrs)
            }
        }

        if drawCursor {
            let cur = currentCursorCG()
            let cx = cur.x - originCG.x
            let cy = cur.y - originCG.y
            if cx >= 0 && cy >= 0 && cx <= CGFloat(targetWidth) && cy <= CGFloat(targetHeight) {
                let p = imgPt(cx, cy)
                let ring = NSBezierPath(ovalIn: NSRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18))
                NSColor(calibratedRed: 1.0, green: 0.22, blue: 0.22, alpha: 0.95).setStroke()
                ring.lineWidth = 2.2
                ring.stroke()

                let cross = NSBezierPath()
                cross.move(to: NSPoint(x: p.x - 13, y: p.y))
                cross.line(to: NSPoint(x: p.x + 13, y: p.y))
                cross.move(to: NSPoint(x: p.x, y: p.y - 13))
                cross.line(to: NSPoint(x: p.x, y: p.y + 13))
                cross.lineWidth = 1.4
                cross.stroke()
            }
        }

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - Input Synthesis (Mouse, Keyboard, Pasteboard)

final class InputSynthesizer {
    private let keyCodeMap: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
        "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "equal": 24, "9": 25, "7": 26,
        "-": 27, "minus": 27, "8": 28, "0": 29, "]": 30, "bracketright": 30, "o": 31,
        "u": 32, "[": 33, "bracketleft": 33, "i": 34, "p": 35,
        "return": 36, "enter": 36, "kp_enter": 76,
        "l": 37, "j": 38, "'": 39, "apostrophe": 39, "k": 40, ";": 41, "semicolon": 41,
        "\\": 42, "backslash": 42, ",": 43, "comma": 43, "/": 44, "slash": 44,
        "n": 45, "m": 46, ".": 47, "period": 47,
        "tab": 48, "space": 49, "`": 50, "grave": 50,
        "backspace": 51, "delete": 51, "forwarddelete": 117, "kp_delete": 117,
        "escape": 53, "esc": 53,
        "f17": 64, "f18": 79, "f19": 80, "f20": 90,
        "f5": 96, "f6": 97, "f7": 98, "f3": 99, "f8": 100, "f9": 101, "f11": 103,
        "f13": 105, "f16": 106, "f14": 107, "f10": 109, "f12": 111, "f15": 113,
        "help": 114, "home": 115, "page_up": 116, "pageup": 116, "prior": 116,
        "f4": 118, "end": 119, "f2": 120, "page_down": 121, "pagedown": 121, "next": 121,
        "f1": 122, "left": 123, "arrowleft": 123, "right": 124, "arrowright": 124,
        "down": 125, "arrowdown": 125, "up": 126, "arrowup": 126
    ]

    private let shiftedSymbols: [String: (CGKeyCode, CGEventFlags)] = [
        "!": (18, .maskShift), "@": (19, .maskShift), "#": (20, .maskShift),
        "$": (21, .maskShift), "%": (23, .maskShift), "^": (22, .maskShift),
        "&": (26, .maskShift), "*": (28, .maskShift), "(": (25, .maskShift),
        ")": (29, .maskShift), "_": (27, .maskShift), "+": (24, .maskShift),
        "plus": (24, .maskShift), "{": (33, .maskShift), "}": (30, .maskShift),
        "|": (42, .maskShift), ":": (41, .maskShift), "\"": (39, .maskShift),
        "<": (43, .maskShift), "less": (43, .maskShift),
        ">": (47, .maskShift), "greater": (47, .maskShift),
        "?": (44, .maskShift), "~": (50, .maskShift)
    ]

    func parseModifierAndKey(_ chord: String) -> (flags: CGEventFlags, keyCode: CGKeyCode?) {
        let parts = chord.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        var flags: CGEventFlags = []
        var mainKey: CGKeyCode? = nil

        for p in parts {
            switch p {
            case "cmd", "command", "super", "super_l", "super_r", "meta", "meta_l", "win":
                flags.insert(.maskCommand)
            case "ctrl", "control", "control_l", "control_r":
                flags.insert(.maskControl)
            case "alt", "opt", "option", "alt_l", "alt_r":
                flags.insert(.maskAlternate)
            case "shift", "shift_l", "shift_r":
                flags.insert(.maskShift)
            default:
                if let kc = keyCodeMap[p] {
                    mainKey = kc
                } else if let (kc, extra) = shiftedSymbols[p] {
                    mainKey = kc
                    flags.insert(extra)
                }
            }
        }
        return (flags, mainKey)
    }

    private func postTagged(_ ev: CGEvent?) {
        guard let ev = ev else { return }
        ev.setIntegerValueField(.eventSourceUserData, value: AGY_EVENT_TAG)
        ev.post(tap: .cghidEventTap)
    }

    func checkCornerFailsafe() -> Bool {
        let pt = currentCursorCG()
        return pt.x <= 2 && pt.y <= 2
    }

    var onCursorStep: ((CGPoint) -> Void)?

    func smoothMove(to dest: CGPoint, durationSec: Double? = nil, checkAbort: () -> Bool) -> Bool {
        let start = currentCursorCG()
        let dist = hypot(dest.x - start.x, dest.y - start.y)
        let src = CGEventSource(stateID: .hidSystemState)
        if dist < 4 {
            let ev = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: dest, mouseButton: .left)
            postTagged(ev)
            onCursorStep?(dest)
            return true
        }

        // Natural 120Hz curved glide: ~0.36s for short hops up to ~0.68s across the screen
        let speedScale = VisualConfig.load().moveDurationScale
        let dur = (durationSec ?? min(0.68, max(0.36, Double(dist) * 0.00055 + 0.24))) * speedScale
        let curve = SmoothCurve(from: start, to: dest)
        let t0 = CACurrentMediaTime()
        let frameDt = 1.0 / 120.0

        while true {
            if checkAbort() || checkCornerFailsafe() { return false }
            let elapsed = CACurrentMediaTime() - t0
            let progress = min(1.0, elapsed / dur)
            let pt = curve.point(at: progress)
            let ev = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)
            postTagged(ev)
            onCursorStep?(pt)
            if progress >= 1.0 { break }
            Thread.sleep(forTimeInterval: frameDt)
        }
        return true
    }

    func click(at pt: CGPoint, button: String, count: Int, keyChord: String?, holdMs: Int, checkAbort: () -> Bool) -> Bool {
        if !smoothMove(to: pt, checkAbort: checkAbort) { return false }
        Thread.sleep(forTimeInterval: 0.055)
        let src = CGEventSource(stateID: .hidSystemState)
        let btnLower = button.lowercased()
        let (downType, upType, cgBtn): (CGEventType, CGEventType, CGMouseButton) = {
            if btnLower == "right" || btnLower == "r" {
                return (.rightMouseDown, .rightMouseUp, .right)
            } else if btnLower == "middle" || btnLower == "m" {
                return (.otherMouseDown, .otherMouseUp, .center)
            }
            return (.leftMouseDown, .leftMouseUp, .left)
        }()

        let (flags, _) = keyChord != nil ? parseModifierAndKey(keyChord!) : ([], nil)
        let clicks = max(1, min(count, 4))
        let holdSec = Double(max(35, min(holdMs, 5000))) / 1000.0

        for i in 1...clicks {
            if checkAbort() { return false }
            let down = CGEvent(mouseEventSource: src, mouseType: downType, mouseCursorPosition: pt, mouseButton: cgBtn)
            down?.flags = flags
            down?.setIntegerValueField(.mouseEventClickState, value: Int64(i))
            postTagged(down)

            Thread.sleep(forTimeInterval: i == clicks ? holdSec : 0.04)

            let up = CGEvent(mouseEventSource: src, mouseType: upType, mouseCursorPosition: pt, mouseButton: cgBtn)
            up?.flags = flags
            up?.setIntegerValueField(.mouseEventClickState, value: Int64(i))
            postTagged(up)

            if i < clicks { Thread.sleep(forTimeInterval: 0.055) }
        }
        return true
    }

    func drag(waypoints: [CGPoint], keyChord: String?, checkAbort: () -> Bool) -> Bool {
        guard waypoints.count >= 2 else { return false }
        let first = waypoints[0]
        if !smoothMove(to: first, checkAbort: checkAbort) { return false }
        Thread.sleep(forTimeInterval: 0.05)

        let src = CGEventSource(stateID: .hidSystemState)
        let (flags, _) = keyChord != nil ? parseModifierAndKey(keyChord!) : ([], nil)

        let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: first, mouseButton: .left)
        down?.flags = flags
        postTagged(down)
        Thread.sleep(forTimeInterval: 0.055)

        let frameDt = 1.0 / 120.0
        var prev = first
        for target in waypoints.dropFirst() {
            let dist = hypot(target.x - prev.x, target.y - prev.y)
            let dur = min(0.75, max(0.35, Double(dist) * 0.0006 + 0.22))
            let t0 = CACurrentMediaTime()
            while true {
                if checkAbort() || checkCornerFailsafe() {
                    let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: prev, mouseButton: .left)
                    postTagged(up)
                    return false
                }
                let progress = min(1.0, (CACurrentMediaTime() - t0) / dur)
                let u = SmoothCurve.minimumJerk(progress)
                let cur = CGPoint(x: prev.x + (target.x - prev.x) * u, y: prev.y + (target.y - prev.y) * u)
                let dragEv = CGEvent(mouseEventSource: src, mouseType: .leftMouseDragged, mouseCursorPosition: cur, mouseButton: .left)
                dragEv?.flags = flags
                postTagged(dragEv)
                onCursorStep?(cur)
                if progress >= 1.0 { break }
                Thread.sleep(forTimeInterval: frameDt)
            }
            prev = target
        }

        Thread.sleep(forTimeInterval: 0.045)
        let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: prev, mouseButton: .left)
        up?.flags = flags
        postTagged(up)
        return true
    }

    func scroll(at pt: CGPoint?, dx: Int32, dy: Int32, keyChord: String?, checkAbort: () -> Bool) -> Bool {
        if let targetPt = pt {
            if !smoothMove(to: targetPt, checkAbort: checkAbort) { return false }
            Thread.sleep(forTimeInterval: 0.03)
        }
        let src = CGEventSource(stateID: .hidSystemState)
        let (flags, _) = keyChord != nil ? parseModifierAndKey(keyChord!) : ([], nil)
        let ticks: Int32 = 24 // 120Hz smooth inertial scroll over ~200ms
        let stepX = dx / ticks
        let stepY = dy / ticks
        let remX = dx - stepX * (ticks - 1)
        let remY = dy - stepY * (ticks - 1)

        for i in 0..<ticks {
            if checkAbort() { return false }
            let wy = (i == ticks - 1) ? remY : stepY
            let wx = (i == ticks - 1) ? remX : stepX
            let ev = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2, wheel1: wy, wheel2: wx, wheel3: 0)
            ev?.flags = flags
            postTagged(ev)
            Thread.sleep(forTimeInterval: 1.0 / 120.0)
        }
        return true
    }

    func pressKey(_ chord: String, holdMs: Int = 25) -> Bool {
        let (flags, keyCodeOpt) = parseModifierAndKey(chord)
        guard let keyCode = keyCodeOpt else { return false }
        let src = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true)
        down?.flags = flags
        postTagged(down)
        usleep(UInt32(max(15, min(holdMs, 3000)) * 1000))
        let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false)
        up?.flags = flags
        postTagged(up)
        return true
    }

    func typeUnicodeText(_ text: String, checkAbort: () -> Bool) -> Bool {
        let src = CGEventSource(stateID: .hidSystemState)
        // Chunk in groups of up to 16 UTF-16 code units for reliable delivery across Cocoa & Electron
        let utf16 = Array(text.utf16)
        var idx = 0
        while idx < utf16.count {
            if checkAbort() { return false }
            let end = min(idx + 16, utf16.count)
            var slice = Array(utf16[idx..<end])
            let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true)
            down?.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
            postTagged(down)
            let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)
            up?.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
            postTagged(up)
            usleep(10_000)
            idx = end
        }
        return true
    }

    func pasteWithRestore(text: String, format: String) {
        let onMainSync: (() -> Void) -> Void = { block in
            if Thread.isMainThread { block() } else { DispatchQueue.main.sync(execute: block) }
        }
        var savedItems: [[NSPasteboard.PasteboardType: Data]] = []
        onMainSync {
            let pb = NSPasteboard.general
            if let items = pb.pasteboardItems {
                for item in items {
                    var entry: [NSPasteboard.PasteboardType: Data] = [:]
                    for t in item.types {
                        if let d = item.data(forType: t) {
                            entry[t] = d
                        }
                    }
                    if !entry.isEmpty { savedItems.append(entry) }
                }
            }

            pb.clearContents()
            let fmt = format.lowercased()
            if fmt == "html" {
                let newItem = NSPasteboardItem()
                if let htmlData = text.data(using: .utf8) {
                    newItem.setData(htmlData, forType: .html)
                }
                newItem.setString(text, forType: .string)
                pb.writeObjects([newItem])
            } else {
                pb.setString(text, forType: .string)
            }
        }

        Thread.sleep(forTimeInterval: 0.04)
        _ = pressKey("cmd+v", holdMs: 30)
        Thread.sleep(forTimeInterval: 0.22)

        onMainSync {
            let pb = NSPasteboard.general
            pb.clearContents()
            if !savedItems.isEmpty {
                var restored: [NSPasteboardItem] = []
                for entry in savedItems {
                    let pi = NSPasteboardItem()
                    for (t, d) in entry {
                        pi.setData(d, forType: t)
                    }
                    restored.append(pi)
                }
                pb.writeObjects(restored)
            }
        }
    }
}

// MARK: - App & Window Discovery + Coordinator

struct ResolvedWindow {
    let app: NSRunningApplication
    let windowID: CGWindowID
    let title: String
    let boundsCG: CGRect
}

final class ComputerUseService: NSObject {
    let hud = HUDController()
    let liveStage = LiveStageController()
    let trailOverlay = DesktopTrailOverlay()
    let recorder = ScreenRecorder()
    let permsPanel = PermissionsPanelController()
    let axEngine = AXEngine()
    let capturer = ScreenCapturer()
    let input = InputSynthesizer()

    private var abortEpoch: Int = 0
    private var lastEscAbortTime: Date = .distantPast

    override init() {
        super.init()
        hud.onStopClicked = { [weak self] in
            self?.triggerUserAbort()
        }
        liveStage.onStopRequested = { [weak self] in
            self?.triggerUserAbort()
        }
        input.onCursorStep = { [weak self] pt in
            self?.trailOverlay.updateCursor(posCG: pt)
            self?.liveStage.updateCursorOnly(globalCG: pt)
        }
        installEscMonitor()
    }

    func triggerUserAbort() {
        abortEpoch += 1
        lastEscAbortTime = Date()
        trailOverlay.deactivate()
        liveStage.updateStep("⏹ 已按 Esc 紧急中断操控")
        hud.showAborted()
    }

    private func installEscMonitor() {
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            guard let self = self else { return }
            if ev.keyCode == 53 && self.hud.isActive {
                if let cg = ev.cgEvent, cg.getIntegerValueField(.eventSourceUserData) == AGY_EVENT_TAG {
                    return
                }
                self.triggerUserAbort()
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            if ev.keyCode == 53, let self = self, self.hud.isActive {
                self.triggerUserAbort()
            }
            return ev
        }
    }

    private func recentlyAborted() -> Bool {
        return Date().timeIntervalSince(lastEscAbortTime) < 1.5
    }

    private func bringAppToFront(_ app: NSRunningApplication) {
        app.unhide()
        if AXIsProcessTrusted() {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            _ = AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
        _ = app.activate()
    }

    // MARK: App & Window Resolution

    func listVisibleWindows() -> [[String: Any]] {
        let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var out: [[String: Any]] = []
        for w in raw {
            let layer = (w[kCGWindowLayer as String] as? Int) ?? 0
            if layer != 0 { continue }
            guard let boundsDict = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = boundsDict["X"], let y = boundsDict["Y"],
                  let width = boundsDict["Width"], let height = boundsDict["Height"],
                  width >= 60, height >= 40 else { continue }
            let winID = (w[kCGWindowNumber as String] as? Int) ?? 0
            let pid = (w[kCGWindowOwnerPID as String] as? Int) ?? 0
            let owner = (w[kCGWindowOwnerName as String] as? String) ?? ""
            let title = (w[kCGWindowName as String] as? String) ?? ""
            if owner == "Antigravity Computer Use" { continue }
            out.append([
                "windowId": winID,
                "pid": pid,
                "ownerName": owner,
                "title": title,
                "bounds": [
                    "x": Int(x.rounded()),
                    "y": Int(y.rounded()),
                    "width": Int(width.rounded()),
                    "height": Int(height.rounded())
                ]
            ])
        }
        return out
    }

    func listApps(includeInstalled: Bool) -> [[String: Any]] {
        let windows = listVisibleWindows()
        var winsByPid: [Int: [[String: Any]]] = [:]
        for w in windows {
            if let pid = w["pid"] as? Int {
                winsByPid[pid, default: []].append(w)
            }
        }

        var seenBundleIds = Set<String>()
        var result: [[String: Any]] = []

        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let bid = app.bundleIdentifier ?? app.localizedName ?? "pid:\(app.processIdentifier)"
            if bid == "dev.antigravity.computer-use" { continue }
            seenBundleIds.insert(bid)
            let pid = Int(app.processIdentifier)
            result.append([
                "id": bid,
                "displayName": app.localizedName ?? bid,
                "pid": pid,
                "isRunning": true,
                "isActive": app.isActive,
                "windows": winsByPid[pid] ?? []
            ])
        }

        if includeInstalled {
            let appDirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities"]
            let fm = FileManager.default
            for dir in appDirs {
                guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
                for item in items where item.hasSuffix(".app") {
                    let full = (dir as NSString).appendingPathComponent(item)
                    guard let bundle = Bundle(path: full),
                          let bid = bundle.bundleIdentifier,
                          !seenBundleIds.contains(bid) else { continue }
                    seenBundleIds.insert(bid)
                    let disp = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                        ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                        ?? (item as NSString).deletingPathExtension
                    result.append([
                        "id": bid,
                        "displayName": disp,
                        "path": full,
                        "isRunning": false,
                        "windows": []
                    ])
                }
            }
        }
        return result
    }

    func resolveRunningApp(identifier: String, launchIfNeeded: Bool) -> (NSRunningApplication?, String?) {
        let q = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return (nil, "未提供应用名称或 Bundle ID") }
        let qLower = q.lowercased()

        let regularApps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        if let exactBid = regularApps.first(where: { ($0.bundleIdentifier ?? "").lowercased() == qLower }) {
            return (exactBid, nil)
        }
        if let exactName = regularApps.first(where: { ($0.localizedName ?? "").lowercased() == qLower }) {
            return (exactName, nil)
        }
        if let bundlePathMatch = regularApps.first(where: { (($0.bundleURL?.deletingPathExtension().lastPathComponent) ?? "").lowercased() == qLower }) {
            return (bundlePathMatch, nil)
        }
        if let fuzzy = regularApps.first(where: {
            ($0.localizedName ?? "").lowercased().contains(qLower) || ($0.bundleIdentifier ?? "").lowercased().contains(qLower)
        }) {
            return (fuzzy, nil)
        }

        guard launchIfNeeded else {
            return (nil, "应用「\(q)」当前未运行")
        }

        // Resolve bundle URL by Bundle ID or /Applications search
        var appURL: URL? = NSWorkspace.shared.urlForApplication(withBundleIdentifier: q)
        if appURL == nil && q.hasSuffix(".app") && FileManager.default.fileExists(atPath: q) {
            appURL = URL(fileURLWithPath: q)
        }
        if appURL == nil {
            let searchDirs = [
                "/Applications",
                "/System/Applications",
                "/System/Applications/Utilities",
                (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
            ]
            for dir in searchDirs {
                let candidate = (dir as NSString).appendingPathComponent("\(q).app")
                if FileManager.default.fileExists(atPath: candidate) {
                    appURL = URL(fileURLWithPath: candidate)
                    break
                }
                if let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) {
                    for e in entries where e.hasSuffix(".app") {
                        let p = (dir as NSString).appendingPathComponent(e)
                        if let b = Bundle(path: p) {
                            let dName = (b.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? ""
                            let bName = (b.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? ""
                            let stem = (e as NSString).deletingPathExtension
                            if dName.lowercased() == qLower || bName.lowercased() == qLower || stem.lowercased() == qLower {
                                appURL = URL(fileURLWithPath: p)
                                break
                            }
                        }
                    }
                }
                if appURL != nil { break }
            }
        }

        guard let targetURL = appURL else {
            return (nil, "找不到应用「\(q)」，请先调用 computer_use_list_apps 查看准确的软件名称或 Bundle ID")
        }

        let sem = DispatchSemaphore(value: 0)
        var launchedApp: NSRunningApplication?
        var launchErr: Error?
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: targetURL, configuration: cfg) { app, err in
            launchedApp = app
            launchErr = err
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 6.0)
        if let app = launchedApp {
            // Wait up to 1.2s for its main window to appear
            for _ in 0..<8 {
                let pid = Int(app.processIdentifier)
                if listVisibleWindows().contains(where: { ($0["pid"] as? Int) == pid }) {
                    break
                }
                usleep(150_000)
            }
            return (app, nil)
        }
        return (nil, "启动应用「\(q)」失败: \(launchErr?.localizedDescription ?? "未知错误")")
    }

    func bestWindow(for app: NSRunningApplication, activateIfMissing: Bool = true) -> ResolvedWindow? {
        let pid = Int(app.processIdentifier)
        var wins = listVisibleWindows().filter { ($0["pid"] as? Int) == pid }
        if wins.isEmpty && activateIfMissing {
            app.unhide()
            bringAppToFront(app)
            // Re-open default window if app has none open (e.g. Finder/Notes in Dock)
            if let url = app.bundleURL {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: nil)
            }
            for _ in 0..<8 {
                usleep(140_000)
                wins = listVisibleWindows().filter { ($0["pid"] as? Int) == pid }
                if !wins.isEmpty { break }
            }
        }
        guard let first = wins.first,
              let winID = first["windowId"] as? Int,
              let bounds = first["bounds"] as? [String: Int] else {
            return nil
        }
        let rect = CGRect(
            x: bounds["x"] ?? 0,
            y: bounds["y"] ?? 0,
            width: bounds["width"] ?? 800,
            height: bounds["height"] ?? 600
        )
        let session = axEngine.getSession(for: app.processIdentifier)
        session.lastWindowBounds = rect
        session.lastWindowID = CGWindowID(winID)
        return ResolvedWindow(
            app: app,
            windowID: CGWindowID(winID),
            title: (first["title"] as? String) ?? "",
            boundsCG: rect
        )
    }

    // MARK: - RPC Dispatcher (Executed on Main Thread for AppKit/AX Thread Safety)

    func handleRPC(method: String, params: [String: Any]) -> [String: Any] {
        if method == "ping" {
            return ["ok": true, "pong": true]
        }
        if method == "finish" {
            trailOverlay.deactivate()
            liveStage.finishSession()
            hud.hideNow()
            return ["ok": true, "status": "idle"]
        }
        if method == "status" {
            let promptPerms = (params["prompt_permissions"] as? Bool) ?? false
            let openPanel = (params["open_panel"] as? Bool) ?? false
            let openStage = (params["open_stage"] as? Bool) ?? false
            if promptPerms {
                let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(opts)
                if !CGPreflightScreenCaptureAccess() {
                    _ = CGRequestScreenCaptureAccess()
                }
            }
            if openPanel {
                permsPanel.showWindow()
            }
            if openStage {
                liveStage.presentForDesktop(stepText: "实时操控画面已就绪 (120Hz)")
            }
            let cur = currentCursorCG()
            var screensInfo: [[String: Any]] = []
            let readScreens = {
                screensInfo = NSScreen.screens.enumerated().map { idx, s in
                    let cg = appKitRectToCG(s.frame)
                    return [
                        "displayIndex": idx + 1,
                        "name": s.localizedName,
                        "x": Int(cg.origin.x.rounded()),
                        "y": Int(cg.origin.y.rounded()),
                        "width": Int(cg.width.rounded()),
                        "height": Int(cg.height.rounded()),
                        "scaleFactor": s.backingScaleFactor
                    ]
                }
            }
            if Thread.isMainThread { readScreens() } else { DispatchQueue.main.sync(execute: readScreens) }
            let front = NSWorkspace.shared.frontmostApplication
            return [
                "ok": true,
                "appBundlePath": Bundle.main.bundlePath,
                "bundleId": Bundle.main.bundleIdentifier ?? "dev.antigravity.computer-use",
                "accessibilityTrusted": AXIsProcessTrusted(),
                "screenCaptureTrusted": CGPreflightScreenCaptureAccess(),
                "cursor": ["x": Int(cur.x.rounded()), "y": Int(cur.y.rounded())],
                "frontmostApp": [
                    "id": front?.bundleIdentifier ?? "",
                    "displayName": front?.localizedName ?? ""
                ],
                "screens": screensInfo
            ]
        }

        if method == "start_recording" || method == "stop_recording" {
            let sem = DispatchSemaphore(value: 0)
            var out: [String: Any] = ["ok": false, "error": "timeout"]
            if method == "start_recording" {
                let fps = (params["fps"] as? Int) ?? 120
                let includeStage = (params["include_stage"] as? Bool) ?? true
                recorder.start(fps: fps, includeStage: includeStage) { r in out = r; sem.signal() }
            } else {
                recorder.stop { r in out = r; sem.signal() }
            }
            _ = sem.wait(timeout: .now() + 15)
            return out
        }

        if method == "list_apps" {
            let includeInstalled = (params["include_installed"] as? Bool) ?? false
            return [
                "ok": true,
                "apps": listApps(includeInstalled: includeInstalled)
            ]
        }

        if recentlyAborted() {
            return [
                "ok": false,
                "aborted": true,
                "error": "用户刚按下了 Esc 停止操控，已暂停执行后续动作。请向用户确认后再继续。"
            ]
        }

        switch method {
        case "get_app_state":
            return rpcGetAppState(params)
        case "get_desktop_state":
            return rpcGetDesktopState(params)
        case "click":
            return rpcClick(params)
        case "move":
            return rpcMove(params)
        case "drag":
            return rpcDrag(params)
        case "scroll":
            return rpcScroll(params)
        case "type_text":
            return rpcTypeText(params)
        case "set_value":
            return rpcSetValue(params)
        case "paste":
            return rpcPaste(params)
        case "press_key":
            return rpcPressKey(params)
        case "select_text":
            return rpcSelectText(params)
        case "perform_action":
            return rpcPerformAction(params)
        default:
            return ["ok": false, "error": "Unknown method: \(method)"]
        }
    }

    // MARK: Individual RPC Implementations

    private func rpcGetAppState(_ params: [String: Any]) -> [String: Any] {
        let appQuery = (params["app"] as? String) ?? ""
        let launch = (params["launch_if_needed"] as? Bool) ?? true
        let includeShot = (params["include_screenshot"] as? Bool) ?? true
        let disableDiff = (params["disable_diff"] as? Bool) ?? false
        let drawElements = (params["draw_elements"] as? Bool) ?? false
        let activate = (params["activate"] as? Bool) ?? false

        let (appOpt, errMsg) = resolveRunningApp(identifier: appQuery, launchIfNeeded: launch)
        guard let app = appOpt else {
            return ["ok": false, "error": errMsg ?? "无法找到目标应用"]
        }
        if activate {
            bringAppToFront(app)
            usleep(120_000)
        }

        hud.showActive(targetName: app.localizedName ?? appQuery)

        guard let win = bestWindow(for: app, activateIfMissing: true) else {
            return [
                "ok": false,
                "app": app.bundleIdentifier ?? appQuery,
                "displayName": app.localizedName ?? appQuery,
                "error": "应用「\(app.localizedName ?? appQuery)」当前没有可见窗口"
            ]
        }

        liveStage.presentForWindow(
            windowID: win.windowID,
            appName: app.localizedName ?? appQuery,
            boundsCG: win.boundsCG,
            stepText: "👁 正在观察窗口：\(app.localizedName ?? appQuery)"
        )

        let (axText, elements, focusedLine) = axEngine.captureAppTree(
            pid: app.processIdentifier,
            windowOrigin: win.boundsCG.origin,
            disableDiff: disableDiff
        )

        var shotInfo: [String: Any]? = nil
        var shotWarning: String? = nil
        if includeShot {
            let shot = capturer.captureWindow(
                windowID: win.windowID,
                logicalBounds: win.boundsCG,
                elements: elements,
                drawElements: drawElements,
                drawCursor: false
            )
            if let path = shot.path {
                shotInfo = [
                    "path": path,
                    "width": shot.width,
                    "height": shot.height,
                    "coordinateSpace": "window-relative logical points (0,0 is window top-left)"
                ]
            } else {
                shotWarning = shot.error
            }
        }

        var resp: [String: Any] = [
            "ok": true,
            "app": app.bundleIdentifier ?? appQuery,
            "displayName": app.localizedName ?? appQuery,
            "pid": Int(app.processIdentifier),
            "window": [
                "windowId": Int(win.windowID),
                "title": win.title,
                "x": Int(win.boundsCG.origin.x.rounded()),
                "y": Int(win.boundsCG.origin.y.rounded()),
                "width": Int(win.boundsCG.width.rounded()),
                "height": Int(win.boundsCG.height.rounded())
            ],
            "elementCount": elements.count,
            "accessibilityTree": axText
        ]
        if let f = focusedLine { resp["focusedElement"] = f }
        if let s = shotInfo { resp["screenshot"] = s }
        if let w = shotWarning { resp["screenshotWarning"] = w }
        return resp
    }

    private func rpcGetDesktopState(_ params: [String: Any]) -> [String: Any] {
        let displayIdx = (params["display_index"] as? Int) ?? 1
        let drawCursor = (params["draw_cursor"] as? Bool) ?? true
        let drawGrid = (params["draw_grid"] as? Bool) ?? false

        hud.showActive(targetName: "全屏桌面")
        liveStage.presentForDesktop(stepText: "👁 正在观察全屏桌面")
        let shot = capturer.captureDesktop(displayIndex: displayIdx, drawCursor: drawCursor, drawGrid: drawGrid)
        let cur = currentCursorCG()
        let front = NSWorkspace.shared.frontmostApplication

        var resp: [String: Any] = [
            "ok": shot.path != nil,
            "cursor": ["x": Int(cur.x.rounded()), "y": Int(cur.y.rounded())],
            "frontmostApp": [
                "id": front?.bundleIdentifier ?? "",
                "displayName": front?.localizedName ?? ""
            ],
            "visibleWindows": Array(listVisibleWindows().prefix(20))
        ]
        if let path = shot.path {
            resp["screenshot"] = [
                "path": path,
                "originX": shot.originX,
                "originY": shot.originY,
                "width": shot.width,
                "height": shot.height,
                "coordinateSpace": "global desktop logical points"
            ]
        } else {
            resp["error"] = shot.error ?? "全屏截图失败"
        }
        return resp
    }

    private func ensurePermissionForInput() -> String? {
        if !AXIsProcessTrusted() {
            return "尚未授予「辅助功能 (Accessibility)」权限，macOS 拦截了鼠标/键盘控制。请先调用 computer_use_status(open_panel: true, prompt_permissions: true) 让用户在系统设置中开启授权。"
        }
        return nil
    }

    private func resolveTargetPointAndFocus(
        params: [String: Any],
        activateApp: Bool = true
    ) -> (point: CGPoint?, element: CachedAXElement?, app: NSRunningApplication?, error: String?) {
        let appQuery = (params["app"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let elemIdx = params["element_index"] as? Int
        let xOpt = (params["x"] as? NSNumber)?.doubleValue
        let yOpt = (params["y"] as? NSNumber)?.doubleValue

        if !appQuery.isEmpty {
            let (appOpt, errMsg) = resolveRunningApp(identifier: appQuery, launchIfNeeded: true)
            guard let app = appOpt else {
                return (nil, nil, nil, errMsg ?? "找不到应用 \(appQuery)")
            }
            hud.showActive(targetName: app.localizedName ?? appQuery)
            if activateApp && !app.isActive {
                bringAppToFront(app)
                usleep(100_000)
            }

            if let idx = elemIdx {
                guard let el = axEngine.lookupElement(pid: app.processIdentifier, index: idx) else {
                    return (nil, nil, app, "找不到元素编号 [\(idx)]，请先调用 computer_use_get_app_state 刷新最新界面元素")
                }
                let center = CGPoint(x: el.frameCG.midX, y: el.frameCG.midY)
                return (center, el, app, nil)
            }

            if let rx = xOpt, let ry = yOpt {
                let winOrigin: CGPoint = {
                    if let win = bestWindow(for: app, activateIfMissing: true) {
                        return win.boundsCG.origin
                    }
                    return axEngine.getSession(for: app.processIdentifier).lastWindowBounds.origin
                }()
                return (CGPoint(x: winOrigin.x + rx, y: winOrigin.y + ry), nil, app, nil)
            }
            return (nil, nil, app, nil)
        } else {
            hud.showActive(targetName: "桌面鼠标")
            if let gx = xOpt, let gy = yOpt {
                return (CGPoint(x: gx, y: gy), nil, nil, nil)
            }
            return (currentCursorCG(), nil, nil, nil)
        }
    }

    private func rpcClick(_ params: [String: Any]) -> [String: Any] {
        if let permErr = ensurePermissionForInput() {
            return ["ok": false, "permissionRequired": "accessibility", "error": permErr]
        }
        let button = (params["mouse_button"] as? String) ?? "left"
        let clickCount = (params["click_count"] as? Int) ?? 1
        let keyChord = params["key"] as? String
        let holdMs = (params["duration_ms"] as? Int) ?? 25
        let preferAX = (params["prefer_ax"] as? Bool) ?? false

        let resolved = resolveTargetPointAndFocus(params: params, activateApp: true)
        if let err = resolved.error {
            return ["ok": false, "error": err]
        }

        // Optional pure AXPress when explicitly requested for single left-click without modifiers
        if preferAX,
           let el = resolved.element,
           button == "left",
           clickCount == 1,
           (keyChord == nil || keyChord!.isEmpty),
           el.actions.contains("AXPress") {
            let axRes = AXUIElementPerformAction(el.ref, kAXPressAction as CFString)
            if axRes == .success {
                hud.showClickRipple(at: CGPoint(x: el.frameCG.midX, y: el.frameCG.midY), isRightClick: false)
                usleep(120_000)
                return [
                    "ok": true,
                    "mode": "ax_press",
                    "elementIndex": el.index,
                    "point": ["x": Int(el.frameCG.midX.rounded()), "y": Int(el.frameCG.midY.rounded())]
                ]
            }
        }

        guard let pt = resolved.point else {
            return ["ok": false, "error": "缺少点击目标：请提供 element_index 或 (x, y) 坐标"]
        }

        if let app = resolved.app, let win = bestWindow(for: app, activateIfMissing: false) {
            liveStage.presentForWindow(
                windowID: win.windowID,
                appName: app.localizedName ?? "应用",
                boundsCG: win.boundsCG,
                stepText: "🖱 120Hz 平滑移动并点击 (\(Int(pt.x - win.boundsCG.origin.x)), \(Int(pt.y - win.boundsCG.origin.y)))"
            )
        } else {
            liveStage.presentForDesktop(stepText: "🖱 120Hz 平滑移动并点击 (\(Int(pt.x)), \(Int(pt.y)))")
        }

        let tagLabel = clickCount >= 2 ? "双击" : (button.lowercased().hasPrefix("r") ? "右键点击" : "点击")
        trailOverlay.activate(initialPosCG: currentCursorCG(), label: tagLabel)

        let startEpoch = abortEpoch
        let ok = input.click(
            at: pt,
            button: button,
            count: clickCount,
            keyChord: keyChord,
            holdMs: holdMs,
            checkAbort: { [weak self] in (self?.abortEpoch ?? startEpoch) != startEpoch }
        )
        if !ok {
            return ["ok": false, "aborted": true, "error": "点击已被用户按 Esc 中断"]
        }
        let isRight = button.lowercased().hasPrefix("r")
        trailOverlay.emitClickWave(at: pt, isRightClick: isRight)
        liveStage.showStageClickPulse(globalCG: pt)
        liveStage.updateStep("✓ 已完成\(tagLabel)", cursorCG: pt)
        Thread.sleep(forTimeInterval: 0.10)
        return [
            "ok": true,
            "mode": "cg_mouse_120hz",
            "button": button,
            "clickCount": clickCount,
            "point": ["x": Int(pt.x.rounded()), "y": Int(pt.y.rounded())]
        ]
    }

    private func rpcMove(_ params: [String: Any]) -> [String: Any] {
        if let permErr = ensurePermissionForInput() {
            return ["ok": false, "permissionRequired": "accessibility", "error": permErr]
        }
        if let dx = (params["dx"] as? NSNumber)?.doubleValue,
           let dy = (params["dy"] as? NSNumber)?.doubleValue {
            hud.showActive(targetName: "桌面鼠标")
            let cur = currentCursorCG()
            let dest = CGPoint(x: cur.x + dx, y: cur.y + dy)
            trailOverlay.activate(initialPosCG: cur, label: "移动光标")
            liveStage.updateStep("🖱 移动光标 → (\(Int(dest.x)), \(Int(dest.y)))")
            let startEpoch = abortEpoch
            let ok = input.smoothMove(to: dest, checkAbort: { [weak self] in (self?.abortEpoch ?? startEpoch) != startEpoch })
            return ok
                ? ["ok": true, "cursor": ["x": Int(dest.x.rounded()), "y": Int(dest.y.rounded())]]
                : ["ok": false, "aborted": true, "error": "移动已被用户中断"]
        }

        let resolved = resolveTargetPointAndFocus(params: params, activateApp: false)
        if let err = resolved.error { return ["ok": false, "error": err] }
        guard let pt = resolved.point else { return ["ok": false, "error": "缺少目标坐标"] }
        trailOverlay.activate(initialPosCG: currentCursorCG(), label: "悬停定位")
        liveStage.updateStep("🖱 平滑悬停 → (\(Int(pt.x)), \(Int(pt.y)))")
        let startEpoch = abortEpoch
        let ok = input.smoothMove(to: pt, checkAbort: { [weak self] in (self?.abortEpoch ?? startEpoch) != startEpoch })
        return ok
            ? ["ok": true, "cursor": ["x": Int(pt.x.rounded()), "y": Int(pt.y.rounded())]]
            : ["ok": false, "aborted": true, "error": "移动已被用户中断"]
    }

    private func rpcDrag(_ params: [String: Any]) -> [String: Any] {
        if let permErr = ensurePermissionForInput() {
            return ["ok": false, "permissionRequired": "accessibility", "error": permErr]
        }
        let appQuery = (params["app"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var originOffset = CGPoint.zero
        if !appQuery.isEmpty {
            let (appOpt, errMsg) = resolveRunningApp(identifier: appQuery, launchIfNeeded: true)
            guard let app = appOpt else { return ["ok": false, "error": errMsg ?? "找不到应用"] }
            hud.showActive(targetName: app.localizedName ?? appQuery)
            bringAppToFront(app)
            usleep(100_000)
            if let win = bestWindow(for: app, activateIfMissing: true) {
                originOffset = win.boundsCG.origin
            }
        } else {
            hud.showActive(targetName: "桌面拖拽")
        }

        var points: [CGPoint] = []
        if let rawPath = params["path"] as? [[String: Any]], rawPath.count >= 2 {
            for p in rawPath {
                if let x = (p["x"] as? NSNumber)?.doubleValue, let y = (p["y"] as? NSNumber)?.doubleValue {
                    points.append(CGPoint(x: originOffset.x + x, y: originOffset.y + y))
                }
            }
        } else if let fx = (params["from_x"] as? NSNumber)?.doubleValue,
                  let fy = (params["from_y"] as? NSNumber)?.doubleValue,
                  let tx = (params["to_x"] as? NSNumber)?.doubleValue,
                  let ty = (params["to_y"] as? NSNumber)?.doubleValue {
            points = [
                CGPoint(x: originOffset.x + fx, y: originOffset.y + fy),
                CGPoint(x: originOffset.x + tx, y: originOffset.y + ty)
            ]
        }

        guard points.count >= 2 else {
            return ["ok": false, "error": "拖拽需要提供 from_x/from_y 与 to_x/to_y，或至少两个点的 path 数组"]
        }

        let startEpoch = abortEpoch
        let keyChord = params["key"] as? String
        trailOverlay.activate(initialPosCG: points[0], label: "平滑拖拽")
        liveStage.updateStep("🖱 120Hz 平滑拖拽 (\(Int(points.first!.x)), \(Int(points.first!.y))) → (\(Int(points.last!.x)), \(Int(points.last!.y)))")
        let ok = input.drag(
            waypoints: points,
            keyChord: keyChord,
            checkAbort: { [weak self] in (self?.abortEpoch ?? startEpoch) != startEpoch }
        )
        if !ok {
            return ["ok": false, "aborted": true, "error": "拖拽已被用户中断（Esc 或左上角保护触发）"]
        }
        return [
            "ok": true,
            "from": ["x": Int(points.first!.x.rounded()), "y": Int(points.first!.y.rounded())],
            "to": ["x": Int(points.last!.x.rounded()), "y": Int(points.last!.y.rounded())]
        ]
    }

    private func rpcScroll(_ params: [String: Any]) -> [String: Any] {
        if let permErr = ensurePermissionForInput() {
            return ["ok": false, "permissionRequired": "accessibility", "error": permErr]
        }
        let resolved = resolveTargetPointAndFocus(params: params, activateApp: true)
        if let err = resolved.error { return ["ok": false, "error": err] }

        let dir = ((params["direction"] as? String) ?? "down").lowercased()
        let pages = (params["pages"] as? NSNumber)?.doubleValue ?? 1.0
        let pixelsOpt = (params["pixels"] as? NSNumber)?.intValue
        let magnitude = Int32(pixelsOpt ?? Int((pages * 360.0).rounded()))

        // Note: In macOS CGEvent scrollWheel, negative wheel1 scrolls DOWN (content moves up), positive wheel1 scrolls UP
        var dx: Int32 = 0
        var dy: Int32 = 0
        switch dir {
        case "down", "d": dy = -abs(magnitude)
        case "up", "u": dy = abs(magnitude)
        case "right", "r": dx = -abs(magnitude)
        case "left", "l": dx = abs(magnitude)
        default: dy = -abs(magnitude)
        }

        let startEpoch = abortEpoch
        if let pt = resolved.point {
            trailOverlay.activate(initialPosCG: currentCursorCG(), label: "滚轮 \(dir)")
            liveStage.updateStep("↕️ 120Hz 平滑滚动 (\(dir))")
            _ = pt
        }
        let ok = input.scroll(
            at: resolved.point,
            dx: dx,
            dy: dy,
            keyChord: params["key"] as? String,
            checkAbort: { [weak self] in (self?.abortEpoch ?? startEpoch) != startEpoch }
        )
        return ok
            ? ["ok": true, "direction": dir, "pixels": abs(magnitude)]
            : ["ok": false, "aborted": true, "error": "滚动已被用户中断"]
    }

    private func rpcTypeText(_ params: [String: Any]) -> [String: Any] {
        if let permErr = ensurePermissionForInput() {
            return ["ok": false, "permissionRequired": "accessibility", "error": permErr]
        }
        guard let text = params["text"] as? String else {
            return ["ok": false, "error": "缺少 text 参数"]
        }
        let submit = (params["submit"] as? Bool) ?? false

        if params["element_index"] != nil || params["x"] != nil {
            let resolved = resolveTargetPointAndFocus(params: params, activateApp: true)
            if let err = resolved.error { return ["ok": false, "error": err] }
            if let el = resolved.element {
                _ = AXUIElementSetAttributeValue(el.ref, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                usleep(40_000)
                if !axBoolCheckFocused(el.ref), let pt = resolved.point {
                    _ = input.click(at: pt, button: "left", count: 1, keyChord: nil, holdMs: 20, checkAbort: { false })
                    usleep(60_000)
                }
            } else if let pt = resolved.point {
                _ = input.click(at: pt, button: "left", count: 1, keyChord: nil, holdMs: 20, checkAbort: { false })
                usleep(60_000)
            }
        } else if let appQuery = params["app"] as? String, !appQuery.isEmpty {
            let (appOpt, errMsg) = resolveRunningApp(identifier: appQuery, launchIfNeeded: true)
            guard let app = appOpt else { return ["ok": false, "error": errMsg ?? "找不到应用"] }
            hud.showActive(targetName: app.localizedName ?? appQuery)
            bringAppToFront(app)
            usleep(90_000)
        } else {
            hud.showActive(targetName: "键盘输入")
        }

        let startEpoch = abortEpoch
        let ok = input.typeUnicodeText(text, checkAbort: { [weak self] in (self?.abortEpoch ?? startEpoch) != startEpoch })
        if !ok {
            return ["ok": false, "aborted": true, "error": "输入已被用户中断"]
        }
        if submit {
            usleep(40_000)
            _ = input.pressKey("Return")
        }
        return ["ok": true, "typedLength": text.count, "submitted": submit]
    }

    private func axBoolCheckFocused(_ el: AXUIElement) -> Bool {
        var v: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXFocusedAttribute as CFString, &v) == .success,
           let b = v as? NSNumber {
            return b.boolValue
        }
        return false
    }

    private func rpcSetValue(_ params: [String: Any]) -> [String: Any] {
        if let permErr = ensurePermissionForInput() {
            return ["ok": false, "permissionRequired": "accessibility", "error": permErr]
        }
        guard let appQuery = params["app"] as? String, !appQuery.isEmpty,
              let elemIdx = params["element_index"] as? Int,
              let value = params["value"] as? String else {
            return ["ok": false, "error": "set_value 需要提供 app, element_index 和 value"]
        }

        let resolved = resolveTargetPointAndFocus(params: params, activateApp: true)
        if let err = resolved.error { return ["ok": false, "error": err] }
        guard let el = resolved.element else {
            return ["ok": false, "error": "找不到元素 [\(elemIdx)]"]
        }

        _ = AXUIElementSetAttributeValue(el.ref, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        let setErr = AXUIElementSetAttributeValue(el.ref, kAXValueAttribute as CFString, value as CFTypeRef)
        if setErr == .success {
            return ["ok": true, "mode": "ax_value", "elementIndex": elemIdx]
        }

        // Fallback for Electron / Web inputs: click element -> Cmd+A -> Paste with clipboard restore
        if let pt = resolved.point {
            _ = input.click(at: pt, button: "left", count: 1, keyChord: nil, holdMs: 20, checkAbort: { false })
            usleep(60_000)
            _ = input.pressKey("cmd+a")
            usleep(40_000)
            input.pasteWithRestore(text: value, format: "text")
            return ["ok": true, "mode": "select_all_paste_fallback", "elementIndex": elemIdx]
        }
        return ["ok": false, "error": "该元素不支持直接设置值 (AXError \(setErr.rawValue))"]
    }

    private func rpcPaste(_ params: [String: Any]) -> [String: Any] {
        if let permErr = ensurePermissionForInput() {
            return ["ok": false, "permissionRequired": "accessibility", "error": permErr]
        }
        guard let text = params["text"] as? String else {
            return ["ok": false, "error": "缺少 text 参数"]
        }
        let format = (params["format"] as? String) ?? "text"
        if let appQuery = params["app"] as? String, !appQuery.isEmpty {
            let (appOpt, errMsg) = resolveRunningApp(identifier: appQuery, launchIfNeeded: true)
            guard let app = appOpt else { return ["ok": false, "error": errMsg ?? "找不到应用"] }
            hud.showActive(targetName: app.localizedName ?? appQuery)
            bringAppToFront(app)
            usleep(100_000)
            if let elemIdx = params["element_index"] as? Int,
               let el = axEngine.lookupElement(pid: app.processIdentifier, index: elemIdx) {
                _ = AXUIElementSetAttributeValue(el.ref, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                usleep(40_000)
            }
        } else {
            hud.showActive(targetName: "粘贴内容")
        }
        input.pasteWithRestore(text: text, format: format)
        return ["ok": true, "format": format, "length": text.count]
    }

    private func rpcPressKey(_ params: [String: Any]) -> [String: Any] {
        if let permErr = ensurePermissionForInput() {
            return ["ok": false, "permissionRequired": "accessibility", "error": permErr]
        }
        guard let key = params["key"] as? String, !key.isEmpty else {
            return ["ok": false, "error": "缺少 key 参数（如 Return, cmd+c, cmd+shift+n）"]
        }
        if let appQuery = params["app"] as? String, !appQuery.isEmpty {
            let (appOpt, errMsg) = resolveRunningApp(identifier: appQuery, launchIfNeeded: true)
            guard let app = appOpt else { return ["ok": false, "error": errMsg ?? "找不到应用"] }
            hud.showActive(targetName: app.localizedName ?? appQuery)
            bringAppToFront(app)
            usleep(90_000)
        } else {
            hud.showActive(targetName: "快捷键 \(key)")
        }
        let holdMs = (params["duration_ms"] as? Int) ?? 25
        guard input.pressKey(key, holdMs: holdMs) else {
            return ["ok": false, "error": "无法识别按键组合: \(key)"]
        }
        usleep(80_000)
        return ["ok": true, "key": key]
    }

    private func rpcSelectText(_ params: [String: Any]) -> [String: Any] {
        if let permErr = ensurePermissionForInput() {
            return ["ok": false, "permissionRequired": "accessibility", "error": permErr]
        }
        guard let appQuery = params["app"] as? String, !appQuery.isEmpty,
              let elemIdx = params["element_index"] as? Int,
              let targetText = params["text"] as? String else {
            return ["ok": false, "error": "select_text 需要提供 app, element_index 和 text"]
        }
        let prefix = (params["prefix"] as? String) ?? ""
        let suffix = (params["suffix"] as? String) ?? ""
        let selType = ((params["selection_type"] as? String) ?? "text").lowercased()

        let resolved = resolveTargetPointAndFocus(params: params, activateApp: true)
        if let err = resolved.error { return ["ok": false, "error": err] }
        guard let el = resolved.element else { return ["ok": false, "error": "找不到元素 [\(elemIdx)]"] }

        var rawRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el.ref, kAXValueAttribute as CFString, &rawRef) == .success,
              let fullStr = rawRef as? String else {
            return ["ok": false, "error": "无法读取元素 [\(elemIdx)] 的文本内容"]
        }

        let nsFull = fullStr as NSString
        let composite = prefix + targetText + suffix
        let found = nsFull.range(of: composite)
        guard found.location != NSNotFound else {
            return ["ok": false, "error": "在元素文本中未找到匹配的「\(targetText)」"]
        }

        let matchLoc = found.location + (prefix as NSString).length
        let matchLen = (targetText as NSString).length
        var cfRange: CFRange = {
            switch selType {
            case "cursor_before": return CFRange(location: matchLoc, length: 0)
            case "cursor_after": return CFRange(location: matchLoc + matchLen, length: 0)
            default: return CFRange(location: matchLoc, length: matchLen)
            }
        }()

        _ = AXUIElementSetAttributeValue(el.ref, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        guard let rangeVal = AXValueCreate(.cfRange, &cfRange) else {
            return ["ok": false, "error": "创建 AXValue CFRange 失败"]
        }
        let err = AXUIElementSetAttributeValue(el.ref, kAXSelectedTextRangeAttribute as CFString, rangeVal)
        if err != .success {
            return ["ok": false, "error": "设置文本选区失败 (AXError \(err.rawValue))"]
        }
        return ["ok": true, "location": cfRange.location, "length": cfRange.length]
    }

    private func rpcPerformAction(_ params: [String: Any]) -> [String: Any] {
        if let permErr = ensurePermissionForInput() {
            return ["ok": false, "permissionRequired": "accessibility", "error": permErr]
        }
        guard let appQuery = params["app"] as? String, !appQuery.isEmpty,
              let actionRaw = params["action"] as? String, !actionRaw.isEmpty else {
            return ["ok": false, "error": "perform_action 需要提供 app 和 action"]
        }

        let (appOpt, errMsg) = resolveRunningApp(identifier: appQuery, launchIfNeeded: true)
        guard let app = appOpt else { return ["ok": false, "error": errMsg ?? "找不到应用"] }
        hud.showActive(targetName: app.localizedName ?? appQuery)

        if let elemIdx = params["element_index"] as? Int {
            guard let el = axEngine.lookupElement(pid: app.processIdentifier, index: elemIdx) else {
                return ["ok": false, "error": "找不到元素编号 [\(elemIdx)]，请先调用 computer_use_get_app_state 刷新"]
            }
            let normalized = actionRaw.hasPrefix("AX") ? actionRaw : "AX" + actionRaw.replacingOccurrences(of: " ", with: "")
            let matched = el.actions.first(where: {
                $0.lowercased() == actionRaw.lowercased() || $0.lowercased() == normalized.lowercased()
            }) ?? normalized
            let err = AXUIElementPerformAction(el.ref, matched as CFString)
            if err != .success {
                return ["ok": false, "error": "执行动作 \(matched) 失败 (AXError \(err.rawValue))，可用动作: \(el.actions)"]
            }
            usleep(100_000)
            return ["ok": true, "elementIndex": elemIdx, "action": matched]
        }

        // App/window-level actions
        switch actionRaw.lowercased() {
        case "activate", "raise", "focus":
            app.unhide()
            bringAppToFront(app)
            return ["ok": true, "action": "activate"]
        case "hide":
            app.hide()
            return ["ok": true, "action": "hide"]
        case "quit":
            app.terminate()
            return ["ok": true, "action": "quit"]
        default:
            return ["ok": false, "error": "未提供 element_index 时，action 仅支持 activate / hide / quit"]
        }
    }
}

// MARK: - Unix Domain Socket Server & Client Helper

func sendUnixRequest(sockPath: String, payload: [String: Any], timeoutSec: Double = 2.0) -> [String: Any]? {
    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    if fd < 0 { return nil }
    defer { Darwin.close(fd) }

    var tv = timeval(tv_sec: Int(timeoutSec), tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = sockPath.utf8CString
    if pathBytes.count > MemoryLayout.size(ofValue: addr.sun_path) { return nil }
    withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
        ptr.withMemoryRebound(to: CChar.self, capacity: pathBytes.count) { dst in
            for i in 0..<pathBytes.count { dst[i] = pathBytes[i] }
        }
    }

    let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
    let connected = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(fd, $0, addrLen)
        }
    }
    if connected != 0 { return nil }

    guard let data = try? JSONSerialization.data(withJSONObject: payload),
          var line = String(data: data, encoding: .utf8)?.data(using: .utf8) else { return nil }
    line.append(0x0A)
    _ = line.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!, line.count) }

    var respData = Data()
    var buf = [UInt8](repeating: 0, count: 8192)
    while true {
        let n = Darwin.read(fd, &buf, buf.count)
        if n <= 0 { break }
        respData.append(buf, count: n)
        if buf[0..<n].contains(0x0A) { break }
    }
    guard let trimmed = String(data: respData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
          let d = trimmed.data(using: .utf8),
          let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
        return nil
    }
    return json
}

final class UnixSocketServer {
    private let sockPath: String
    private let service: ComputerUseService
    private var listenFD: Int32 = -1
    private let acceptQueue = DispatchQueue(label: "dev.antigravity.cua.accept", qos: .userInitiated)
    private let clientQueue = DispatchQueue(label: "dev.antigravity.cua.client", qos: .userInteractive, attributes: .concurrent)
    private let rpcSerialQueue = DispatchQueue(label: "dev.antigravity.cua.rpc", qos: .userInteractive)

    init(sockPath: String, service: ComputerUseService) {
        self.sockPath = sockPath
        self.service = service
    }

    func start() throws {
        try FileManager.default.createDirectory(atPath: RUN_DIR, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var directory = stat()
        guard lstat(RUN_DIR, &directory) == 0,
              (directory.st_mode & S_IFMT) == S_IFDIR,
              directory.st_uid == getuid(),
              (directory.st_mode & 0o077) == 0 else {
            throw NSError(domain: "CUASocket", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Runtime directory must be private and owned by the current user: \(RUN_DIR)"
            ])
        }
        unlink(sockPath)

        listenFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        if listenFD < 0 {
            throw NSError(domain: "CUASocket", code: 1, userInfo: [NSLocalizedDescriptionKey: "socket() failed"])
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = sockPath.utf8CString
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: bytes.count) { dst in
                for i in 0..<bytes.count { dst[i] = bytes[i] }
            }
        }

        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listenFD, $0, len)
            }
        }
        if bindRes != 0 {
            throw NSError(domain: "CUASocket", code: 2, userInfo: [NSLocalizedDescriptionKey: "bind() failed errno=\(errno)"])
        }
        chmod(sockPath, 0o600)

        if Darwin.listen(listenFD, 16) != 0 {
            throw NSError(domain: "CUASocket", code: 3, userInfo: [NSLocalizedDescriptionKey: "listen() failed"])
        }

        acceptQueue.async { [weak self] in
            self?.acceptLoop()
        }
    }

    private func acceptLoop() {
        while listenFD >= 0 {
            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listenFD, $0, &clientLen)
                }
            }
            if clientFD < 0 { continue }
            clientQueue.async { [weak self] in
                self?.handleClient(fd: clientFD)
            }
        }
    }

    private func handleClient(fd: Int32) {
        defer { Darwin.close(fd) }
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 16384)

        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            buffer.append(chunk, count: n)

            while let nlRange = buffer.range(of: Data([0x0A])) {
                let lineData = buffer.subdata(in: 0..<nlRange.lowerBound)
                buffer.removeSubrange(0..<nlRange.upperBound)
                if lineData.isEmpty { continue }

                var responseObj: [String: Any] = ["ok": false, "error": "Invalid JSON request"]
                var reqId: Any? = nil
                if let req = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] {
                    reqId = req["id"]
                    let method = (req["method"] as? String) ?? ""
                    let params = (req["params"] as? [String: Any]) ?? [:]
                    self.rpcSerialQueue.sync {
                        responseObj = self.service.handleRPC(method: method, params: params)
                    }
                }
                if let idVal = reqId { responseObj["id"] = idVal }
                if let outData = try? JSONSerialization.data(withJSONObject: responseObj) {
                    var payload = outData
                    payload.append(0x0A)
                    _ = payload.withUnsafeBytes { ptr in
                        Darwin.write(fd, ptr.baseAddress!, payload.count)
                    }
                }
            }
        }
    }
}

// MARK: - AppDelegate & Entry Point

final class AppDelegate: NSObject, NSApplicationDelegate {
    let service = ComputerUseService()
    var server: UnixSocketServer?
    var statusItem: NSStatusItem?
    let openPanelOnLaunch: Bool

    init(openPanelOnLaunch: Bool) {
        self.openPanelOnLaunch = openPanelOnLaunch
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusMenu()
        let srv = UnixSocketServer(sockPath: SOCK_PATH, service: service)
        do {
            try srv.start()
            self.server = srv
        } catch {
            fputs("[Antigravity Computer Use] Socket start error: \(error)\n", stderr)
            NSApp.terminate(nil)
            return
        }
        if openPanelOnLaunch {
            service.permsPanel.showWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        service.permsPanel.showWindow()
        return true
    }

    private func setupStatusMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = item.button {
            if let img = NSImage(systemSymbolName: "computermouse.fill", accessibilityDescription: "Antigravity Computer Use") {
                img.isTemplate = true
                btn.image = img
            } else {
                btn.title = "CUA"
            }
        }
        let menu = NSMenu()
        let titleItem = NSMenuItem(title: "Antigravity Computer Use", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(.separator())

        let stageItem = NSMenuItem(title: "打开实时操控画面 (120Hz)", action: #selector(openStage), keyEquivalent: "l")
        stageItem.target = self
        menu.addItem(stageItem)

        let permsItem = NSMenuItem(title: "权限与控制设置...", action: #selector(openPerms), keyEquivalent: ",")
        permsItem.target = self
        menu.addItem(permsItem)

        let stopItem = NSMenuItem(title: "立即停止当前操控 (Esc)", action: #selector(stopNow), keyEquivalent: "")
        stopItem.target = self
        menu.addItem(stopItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 Computer Use 服务", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    @objc private func openStage() {
        service.liveStage.presentForDesktop(stepText: "实时操控画面已开启 (120Hz)")
    }

    @objc private func openPerms() {
        service.permsPanel.showWindow()
    }

    @objc private func stopNow() {
        service.triggerUserAbort()
    }

    @objc private func quitApp() {
        unlink(SOCK_PATH)
        NSApp.terminate(nil)
    }
}

// MARK: - Main

let args = CommandLine.arguments
let wantPanel = args.contains("--open-panel")

// If another instance is already listening on SOCK_PATH, forward --open-panel if requested and exit cleanly
if let pong = sendUnixRequest(sockPath: SOCK_PATH, payload: ["method": "ping"]),
   (pong["ok"] as? Bool) == true {
    if wantPanel {
        _ = sendUnixRequest(sockPath: SOCK_PATH, payload: ["method": "status", "params": ["open_panel": true]])
    }
    exit(0)
}

signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate(openPanelOnLaunch: wantPanel)
app.delegate = delegate
app.run()
