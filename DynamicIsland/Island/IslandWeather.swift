// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
import Foundation
import SwiftUI
import AppKit
@preconcurrency import MapKit
@preconcurrency import CoreLocation
#if ISLAND_WEATHERKIT
import Security
import WeatherKit
#endif

private struct IslandCity: Identifiable, Codable {
    let id: Int
    let name: String
    let latitude, longitude: Double
    let admin1, admin2, country, timezone: String?
    var population: Int?

    var region: String {
        var parts: [String] = []
        for part in [admin2, admin1, country].compactMap({ $0 }) where !parts.contains(part) && part != name {
            parts.append(part)
        }
        return parts.joined(separator: " · ")
    }
}

private extension IslandCity {
    // GeoNames uses positive IDs. Native places get a stable, separate coordinate namespace.
    static func native(_ place: CLPlacemark, name: String? = nil, zone: TimeZone? = nil) -> Self? {
        guard let coordinate = place.location?.coordinate, CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        let parts = [name, place.name, place.subLocality, place.locality, place.subAdministrativeArea, place.administrativeArea]
        guard let title = parts.compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
        let latitude = coordinate.latitude, longitude = coordinate.longitude
        let y = Int(((latitude + 90) * 100_000).rounded())
        let x = Int(((longitude + 180) * 100_000).rounded())
        let parent = [place.locality, place.subAdministrativeArea, place.subLocality]
            .compactMap { $0 }.first { $0 != title && $0 != place.administrativeArea }
        return .init(id: -1 - y * 36_000_001 - x, name: title, latitude: latitude, longitude: longitude,
                     admin1: place.administrativeArea, admin2: parent, country: place.country,
                     timezone: (zone ?? place.timeZone)?.identifier)
    }

    func matches(_ other: Self) -> Bool {
        if id == other.id { return true }
        // Keep distinct GeoNames IDs and namesakes. Apple and GeoNames can use slightly
        // different city centres, or include the city suffix in just one source.
        guard id < 0 || other.id < 0, abs(latitude - other.latitude) < 0.2,
              abs(longitude - other.longitude) < 0.3 else { return false }
        func normalized(_ text: String) -> String {
            let simplified = text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
            let suffixes = ["市", "县", "区", "省"]
            return simplified.count > 2 && suffixes.contains(String(simplified.suffix(1)))
                ? String(simplified.dropLast()).lowercased() : simplified.lowercased()
        }
        guard normalized(name) == normalized(other.name) else { return false }
        let distance = CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
        if distance < 1_500 { return true }
        guard distance < 18_000 else { return false }
        if let lhs = admin1, let rhs = other.admin1, normalized(lhs) != normalized(rhs) { return false }
        if let lhs = admin2, let rhs = other.admin2, normalized(lhs) != normalized(rhs) { return false }
        return true
    }
}

@MainActor
private enum IslandPlaceSearch {
    @available(macOS 15, *)
    static var filter: MKAddressFilter {
        .init(including: [.administrativeArea, .subAdministrativeArea, .locality, .subLocality])
    }

    static func search(_ query: String) async throws -> [IslandCity] {
        async let maps = mapResults(query)
        async let geocoding = geocoded(query)
        let (mapped, coded) = await (maps, geocoding)
        try Task.checkCancellation()
        let local = IslandWeatherPlaces.unique((mapped ?? []) + (coded ?? []))
        if !local.isEmpty { return local }
        // Only submit a full search to Open-Meteo when the native services found nothing.
        guard query.count >= 2 else { return [] }
        let global = try await IslandWeatherAPI.search(query)
        if global.isEmpty && mapped == nil && coded == nil { throw URLError(.cannotConnectToHost) }
        return global
    }

    static func resolve(_ completion: MKLocalSearchCompletion) async throws -> [IslandCity] {
        let hits = await mapResults(completion.title, completion: completion) ?? []
        try Task.checkCancellation()
        if !hits.isEmpty { return hits }
        let address = [completion.title, completion.subtitle].filter { !$0.isEmpty }.joined(separator: ", ")
        let places = await geocoded(address) ?? []
        try Task.checkCancellation()
        if !places.isEmpty { return places }
        return try await IslandWeatherAPI.search(completion.title)
    }

