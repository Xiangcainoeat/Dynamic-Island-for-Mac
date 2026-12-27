// Modified for Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. See NOTICE.
/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * Originally from boring.notch project
 * Modified and adapted for Atoll (DynamicIsland)
 * See NOTICE for details.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

import AppKit
import Combine
import Foundation

/// QQ Music can omit transport options on full track-change snapshots as
/// well as on incremental updates. Missing/unknown does not mean "off".
struct QQPlaybackModes: Equatable {
    private(set) var shuffle = false
    private(set) var repeatMode: RepeatMode = .off

    mutating func update(_ state: inout PlaybackState, shuffleValue: Int?, repeatValue: Int?) {
        guard state.bundleIdentifier.lowercased().contains("qqmusic") else { return }
        switch shuffleValue {
        case 1: shuffle = false
        case 2, 3: shuffle = true
        default: break
        }
        if let repeatValue, let value = RepeatMode(rawValue: repeatValue) { repeatMode = value }
        state.isShuffled = shuffle
        state.repeatMode = repeatMode
    }
}

final class NowPlayingController: ObservableObject, MediaControllerProtocol {
    // A stream can stay quiet for an entire song. On reopening lyrics or after
    // a seek, ask the local player once for the current position, without transport commands.
    @MainActor private var lastClockRead: Date = .distantPast
    @MainActor private var clockReadRunning = false
    @MainActor private var qqModes = QQPlaybackModes()

    func updatePlaybackInfo() async {
        await refreshQQClock()
    }

    @MainActor private func refreshQQClock() async {
        let before = playbackState
        let modesBeforeRead = qqModes
        guard before.bundleIdentifier.lowercased().contains("qqmusic"),
              !clockReadRunning, Date().timeIntervalSince(lastClockRead) > 0.65,
              let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let framework = Bundle.main.resourceURL?.appendingPathComponent("MediaRemoteAdapter.framework")
        else { return }
        clockReadRunning = true
        lastClockRead = .now
        defer { clockReadRunning = false }
        let point = await Task.detached(priority: .userInitiated) { () -> NowPlayingClockSample? in
            let reader = Process()
            let pipe = Pipe()
            reader.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            reader.arguments = [script.path, framework.path, "get", "--micros", "--now"]
            reader.standardOutput = pipe
            reader.standardError = FileHandle.nullDevice
            do {
                try reader.run()
                DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                    if reader.isRunning { reader.terminate() }
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                reader.waitUntilExit()
                guard reader.terminationStatus == 0 else { return nil }
                return try JSONDecoder().decode(NowPlayingClockSample.self, from: data)
            } catch { return nil }
        }.value
        guard !Task.isCancelled, let point, point.matches(before),
              playbackState.bundleIdentifier == before.bundleIdentifier,
              playbackState.title == before.title, playbackState.artist == before.artist,
              playbackState.lastUpdated == before.lastUpdated, playbackState.isPlaying == before.isPlaying
        else { return }
        var corrected = playbackState
        if let seconds = point.currentPosition(matching: before) {
            corrected.currentTime = seconds
            // --now has already projected the elapsed value to the time of this read.
            corrected.lastUpdated = Date()
        }
        // A delayed read must not undo a mode change made after it started.
        if qqModes == modesBeforeRead {
            qqModes.update(&corrected, shuffleValue: point.shuffleMode, repeatValue: point.repeatMode)
        }
        if corrected != playbackState || corrected.lastUpdated != playbackState.lastUpdated {
            playbackState = corrected
        }
    }

    // MARK: - Properties
    @Published private(set) var playbackState: PlaybackState = .init(
        bundleIdentifier: "com.apple.Music"
    )

    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> {
        $playbackState.eraseToAnyPublisher()
    }
    
    var isWorking: Bool {
        return process != nil && process?.isRunning == true
    }
    private var lastMusicItem:
        (title: String, artist: String, album: String, duration: TimeInterval, artworkData: Data?)?

