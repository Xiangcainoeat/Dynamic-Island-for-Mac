// Modified for Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. See NOTICE.
/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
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
import Foundation
import Darwin

@MainActor
final class MemoryUsageMonitor {
    static let shared = MemoryUsageMonitor()

#if DEBUG
    private let thresholdBytes: UInt64 = 4 * 1_024 * 1_024 * 1_024
#else
    private let thresholdBytes: UInt64 = 1_024 * 1_024 * 1_024
#endif
    private let pollInterval: TimeInterval = 8 // Clamp within 5-10 seconds to limit battery impact
    private let restartCooldown: TimeInterval = 300
    private let logSampleInterval: TimeInterval = 300
    private var monitorTask: Task<Void, Never>?
    private var lastRestartAttempt: Date = .distantPast
    private var lastLogSample: Date = .distantPast
    private var warningPanel: NSPanel?
    private var warningText: NSTextField?

    func startMonitoring() {
        guard monitorTask == nil else { return }
        monitorTask = Task { [weak self] in
            while let interval = self?.pollInterval, !Task.isCancelled {
                self?.evaluateMemoryFootprint()
                do { try await Task.sleep(for: .seconds(interval)) }
                catch { break }
            }
        }
    }

    func stopMonitoring() {
        monitorTask?.cancel()
        monitorTask = nil
        dismissWarning()
    }

    private func evaluateMemoryFootprint() {
        guard let sample = memorySample() else { return }
        handleSample(resident: sample.resident, footprint: sample.footprint, at: Date())
    }

    // Keep the original 1 GiB RSS warning. Also account for compressed memory.
    // A warning must never interrupt a click or a running session.
    func handleSample(resident: UInt64, footprint: UInt64, at now: Date) {
        let usage = max(resident, footprint)
        if now.timeIntervalSince(lastLogSample) >= logSampleInterval {
            lastLogSample = now
            Logger.log("[MemoryMonitor] Resident \(formatMegabytes(resident)) MiB, footprint \(formatMegabytes(footprint)) MiB", category: .memory)
        }
        guard usage >= thresholdBytes else {
            dismissWarning()
            return
        }
        let text = "常驻内存 \(formatMegabytes(resident)) MiB，实际内存占用 \(formatMegabytes(footprint)) MiB。重启前请保存终端会话、翻译草稿和剪贴板内容。"
        if let warningText {
            warningText.stringValue = text
            return
        }
        guard now.timeIntervalSince(lastRestartAttempt) >= restartCooldown else { return }
        lastRestartAttempt = now
        Logger.log("[MemoryMonitor] High memory usage: \(formatMegabytes(usage)) MiB", category: .warning)
        presentWarning(text)
    }

    // This is a normal nonactivating panel, never an application-modal event loop.
    private func presentWarning(_ text: String) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 356, height: 128),
                            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "灵动岛 · 内存提醒"
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        let label = NSTextField(wrappingLabelWithString: text)
        label.frame = NSRect(x: 18, y: 52, width: 320, height: 62)
        label.font = .systemFont(ofSize: 13)
        panel.contentView?.addSubview(label)
        let later = NSButton(title: "稍后", target: self, action: #selector(dismissWarning))
        let restart = NSButton(title: "重启应用", target: self, action: #selector(chooseRestart))
        later.frame = NSRect(x: 151, y: 10, width: 90, height: 32)
        restart.frame = NSRect(x: 241, y: 10, width: 103, height: 32)
        panel.contentView?.addSubview(later)
        panel.contentView?.addSubview(restart)
        warningText = label
        warningPanel = panel
        panel.center()
        panel.orderFrontRegardless()
    }

    @objc private func dismissWarning() {
        warningPanel?.close()
        warningPanel = nil
        warningText = nil
    }

    @objc private func chooseRestart() {
        dismissWarning()
        relaunchApplication()
    }

    private func relaunchApplication() {
        let workspace = NSWorkspace.shared
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true

        let appURL = Bundle.main.bundleURL

        workspace.openApplication(at: appURL, configuration: configuration) { app, error in
            guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
                Logger.log("[MemoryMonitor] Failed to launch replacement app: \(error?.localizedDescription ?? "No replacement process")", category: .error)
                return
            }
            Task { @MainActor in
                NSApplication.shared.terminate(nil)
            }
        }
    }

    private func memorySample() -> (resident: UInt64, footprint: UInt64)? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            Logger.log("[MemoryMonitor] task_info failed with code \(result)", category: .error)
            return nil
        }
        return (UInt64(info.resident_size), UInt64(info.phys_footprint))
    }

    private func formatMegabytes(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576.0
        return String(format: "%.1f", mb)
    }
}
