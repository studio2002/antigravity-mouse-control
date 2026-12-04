import Cocoa
import QuartzCore
import ScreenCaptureKit
import CoreMedia
import CoreVideo
import IOSurface

// MARK: - Hot-Reloadable Visual Configuration (No Recompile Needed for Tuning)

struct VisualConfig {
    var pipWidth: CGFloat = 540
    var cornerRadius: CGFloat = 14
    var showBottomHud: Bool = false
    var trailLifetime: Double = 0.26
    var moveDurationScale: Double = 1.0
    // "scifi-cyan" | "cyber-violet" | "gpt-warm"
    var theme: String = "scifi-cyan"

    static func load() -> VisualConfig {
        var cfg = VisualConfig()
        let filename = "visual-config.json"
        let pluginConfig = ProcessInfo.processInfo.environment["PLUGIN_ROOT"].map {
            URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(filename)
        }
        let bundledConfig = Bundle.main.resourceURL?.appendingPathComponent(filename)
        let configData = [pluginConfig, bundledConfig].compactMap { $0 }.lazy.compactMap {
            try? Data(contentsOf: $0)
        }.first
        guard let data = configData,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return cfg
        }
        if let w = (obj["pipWidth"] as? NSNumber)?.doubleValue, w >= 260, w <= 1200 {
            cfg.pipWidth = CGFloat(w)
        }
        if let r = (obj["cornerRadius"] as? NSNumber)?.doubleValue, r >= 0, r <= 36 {
            cfg.cornerRadius = CGFloat(r)
        }
        if let hud = obj["showBottomHud"] as? Bool {
            cfg.showBottomHud = hud
        }
        if let tl = (obj["trailLifetime"] as? NSNumber)?.doubleValue, tl >= 0.08, tl <= 1.0 {
            cfg.trailLifetime = tl
        }
        if let ms = (obj["moveDurationScale"] as? NSNumber)?.doubleValue, ms >= 0.3, ms <= 3.0 {
            cfg.moveDurationScale = ms
        }
        if let th = obj["theme"] as? String, !th.isEmpty {
            cfg.theme = th
        }
        return cfg
    }

    var outerAuraColor: NSColor {
        switch theme {
        case "gpt-warm":
            return NSColor(calibratedRed: 1.0, green: 0.56, blue: 0.36, alpha: 0.30)
        case "cyber-violet":
            return NSColor(calibratedRed: 0.62, green: 0.28, blue: 1.0, alpha: 0.32)
        default:
            return NSColor(calibratedRed: 0.26, green: 0.42, blue: 1.0, alpha: 0.30)
        }
    }

    var midPlasmaColor: NSColor {
        switch theme {
        case "gpt-warm":
            return NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.48, alpha: 0.72)
        case "cyber-violet":
            return NSColor(calibratedRed: 0.82, green: 0.42, blue: 1.0, alpha: 0.75)
        default:
            return NSColor(calibratedRed: 0.05, green: 0.90, blue: 1.0, alpha: 0.76)
        }
    }

    var accentColor: NSColor {
        switch theme {
        case "gpt-warm":
            return NSColor(calibratedRed: 1.0, green: 0.65, blue: 0.42, alpha: 1.0)
        case "cyber-violet":
            return NSColor(calibratedRed: 0.76, green: 0.45, blue: 1.0, alpha: 1.0)
        default:
            return NSColor(calibratedRed: 0.12, green: 0.92, blue: 1.0, alpha: 1.0)
        }
    }
}

// MARK: - Bezier & Minimum-Jerk Curve Math (120Hz Smooth Motion)

struct SmoothCurve {
    let start: CGPoint
    let control: CGPoint
    let end: CGPoint

    init(from start: CGPoint, to end: CGPoint) {
        self.start = start
        self.end = end
        let dx = end.x - start.x
        let dy = end.y - start.y
        let dist = hypot(dx, dy)
        let arcOffset = min(46.0, dist * 0.11)
        let midX = (start.x + end.x) * 0.5
        let midY = (start.y + end.y) * 0.5
        if dist > 8 {
            let nx = -dy / dist
            let ny = dx / dist
            self.control = CGPoint(x: midX + nx * arcOffset, y: midY - abs(ny) * arcOffset)
        } else {
            self.control = CGPoint(x: midX, y: midY)
        }
    }

    static func minimumJerk(_ rawT: Double) -> CGFloat {
        let t = max(0.0, min(1.0, rawT))
        let t2 = t * t
        let t3 = t2 * t
        return CGFloat(10.0 * t3 - 15.0 * t2 * t2 + 6.0 * t3 * t2)
    }