    private static func mapResults(_ query: String, completion: MKLocalSearchCompletion? = nil) async -> [IslandCity]? {
        let request = completion.map { MKLocalSearch.Request(completion: $0) } ?? MKLocalSearch.Request()
        if completion == nil { request.naturalLanguageQuery = query }
        request.resultTypes = .address
        if #available(macOS 15, *) { request.addressFilter = filter }
        let service = MKLocalSearch(request: request)
        do {
            let response = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await service.start()
            } onCancel: { Task { @MainActor in service.cancel() } }
            return response.mapItems.compactMap { .native($0.placemark, name: $0.name, zone: $0.timeZone) }
        } catch let error as MKError where error.code == .placemarkNotFound { return [] }
        catch { return nil }
    }

    private static func geocoded(_ query: String) async -> [IslandCity]? {
        let coder = CLGeocoder()
        do {
            let result = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await coder.geocodeAddressString(query, in: nil, preferredLocale: Locale(identifier: "zh-Hans"))
            } onCancel: { Task { @MainActor in coder.cancelGeocode() } }
            return result.compactMap { .native($0) }
        } catch let error as CLError where error.code == .geocodeFoundNoResult { return [] }
        catch { return nil }
    }
}

// Only the Add Place screen owns a completer. A new instance per settled query lets us
// ignore out-of-order callbacks, including results arriving after leaving search.
@MainActor
private final class IslandPlaceSuggestions: NSObject, ObservableObject, @preconcurrency MKLocalSearchCompleterDelegate {
    @Published private(set) var rows = [MKLocalSearchCompletion]()
    private var client: MKLocalSearchCompleter?
    private var pending: Task<Void, Never>?

    func clear() {
        pending?.cancel()
        pending = nil
        client?.delegate = nil
        client?.cancel()
        client = nil
        rows = []
    }

    func update(_ query: String) {
        clear()
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.count >= 2 else { return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(380)) } catch { return }
            guard let self else { return }
            let request = MKLocalSearchCompleter()
            request.resultTypes = .address
            if #available(macOS 15, *) { request.addressFilter = IslandPlaceSearch.filter }
            request.delegate = self
            self.client = request
            request.queryFragment = input
        }
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        guard completer === client else { return }
        var seen = Set<String>()
        rows = Array(completer.results.filter { seen.insert($0.title + "\n" + $0.subtitle).inserted }.prefix(12))
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        guard completer === client else { return }
        // Return/Search always remains available even if completion is offline.
        rows = []
    }
}

private struct IslandForecast {
    struct Entry {
        let time: String
        let icon, condition: String
        let temperature: Double
        var low: Double?
    }

    let current: Entry
    let night: Bool
    let feelsLike: Double
    let humidity: Int
    let hours, days: [Entry]
    let provider: String
    let attribution: URL
    var logo: URL?
}

private struct IslandOpenMeteo: Decodable {
    struct Now: Decodable {
        let time: String
        let temperature_2m, apparent_temperature: Double
        let relative_humidity_2m, is_day, weather_code: Int
    }
    struct Hours: Decodable {
        let time: [String]
        let weather_code, is_day: [Int]
        let temperature_2m: [Double]
    }
    struct Days: Decodable {
        let time: [String]
        let weather_code: [Int]
        let temperature_2m_max, temperature_2m_min: [Double]
    }
    let current: Now
    let hourly: Hours
    let daily: Days

