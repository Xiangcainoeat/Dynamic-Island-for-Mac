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

import Defaults
import EventKit
import SwiftUI

// MARK: - CalendarManager

@MainActor
class CalendarManager: ObservableObject {
    static let shared = CalendarManager()

    @Published var currentWeekStartDate: Date
    @Published var events: [EventModel] = []
    @Published var allCalendars: [CalendarModel] = []
    @Published var eventCalendars: [CalendarModel] = []
    @Published var reminderLists: [CalendarModel] = []
    @Published var selectedCalendarIDs: Set<String> = []
    @Published var calendarAuthorizationStatus: EKAuthorizationStatus = .notDetermined
    @Published var reminderAuthorizationStatus: EKAuthorizationStatus = .notDetermined
    @Published var lockScreenEvents: [EventModel] = []

    private var lockScreenPreviewEvents: [EventModel]?

    private var selectedCalendars: [CalendarModel] = []
    @Published private(set) var calendarRevision: UInt = 0
    @Published private(set) var requestingCalendarAccess = false
    private let calendarService: CalendarServiceProviding
    private let authorizationStatus: (EKEntityType) -> EKAuthorizationStatus
    private var lastCalendarGrant: Date = .distantPast
    private var lastEventsFetchDate: Date?
    private let reloadRefreshInterval: TimeInterval = 15
    private var eventStoreChangedObserver: NSObjectProtocol?
    private var pendingEventStoreRefreshTask: Task<Void, Never>?
    private var storeChangePending = false
    private let eventFetchLimiter = EventFetchLimiter()
    private var lastLockScreenEventsFetchDate: Date?
    private let lockScreenRefreshInterval: TimeInterval = 15
    private var lockScreenRefreshTask: Task<Void, Never>?

    var hasCalendarAccess: Bool { isAuthorized(calendarAuthorizationStatus) }
    var hasReminderAccess: Bool { isAuthorized(reminderAuthorizationStatus) }

    init(calendarService: CalendarServiceProviding = CalendarService(),
         authorizationStatus: @escaping (EKEntityType) -> EKAuthorizationStatus = { EKEventStore.authorizationStatus(for: $0) }) {
        self.calendarService = calendarService
        self.authorizationStatus = authorizationStatus
        currentWeekStartDate = CalendarManager.startOfDay(Date())
        calendarAuthorizationStatus = authorizationStatus(.event)
        reminderAuthorizationStatus = authorizationStatus(.reminder)
        setupEventStoreChangedObserver()
        startLockScreenRefreshLoop()
        Task {
            await reloadCalendarAndReminderLists()
        }
    }

    deinit {
        if let observer = eventStoreChangedObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        pendingEventStoreRefreshTask?.cancel()
        lockScreenRefreshTask?.cancel()
    }