    func point(at rawT: Double) -> CGPoint {
        let u = SmoothCurve.minimumJerk(rawT)
        let inv = 1.0 - u
        let x = inv * inv * start.x + 2.0 * inv * u * control.x + u * u * end.x
        let y = inv * inv * start.y + 2.0 * inv * u * control.y + u * u * end.y
        return CGPoint(x: x, y: y)
    }
}

// MARK: - Shared Sci-Fi Tapered Plasma Trail + Micro-Sparks + Native macOS Arrow Builder

struct TimedTrailSample {
    let pt: CGPoint
    let time: CFTimeInterval
}

struct SciFiSpark {
    var pt: CGPoint
    var vx: CGFloat
    var vy: CGFloat
    let born: CFTimeInterval
    let life: Double
    let radius: CGFloat
}

final class SciFiEffectsRenderer {
    let outerRibbon = CAShapeLayer()
    let midRibbon = CAShapeLayer()
    let coreLaser = CAShapeLayer()
    let sparksLayer = CAShapeLayer()
    let tipGlowLayer = CAGradientLayer()
    let nativeArrowLayer = CAShapeLayer()

    private var samples: [TimedTrailSample] = []
    private var sparks: [SciFiSpark] = []
    private var lastFrameTime: CFTimeInterval = CACurrentMediaTime()
    private var rngState: UInt64 = 0x9E37_79B9_7F4A_7C15
    private let showNativeArrow: Bool

    init(parentLayer: CALayer, showNativeArrow: Bool) {
        self.showNativeArrow = showNativeArrow

        // 1. Wide outer quantum field glow
        outerRibbon.fillColor = NSColor(calibratedRed: 0.26, green: 0.42, blue: 1.0, alpha: 0.28).cgColor
        outerRibbon.strokeColor = nil
        parentLayer.addSublayer(outerRibbon)

        // 2. Mid neon cyan plasma ribbon
        midRibbon.fillColor = NSColor(calibratedRed: 0.05, green: 0.90, blue: 1.0, alpha: 0.74).cgColor
        midRibbon.strokeColor = nil
        parentLayer.addSublayer(midRibbon)

        // 3. Micro-sparks layer
        sparksLayer.fillColor = NSColor.white.withAlphaComponent(0.90).cgColor
        sparksLayer.strokeColor = nil
        parentLayer.addSublayer(sparksLayer)

        // 4. Inner white-hot laser spine
        coreLaser.fillColor = NSColor.white.withAlphaComponent(0.96).cgColor
        coreLaser.strokeColor = nil
        parentLayer.addSublayer(coreLaser)

        // 5. Soft radial glow right behind the cursor tip (matches GPT screenshot aura)
        tipGlowLayer.type = .radial
        tipGlowLayer.bounds = CGRect(x: 0, y: 0, width: 48, height: 48)
        tipGlowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        tipGlowLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        tipGlowLayer.colors = [
            NSColor(calibratedRed: 0.35, green: 0.92, blue: 1.0, alpha: 0.48).cgColor,
            NSColor(calibratedRed: 0.30, green: 0.55, blue: 1.0, alpha: 0.16).cgColor,
            NSColor.clear.cgColor
        ]
        tipGlowLayer.locations = [0.0, 0.45, 1.0]
        tipGlowLayer.isHidden = true
        parentLayer.addSublayer(tipGlowLayer)

        // 6. Crisp Native macOS Arrow Pointer (for PiP Live Stage where OS cursor is hidden)
        if showNativeArrow {
            configureMacArrowShape(nativeArrowLayer, scale: 1.05)
            nativeArrowLayer.isHidden = true
            parentLayer.addSublayer(nativeArrowLayer)
        }
    }

    func applyTheme(_ cfg: VisualConfig) {
        outerRibbon.fillColor = cfg.outerAuraColor.cgColor
        midRibbon.fillColor = cfg.midPlasmaColor.cgColor
        let c = cfg.accentColor
        tipGlowLayer.colors = [
            c.withAlphaComponent(0.52).cgColor,
            c.withAlphaComponent(0.16).cgColor,
            NSColor.clear.cgColor
        ]
    }