    // MARK: - Media Remote Functions
    private let mediaRemoteBundle: CFBundle
    private let MRMediaRemoteSendCommandFunction: @convention(c) (Int, AnyObject?) -> Void
    private let MRMediaRemoteSetElapsedTimeFunction: @convention(c) (Double) -> Void
    private let MRMediaRemoteSetShuffleModeFunction: @convention(c) (Int) -> Void
    private let MRMediaRemoteSetRepeatModeFunction: @convention(c) (Int) -> Void

    private var process: Process?
    private var pipeHandler: JSONLinesPipeHandler?
    private var streamTask: Task<Void, Never>?

    // MARK: - Initialization
    init?() {
        guard
            let bundle = CFBundleCreate(
                kCFAllocatorDefault,
                NSURL(fileURLWithPath: "/System/Library/PrivateFrameworks/MediaRemote.framework")),
            let MRMediaRemoteSendCommandPointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSendCommand" as CFString),
            let MRMediaRemoteSetElapsedTimePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetElapsedTime" as CFString),
            let MRMediaRemoteSetShuffleModePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetShuffleMode" as CFString),
            let MRMediaRemoteSetRepeatModePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetRepeatMode" as CFString)
            
        else { return nil }

        mediaRemoteBundle = bundle
        MRMediaRemoteSendCommandFunction = unsafeBitCast(
            MRMediaRemoteSendCommandPointer, to: (@convention(c) (Int, AnyObject?) -> Void).self)
        MRMediaRemoteSetElapsedTimeFunction = unsafeBitCast(
            MRMediaRemoteSetElapsedTimePointer, to: (@convention(c) (Double) -> Void).self)
        MRMediaRemoteSetShuffleModeFunction = unsafeBitCast(
            MRMediaRemoteSetShuffleModePointer, to: (@convention(c) (Int) -> Void).self)
        MRMediaRemoteSetRepeatModeFunction = unsafeBitCast(
            MRMediaRemoteSetRepeatModePointer, to: (@convention(c) (Int) -> Void).self)

        Task { await setupNowPlayingObserver() }
    }

    deinit {
        streamTask?.cancel()
        
        if let pipeHandler = self.pipeHandler {
            Task { await pipeHandler.close()
            }
        }
        
        if let process = self.process {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }

        self.process = nil
        self.pipeHandler = nil
    }

    // MARK: - Protocol Implementation
    func play() async {
        MRMediaRemoteSendCommandFunction(0, nil)
    }

    func pause() async {
        MRMediaRemoteSendCommandFunction(1, nil)
    }

    func togglePlay() async {
        MRMediaRemoteSendCommandFunction(2, nil)
    }

    func nextTrack() async {
        MRMediaRemoteSendCommandFunction(4, nil)
    }

    func previousTrack() async {
        MRMediaRemoteSendCommandFunction(5, nil)
    }

    func seek(to time: Double) async {
        MRMediaRemoteSetElapsedTimeFunction(time)
    }

    func isActive() -> Bool {
        return true
    }
    
    func toggleShuffle() async {
        await MainActor.run {
            let mode = playbackState.isShuffled ? 1 : 3
            MRMediaRemoteSetShuffleModeFunction(mode)
            var state = playbackState
            state.isShuffled.toggle()
            qqModes.update(&state, shuffleValue: mode, repeatValue: nil)
            playbackState = state
        }
    }
    
    func toggleRepeat() async {
        await MainActor.run {
            let mode = playbackState.repeatMode == .off ? 3 : playbackState.repeatMode.rawValue - 1
            MRMediaRemoteSetRepeatModeFunction(mode)
            var state = playbackState
            state.repeatMode = RepeatMode(rawValue: mode) ?? .off
            qqModes.update(&state, shuffleValue: nil, repeatValue: mode)
            playbackState = state
        }
    }
    
