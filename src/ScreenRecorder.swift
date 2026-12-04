import Cocoa
import ScreenCaptureKit
import AVFoundation
import CoreMedia

// MARK: - Built-in 120fps Hardware Screen Recorder (SCRecordingOutput, macOS 15+)

final class ScreenRecorder: NSObject, SCStreamDelegate, SCStreamOutput, SCRecordingOutputDelegate {
    private var stream: SCStream?
    private var recordingOutput: AnyObject?
    private(set) var outputPath: String?
    private(set) var isRecording = false
    private var startedAt: Date?
    private let sampleQueue = DispatchQueue(label: "dev.antigravity.cua.recorder", qos: .userInitiated)

    static let recordingsDir: String = {
        let dir = (NSHomeDirectory() as NSString).appendingPathComponent(".gemini/antigravity/scratch/computer-use-recordings")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }()

    func start(fps: Int, includeStage: Bool, completion: @escaping ([String: Any]) -> Void) {
        guard #available(macOS 15.0, *) else {
            completion(["ok": false, "error": "录屏需要 macOS 15 或更高版本"])
            return
        }
        guard !isRecording else {
            completion(["ok": false, "error": "已经在录制中", "path": outputPath ?? ""])
            return
        }
        guard CGPreflightScreenCaptureAccess() else {
            completion(["ok": false, "error": "尚未授予「屏幕录制」权限"])
            return
        }

        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, err in
            guard let self = self else { return }
            guard let content = content, let display = content.displays.first else {
                completion(["ok": false, "error": "获取屏幕内容失败: \(err?.localizedDescription ?? "unknown")"])
                return
            }

            // Exclude only our PiP stage window if requested; keep the sci-fi trail overlay + native cursor in the video
            var excluded: [SCWindow] = []
            if !includeStage {
                let myPid = ProcessInfo.processInfo.processIdentifier
                excluded = content.windows.filter {
                    $0.owningApplication?.processID == myPid && ($0.windowLayer == Int(CGWindowLevelForKey(.floatingWindow)))
                }
            }
            let filter = SCContentFilter(display: display, excludingWindows: excluded)

            let cfg = SCStreamConfiguration()
            let scale = (NSScreen.screens.first?.backingScaleFactor ?? 2.0)
            cfg.width = Int(CGFloat(display.width) * scale)
            cfg.height = Int(CGFloat(display.height) * scale)
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(30, min(fps, 120))))
            cfg.showsCursor = true
            cfg.queueDepth = 8
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            cfg.capturesAudio = false

            let fmt = DateFormatter()
            fmt.dateFormat = "yyyyMMdd_HHmmss"
            let path = (ScreenRecorder.recordingsDir as NSString).appendingPathComponent("antigravity_computer_use_\(fmt.string(from: Date())).mp4")
            try? FileManager.default.removeItem(atPath: path)

            let recCfg = SCRecordingOutputConfiguration()
            recCfg.outputURL = URL(fileURLWithPath: path)
            recCfg.outputFileType = .mp4
            recCfg.videoCodecType = .h264

            let recOut = SCRecordingOutput(configuration: recCfg, delegate: self)
            let s = SCStream(filter: filter, configuration: cfg, delegate: self)
            do {
                // A lightweight screen output keeps the stream pipeline alive on all OS builds
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.sampleQueue)
                try s.addRecordingOutput(recOut)
            } catch {
                completion(["ok": false, "error": "配置录制失败: \(error.localizedDescription)"])
                return
            }

            s.startCapture { startErr in
                if let e = startErr {
                    completion(["ok": false, "error": "开始录制失败: \(e.localizedDescription)"])
                    return
                }
                self.stream = s
                self.recordingOutput = recOut
                self.outputPath = path
                self.isRecording = true
                self.startedAt = Date()
                completion([
                    "ok": true,
                    "recording": true,
                    "path": path,
                    "fps": max(30, min(fps, 120)),
                    "resolution": "\(cfg.width)x\(cfg.height)"
                ])
            }
        }
    }

    func stop(completion: @escaping ([String: Any]) -> Void) {
        guard isRecording, let s = stream else {
            completion(["ok": false, "error": "当前没有正在进行的录制"])
            return
        }
        let path = outputPath ?? ""
        let duration = Date().timeIntervalSince(startedAt ?? Date())
        s.stopCapture { [weak self] err in
            guard let self = self else { return }
            self.isRecording = false
            self.stream = nil
            self.recordingOutput = nil
            // Give the muxer a moment to finalize the moov atom
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) {
                let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue ?? 0
                completion([
                    "ok": err == nil && size > 0,
                    "path": path,
                    "durationSeconds": Double(String(format: "%.1f", duration)) ?? duration,
                    "sizeBytes": size,
                    "error": err?.localizedDescription ?? (size > 0 ? "" : "录制文件为空")
                ])
            }
        }
    }

    // SCStreamOutput: frames are consumed by the recording output; nothing to do here
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {}

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        isRecording = false
    }
}