    func forecast() throws -> IslandForecast {
        let h = hourly, d = daily, now = current
        let hourCount = min(h.time.count, h.weather_code.count, h.is_day.count, h.temperature_2m.count)
        let dayCount = min(d.time.count, d.weather_code.count, d.temperature_2m_max.count, d.temperature_2m_min.count, 5)
        // Compare city-local ISO timestamps, including the date when the next hours cross midnight.
        let upcoming = (0..<hourCount).filter { h.time[$0] > now.time }.prefix(6)
        guard upcoming.count == 6, dayCount == 5 else { throw URLError(.cannotParseResponse) }
        let hours = upcoming.map { i -> IslandForecast.Entry in
            let weather = symbol(h.weather_code[i], night: h.is_day[i] == 0)
            return .init(time: String(h.time[i].suffix(5).prefix(2)) + "时", icon: weather.icon,
                         condition: weather.title, temperature: h.temperature_2m[i])
        }
        let days = (0..<dayCount).map { i -> IslandForecast.Entry in
            let weather = symbol(d.weather_code[i])
            let label = i == 0 ? "今天" : i == 1 ? "明天" : String(d.time[i].suffix(5)).replacingOccurrences(of: "-", with: "/")
            return .init(time: label, icon: weather.icon, condition: weather.title,
                         temperature: d.temperature_2m_max[i], low: d.temperature_2m_min[i])
        }
        let condition = symbol(now.weather_code, night: now.is_day == 0)
        return IslandForecast(
            current: .init(time: String(now.time.suffix(5)), icon: condition.icon,
                           condition: condition.title, temperature: now.temperature_2m),
            night: now.is_day == 0, feelsLike: now.apparent_temperature, humidity: now.relative_humidity_2m,
            hours: hours, days: days, provider: "Open-Meteo", attribution: URL(string: "https://open-meteo.com/")!
        )
    }

    private func symbol(_ code: Int, night: Bool = false) -> (icon: String, title: String) {
        switch code {
        case 0: return (night ? "moon.stars.fill" : "sun.max.fill", "晴")
        case 1, 2: return (night ? "cloud.moon.fill" : "cloud.sun.fill", "多云")
        case 3: return ("cloud.fill", "阴")
        case 45, 48: return ("cloud.fog.fill", "雾")
        case 51...55: return ("cloud.drizzle.fill", "毛毛雨")
        case 56, 57, 66, 67: return ("cloud.sleet.fill", "冻雨")
        case 61, 63: return ("cloud.rain.fill", code == 61 ? "小雨" : "中雨")
        case 65, 82: return ("cloud.heavyrain.fill", "大雨")
        case 71...77: return ("cloud.snow.fill", "雪")
        case 80, 81: return ("cloud.rain.fill", "阵雨")
        case 85, 86: return ("cloud.snow.fill", "阵雪")
        case 95: return ("cloud.bolt.rain.fill", "雷雨")
        case 96, 99: return ("cloud.hail.fill", "冰雹")
        default: return ("cloud.fill", "未知")
        }
    }
}

private enum IslandWeatherAPI {
    private struct Places: Decodable { let results: [IslandCity]? }
    private static let session = URLSession(configuration: .ephemeral)

