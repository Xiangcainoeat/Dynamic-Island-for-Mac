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

import SwiftUI
import Defaults

struct NotchLLMUsageView: View {
    @ObservedObject private var manager = LLMUsageManager.shared

    @Default(.enableClaudeProvider) private var claudeEnabled
    @Default(.enableCodexProvider) private var codexEnabled
    @Default(.enableCursorProvider) private var cursorEnabled
    @AppStorage("island.usage.selectedProvider") private var selectedID = ""

    private var providers: [ProviderID] {
        ProviderID.allCases.filter {
            switch $0 {
            case .claude: return claudeEnabled
            case .codex: return codexEnabled
            case .cursor: return cursorEnabled
            }
        }
    }

    var body: some View {
        UsagePanel(providers: providers, results: manager.results, selectedID: $selectedID,
                   onOpen: manager.refreshOnOpen)
    }
}

private struct UsagePanel: View {
    let providers: [ProviderID]
    let results: [ProviderID: UsageResult]
    @Binding var selectedID: String
    let onOpen: (ProviderID) -> Void

    private var selected: ProviderID? {
        providers.first { $0.id == selectedID } ?? providers.first
    }

    var body: some View {
        VStack(spacing: 8) {
            if let provider = selected {
                let result = results[provider] ?? .loading
                header(provider, result: result)
                Group {
                    switch result {
                    case .loading:
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .symbolEffect(.rotate, options: .repeating)
                            Text("正在读取用量…")
                        }
                    case .failure(let reason):
                        VStack(spacing: 6) {
                            Label("暂时无法读取用量", systemImage: "exclamationmark.circle")
                                .font(.system(size: 14, weight: .semibold))
                            Text(reason).lineLimit(2).multilineTextAlignment(.center).help(reason)
                        }
                    case .success(let snapshot):
                        summary(snapshot, provider: provider)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Label("请在用量设置中选择要显示的服务", systemImage: "chart.bar")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 6)
        .environment(\.colorScheme, .dark)
        .onChange(of: selected, initial: true) { _, provider in
            if let provider { onOpen(provider) }
        }
    }

    private func header(_ selected: ProviderID, result: UsageResult) -> some View {
        HStack(spacing: 8) {
            if providers.count == 1 {
                Label(selected.displayName, systemImage: "chart.bar.fill")
                    .font(.system(size: 15, weight: .bold))
            } else {
                HStack(spacing: 2) {
                    ForEach(providers) { service in
                        let active = service == selected
                        Button {
                            selectedID = service.id
                        } label: {
                            Text(service.displayName)
                                .font(.system(size: 12, weight: active ? .bold : .medium))
                                .foregroundStyle(.white)
                                .frame(width: 68, height: 24)
                                .background(.white.opacity(active ? 0.18 : 0), in: Capsule())
                                .overlay {
                                    if active { Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.75) }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .padding(2)
                .background(.black.opacity(0.3), in: Capsule())
            }
            Spacer(minLength: 0)
            if case .success(let snapshot) = result, snapshot.lastUpdated != .distantPast {
                Text("更新于 \(snapshot.lastUpdated.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 11, weight: .medium))
            }
        }
        .frame(height: 28)
    }

    private func summary(_ snap: UsageSnapshot, provider: ProviderID) -> some View {
        let noQuota = snap.sessionLimit == nil && snap.weekLimit == nil
        return VStack(spacing: 0) {
            VStack(spacing: 10) {
                if noQuota {
                    Label("暂无额度信息", systemImage: "info.circle")
                }
                if let limit = snap.sessionLimit { quotaGauge("会话", limit) }
                if let limit = snap.weekLimit { quotaGauge(provider == .cursor ? "账期" : "本周", limit) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(.white.opacity(0.17)).frame(height: 1).padding(.vertical, 9)
            HStack(spacing: 14) {
                if noQuota {
                    total("会话", snap.session)
                    separator
                }
                total("今日", snap.today)
                separator
                total("本周", snap.week)
            }
        }
    }

    private var separator: some View {
        Rectangle().fill(.white.opacity(0.17)).frame(width: 1, height: 22)
    }

    private func total(_ label: String, _ totals: UsageTotals) -> some View {
        let amount = money(totals.costUSD) + (totals.hasUnpricedModel ? "+" : "")
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label)
                Text(tokens(totals.totalTokens))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer(minLength: 2)
                Text(amount)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(label)  \(tokens(totals.totalTokens))").fontWeight(.semibold)
                Text(amount)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("\(label)共 \(totals.totalTokens) 个词元，预估费用 \(amount)")
    }

    private func quotaGauge(_ label: String, _ limit: UsageLimit) -> some View {
        let fraction = min(1, max(0, limit.fraction))
        let used = Int((100 * fraction).rounded())
        return VStack(spacing: 5) {
            HStack(spacing: 10) {
                Text(label).fontWeight(.bold)
                Text("已用 \(used)%")
                Text("剩余 \(100 - used)%")
                Spacer(minLength: 2)
                if let resets = resetsIn(limit.resetsAt) {
                    Text(resets).font(.system(size: 11, weight: .medium))
                }
            }
            GeometryReader { geometry in
                Capsule().fill(.white.opacity(0.18))
                    .overlay(alignment: .leading) {
                        Capsule().fill(gaugeTint(fraction))
                            .frame(width: geometry.size.width * fraction)
                    }
            }
            .frame(height: 6)
        }
    }

    private func gaugeTint(_ fraction: Double) -> Color {
        if fraction > 0.95 { return .red }
        if fraction > 0.9 { return .orange }
        return Color(red: 0.36, green: 0.91, blue: 0.81)
    }

    private func resetsIn(_ date: Date?) -> String? {
        guard let date else { return nil }
        guard let minutes = Int(exactly: ceil(date.timeIntervalSinceNow / 60)), minutes > 0 else { return nil }
        let hours = minutes / 60
        if hours >= 24 { return "\(hours / 24) 天 \(hours % 24) 小时后重置" }
        if hours > 0 { return "\(hours) 小时 \(minutes % 60) 分钟后重置" }
        return "\(minutes) 分钟后重置"
    }

    private func tokens(_ n: Int) -> String {
        switch n {
        case 100_000_000...: return String(format: "%.1f亿", Double(n) / 100_000_000)
        case 10_000...: return String(format: "%.1f万", Double(n) / 10_000)
        default: return "\(n)"
        }
    }

    // Locale-aware formatting pinned to USD — amounts come from the USD pricing table, so the currency code stays fixed.
    private static let currencyFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        return f
    }()

    private func money(_ v: Double) -> String {
        Self.currencyFormatter.string(from: v as NSNumber) ?? String(format: "$%.2f", v)
    }
}