    // MARK: - Setup Methods
    private func setupNowPlayingObserver() async {
        let process = Process()
        guard
            let scriptURL = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
            //let frameworkPath = Bundle.main.privateFrameworksPath?.appending("/MediaRemoteAdapter.framework")
            let frameworkPath =
                Bundle.main.resourceURL?
                    .appendingPathComponent("MediaRemoteAdapter.framework")
                    .path

        else {
            assertionFailure("Could not find mediaremote-adapter.pl script or framework path")
            return
        }
        
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [scriptURL.path, frameworkPath, "stream", "--micros"]
        
        let pipeHandler = JSONLinesPipeHandler()
        process.standardOutput = await pipeHandler.getPipe()

        // Capture stderr so framework/script errors are logged
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty,
                  let message = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  !message.isEmpty
            else { return }
            print("NowPlayingController [stderr]: \(message)")
        }
        
        self.process = process
        self.pipeHandler = pipeHandler

        do {
            try process.run()
            streamTask = Task { [weak self] in
                await self?.processJSONStream()
            }
        } catch {
            assertionFailure("Failed to launch mediaremote-adapter.pl: \(error)")
        }
    }

    // MARK: - Async Stream Processing
    private func processJSONStream() async {
        guard let pipeHandler = self.pipeHandler else { return }
        
        await pipeHandler.readJSONLines(as: NowPlayingUpdate.self) { [weak self] update in
            await self?.handleAdapterUpdate(update)
        }
    }

    // MARK: - Update Methods
    @MainActor private func handleAdapterUpdate(_ update: NowPlayingUpdate) async {
        let payload = update.payload
        let diff = update.diff ?? false

        var newPlaybackState = PlaybackState(bundleIdentifier: playbackState.bundleIdentifier)
        
        newPlaybackState.title = payload.title ?? (diff ? self.playbackState.title : "")
        newPlaybackState.artist = payload.artist ?? (diff ? self.playbackState.artist : "")
        newPlaybackState.album = payload.album ?? (diff ? self.playbackState.album : "")
        newPlaybackState.duration = payload.preciseDuration ?? (diff ? self.playbackState.duration : 0)
        
        // Match boring.notch behavior: if elapsedTime is provided use it,
        // if this update is a diff keep the previous currentTime, otherwise default to 0.
        newPlaybackState.currentTime = payload.preciseElapsed ?? (diff ? self.playbackState.currentTime : 0)

        if let artworkDataString = payload.artworkData {
            newPlaybackState.artwork = Data(
                base64Encoded: artworkDataString.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } else if !diff {
            newPlaybackState.artwork = nil
        }

        if let date = payload.sampleDate {
            newPlaybackState.lastUpdated = date
        } else if !diff || payload.preciseElapsed != nil {
            newPlaybackState.lastUpdated = Date()
        } else {
            newPlaybackState.lastUpdated = self.playbackState.lastUpdated
        }

        newPlaybackState.playbackRate = payload.playbackRate ?? (diff ? self.playbackState.playbackRate : 1.0)
        newPlaybackState.isPlaying = payload.playing ?? (diff ? self.playbackState.isPlaying : false)
        newPlaybackState.bundleIdentifier = (
            payload.parentApplicationBundleIdentifier ??
            payload.bundleIdentifier ??
            (diff ? self.playbackState.bundleIdentifier : "")
        )
        if newPlaybackState.bundleIdentifier.lowercased().contains("qqmusic") {
            qqModes.update(&newPlaybackState, shuffleValue: payload.shuffleMode, repeatValue: payload.repeatMode)
        } else {
            let sameSource = diff && newPlaybackState.bundleIdentifier == playbackState.bundleIdentifier
            newPlaybackState.isShuffled = payload.shuffleMode.map { $0 != 1 }
                ?? (sameSource && playbackState.isShuffled)
            newPlaybackState.repeatMode = payload.repeatMode.map { RepeatMode(rawValue: $0) ?? .off }
                ?? (sameSource ? playbackState.repeatMode : .off)
        }
        
        self.playbackState = newPlaybackState
    }
}

struct NowPlayingClockSample: Decodable {
    let title: String?
    let artist: String?
    let bundleIdentifier: String?
    let parentApplicationBundleIdentifier: String?
    let elapsedTimeMicros: Double?
    let elapsedTime: Double?
    let playing: Bool?
    let shuffleMode: Int?
    let repeatMode: Int?