    private static func fetch<T: Decodable>(_ base: String, _ query: [(String, String)]) async throws -> T {
        guard var parts = URLComponents(string: base) else { throw URLError(.badURL) }
        parts.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = parts.url else { throw URLError(.badURL) }
        let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 15))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func search(_ text: String) async throws -> [IslandCity] {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let traditional = input.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? input
        var names = [input]
        if traditional != input { names.append(traditional) }
        if input.count > 2, ["市", "县", "区"].contains(String(input.suffix(1))) {
            names.append(String(traditional.dropLast()))
        } else if input.count == 2, traditional != input {
            names.append(traditional + "市")
        }
        var results = [IslandCity]()
        for name in names {
            try Task.checkCancellation()
            if results.contains(where: { ($0.population ?? 0) >= 1_000_000 }) { break }
            do {
                let places: Places = try await fetch("https://geocoding-api.open-meteo.com/v1/search", [
                    ("name", name), ("count", "12"), ("language", "zh"), ("format", "json")
                ])
                results += places.results ?? []
            } catch {
                try Task.checkCancellation()
                if results.isEmpty { throw error }
                break
            }
        }
        // Some international cities are indexed only under traditional Chinese.
        // Rank matches together so e.g. New York City precedes smaller namesakes.
        return IslandWeatherPlaces.unique(results.sorted { ($0.population ?? 0) > ($1.population ?? 0) }).map { city in
            func simplified(_ text: String) -> String {
                text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
            }
            return IslandCity(id: city.id, name: simplified(city.name), latitude: city.latitude, longitude: city.longitude,
                              admin1: city.admin1.map(simplified), admin2: city.admin2.map(simplified),
                              country: city.country.map(simplified), timezone: city.timezone)
        }
    }

    static func forecast(_ city: IslandCity) async throws -> IslandForecast {
        #if ISLAND_WEATHERKIT
        if signedForWeatherKit, let zone = city.timezone.flatMap(TimeZone.init(identifier:)) {
            do { return try await appleWeather(city, zone: zone) }
            catch { try Task.checkCancellation() }
        }
        #endif
        let data: IslandOpenMeteo = try await fetch("https://api.open-meteo.com/v1/forecast", [
            ("latitude", String(city.latitude)), ("longitude", String(city.longitude)),
            ("current", "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code"),
            ("hourly", "temperature_2m,weather_code,is_day"),
            ("daily", "weather_code,temperature_2m_max,temperature_2m_min"),
            ("timezone", "auto"), ("forecast_days", "5")
        ])
        return try data.forecast()
    }

    #if ISLAND_WEATHERKIT
    // A local ad-hoc build must not submit a WeatherKit request, even if the flag was set.
    static let signedForWeatherKit: Bool = {
        var code: SecCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: 0)
        guard let task = SecTaskCreateFromSelf(nil),
              SecTaskCopyValueForEntitlement(task, "com.apple.developer.weatherkit" as CFString, nil) as? Bool == true,
              SecCodeCopySelf(flags, &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple generic" as CFString, flags, &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }()

    private static func appleWeather(_ city: IslandCity, zone: TimeZone) async throws -> IslandForecast {
        let location = CLLocation(latitude: city.latitude, longitude: city.longitude)
        let service = WeatherService.shared
        let (now, hourly, daily) = try await service.weather(for: location, including: .current, .hourly, .daily)
        let source = try await service.attribution
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let startOfDay = calendar.startOfDay(for: now.date)
        let hours = hourly.filter { $0.date > now.date }.prefix(6).map { h in
            IslandForecast.Entry(time: String(format: "%02d时", calendar.component(.hour, from: h.date)),
                                 icon: h.symbolName, condition: h.condition.description,
                                 temperature: h.temperature.converted(to: .celsius).value)
        }
        let days = daily.filter { $0.date >= startOfDay }.prefix(5).enumerated().map { i, day in
            let date = String(format: "%02d/%02d", calendar.component(.month, from: day.date), calendar.component(.day, from: day.date))
            return IslandForecast.Entry(time: i == 0 ? "今天" : i == 1 ? "明天" : date,
                                        icon: day.symbolName, condition: day.condition.description,
                                        temperature: day.highTemperature.converted(to: .celsius).value,
                                        low: day.lowTemperature.converted(to: .celsius).value)
        }
        guard hours.count == 6, days.count == 5 else { throw URLError(.cannotParseResponse) }
        let localTime = String(format: "%02d:%02d", calendar.component(.hour, from: now.date), calendar.component(.minute, from: now.date))
        return IslandForecast(
            current: .init(time: localTime, icon: now.symbolName, condition: now.condition.description,
                           temperature: now.temperature.converted(to: .celsius).value),
            night: !now.isDaylight, feelsLike: now.apparentTemperature.converted(to: .celsius).value,
            humidity: Int((now.humidity * 100).rounded()), hours: hours, days: days,
            provider: source.serviceName, attribution: source.legalPageURL, logo: source.combinedMarkLightURL
        )
    }
    #endif
}

// Keep the list and selection in one preference so they can never get out of sync.
private struct IslandWeatherPlaces: Codable {
    static let key = "local.island.weather.places"
    static let legacyKey = "local.island.weather.city"
    private(set) var favorites: [IslandCity] = []
    private(set) var selectedID: Int?

    var current: IslandCity? { favorites.first { $0.id == selectedID } }

    static func unique(_ cities: [IslandCity]) -> [IslandCity] {
        var unique = [IslandCity]()
        for city in cities where !unique.contains(where: { $0.matches(city) }) { unique.append(city) }
        return unique
    }

    static func load(read: (String) -> Data?, save: (Data) -> Void) -> Self {
        let decoder = JSONDecoder()
        if let stored = read(key) {
            // An empty list is intentional. Never bring a deleted legacy city back.
            guard var places = try? decoder.decode(Self.self, from: stored) else { return Self() }
            places.favorites = unique(places.favorites)
            if places.current == nil { places.selectedID = places.favorites.first?.id }
            return places
        }
        var places = Self()
        if let legacy = read(legacyKey), let city = try? decoder.decode(IslandCity.self, from: legacy) {
            places.select(city)
            if let bytes = try? JSONEncoder().encode(places) { save(bytes) }
        }
        return places
    }