    // Exact macOS native pointer silhouette in AppKit bottom-left coordinates, tip anchored at (0, 0)
    private func configureMacArrowShape(_ layer: CAShapeLayer, scale s: CGFloat) {
        let p = CGMutablePath()
        // Tip at (0, 0); in AppKit Y goes UP, so pointer body extends down-right (positive X, negative Y)
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: 0, y: -17.5 * s))
        p.addLine(to: CGPoint(x: 4.6 * s, y: -13.2 * s))
        p.addLine(to: CGPoint(x: 7.7 * s, y: -19.8 * s))
        p.addLine(to: CGPoint(x: 10.2 * s, y: -18.6 * s))
        p.addLine(to: CGPoint(x: 7.1 * s, y: -12.1 * s))
        p.addLine(to: CGPoint(x: 12.6 * s, y: -12.1 * s))
        p.closeSubpath()

        layer.path = p
        layer.fillColor = NSColor(calibratedWhite: 0.08, alpha: 0.96).cgColor
        layer.strokeColor = NSColor.white.cgColor
        layer.lineWidth = 1.5
        layer.lineJoin = .round
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.45
        layer.shadowRadius = 2.5
        layer.shadowOffset = CGSize(width: 0, height: -1)
    }

    private func nextRand01() -> CGFloat {
        rngState ^= rngState << 13
        rngState ^= rngState >> 7
        rngState ^= rngState << 17
        return CGFloat(rngState & 0xFFFF) / 65535.0
    }

    func reset() {
        samples.removeAll()
        sparks.removeAll()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outerRibbon.path = nil
        midRibbon.path = nil
        coreLaser.path = nil
        sparksLayer.path = nil
        tipGlowLayer.isHidden = true
        nativeArrowLayer.isHidden = true
        CATransaction.commit()
    }

    func stepFrame(cursorPt: CGPoint?, now: CFTimeInterval, lifetime: Double) {
        let dt = max(0.001, min(0.05, now - lastFrameTime))
        lastFrameTime = now

        if let pt = cursorPt {
            if let prev = samples.last {
                let d = hypot(pt.x - prev.pt.x, pt.y - prev.pt.y)
                if d >= 0.8 {
                    samples.append(TimedTrailSample(pt: pt, time: now))
                    // Emit sci-fi micro-sparks when gliding fast
                    let speed = d / CGFloat(dt)
                    if speed > 160 && sparks.count < 36 && nextRand01() < 0.65 {
                        let angle = nextRand01() * (.pi * 2.0)
                        let drift = 14.0 + nextRand01() * 34.0
                        sparks.append(
                            SciFiSpark(
                                pt: CGPoint(
                                    x: pt.x + (nextRand01() - 0.5) * 6.0,
                                    y: pt.y + (nextRand01() - 0.5) * 6.0
                                ),
                                vx: cos(angle) * drift,
                                vy: sin(angle) * drift,
                                born: now,
                                life: 0.18 + Double(nextRand01()) * 0.16,
                                radius: 1.2 + nextRand01() * 1.8
                            )
                        )
                    }
                }
            } else {
                samples.append(TimedTrailSample(pt: pt, time: now))
            }
        }

        // Age out old samples smoothly so the tail retracts cleanly into the tip when stopped
        samples.removeAll { (now - $0.time) > lifetime }
        if samples.count > 36 {
            samples.removeFirst(samples.count - 36)
        }

        // Update sparks physics
        var aliveSparks: [SciFiSpark] = []
        let sparkPath = CGMutablePath()
        for var sp in sparks {
            let age = now - sp.born
            if age >= sp.life { continue }
            sp.pt.x += sp.vx * CGFloat(dt)
            sp.pt.y += sp.vy * CGFloat(dt)
            let shrink = CGFloat(1.0 - age / sp.life)
            let r = max(0.4, sp.radius * shrink)
            sparkPath.addEllipse(in: CGRect(x: sp.pt.x - r, y: sp.pt.y - r, width: r * 2, height: r * 2))
            aliveSparks.append(sp)
        }
        sparks = aliveSparks

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if let pt = cursorPt {
            tipGlowLayer.isHidden = false
            tipGlowLayer.position = pt
            if showNativeArrow {
                nativeArrowLayer.isHidden = false
                nativeArrowLayer.position = pt
            }
        } else {
            tipGlowLayer.isHidden = true
            nativeArrowLayer.isHidden = true
        }

        outerRibbon.path = buildTaperedRibbon(samples: samples, now: now, lifetime: lifetime, maxHalfWidth: 9.0)
        midRibbon.path = buildTaperedRibbon(samples: samples, now: now, lifetime: lifetime, maxHalfWidth: 4.2)
        coreLaser.path = buildTaperedRibbon(samples: samples, now: now, lifetime: lifetime, maxHalfWidth: 1.35)
        sparksLayer.path = aliveSparks.isEmpty ? nil : sparkPath

        CATransaction.commit()
    }

    // Builds a true tapered variable-width ribbon polygon (sharp needle tail -> luminous head)
    private func buildTaperedRibbon(
        samples: [TimedTrailSample],
        now: CFTimeInterval,
        lifetime: Double,
        maxHalfWidth: CGFloat
    ) -> CGPath? {
        guard samples.count >= 2 else { return nil }
        let n = samples.count
        var leftSide: [CGPoint] = []
        var rightSide: [CGPoint] = []
        leftSide.reserveCapacity(n)
        rightSide.reserveCapacity(n)

        for i in 0..<n {
            let cur = samples[i].pt
            let prev = samples[max(0, i - 1)].pt
            let next = samples[min(n - 1, i + 1)].pt
            let tx = next.x - prev.x
            let ty = next.y - prev.y
            let len = hypot(tx, ty)
            let nx = len > 0.001 ? (-ty / len) : 0
            let ny = len > 0.001 ? (tx / len) : 0

            let ageRatio = max(0.0, min(1.0, 1.0 - (now - samples[i].time) / lifetime))
            let orderRatio = CGFloat(i) / CGFloat(max(1, n - 1))
            let taper = pow(CGFloat(ageRatio) * orderRatio, 1.35)
            let w = maxHalfWidth * taper

            leftSide.append(CGPoint(x: cur.x + nx * w, y: cur.y + ny * w))
            rightSide.append(CGPoint(x: cur.x - nx * w, y: cur.y - ny * w))
        }

        let path = CGMutablePath()
        path.move(to: leftSide[0])
        for i in 1..<n {
            path.addLine(to: leftSide[i])
        }
        for i in stride(from: n - 1, through: 0, by: -1) {
            path.addLine(to: rightSide[i])
        }
        path.closeSubpath()
        return path
    }

    // Sci-Fi HUD Segmented Target Reticle + Soft Radial Bloom on Click
    static func emitSciFiClickEffect(on root: CALayer, at pt: CGPoint, accent: NSColor, isRightClick: Bool) {
        let baseColor = isRightClick
            ? NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.24, alpha: 1.0)
            : accent

        // 1. Soft luminous radial glow bloom (like GPT reference image click glow)
        let glowSize: CGFloat = 68
        let bloom = CAGradientLayer()
        bloom.type = .radial
        bloom.bounds = CGRect(x: 0, y: 0, width: glowSize, height: glowSize)
        bloom.position = pt
        bloom.startPoint = CGPoint(x: 0.5, y: 0.5)
        bloom.endPoint = CGPoint(x: 1.0, y: 1.0)
        bloom.colors = [
            NSColor.white.withAlphaComponent(0.85).cgColor,
            baseColor.withAlphaComponent(0.55).cgColor,
            NSColor.clear.cgColor
        ]
        bloom.locations = [0.0, 0.42, 1.0]
        root.addSublayer(bloom)

        let bloomScale = CABasicAnimation(keyPath: "transform.scale")
        bloomScale.fromValue = 0.35
        bloomScale.toValue = 1.35
        let bloomFade = CAKeyframeAnimation(keyPath: "opacity")
        bloomFade.values = [0.0, 0.95, 0.0]
        bloomFade.keyTimes = [0.0, 0.22, 1.0]
        let bloomGrp = CAAnimationGroup()
        bloomGrp.animations = [bloomScale, bloomFade]
        bloomGrp.duration = 0.36
        bloomGrp.timingFunction = CAMediaTimingFunction(name: .easeOut)
        if #available(macOS 12.0, *) {
            bloomGrp.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        }
        bloom.add(bloomGrp, forKey: "bloom")

        // 2. Segmented Sci-Fi HUD Target Ring with rotating arc dashes
        let ringSize: CGFloat = 46
        let hudRing = CAShapeLayer()
        hudRing.bounds = CGRect(x: 0, y: 0, width: ringSize, height: ringSize)
        hudRing.position = pt
        let hudPath = CGMutablePath()
        hudPath.addEllipse(in: CGRect(x: 3, y: 3, width: ringSize - 6, height: ringSize - 6))
        // 4 precision micro-crosshair ticks
        let c = ringSize * 0.5
        for (dx, dy) in [(CGFloat(1), CGFloat(0)), (-1, 0), (0, 1), (0, -1)] {
            hudPath.move(to: CGPoint(x: c + dx * (c - 6), y: c + dy * (c - 6)))
            hudPath.addLine(to: CGPoint(x: c + dx * (c + 1), y: c + dy * (c + 1)))
        }
        hudRing.path = hudPath
        hudRing.fillColor = nil
        hudRing.strokeColor = baseColor.cgColor
        hudRing.lineWidth = 1.8
        hudRing.lineDashPattern = [10, 5]
        root.addSublayer(hudRing)

        let ringScale = CABasicAnimation(keyPath: "transform.scale")
        ringScale.fromValue = 0.45
        ringScale.toValue = 1.30
        let ringRot = CABasicAnimation(keyPath: "transform.rotation.z")
        ringRot.fromValue = 0.0
        ringRot.toValue = Double.pi * 0.35
        let ringFade = CAKeyframeAnimation(keyPath: "opacity")
        ringFade.values = [0.0, 1.0, 0.0]
        ringFade.keyTimes = [0.0, 0.18, 1.0]

        let ringGrp = CAAnimationGroup()
        ringGrp.animations = [ringScale, ringRot, ringFade]
        ringGrp.duration = 0.40
        ringGrp.timingFunction = CAMediaTimingFunction(name: .easeOut)
        if #available(macOS 12.0, *) {
            ringGrp.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        }
        hudRing.add(ringGrp, forKey: "hudRing")

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.44) {
            bloom.removeFromSuperlayer()
            hudRing.removeFromSuperlayer()
        }
    }
}

