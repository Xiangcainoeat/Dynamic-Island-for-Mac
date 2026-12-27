// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
import SwiftUI
import EventKit
import Defaults

/// A full month always occupies six weeks. The user's first weekday and time zone
/// decide where the grid starts, including a month that spans a DST change.
struct IslandMonth {
    let days: [Date]
    let weekdays: [String]
    let start: Date

    init(date: Date, calendar: Calendar) {
        let first = calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        start = first
        let shift = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        days = (0..<42).compactMap { calendar.date(byAdding: .day, value: $0 - shift, to: first) }
        let labels = ["日", "一", "二", "三", "四", "五", "六"]
        weekdays = (0..<7).map { labels[($0 + calendar.firstWeekday - 1) % 7] }
    }
}

@MainActor private final class IslandCalendarSelection: ObservableObject {
    static let shared = IslandCalendarSelection()
    @Published var day = Date()
    private var lastToday = Date()

    func refreshToday() {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDate(day, inSameDayAs: lastToday), !calendar.isDateInToday(lastToday) { day = .now }
        lastToday = .now
    }
}

struct IslandCalendar: View {
    @ObservedObject private var selection = IslandCalendarSelection.shared
    @ObservedObject private var manager = CalendarManager.shared
    private var authorization: EKAuthorizationStatus { manager.calendarAuthorizationStatus }
    @State private var entries: [EventModel] = []
    @State private var loaded: Date?
    @State private var refresh = 0
    @Default(.hideAllDayEvents) private var hideAllDay
    @Default(.calendarSelectionState) private var calendars
    private let calendar = Calendar.autoupdatingCurrent
    private let accent = Color(red: 0.52, green: 0.96, blue: 0.85)
    private var date: Date { selection.day }

    private struct Request: Equatable {
        let day: Date
        let refresh: Int
        let revision: UInt
        let calendars: CalendarSelectionState
    }

    var body: some View {
        let request = Request(day: date, refresh: refresh, revision: manager.calendarRevision, calendars: calendars)
        let month = IslandMonth(date: date, calendar: calendar)
        HStack(spacing: 10) {
            monthGrid(month)
            agenda
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .onAppear {
            selection.refreshToday()
            manager.checkForAccessChanges()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in selection.refreshToday() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            manager.checkForAccessChanges()
            refresh &+= 1
        }
        .task(id: authorization) {
            // A floating panel does not always reactivate when System Settings closes.
            while !manager.hasCalendarAccess && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                manager.checkForAccessChanges()
            }
        }
        .task(id: request) { await load(request) }
    }

    private func monthGrid(_ month: IslandMonth) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 7) {
                Text(date.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).year().month(.wide)))
                    .font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 1)
                Button { shift(-1) } label: { arrow("chevron.left") }.accessibilityLabel("上个月")
                Button("今天") { selection.day = .now }
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
                Button { shift(1) } label: { arrow("chevron.right") }.accessibilityLabel("下个月")
            }.frame(height: 23).padding(.horizontal, 6)
            HStack(spacing: 0) {
                ForEach(month.weekdays, id: \.self) { weekday in
                    Text(weekday).font(.system(size: 10, weight: .medium))
                        .frame(maxWidth: .infinity).foregroundStyle(.white.opacity(0.65))
                }
            }.frame(height: 14)
            GeometryReader { geo in
                let width = geo.size.width / 7
                let height = geo.size.height / 6
                ForEach(Array(month.days.enumerated()), id: \.element) { index, day in
                    let selected = calendar.isDate(date, inSameDayAs: day)
                    let current = calendar.isDate(date, equalTo: day, toGranularity: .month)
                    Button { selection.day = day } label: {
                        Text(String(calendar.component(.day, from: day)))
                            .font(.system(size: 11.5, weight: selected ? .bold : .medium, design: .rounded))
                            .foregroundStyle(selected ? .black : calendar.isDateInToday(day) ? accent : .white.opacity(current ? 0.96 : 0.36))
                            .frame(width: min(27, width), height: height)
                            .background(selected ? accent : .clear, in: Capsule())
                            .frame(width: width, height: height).contentShape(Rectangle())
                    }
                    .accessibilityLabel(day.formatted(date: .long, time: .omitted))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .position(x: (CGFloat(index % 7) + 0.5) * width, y: (CGFloat(index / 7) + 0.5) * height)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 15))
    }

    private func arrow(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
            .frame(width: 21, height: 21).background(.white.opacity(0.1), in: Circle())
    }

    private var agenda: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(date.formatted(.dateTime.locale(Locale(identifier:"zh_CN")).month().day().weekday(.wide)))
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                if calendar.isDateInToday(date) {
                    Text("今天").font(.system(size: 11, weight: .medium)).foregroundStyle(accent)
                }
            }.frame(height: 23)
            Divider().overlay(.white.opacity(0.13))
            if authorization != .fullAccess {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock").font(.system(size: 21)).foregroundStyle(accent)
                    Text("连接 Mac 日历，查看当日安排").font(.system(size: 12))
                    Button {
                        if authorization == .notDetermined || authorization == .writeOnly {
                            Task { await manager.checkCalendarAuthorization(requestUpgrade: true) }
                        } else if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Text(manager.requestingCalendarAccess ? "正在连接…" :
                             (authorization == .notDetermined || authorization == .writeOnly ? "连接日历" : "打开日历权限设置"))
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 13).padding(.vertical, 5).background(accent, in: Capsule())
                    }.disabled(manager.requestingCalendarAccess)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if loaded != date {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let visible = entries.filter { !hideAllDay || !$0.isAllDay }
                if visible.isEmpty {
                    Label("当天没有日程", systemImage: "calendar")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(visible.indices, id: \.self) { i in
                                let event = visible[i]
                                HStack(spacing: 7) {
                                    Capsule().fill(Color(nsColor: event.calendar.color)).frame(width: 3, height: 29)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(event.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                        Text(event.isAllDay ? "全天" : event.start.formatted(date: .omitted, time: .shortened) +
                                             " – " + event.end.formatted(date: .omitted, time: .shortened))
                                            .font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.75))
                                    }
                                    Spacer(minLength: 0)
                                }.padding(5).help(event.title)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.46), in: RoundedRectangle(cornerRadius: 15))
    }

    private func shift(_ delta: Int) {
        if let newDate = calendar.date(byAdding: .month, value: delta, to: date) { selection.day = newDate }
    }

    @MainActor private func load(_ request: Request) async {
        guard manager.hasCalendarAccess else {
            entries = []
            loaded = nil
            return
        }
        guard let rows = await manager.agenda(for: request.day, selection: request.calendars, revision: request.revision),
              !Task.isCancelled, manager.hasCalendarAccess, request.revision == manager.calendarRevision,
              request.day == date, request.calendars == calendars, request.refresh == refresh else { return }
        entries = rows
        loaded = request.day
    }
}