    mutating func select(_ city: IslandCity) {
        if let existing = favorites.first(where: { $0.id != city.id && $0.matches(city) }) {
            selectedID = existing.id
            return
        }
        if let index = favorites.firstIndex(where: { $0.id == city.id }) {
            favorites[index] = city
        } else {
            favorites.append(city)
        }
        selectedID = city.id
    }

    mutating func removeCurrent() {
        guard let index = favorites.firstIndex(where: { $0.id == selectedID }) else { return }
        favorites.remove(at: index)
        selectedID = favorites.isEmpty ? nil : favorites[min(index, favorites.count - 1)].id
    }
}

@MainActor
private final class IslandWeatherModel: ObservableObject {
    static let shared = IslandWeatherModel()
    @Published private(set) var places: IslandWeatherPlaces
    var city: IslandCity? { places.current }
    @Published private(set) var data: IslandForecast?
    @Published private(set) var results = [IslandCity]()
    @Published private(set) var error: String?
    @Published private(set) var busy = false
    @Published var daily = false
    @Published private(set) var editing = false
    @Published private(set) var query = ""
    @Published private(set) var removal: IslandCity?
    private var request: Task<Void, Never>?
    private var cache = [Int: (forecast: IslandForecast, updated: Date)]()
    private let save: (Data) -> Void
    private let lookup: (String) async throws -> [IslandCity]
    private let fetch: (IslandCity) async throws -> IslandForecast

    init(read: (String) -> Data? = { UserDefaults.standard.data(forKey: $0) },
         save: @escaping (Data) -> Void = { UserDefaults.standard.set($0, forKey: IslandWeatherPlaces.key) },
         lookup: @escaping (String) async throws -> [IslandCity] = { try await IslandPlaceSearch.search($0) },
         fetch: @escaping (IslandCity) async throws -> IslandForecast = IslandWeatherAPI.forecast) {
        self.save = save
        self.lookup = lookup
        self.fetch = fetch
        places = .load(read: read, save: save)
    }

    private func cancel() {
        request?.cancel()
        request = nil
        busy = false
        error = nil
    }

    func leave() {
        cancel()
        removal = nil
        // Keep a draft in memory, but show search again only after an explicit Add.
        editing = false
    }

    func beginAdding() {
        cancel()
        editing = true
    }

    func closeSearch() {
        cancel()
        editing = false
        query = ""
        results = []
        refresh()
    }

    func setQuery(_ text: String) {
        guard editing, text != query else { return }
        cancel()
        query = text
        results = []
    }

    func search(completion: MKLocalSearchCompletion? = nil) {
        guard editing, !busy else { return }
        cancel()
        results = []
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { error = "请输入地点"; return }
        busy = true
        request = Task {
            do {
                try Task.checkCancellation()
                let cities: [IslandCity]
                if let completion {
                    cities = try await IslandPlaceSearch.resolve(completion)
                } else {
                    cities = try await lookup(input)
                }
                guard !Task.isCancelled else { return }
                let matching = cities.map { city in places.favorites.first { $0.matches(city) } ?? city }
                results = IslandWeatherPlaces.unique(matching)
                if cities.isEmpty { error = "未找到地点，试试完整省市区县、拼音或英文名" }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "地点搜索失败，请检查网络"
            }
            busy = false
        }
    }

    func choose(_ selection: IslandCity) {
        if !editing, city?.id == selection.id { return }
        cancel()
        places.select(selection)
        applySelection()
    }

    func requestRemoval() { removal = city }
    func keepCity() { removal = nil }

    func confirmRemoval() {
        guard let removal, city?.id == removal.id else { return }
        cancel()
        cache[removal.id] = nil
        places.removeCurrent()
        applySelection()
    }

    private func applySelection() {
        removal = nil
        if let bytes = try? JSONEncoder().encode(places) { save(bytes) }
        data = city.flatMap { cache[$0.id]?.forecast }
        if editing { closeSearch() } else { refresh() }
    }