    private func setupEventStoreChangedObserver() {
        eventStoreChangedObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleEventStoreChanged() }
        }
    }

    private func handleEventStoreChanged() {
        // EventKit can deliver a burst for one edit, including during a fetch. Coalesce
        // each burst, but never drop the last notification or suppress our own writes.
        storeChangePending = true
        guard pendingEventStoreRefreshTask == nil else { return }
        pendingEventStoreRefreshTask = Task { [weak self] in
            while let self, self.storeChangePending {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { break }
                self.storeChangePending = false
                await self.refreshAfterStoreChange()
            }
            self?.pendingEventStoreRefreshTask = nil
        }
    }

    @discardableResult
    private func syncAccess() -> Bool {
        let eventsStatus = authorizationStatus(.event)
        let remindersStatus = authorizationStatus(.reminder)
        guard eventsStatus != calendarAuthorizationStatus || remindersStatus != reminderAuthorizationStatus else {
            return false
        }
        if eventsStatus != calendarAuthorizationStatus {
            calendarAuthorizationStatus = eventsStatus
            lastCalendarGrant = hasCalendarAccess ? Date() : .distantPast
        }
        reminderAuthorizationStatus = remindersStatus
        if !hasCalendarAccess || !hasReminderAccess {
            // Remove revoked items before the next asynchronous store read.
            events.removeAll { $0.calendar.isReminder ? !hasReminderAccess : !hasCalendarAccess }
            if lockScreenPreviewEvents == nil {
                lockScreenEvents.removeAll { $0.calendar.isReminder ? !hasReminderAccess : !hasCalendarAccess }
            }
        }
        return true
    }

    /// Safe to call from a non-activating island window. Never opens a permission prompt.
    func checkForAccessChanges() {
        if syncAccess() {
            calendarRevision &+= 1
            handleEventStoreChanged()
        }
    }

    private func refreshAfterStoreChange() async {
        syncAccess()
        calendarRevision &+= 1
        let revision = calendarRevision
        await reloadCalendarAndReminderLists()
        guard calendarRevision == revision, hasCalendarAccess || hasReminderAccess else { return }
        await updateEvents(force: true)
        guard calendarRevision == revision else { return }
        await updateLockScreenEvents(force: true)
    }

    func reloadCalendarAndReminderLists() async {
        let revision = calendarRevision
        let loaded = await calendarService.calendars()
        guard revision == calendarRevision, !Task.isCancelled else { return }
        applyCalendars(loaded)
    }

    private func applyCalendars(_ loaded: [CalendarModel]) {
        eventCalendars = loaded.filter { !$0.isReminder }
        reminderLists = loaded.filter { $0.isReminder }
        allCalendars = loaded
        updateSelectedCalendars()
    }

    /// The island can show a different day than the home or lock screen. Use the same
    /// long-lived EventKit store without changing their selected date or cached rows.
    func agenda(for day: Date, selection: CalendarSelectionState, revision: UInt) async -> [EventModel]? {
        guard let span = Calendar.autoupdatingCurrent.dateInterval(of: .day, for: day) else { return [] }
        // Permission completion can precede CalendarAgent publishing the new sources.
        // Retry only for this short transition, never on every ordinary empty day.
        let settling = Date().timeIntervalSince(lastCalendarGrant) < 6
        let delays = settling ? [0, 160, 440, 950, 1500] : [0, 220, 600]
        for delay in delays {
            if delay > 0 {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return nil }
            }
            guard revision == calendarRevision, hasCalendarAccess, !Task.isCancelled else { return nil }
            let sources = await calendarService.calendars()
            guard revision == calendarRevision, hasCalendarAccess, !Task.isCancelled else { return nil }
            let calendars = sources.filter { !$0.isReminder }
            if eventCalendars.isEmpty && !calendars.isEmpty { applyCalendars(sources) }
            let ids: [String]
            switch selection {
            case .all: ids = calendars.map(\.id)
            case .selected(let selected):
                if selected.isEmpty { return [] }
                ids = calendars.map(\.id).filter { selected.contains($0) }
            }
            if ids.isEmpty {
                if !settling && !calendars.isEmpty { return [] }
                continue
            }
            let fetched = await calendarService.events(from: span.start, to: span.end, calendars: ids)
            guard revision == calendarRevision, hasCalendarAccess, !Task.isCancelled else { return nil }
            let rows = fetched.filter {
                !$0.calendar.isReminder && ids.contains($0.calendar.id) &&
                ($0.end > span.start || $0.start == span.start) && $0.start < span.end
            }
            if !rows.isEmpty || !settling { return rows }
        }
        return []
    }

    private func isAuthorized(_ status: EKAuthorizationStatus) -> Bool {
        status == .fullAccess
    }

    func checkCalendarAuthorization(requestUpgrade: Bool = false) async {
        guard !requestingCalendarAccess else { return }
        let status = authorizationStatus(.event)
        if status == .notDetermined || (requestUpgrade && status == .writeOnly) {
            requestingCalendarAccess = true
            defer { requestingCalendarAccess = false }
            let granted = await calendarService.requestAccess(to: .event)
            if granted {
                // The response and the process-wide permission snapshot need not arrive together.
                for delay in [80, 180, 400, 800] where authorizationStatus(.event) != .fullAccess {
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { break }
                }
            }
        }
        await refreshAfterStoreChange()
    }

    func checkReminderAuthorization() async {
        let status = authorizationStatus(.reminder)
        reminderAuthorizationStatus = status

        switch status {
        case .notDetermined:
            let granted = await calendarService.requestAccess(to: .reminder)
            reminderAuthorizationStatus = granted ? .fullAccess : .denied
            if granted {
                await reloadCalendarAndReminderLists()
            }
        case .restricted, .denied:
            NSLog("Reminder access denied or restricted")
        case .authorized, .fullAccess:
            await reloadCalendarAndReminderLists()
        case .writeOnly:
            NSLog("Reminder write only")
        @unknown default:
            NSLog("Unknown reminder authorization status")
        }
    }

    func updateSelectedCalendars() {
        switch Defaults[.calendarSelectionState] {
        case .all:
            selectedCalendarIDs = Set(allCalendars.map { $0.id })
        case .selected(let identifiers):
            selectedCalendarIDs = identifiers
        }

        selectedCalendars = allCalendars.filter { selectedCalendarIDs.contains($0.id) }
    }

    func getCalendarSelected(_ calendar: CalendarModel) -> Bool {
        selectedCalendarIDs.contains(calendar.id)
    }

    func setCalendarSelected(_ calendar: CalendarModel, isSelected: Bool) async {
        var selectionState = Defaults[.calendarSelectionState]

        switch selectionState {
        case .all:
            if !isSelected {
                let identifiers = Set(allCalendars.map { $0.id }).subtracting([calendar.id])
                selectionState = .selected(identifiers)
            }
        case .selected(var identifiers):
            if isSelected {
                identifiers.insert(calendar.id)
            } else {
                identifiers.remove(calendar.id)
            }

            if identifiers.isEmpty || identifiers.count == allCalendars.count {
                selectionState = .all
            } else {
                selectionState = .selected(identifiers)
            }
        }

        Defaults[.calendarSelectionState] = selectionState
        updateSelectedCalendars()
        await updateEvents(force: true)
        await updateLockScreenEvents(force: true)
    }

    static func startOfDay(_ date: Date) -> Date {
        Calendar.current.startOfDay(for: date)
    }

    func updateCurrentDate(_ date: Date) async {
        currentWeekStartDate = Calendar.current.startOfDay(for: date)
        await updateEvents(force: true)
        await updateLockScreenEvents(force: true)
    }

    func updateLockScreenEvents(force: Bool = false) async {
        if let previewEvents = lockScreenPreviewEvents {
            if lockScreenEvents != previewEvents {
                withAnimation(.smooth(duration: 0.25)) {
                    lockScreenEvents = previewEvents
                }
            }
            lastLockScreenEventsFetchDate = Date()
            return
        }

        let now = Date()

        if !force,
           let lastFetch = lastLockScreenEventsFetchDate,
           now.timeIntervalSince(lastFetch) < lockScreenRefreshInterval {
            return
        }

        let lookaheadRaw = Defaults[.lockScreenCalendarEventLookaheadWindow]
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        let isAllTimeLookahead =
            lookaheadRaw == "all_time" ||
            lookaheadRaw == "all time" ||
            lookaheadRaw == "alltime"

        let isRestOfDay =
            lookaheadRaw == "rest_of_day" ||
            lookaheadRaw == "rest of the day" ||
            lookaheadRaw == "restofday"

        func lookaheadMinutes(from raw: String) -> Int? {
            switch raw {
            case "15m", "15 min", "15 mins", "15min", "15mins": return 15
            case "30m", "30 min", "30 mins", "30min", "30mins": return 30
            case "1h", "1 hr", "1 hour", "1hour": return 60
            case "3h", "3 hr", "3 hours", "3hours": return 180
            case "6h", "6 hr", "6 hours", "6hours": return 360
            case "12h", "12 hr", "12 hours", "12hours": return 720
            default: return nil
            }
        }

        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let startDate = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday

        let endDate: Date
        if isAllTimeLookahead {
            endDate = calendar.date(byAdding: .day, value: 365, to: now) ?? now.addingTimeInterval(365 * 24 * 3600)
        } else if isRestOfDay {
            endDate = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? startOfToday.addingTimeInterval(24 * 3600)
        } else if let minutes = lookaheadMinutes(from: lookaheadRaw) {
            endDate = calendar.date(byAdding: .minute, value: minutes, to: now) ?? now.addingTimeInterval(TimeInterval(minutes * 60))
        } else {
            endDate = calendar.date(byAdding: .minute, value: 180, to: now) ?? now.addingTimeInterval(180 * 60)
        }

        let calendarIDs = allCalendars.map { $0.id }
        guard !calendarIDs.isEmpty else {
            lockScreenEvents = []
            lastLockScreenEventsFetchDate = nil
            return
        }
        let service = calendarService

        let revision = calendarRevision
        let fetched = await eventFetchLimiter.run {
            await service.events(from: startDate, to: endDate, calendars: calendarIDs)
        }

        guard revision == calendarRevision, lockScreenPreviewEvents == nil, !Task.isCancelled else { return }
        if lockScreenEvents == fetched {
            lastLockScreenEventsFetchDate = Date()
            return
        }

        withAnimation(.smooth(duration: 0.25)) {
            lockScreenEvents = fetched
        }
        lastLockScreenEventsFetchDate = Date()
    }

    func setLockScreenPreviewEvents(_ events: [EventModel]?) {
        lockScreenPreviewEvents = events
        guard let events else {
            Task { await updateLockScreenEvents(force: true) }
            return
        }
        withAnimation(.smooth(duration: 0.25)) {
            lockScreenEvents = events
        }
        lastLockScreenEventsFetchDate = Date()
    }

    private func startLockScreenRefreshLoop() {
        lockScreenRefreshTask?.cancel()
        lockScreenRefreshTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
                if Task.isCancelled { break }
                guard self.hasCalendarAccess else { continue }
                await self.updateLockScreenEvents(force: false)
            }
        }
    }

    private func updateEvents(force: Bool = false) async {
        let now = Date()
        if !force, let lastFetch = lastEventsFetchDate, now.timeIntervalSince(lastFetch) < reloadRefreshInterval {
            return
        }
        
        Logger.log("CalendarManager: Updating events (force: \(force))", category: .lifecycle)

        let calendarIDs = selectedCalendars.map { $0.id }
        guard !calendarIDs.isEmpty else {
            events = []
            lastEventsFetchDate = nil
            return
        }
        let startDate = currentWeekStartDate
        guard let endDate = Calendar.current.date(byAdding: .day, value: 1, to: currentWeekStartDate) else { return }
        let service = calendarService

        let revision = calendarRevision
        let events = await eventFetchLimiter.run {
            await service.events(
                from: startDate,
                to: endDate,
                calendars: calendarIDs
            )
        }

        guard revision == calendarRevision, startDate == currentWeekStartDate,
              calendarIDs == selectedCalendars.map(\.id), !Task.isCancelled else { return }
        self.events = events
        lastEventsFetchDate = Date()
    }

    func setCalendarsSelected(_ calendars: [CalendarModel], isSelected: Bool) async {
        var selectionState = Defaults[.calendarSelectionState]
        let ids = Set(calendars.map { $0.id })

        switch selectionState {
        case .all:
            if !isSelected {
                let identifiers = Set(allCalendars.map { $0.id }).subtracting(ids)
                selectionState = .selected(identifiers)
            }
        case .selected(var identifiers):
            if isSelected {
                identifiers.formUnion(ids)
            } else {
                identifiers.subtract(ids)
            }

            if identifiers.isEmpty || identifiers.count == allCalendars.count {
                selectionState = .all
            } else {
                selectionState = .selected(identifiers)
            }
        }

        Defaults[.calendarSelectionState] = selectionState
        updateSelectedCalendars()
        await updateEvents(force: true)
        await updateLockScreenEvents(force: true)
    }

    func setReminderCompleted(reminderID: String, completed: Bool) async {
        await calendarService.setReminderCompleted(reminderID: reminderID, completed: completed)
        await updateEvents(force: true)
    }
}

// MARK: - Event Fetch Limiter

private actor EventFetchLimiter {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isRunning = false

    func run<T>(_ operation: @escaping @Sendable () async -> T) async -> T {
        await waitTurn()
        defer { resumeNext() }
        return await operation()
    }

    private func waitTurn() async {
        if !isRunning {
            isRunning = true
            return
        }

        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func resumeNext() {
        if waiters.isEmpty {
            isRunning = false
            return
        }

        let continuation = waiters.removeFirst()
        continuation.resume()
    }
}
