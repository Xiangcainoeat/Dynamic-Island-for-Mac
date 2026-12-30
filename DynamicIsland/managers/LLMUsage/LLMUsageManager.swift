import Foundation
import SwiftUI
import Defaults

@MainActor
final class LLMUsageManager: ObservableObject {
    static let shared = LLMUsageManager()

    @Published private(set) var results: [ProviderID: UsageResult] = [:]

    private let injectedProviders: [UsageProvider]?
    private let clock: () -> ContinuousClock.Instant
    private static let minRefreshInterval: Duration = .seconds(10 * 60)
    private var nextAllowed: [ProviderID: ContinuousClock.Instant] = [:]
    private var inFlight = Set<ProviderID>()

    init(providers: [UsageProvider]? = nil,
         clock: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.injectedProviders = providers
        self.clock = clock
    }

    // Lazily create only the service the user actually opened.
    private static let claude = ClaudeUsageProvider()
    private static let codex = CodexUsageProvider()
    private static let cursor = CursorUsageProvider()

    private func provider(for id: ProviderID) -> UsageProvider? {
        if let injectedProviders { return injectedProviders.first { $0.id == id } }
        guard Defaults[.enableLLMUsageFeature], Defaults[id.enabledKey] else { return nil }
        switch id {
        case .claude: return Self.claude
        case .codex: return Self.codex
        case .cursor: return Self.cursor
        }
    }

    // No timer. The visible usage page calls this on entry or a provider switch.
    // Keep the snapshot across island remounts, including on other displays.
    func refreshOnOpen(_ id: ProviderID) {
        guard !inFlight.contains(id) else { return }
        let now = clock()
        if let deadline = nextAllowed[id], now < deadline { return }
        guard let provider = provider(for: id) else { return }
        nextAllowed[id] = now.advanced(by: Self.minRefreshInterval)
        inFlight.insert(id)
        // Keep a previous snapshot visible while updating.
        switch results[id] {
        case .success?: break
        default: results[id] = .loading
        }
        Task {
            defer { inFlight.remove(id) }
            do {
                let snapshot = try await provider.fetchSnapshot(now: Date())
                results[id] = .success(snapshot)
            } catch {
                results[id] = .failure(error.localizedDescription)
            }
        }
    }
}