    func refresh(force: Bool = false) {
        guard let city, !editing, !busy else { return }
        if !force, let previous = cache[city.id], Date().timeIntervalSince(previous.updated) < 900 { return }
        error = nil
        busy = true
        request = Task {
            do {
                try Task.checkCancellation()
                let forecast = try await fetch(city)
                guard !Task.isCancelled, self.city?.id == city.id else { return }
                cache[city.id] = (forecast, Date())
                data = forecast
            } catch {
                guard !Task.isCancelled, self.city?.id == city.id else { return }
                self.error = data == nil ? "天气更新失败" : "更新失败 · 上次 " + (data?.current.time ?? "")
            }
            busy = false
        }
    }
}

@MainActor
struct IslandWeather: View {
    @ObservedObject private var model = IslandWeatherModel.shared
    @StateObject private var suggestions = IslandPlaceSuggestions()
    @FocusState private var focused: Bool
    @State private var launchError = false
    private let muted = Color.white.opacity(0.80)

    var body: some View {
        VStack(spacing: 0) {
            if let city = model.removal {
                confirmRemoval(city)
            } else if model.editing {
                search
            } else if let city = model.city, let forecast = model.data {
                card(city, forecast: forecast)
            } else if let city = model.city {
                VStack(spacing: 13) {
                    cityButton(city)
                    if model.busy {
                        ProgressView("正在获取天气…").controlSize(.small)
                    } else {
                        HStack { Text("天气更新失败，请检查网络"); refresh }
                    }
                    launch
                }
            } else {
                emptyLocations
            }
        }
        .font(.system(size: 12))
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .tint(.white)
        .lineLimit(1)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { sky(model.editing ? nil : model.data) }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onAppear { model.refresh() }
        .onDisappear { model.leave() }
    }