// MARK: - 120Hz ProMotion Desktop Trail Overlay (Preserves Pure Native macOS Cursor!)

final class DesktopTrailOverlay: NSObject {
    private var overlayPanel: NSPanel?
    private var rootLayer: CALayer?
    private var renderer: SciFiEffectsRenderer?
    private var displayLink: CADisplayLink?

    private let lock = NSLock()
    private var currentPosCG: CGPoint = .zero
    private var isShowing: Bool = false
    private var screenFrameAppKit: NSRect = .zero
    private var visualCfg = VisualConfig()

    func activate(initialPosCG: CGPoint, label: String) {
        let cfg = VisualConfig.load()
        lock.lock()
        currentPosCG = initialPosCG
        isShowing = true
        visualCfg = cfg
        lock.unlock()

        DispatchQueue.main.async {
            self.ensureOverlay()
            self.renderer?.applyTheme(cfg)
            self.overlayPanel?.orderFrontRegardless()
            self.startDisplayLink()
        }
    }

    func updateCursor(posCG: CGPoint, label: String? = nil) {
        lock.lock()
        currentPosCG = posCG
        lock.unlock()
    }

    func deactivate() {
        lock.lock()
        isShowing = false
        lock.unlock()

        DispatchQueue.main.async {
            self.displayLink?.isPaused = true
            self.renderer?.reset()
            self.overlayPanel?.orderOut(nil)
        }
    }

