// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
import AppKit
import AVFoundation
import ScreenCaptureKit

/// A single user-confirmed recording. The caller retains this object until completion.
@available(macOS 15.0, *)
@MainActor
final class IslandNativeRecorder: NSObject, SCContentSharingPickerObserver, SCStreamDelegate, SCRecordingOutputDelegate {
    private enum Phase { case idle, authorizing, choosing, selectingRegion, starting, running, stopping, stopped, finished }
    private var phase = Phase.idle
    private var mode: IslandCaptureMode = .full
    private var audio: IslandCaptureAudio = .silent
    private var windowOnly: Bool { mode == .window }
    private var overlay: IslandCaptureRegion?
    private var crop: CGRect?
    private var destination: URL?
    private var completion: ((Error?) -> Void)?
    private var previousPicker: (config: SCContentSharingPickerConfiguration, limit: Int?, active: Bool)?
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var stopItem: NSStatusItem?
    private var stopRequested = false
    private var outputOpened = false
    private var outputClosed = false
    private var failure: Error?

    func present(mode: IslandCaptureMode, audio: IslandCaptureAudio, destination: URL, completion: @escaping (Error?) -> Void) {
        guard phase == .idle, destination.isFileURL, destination.pathExtension.lowercased() == "mov",
              !FileManager.default.fileExists(atPath: destination.path) else {
            completion(Self.error("请指定新的 MOV 文件。"))
            return
        }
        self.completion = completion
        self.destination = destination
        self.mode = mode
        self.audio = audio
        guard audio.includesMic else { presentPicker(); return }
        phase = .authorizing
        Task { @MainActor in
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .audio)
            default: allowed = false
            }
            guard allowed else {
                finish(Self.error("无法使用麦克风。请在系统设置的「隐私与安全性 → 麦克风」中允许访问，或改用静音、仅系统声音。"))
                return
            }
            guard AVCaptureDevice.default(for: .audio) != nil else {
                finish(Self.error("没有可用的麦克风，请连接输入设备或更改声音选项。"))
                return
            }
            presentPicker()
        }
    }

    private func presentPicker() {
        phase = .choosing

        let picker = SCContentSharingPicker.shared
        previousPicker = (picker.defaultConfiguration, picker.maximumStreamCount, picker.isActive)
        picker.defaultConfiguration = Self.selection(windowOnly: windowOnly)
        picker.maximumStreamCount = 1
        picker.add(self)
        picker.isActive = true
        picker.present(using: windowOnly ? .window : .display)
    }

    fileprivate static func selection(windowOnly: Bool) -> SCContentSharingPickerConfiguration {
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = windowOnly ? .singleWindow : .singleDisplay
        config.allowsChangingSelectedContent = false
        return config
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        guard stream == nil else { return }
        Task { @MainActor in
            guard self.phase == .choosing else { return }
            self.finish(nil)
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in
            guard self.phase == .choosing else { return }
            self.finish(error)
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter,
                                         for stream: SCStream?) {
        guard stream == nil else { return }
        Task { @MainActor in
            guard self.phase == .choosing else { return }
            if self.mode == .area {
                guard filter.style == .display, let screen = IslandCaptureRegion.screen(for: filter) else {
                    self.finish(Self.error("无法定位选中的屏幕。请重新选择屏幕，未开始录制。"))
                    return
                }
                self.phase = .selectingRegion
                self.overlay = IslandCaptureRegion(on: screen, audio: self.audio) { [weak self] rect in
                    guard let self, self.phase == .selectingRegion else { return }
                    self.overlay = nil
                    guard let rect else { self.finish(nil); return }
                    self.crop = rect
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(220))
                        guard self.phase == .selectingRegion else { return }
                        do { try self.start(filter) }
                        catch { self.finish(error) }
                    }
                }
                return
            }
            do { try self.start(filter) }
            catch { self.finish(error) }
        }
    }

    /// Use backing pixels on Retina screens and fit a landscape or portrait UHD frame.
    static func configuration(size: CGSize, scale: CGFloat, mode: IslandCaptureMode,
                              audio: IslandCaptureAudio, crop: CGRect?) throws -> SCStreamConfiguration {
        if mode == .area {
            guard let crop, crop.width >= 32, crop.height >= 32,
                  CGRect(origin: .zero, size: size).contains(crop) else {
                throw error("选区已失效，请重新框选。")
            }
        } else if crop != nil {
            throw error("录制范围发生变化，请重试。")
        }
        let area = crop?.size ?? size
        let w = area.width * scale, h = area.height * scale
        guard w.isFinite, h.isFinite, w > 0, h > 0 else { throw error("无法确定录制范围。") }
        let factor = min(1, 3840 / max(w, h), 2160 / min(w, h))
        let config = SCStreamConfiguration()
        config.width = max(2, Int(w * factor / 2) * 2)
        config.height = max(2, Int(h * factor / 2) * 2)
        config.preservesAspectRatio = true
        config.scalesToFit = true
        config.ignoreShadowsSingleWindow = true
        config.includeChildWindows = false
        config.showsCursor = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        if let crop { config.sourceRect = crop }
        config.capturesAudio = audio.includesSystem
        config.captureMicrophone = audio.includesMic
        if audio.includesSystem {
            config.sampleRate = 48_000
            config.channelCount = 2
        }
        return config
    }

    private func start(_ filter: SCContentFilter) throws {
        guard filter.style == (windowOnly ? .window : .display) else {
            throw Self.error("所选范围与录制模式不一致，请重新选择。")
        }
        guard let destination, !FileManager.default.fileExists(atPath: destination.path) else {
            throw Self.error("录制文件已存在，请重新开始。")
        }
        guard mode != .area || IslandCaptureRegion.screen(for: filter) != nil else {
            throw Self.error("屏幕布局已更改，请重新框选。")
        }
        let config = try Self.configuration(size: filter.contentRect.size, scale: CGFloat(filter.pointPixelScale),
                                            mode: mode, audio: audio, crop: crop)
        let movie = SCRecordingOutputConfiguration()
        movie.outputURL = destination
        movie.outputFileType = .mov
        movie.videoCodecType = .h264
        // macOS 27 mixes both audio sources into one track by default. Explicitly select
        // this documented option when supported, even when compiled with the 15.5 SDK.
        if audio == .both, movie.responds(to: NSSelectorFromString("setMixesAudioWithMicrophone:")) {
            movie.setValue(true, forKey: "mixesAudioWithMicrophone")
        }
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        let output = SCRecordingOutput(configuration: movie, delegate: self)
        try stream.addRecordingOutput(output)
        self.stream = stream
        self.output = output
        phase = .starting
        SCContentSharingPicker.shared.setConfiguration(Self.selection(windowOnly: windowOnly), for: stream)
        showStopButton()
        stream.startCapture { [weak self] error in
            Task { @MainActor in
                guard let self, self.phase != .finished else { return }
                if let error {
                    // A rejected start may also deliver didStop before this completion.
                    // Only wait for a recording delegate if a writer actually opened.
                    self.failure = self.failure ?? error
                    try? stream.removeRecordingOutput(output)
                    if self.outputOpened { self.streamStopped() }
                    else { self.finish(self.failure) }
                    return
                }
                guard self.phase == .starting else { return }
                self.phase = .running
                if self.stopRequested { self.stop() }
            }
        }
    }

    private func showStopButton() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let button = item.button
        button?.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "停止录屏")
        button?.contentTintColor = .systemRed
        button?.toolTip = "停止录屏并保存 · \(audio.rawValue)"
        button?.target = self
        button?.action = #selector(stop)
        stopItem = item
    }

    @objc private func stop() {
        guard phase == .starting || phase == .running, let stream else { return }
        stopRequested = true
        stopItem?.button?.isEnabled = false
        guard phase == .running else { return }
        phase = .stopping
        // stopCapture also closes the attached recording output asynchronously.
        stream.stopCapture { [weak self] error in
            Task { @MainActor in
                guard let self, self.phase == .stopping else { return }
                if let error, !Self.isStreamError(error, .attemptToStopStreamState),
                   !Self.isStreamError(error, .systemStoppedStream),
                   !Self.isStreamError(error, .userStopped) {
                    // If macOS rejected the stop, detach the writer and keep the stop control available.
                    self.failure = self.failure ?? error
                    if !self.outputClosed, let output = self.output { try? stream.removeRecordingOutput(output) }
                    self.phase = .running
                    self.stopItem?.button?.isEnabled = true
                    self.stopItem?.button?.toolTip = "未能停止屏幕共享，点按重试"
                    return
                }
                self.streamStopped()
            }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            if !Self.isStreamError(error, .userStopped) {
                self.failure = self.failure ?? error
            }
            self.streamStopped()
        }
    }

    private func streamStopped() {
        phase = .stopped
        removeStopButton()
        if outputClosed { finish(failure) }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in
            if self.output === recordingOutput { self.outputOpened = true }
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.writerFinished(recordingOutput, error: nil) }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in self.writerFinished(recordingOutput, error: error) }
    }

    private func writerFinished(_ writer: SCRecordingOutput, error: Error?) {
        guard output === writer, !outputClosed else { return }
        outputClosed = true
        failure = failure ?? error
        // Stream and file callbacks may arrive in either order, even for a system stop.
        if phase == .stopped { finish(failure) }
        else { stop() }
    }

    private func removeStopButton() {
        if let stopItem { NSStatusBar.system.removeStatusItem(stopItem) }
        stopItem = nil
    }

    private func finish(_ error: Error?) {
        guard phase != .finished else { return }
        phase = .finished
        removeStopButton()
        if let previousPicker {
            let picker = SCContentSharingPicker.shared
            picker.remove(self)
            if let stream { picker.setConfiguration(nil, for: stream) }
            picker.isActive = previousPicker.active
            picker.defaultConfiguration = previousPicker.config
            picker.maximumStreamCount = previousPicker.limit
        }
        previousPicker = nil
        overlay = nil
        output = nil
        stream = nil
        let callback = completion
        completion = nil
        if let error, Self.isStreamError(error, .userDeclined) {
            callback?(Self.error("未获录屏授权。请在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中检查权限。"))
        } else {
            callback?(error)
        }
    }

    private static func isStreamError(_ error: Error, _ code: SCStreamError.Code) -> Bool {
        let ns = error as NSError
        return ns.domain == SCStreamError.errorDomain && ns.code == code.rawValue
    }

    private static func error(_ description: String) -> NSError {
        NSError(domain: "IslandNativeRecorder", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
    }
}