    private func sky(_ data: IslandForecast?) -> some View {
        let icon = data?.current.icon ?? "moon"
        let cloudy = ["rain", "bolt", "fog", "snow", "sleet", "drizzle", "hail"].contains(where: icon.contains)
            || icon == "cloud.fill"
        let night = data?.night ?? true
        let colors: [Color]
        switch (night, cloudy) {
        case (true, false): colors = [Color(red: 0.035, green: 0.07, blue: 0.19), Color(red: 0.15, green: 0.28, blue: 0.50)]
        case (true, true): colors = [Color(red: 0.075, green: 0.11, blue: 0.19), Color(red: 0.26, green: 0.32, blue: 0.43)]
        case (false, false): colors = [Color(red: 0.04, green: 0.30, blue: 0.59), Color(red: 0.22, green: 0.53, blue: 0.79)]
        case (false, true): colors = [Color(red: 0.16, green: 0.26, blue: 0.37), Color(red: 0.39, green: 0.52, blue: 0.64)]
        }
        return ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(night ? 0.08 : 0.20), .clear],
                           center: UnitPoint(x: 0.19, y: 0.75), startRadius: 2, endRadius: 172)
            if night && !cloudy {
                Canvas { context, size in
                    for i in 1...52 {
                        let center = CGPoint(x: CGFloat((73 * i) % 113) / 113 * size.width,
                                             y: CGFloat((i * i + 29 * i) % 97) / 97 * size.height)
                        let radius: CGFloat = i % 7 == 0 ? 0.95 : 0.55
                        let star = CGRect(x: center.x, y: center.y, width: radius * 2, height: radius * 2)
                        context.fill(Path(ellipseIn: star), with: .color(.white.opacity(i % 3 == 0 ? 0.42 : 0.21)))
                    }
                }
            }
        }.allowsHitTesting(false)
    }

    private func card(_ city: IslandCity, forecast: IslandForecast) -> some View {
        let now = forecast.current
        let today = forecast.days[0]
        let entries = model.daily ? forecast.days : forecast.hours
        return VStack(spacing: 6) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    cityButton(city)
                    HStack(spacing: 7) {
                        Text(degrees(now.temperature)).font(.system(size: 46, weight: .light)).minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 1) {
                            Image(systemName: now.icon).symbolRenderingMode(.multicolor).font(.system(size: 25))
                            Text(now.condition).fontWeight(.medium).minimumScaleFactor(0.75)
                        }
                    }.frame(maxHeight: .infinity)
                    HStack(spacing: 10) {
                        Text("最高 " + degrees(today.temperature))
                        if let low = today.low { Text("最低 " + degrees(low)) }
                    }.font(.system(size: 12, weight: .medium)).minimumScaleFactor(0.8)
                }
                .frame(width: 161, alignment: .leading)
                Rectangle().fill(.white.opacity(0.18)).frame(width: 1).padding(.vertical, 2)
                VStack(spacing: 5) {
                    HStack(spacing: 8) {
                        HStack(spacing: 1) {
                            modeButton("逐时", daily: false)
                            modeButton("五日", daily: true)
                        }.padding(2).background(.black.opacity(0.18), in: Capsule())
                        Spacer()
                        Text(model.error ?? ("当地时间 " + now.time)).foregroundStyle(muted).monospacedDigit()
                        refresh
                    }
                    HStack(spacing: 0) {
                        ForEach(entries.indices, id: \.self) { i in
                            let entry = entries[i]
                            VStack(spacing: 3) {
                                Text(entry.time).font(.system(size: 11, weight: .medium)).foregroundStyle(muted)
                                Image(systemName: entry.icon).symbolRenderingMode(.multicolor)
                                    .font(.system(size: 18)).frame(height: 22).help(entry.condition)
                                HStack(spacing: 4) {
                                    Text(degrees(entry.temperature)).fontWeight(.semibold)
                                    if let low = entry.low { Text(degrees(low)).foregroundStyle(muted) }
                                }.font(.system(size: model.daily ? 13 : 15)).minimumScaleFactor(0.75)
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .combine)
                            .accessibilityHint(entry.condition)
                        }
                    }.frame(maxHeight: .infinity)
                }
            }
            Rectangle().fill(.white.opacity(0.16)).frame(height: 1)
            HStack(spacing: 12) {
                Text("体感 " + degrees(forecast.feelsLike))
                Text("湿度 \(forecast.humidity)%")
                Spacer()
                Link(destination: forecast.attribution) {
                    if let logo = forecast.logo {
                        HStack(spacing: 4) {
                            AsyncImage(url: logo) { image in
                                image.resizable().scaledToFit()
                            } placeholder: { Text(forecast.provider) }
                            .frame(height: 14)
                            Text("数据来源 ↗")
                        }
                    } else {
                        Text("天气数据来自 " + forecast.provider + " ↗")
                    }
                }
                launch
            }.font(.system(size: 11)).foregroundStyle(muted).frame(height: 18)
        }
    }

    private var emptyLocations: some View {
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "cloud.sun.fill").symbolRenderingMode(.multicolor).font(.system(size: 26))
                Text("添加常用地点，查看逐时与五日预报").font(.system(size: 14, weight: .medium))
            }
            Button { model.beginAdding() } label: {
                Label("添加地点", systemImage: "plus")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 15).frame(height: 29)
                    .background(.white.opacity(0.17), in: Capsule())
            }
            launch.foregroundStyle(muted).font(.system(size: 11))
        }
    }

    private func cityButton(_ city: IslandCity) -> some View {
        Menu {
            Section("常用地点") {
                ForEach(model.places.favorites) { place in
                    Button { model.choose(place) } label: {
                        let title = place.region.isEmpty ? place.name : place.name + " · " + place.region
                        if place.id == city.id {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            }
            Divider()
            Button { model.beginAdding() } label: { Label("添加地点", systemImage: "plus") }
            Button(role: .destructive) { model.requestRemoval() } label: {
                Label("移除「" + city.name + "」…", systemImage: "trash")
            }
        } label: {
            HStack(spacing: 5) {
                Text(city.name).font(.system(size: 18, weight: .semibold)).minimumScaleFactor(0.75)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(muted)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(maxWidth: 161, alignment: .leading)
        .help("切换或管理常用地点 · " + city.region)
    }

    private func confirmRemoval(_ city: IslandCity) -> some View {
        VStack(spacing: 9) {
            Text("从常用地点移除「" + city.name + "」？").font(.system(size: 15, weight: .medium))
            Text(city.region).foregroundStyle(muted)
            HStack(spacing: 12) {
                Button { model.keepCity() } label: {
                    Text("取消").frame(width: 68, height: 28).background(.white.opacity(0.14), in: Capsule())
                }
                Button(role: .destructive) { model.confirmRemoval() } label: {
                    Text("移除").frame(width: 68, height: 28).background(.red.opacity(0.75), in: Capsule())
                }
            }
        }
    }

    private func modeButton(_ title: String, daily: Bool) -> some View {
        Button { model.daily = daily } label: {
            Text(title).font(.system(size: 11, weight: .medium))
                .frame(width: 42, height: 20)
                .background(.white.opacity(model.daily == daily ? 0.23 : 0), in: Capsule())
                .contentShape(Capsule())
        }.accessibilityAddTraits(model.daily == daily ? .isSelected : [])
    }

    @ViewBuilder private var refresh: some View {
        if model.busy {
            ProgressView().controlSize(.small)
        } else {
            Button { model.refresh(force: true) } label: {
                if model.error != nil {
                    Text("重试")
                } else {
                    Image(systemName: "arrow.clockwise").frame(width: 20, height: 20).contentShape(Rectangle())
                }
            }.help("刷新天气")
        }
    }

    private var launch: some View {
        Button {
            launchError = !NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Weather.app"))
        } label: {
            HStack(spacing: 4) {
                Text(launchError ? "无法打开，点按重试" : "打开系统天气")
                Image(systemName: "arrow.up.forward.app")
            }.foregroundStyle(.white).fontWeight(.medium)
        }
    }

    private func submit(_ completion: MKLocalSearchCompletion? = nil) {
        suggestions.clear()
        model.search(completion: completion)
    }

    private var search: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                TextField("城市、区县或地名，如杭州西湖、London", text: Binding(get: { model.query }, set: {
                    model.setQuery($0)
                    suggestions.update($0)
                }))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($focused)
                .onSubmit { submit() }
                if model.busy { ProgressView().controlSize(.small) }
                Button("搜索") { submit() }.disabled(model.busy)
                Button("取消") { model.closeSearch() }.foregroundStyle(muted)
            }
            .padding(.horizontal, 12).frame(height: 32)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            if !model.results.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(model.results) { city in
                            Button { model.choose(city) } label: {
                                HStack {
                                    Text(city.name).fontWeight(.medium)
                                    Text(city.region).foregroundStyle(muted).truncationMode(.middle)
                                    Spacer()
                                    if model.places.favorites.contains(where: { $0.id == city.id }) {
                                        Text(city.id == model.city?.id ? "当前地点" : "已添加 · 切换").foregroundStyle(muted)
                                    } else {
                                        Image(systemName: "plus.circle")
                                    }
                                }
                                .padding(.horizontal, 10).frame(height: 26).contentShape(Rectangle())
                            }
                        }
                    }
                }
            } else if !suggestions.rows.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(suggestions.rows, id: \.self) { suggestion in
                            Button { submit(suggestion) } label: {
                                HStack {
                                    Image(systemName: "mappin.and.ellipse")
                                    Text(suggestion.title).fontWeight(.medium)
                                    Text(suggestion.subtitle).foregroundStyle(muted).truncationMode(.middle)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                }
                                .padding(.horizontal, 10).frame(height: 26).contentShape(Rectangle())
                            }
                        }
                    }
                }
            } else {
                HStack(spacing: 10) {
                    if let error = model.error {
                        Text(error)
                        Button("重试") { submit() }
                    } else if model.busy {
                        Text("正在查找地点…")
                    } else {
                        Image(systemName: "cloud.sun.fill").symbolRenderingMode(.multicolor).font(.system(size: 22))
                        Text("选择建议或按回车搜索，再点选地点添加").font(.system(size: 13, weight: .medium))
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Text("Apple 地图搜索 · 无匹配时用 Open-Meteo · 不读取设备定位")
                Spacer(minLength: 4)
                launch
            }.foregroundStyle(muted).font(.system(size: 11)).minimumScaleFactor(0.75)
        }
        .onAppear { focused = true }
        .onDisappear { suggestions.clear() }
    }

    private func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°" }
}