    func emitClickWave(at cgPt: CGPoint, isRightClick: Bool) {
        let cfg = VisualConfig.load()
        DispatchQueue.main.async {
            self.ensureOverlay()
            self.overlayPanel?.orderFrontRegardless()
            guard let root = self.rootLayer else { return }
            let localPt = self.cgToOverlayPoint(cgPt)
            SciFiEffectsRenderer.emitSciFiClickEffect(on: root, at: localPt, accent: cfg.accentColor, isRightClick: isRightClick)
        }
    }

    private func cgToOverlayPoint(_ cg: CGPoint) -> CGPoint {
        let ns = cgPointToAppKit(cg)
        return CGPoint(x: ns.x - screenFrameAppKit.origin.x, y: ns.y - screenFrameAppKit.origin.y)
    }

    private func ensureOverlay() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        screenFrameAppKit = screen.frame
        if let existing = overlayPanel {
            if existing.frame != screen.frame {
                existing.setFrame(screen.frame, display: true)
                rootLayer?.frame = NSRect(origin: .zero, size: screen.frame.size)
            }
            return
        }

        let panel = NSPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hasShadow = false

        let hostView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        hostView.wantsLayer = true
        let root = CALayer()
        root.frame = hostView.bounds
        hostView.layer = root

        // On desktop, the real OS cursor is already visible -> showNativeArrow: false!
        let fx = SciFiEffectsRenderer(parentLayer: root, showNativeArrow: false)
        panel.contentView = hostView