    func matches(_ state: PlaybackState) -> Bool {
        (parentApplicationBundleIdentifier ?? bundleIdentifier) == state.bundleIdentifier
            && title == state.title && artist == state.artist && playing == state.isPlaying
    }

    func currentPosition(matching state: PlaybackState) -> TimeInterval? {
        guard matches(state),
              let seconds = elapsedTimeMicros.map({ $0 / 1_000_000 }) ?? elapsedTime,
              seconds.isFinite, seconds >= 0,
              state.duration <= 0 || seconds <= state.duration + 1 else { return nil }
        return seconds
    }
}

struct NowPlayingUpdate: Codable {
    let payload: NowPlayingPayload
    let diff: Bool?
}

struct NowPlayingPayload: Codable {
    let title: String?
    let artist: String?
    let album: String?
    let duration: Double?
    let elapsedTime: Double?
    // The adapter's ordinary ISO dates may drop subsecond precision. Retain
    // full timing for each word while accepting payloads from older adapters.
    let durationMicros: Double?
    let elapsedTimeMicros: Double?
    let timestampEpochMicros: Double?
    var preciseElapsed: TimeInterval? { elapsedTimeMicros.map { $0 / 1_000_000 } ?? elapsedTime }
    var preciseDuration: TimeInterval? { durationMicros.map { $0 / 1_000_000 } ?? duration }
    var sampleDate: Date? {
        if let micros = timestampEpochMicros, micros > 0 {
            return Date(timeIntervalSince1970: micros / 1_000_000)
        }
        guard let timestamp else { return nil }
        let iso = ISO8601DateFormatter()
        if let whole = iso.date(from: timestamp) { return whole }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso.date(from: timestamp)
    }
    let shuffleMode: Int?
    let repeatMode: Int?
    let artworkData: String?
    let timestamp: String?
    let playbackRate: Double?
    let playing: Bool?
    let parentApplicationBundleIdentifier: String?
    let bundleIdentifier: String?
}

actor JSONLinesPipeHandler {
    private let pipe: Pipe
    private let fileHandle: FileHandle
    private var buffer = ""
    
    init() {
        self.pipe = Pipe()
        self.fileHandle = pipe.fileHandleForReading
    }
    
    func getPipe() -> Pipe {
        return pipe
    }
    
    func readJSONLines<T: Decodable>(as type: T.Type, onLine: @escaping (T) async -> Void) async {
        do {
            try await self.processLines(as: type) { decodedObject in
                await onLine(decodedObject)
            }
        } catch {
            print("Error processing JSON stream: \(error)")
        }
    }
    
    private func processLines<T: Decodable>(as type: T.Type, onLine: @escaping (T) async -> Void) async throws {
        while true {
            let data = try await readData()
            guard !data.isEmpty else { break }
            
            if let chunk = String(data: data, encoding: .utf8) {
                buffer.append(chunk)
                
                while let range = buffer.range(of: "\n") {
                    let line = String(buffer[..<range.lowerBound])
                    buffer = String(buffer[range.upperBound...])
                    
                    if !line.isEmpty {
                        await processJSONLine(line, as: type, onLine: onLine)
                    }
                }
            }
        }
    }
    
    private func processJSONLine<T: Decodable>(_ line: String, as type: T.Type, onLine: @escaping (T) async -> Void) async {
        guard let data = line.data(using: .utf8) else {
            return
        }
        do {
            let decodedObject = try JSONDecoder().decode(T.self, from: data)
            await onLine(decodedObject)
        } catch {
            // Ignore lines that can't be decoded
        }
    }
    
    private func readData() async throws -> Data {
        return try await withCheckedThrowingContinuation { continuation in
            
            fileHandle.readabilityHandler = { handle in
                let data = handle.availableData
                handle.readabilityHandler = nil
                continuation.resume(returning: data)
            }
        }
    }
    
    func close() async {
        do {
            fileHandle.readabilityHandler = nil
            try fileHandle.close()
            try pipe.fileHandleForWriting.close()
        } catch {
            print("Error closing pipe handler: \(error)")
        }
    }
}