        self.overlayPanel = panel
        self.rootLayer = root
        self.renderer = fx
    }

    private func startDisplayLink() {
        if let dl = displayLink {
            dl.isPaused = false
            return
        }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let dl = screen.displayLink(target: self, selector: #selector(onDisplayFrame))
        dl.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        dl.add(to: .main, forMode: .common)
        self.displayLink = dl
    }

    @objc private func onDisplayFrame() {
        lock.lock()
        let active = isShowing
        let posCG = currentPosCG
        let lifetime = visualCfg.trailLifetime
        lock.unlock()

        guard active else { return }
        let pt = cgToOverlayPoint(posCG)
        renderer?.stepFrame(cursorPt: pt, now: CACurrentMediaTime(), lifetime: lifetime)
    }
}

// MARK: - Pure Borderless Hover-Aware View for GPT-Style Live Stage PiP

final class HoverStageView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}

// MARK: - 100% Borderless GPT-Style 120Hz Live Stage PiP Window

final class LiveStageController: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stagePanel: NSPanel?
    private var stageView: HoverStageView?
    private var rootLayer: CALayer?
    private var videoLayer: CALayer?
    private var stageRenderer: SciFiEffectsRenderer?
    private var stageDisplayLink: CADisplayLink?
    private var hoverControlsContainer: NSVisualEffectView?
    private var pinButton: NSButton?

    private var stream: SCStream?
    private let sampleQueue = DispatchQueue(label: "dev.antigravity.cua.scstream", qos: .userInteractive)
    private var activeStreamKey: String = ""
    private var capturedBoundsCG: CGRect = CGRect(x: 0, y: 0, width: 1000, height: 758)
    private var latestGlobalCursorCG: CGPoint? = nil
    private var visualCfg = VisualConfig()
    private var isPinned: Bool = false
    private var autoHideItem: DispatchWorkItem?
    private var hasPositionedOnce: Bool = false

    var onStopRequested: (() -> Void)?

    func presentForWindow(windowID: CGWindowID, appName: String, boundsCG: CGRect, stepText: String) {
        let cfg = VisualConfig.load()
        DispatchQueue.main.async {
            self.visualCfg = cfg
            self.capturedBoundsCG = boundsCG
            self.ensureBorderlessWindow(aspectSize: boundsCG.size, cfg: cfg)
            self.stageRenderer?.applyTheme(cfg)
            self.latestGlobalCursorCG = currentCursorCG()
            self.stagePanel?.orderFrontRegardless()
            self.startStageDisplayLink()
            self.scheduleAutoHide()
            self.switchStreamIfNeeded(targetKey: "win:\(windowID)", windowID: windowID)
        }
    }

    func presentForDesktop(stepText: String) {
        let cfg = VisualConfig.load()
        DispatchQueue.main.async {
            self.visualCfg = cfg
            if let s = NSScreen.screens.first {
                self.capturedBoundsCG = appKitRectToCG(s.frame)
            }
            self.ensureBorderlessWindow(aspectSize: self.capturedBoundsCG.size, cfg: cfg)
            self.stageRenderer?.applyTheme(cfg)
            self.latestGlobalCursorCG = currentCursorCG()
            self.stagePanel?.orderFrontRegardless()
            self.startStageDisplayLink()
            self.scheduleAutoHide()
            self.switchStreamIfNeeded(targetKey: "desktop:main", windowID: nil)
        }
    }

    func updateStep(_ text: String, cursorCG: CGPoint? = nil) {
        DispatchQueue.main.async {
            if let pt = cursorCG {
                self.latestGlobalCursorCG = pt
            }
            self.scheduleAutoHide()
        }
    }

    func updateCursorOnly(globalCG: CGPoint) {
        latestGlobalCursorCG = globalCG
    }

    func showStageClickPulse(globalCG: CGPoint) {
        let cfg = VisualConfig.load()
        DispatchQueue.main.async {
            guard let view = self.stageView, let root = self.rootLayer else { return }
            guard let pt = self.mapCGToStageView(globalCG, viewSize: view.bounds.size) else { return }
            SciFiEffectsRenderer.emitSciFiClickEffect(on: root, at: pt, accent: cfg.accentColor, isRightClick: false)
        }
    }

    func finishSession() {
        DispatchQueue.main.async {
            if !self.isPinned {
                self.scheduleAutoHide(delay: 5.5)
            }
        }
    }

    private func scheduleAutoHide(delay: Double = 16.0) {
        autoHideItem?.cancel()
        guard !isPinned else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, !self.isPinned else { return }
            self.stopStream()
            self.stageDisplayLink?.isPaused = true
            self.stageRenderer?.reset()
            self.stagePanel?.orderOut(nil)
        }
        autoHideItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func mapCGToStageView(_ globalCG: CGPoint, viewSize: CGSize) -> CGPoint? {
        guard capturedBoundsCG.width > 1, capturedBoundsCG.height > 1 else { return nil }
        let normX = (globalCG.x - capturedBoundsCG.origin.x) / capturedBoundsCG.width
        let normY = (globalCG.y - capturedBoundsCG.origin.y) / capturedBoundsCG.height
        if normX < -0.02 || normX > 1.02 || normY < -0.02 || normY > 1.02 { return nil }
        return CGPoint(x: normX * viewSize.width, y: (1.0 - normY) * viewSize.height)
    }

    private func ensureBorderlessWindow(aspectSize: CGSize, cfg: VisualConfig) {
        let safeAspect = (aspectSize.width > 10 && aspectSize.height > 10)
            ? (aspectSize.height / aspectSize.width)
            : 0.72
        let targetW = cfg.pipWidth
        let targetH = round(targetW * safeAspect)

        if let panel = stagePanel {
            // Smoothly adapt exact aspect ratio to target window so there are ZERO black bars or borders!
            let curFrame = panel.frame
            let newH = round(curFrame.width * safeAspect)
            if abs(curFrame.height - newH) > 2 {
                let adjusted = NSRect(x: curFrame.origin.x, y: curFrame.maxY - newH, width: curFrame.width, height: newH)
                panel.setFrame(adjusted, display: true)
            }
            panel.aspectRatio = NSSize(width: max(1, aspectSize.width), height: max(1, aspectSize.height))
            rootLayer?.cornerRadius = cfg.cornerRadius
            return
        }

        let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let startRect = NSRect(x: vf.maxX - targetW - 22, y: vf.minY + 38, width: targetW, height: targetH)

        let panel = NSPanel(
            contentRect: startRect,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.minSize = NSSize(width: 280, height: round(280 * safeAspect))
        panel.aspectRatio = NSSize(width: max(1, aspectSize.width), height: max(1, aspectSize.height))

        // 100% Edge-to-Edge Pure Rounded Video View (0px border, 0px titlebar — exact GPT style!)
        let host = HoverStageView(frame: NSRect(x: 0, y: 0, width: targetW, height: targetH))
        host.autoresizingMask = [.width, .height]
        host.wantsLayer = true

        let root = CALayer()
        root.frame = host.bounds
        root.cornerRadius = cfg.cornerRadius
        root.masksToBounds = true
        root.backgroundColor = NSColor(calibratedWhite: 0.06, alpha: 1.0).cgColor
        // Ultra-subtle hairline inner rim like macOS native PiP shadow edge
        root.borderWidth = 0.5
        root.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        host.layer = root

        let vLayer = CALayer()
        vLayer.frame = root.bounds
        vLayer.contentsGravity = .resize
        vLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        root.addSublayer(vLayer)

        // Inside PiP: draw crisp native macOS arrow cursor + sci-fi plasma ribbon trail!
        let fx = SciFiEffectsRenderer(parentLayer: root, showNativeArrow: true)

        // Invisible-until-hovered mini floating pill in top-right corner for Pin / Stop
        let pillW: CGFloat = 108
        let pillH: CGFloat = 26
        let hoverPill = NSVisualEffectView(frame: NSRect(x: targetW - pillW - 10, y: targetH - pillH - 10, width: pillW, height: pillH))
        hoverPill.autoresizingMask = [.minXMargin, .minYMargin]
        hoverPill.material = .hudWindow
        hoverPill.appearance = NSAppearance(named: .vibrantDark)
        hoverPill.state = .active
        hoverPill.wantsLayer = true
        hoverPill.layer?.cornerRadius = pillH / 2
        hoverPill.layer?.masksToBounds = true
        hoverPill.alphaValue = 0.0 // 100% invisible unless user hovers mouse over PiP!

        let pBtn = NSButton(frame: NSRect(x: 6, y: 2, width: 46, height: 22))
        pBtn.title = "常驻"
        pBtn.bezelStyle = .inline
        pBtn.isBordered = false
        pBtn.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        pBtn.contentTintColor = .white
        pBtn.target = self
        pBtn.action = #selector(togglePin)
        hoverPill.addSubview(pBtn)
        self.pinButton = pBtn

        let sBtn = NSButton(frame: NSRect(x: 54, y: 2, width: 48, height: 22))
        sBtn.title = "停止"
        sBtn.bezelStyle = .inline
        sBtn.isBordered = false
        sBtn.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        sBtn.contentTintColor = NSColor(calibratedRed: 1.0, green: 0.45, blue: 0.42, alpha: 1.0)
        sBtn.target = self
        sBtn.action = #selector(clickStop)
        hoverPill.addSubview(sBtn)

        host.addSubview(hoverPill)
        host.onHoverChanged = { [weak hoverPill] inside in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                hoverPill?.animator().alphaValue = inside ? 0.94 : 0.0
            }
        }

        panel.contentView = host
        self.stagePanel = panel
        self.stageView = host
        self.rootLayer = root
        self.videoLayer = vLayer
        self.stageRenderer = fx
        self.hoverControlsContainer = hoverPill
        self.hasPositionedOnce = true
    }

    private func startStageDisplayLink() {
        if let dl = stageDisplayLink {
            dl.isPaused = false
            return
        }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let dl = screen.displayLink(target: self, selector: #selector(onStageFrame))
        dl.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        dl.add(to: .main, forMode: .common)
        self.stageDisplayLink = dl
    }

    @objc private func onStageFrame() {
        guard let view = stageView else { return }
        if let vLayer = videoLayer, vLayer.frame != view.bounds {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            vLayer.frame = view.bounds
            CATransaction.commit()
        }
        let mappedPt: CGPoint? = {
            guard let g = latestGlobalCursorCG else { return nil }
            return mapCGToStageView(g, viewSize: view.bounds.size)
        }()
        stageRenderer?.stepFrame(cursorPt: mappedPt, now: CACurrentMediaTime(), lifetime: visualCfg.trailLifetime)
    }

    @objc private func togglePin() {
        isPinned.toggle()
        pinButton?.title = isPinned ? "已钉住" : "常驻"
        if isPinned {
            autoHideItem?.cancel()
        } else {
            scheduleAutoHide(delay: 6.0)
        }
    }

    @objc private func clickStop() {
        onStopRequested?()
    }

    private func stopStream() {
        let old = stream
        stream = nil
        activeStreamKey = ""
        old?.stopCapture(completionHandler: nil)
    }

    private func switchStreamIfNeeded(targetKey: String, windowID: CGWindowID?) {
        guard CGPreflightScreenCaptureAccess() else { return }
        if activeStreamKey == targetKey && stream != nil { return }
        stopStream()
        activeStreamKey = targetKey

        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [weak self] content, err in
            guard let self = self, let content = content, err == nil else { return }

            let filter: SCContentFilter
            let widthPx: Int
            let heightPx: Int

            if let wid = windowID,
               let scWin = content.windows.first(where: { $0.windowID == wid }) {
                filter = SCContentFilter(desktopIndependentWindow: scWin)
                widthPx = max(400, min(2000, Int(scWin.frame.width * 2)))
                heightPx = max(300, min(1500, Int(scWin.frame.height * 2)))
            } else if let disp = content.displays.first {
                let selfApps = content.applications.filter { $0.bundleIdentifier == "dev.antigravity.computer-use" }
                filter = SCContentFilter(display: disp, excludingApplications: selfApps, exceptingWindows: [])
                widthPx = min(2000, disp.width)
                heightPx = min(1300, disp.height)
            } else {
                return
            }

            let cfg = SCStreamConfiguration()
            cfg.width = widthPx
            cfg.height = heightPx
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 120) // Hardware 120Hz!
            cfg.queueDepth = 6
            // Hide OS cursor in stream so only our crisp Retina native vector arrow + sci-fi trail renders cleanly!
            cfg.showsCursor = false
            cfg.pixelFormat = kCVPixelFormatType_32BGRA

            let newStream = SCStream(filter: filter, configuration: cfg, delegate: self)
            do {
                try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.sampleQueue)
                newStream.startCapture { startErr in
                    if startErr == nil {
                        DispatchQueue.main.async {
                            self.stream = newStream
                        }
                    }
                }
            } catch {
                // ignore
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .screen,
              CMSampleBufferIsValid(sampleBuffer),
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let surfaceRef = CVPixelBufferGetIOSurface(pixelBuffer) else { return }

        let surface = surfaceRef.takeUnretainedValue()
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let vLayer = self.videoLayer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            vLayer.contents = surface
            CATransaction.commit()
        }
    }
}
