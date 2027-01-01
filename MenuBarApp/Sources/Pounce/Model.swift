import AppKit
import Foundation

// The watcher script (watch.mjs) writes state.json; this app only reads it.

struct EventInfo: Codable, Identifiable, Equatable {
    var id: String
    var url: String?
    var title: String?
    var dates: String?
    var startDate: String?
    var endDate: String?
    var deadline: String?
    var deadlineText: String?
    var status: String
    var format: String?
    var statusSince: String?
}

struct AlertInfo: Codable, Identifiable, Equatable {
    var key: String
    var kind: String?
    var eventId: String?
    var title: String
    var message: String
    var url: String?
    var time: String
    var id: String { key + time }
}

struct DomainInfo: Codable, Equatable {
    var status: String?
    var changed: String?
    var checked: String?
    var fails: Int?
    /// "available" only means deleted: the registry then holds the name until day 14 (see domain.mjs).
    private static let holdDays = 13.0
    var isAvailable: Bool {
        guard status == "available", let deleted = Time.parse(changed) else { return false }
        return Date().timeIntervalSince(deleted) >= Self.holdDays * 86400
    }

    /// Before that, an expired name spends about 30 days in redemption, then 5 in pending delete.
    var summary: String {
        guard let status else { return "Waiting for the first check" }
        let since = Time.parse(changed)
        func opens(_ days: Double) -> String { since.map { "opens around " + Time.format($0.addingTimeInterval((days + Self.holdDays) * 86400), "MMM d") } ?? "not open yet" }
        if isAvailable { return "Should be open to register now" }
        if status == "available" { return "Deleted, \(opens(0))" }
        if status.contains("pending delete") { return "Expired, \(opens(5))" }
        if status.contains("redemption period") { return "Expired, \(opens(35))" }
        return "Registered by someone"
    }
}

/// The raw values are the names `watch.mjs --off=` takes.
enum Watcher: String, CaseIterable { case appReview, domain }

struct WatcherState: Codable, Equatable {
    var source: String?
    var lastCheck: String?
    var lastAttempt: String?
    var lastError: String?
    var errorCount: Int?
    var events: [String: EventInfo]?
    var alerts: [AlertInfo]?
    var domain: DomainInfo?
}

struct AppConfig: Codable, Equatable {
    var repo: String?
    var ntfyTopic: String?
    var node: String?
    var watcher: String?
    var domain: String?
    var off: String?
}

private struct SeenFile: Codable { var seenUntil: String }

enum Health: Equatable {
    case ok
    case waiting              // no check has completed yet
    case stale(Date)          // last good check is too old
}

enum Time {
    private static let isoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let isoPlain = ISO8601DateFormatter()

    static func parse(_ s: String?) -> Date? {
        guard let s else { return nil }
        return isoFraction.date(from: s) ?? isoPlain.date(from: s)
    }

    /// "2026-11-17" as a calendar day in the local time zone.
    static func day(_ s: String?) -> Date? {
        guard let s else { return nil }
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }

    static func ago(_ date: Date?, now: Date) -> String {
        guard let date else { return "never" }
        let m = Int(now.timeIntervalSince(date) / 60)
        if m < 1 { return "just now" }
        if m < 60 { return "\(m)m ago" }
        if m < 1440 { return "\(m / 60)h ago" }
        return "\(m / 1440)d ago"
    }

    static func left(until date: Date, now: Date) -> String {
        let m = max(0, Int(date.timeIntervalSince(now) / 60))
        if m < 60 { return "\(m)m left" }
        if m < 1440 { return "\(m / 60)h \(m % 60)m left" }
        return "\(m / 1440)d \((m % 1440) / 60)h left"
    }

    static func format(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = pattern
        return f.string(from: date)
    }
}

extension EventInfo {
    var start: Date? { Time.day(startDate) }
    var end: Date? { Time.day(endDate) }
    var deadlineDate: Date? { Time.parse(deadline) }
    var isOpen: Bool { status == "open" || status == "waitlist" }
    var link: URL? { url.flatMap(URL.init(string:)) }

    /// "Nov 17–18", "Nov 30 – Dec 1", or "Nov 17"
    var dateTitle: String {
        guard let start else { return dates ?? "Dates to be announced" }
        guard let end, !Calendar.current.isDate(start, inSameDayAs: end) else { return Time.format(start, "MMM d") }
        if Calendar.current.component(.month, from: start) == Calendar.current.component(.month, from: end) {
            return "\(Time.format(start, "MMM d"))–\(Time.format(end, "d"))"
        }
        return "\(Time.format(start, "MMM d")) – \(Time.format(end, "MMM d"))"
    }

    var subtitle: String {
        var parts: [String] = []
        if let start {
            if let end, !Calendar.current.isDate(start, inSameDayAs: end) {
                parts.append("\(Time.format(start, "EEE"))–\(Time.format(end, "EEE"))")
            } else {
                parts.append(Time.format(start, "EEEE"))
            }
        }
        if let format { parts.append(format) }
        return parts.joined(separator: " · ")
    }
}

final class Store: ObservableObject {
    static let dataDir: URL = {
        if let custom = ProcessInfo.processInfo.environment["WATCH_DATA_DIR"] { return URL(fileURLWithPath: custom) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AppReviewWatcher")
    }()
    static let scheduleURL = URL(string: "https://developer.apple.com/events/view/upcoming-events/")!

    @Published private(set) var state = WatcherState()
    @Published private(set) var config = AppConfig()
    @Published private(set) var seenUntil = Date.distantPast
    @Published private(set) var isChecking = false
    /// The new set of switched-off watchers, while GitHub is being told about it.
    @Published private(set) var savingOff: Set<Watcher>?
    @Published private(set) var now = Date()
    @Published var toast: String?

    private var timer: Timer?

    init(live: Bool = true) {
        reload()
        guard live else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.reload() }
    }

    // MARK: Reading

    private func read<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        guard let data = try? Data(contentsOf: Self.dataDir.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func reload() {
        now = Date()
        if let s = read("state.json", as: WatcherState.self), s != state { state = s }
        if let c = read("config.json", as: AppConfig.self), c != config { config = c }
        if let seen = read("seen.json", as: SeenFile.self), let d = Time.parse(seen.seenUntil), d != seenUntil { seenUntil = d }
    }

    // MARK: Derived

    var events: [EventInfo] {
        (state.events ?? [:]).values.sorted { ($0.startDate ?? "9", $0.id) < ($1.startDate ?? "9", $1.id) }
    }
    var openEvents: [EventInfo] { isOn(.appReview) ? events.filter(\.isOpen) : [] }
    var domainAvailable: Bool { isOn(.domain) && state.domain?.isAvailable == true }

    var off: Set<Watcher> { savingOff ?? Set((config.off ?? "").split(separator: ",").compactMap { Watcher(rawValue: String($0)) }) }
    var hasDomain: Bool { !(config.domain ?? "").isEmpty }
    func isOn(_ watcher: Watcher) -> Bool { !off.contains(watcher) && (watcher != .domain || hasDomain) }
    var allOff: Bool { !Watcher.allCases.contains(where: isOn) }

    /// The older of the running watchers' last good checks, so neither can fail unnoticed.
    var lastCheck: Date? {
        var checks: [Date?] = []
        if isOn(.appReview) { checks.append(Time.parse(state.lastCheck)) }
        if isOn(.domain) { checks.append(Time.parse(state.domain?.checked)) }
        return checks.contains(nil) ? nil : checks.compactMap { $0 }.min()
    }

    var recentAlerts: [AlertInfo] {
        let cutoff = now.addingTimeInterval(-7 * 86400)
        return Array((state.alerts ?? []).filter { (Time.parse($0.time) ?? .distantPast) > cutoff }.prefix(3))
    }
    func isUnseen(_ alert: AlertInfo) -> Bool { (Time.parse(alert.time) ?? .distantPast) > seenUntil }
    var unseenCount: Int { (state.alerts ?? []).filter(isUnseen).count }

    var health: Health {
        if allOff { return .ok }
        guard let lastCheck else { return .waiting }
        return now.timeIntervalSince(lastCheck) > 45 * 60 ? .stale(lastCheck) : .ok
    }

    var summary: String {
        if state.lastCheck == nil { return "Waiting for the first check" }
        let all = events, open = openEvents
        if !open.isEmpty { return open.count == 1 ? "1 appointment open" : "\(open.count) appointments open" }
        if all.isEmpty { return "No appointments listed" }
        if all.allSatisfy({ $0.status == "full" }) { return all.count == 1 ? "The only appointment is full" : "All \(all.count) appointments are full" }
        return "Nothing open"
    }

    /// Plain-language reason for a stale check (the raw error stays in the log).
    var problem: String {
        if isOn(.domain), (state.domain?.fails ?? 0) > 0 { return "The domain registry isn't answering." }
        guard let error = state.lastError, !error.isEmpty else { return "This Mac may be offline or was asleep." }
        if error.localizedCaseInsensitiveContains("timeout") { return "Apple's page is taking too long to load." }
        return "Apple's page couldn't be read."
    }

    var registerURL: URL? { config.domain.flatMap { URL(string: "https://porkbun.com/checkout/search?q=\($0)") } }
    var phoneAlertsOn: Bool { !(config.ntfyTopic ?? "").isEmpty }

    // MARK: Actions

    func markSeen() {
        guard unseenCount > 0 else { return }
        let stamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(1))
        if let data = try? JSONEncoder().encode(SeenFile(seenUntil: stamp)) {
            try? data.write(to: Self.dataDir.appendingPathComponent("seen.json"), options: .atomic)
        }
        seenUntil = Time.parse(stamp) ?? Date()
    }

    func open(_ url: URL?) {
        guard let url else { return }
        NSWorkspace.shared.open(url)
    }

    /// GitHub has to agree before a switch sticks, or the phone would keep buzzing for a watcher that looks off.
    func set(_ watcher: Watcher, on: Bool) {
        guard savingOff == nil else { return }
        var list = off
        if on { list.remove(watcher) } else { list.insert(watcher) }
        savingOff = list
        let names = Watcher.allCases.filter(list.contains).map(\.rawValue)
        runWatcher(["--off=" + (names.isEmpty ? "none" : names.joined(separator: ","))]) { [weak self] status in
            self?.reload()
            self?.savingOff = nil
            if status != 0 { self?.flash("Couldn't update GitHub, so nothing changed") }
            else if on { self?.checkNow() }
        }
    }

    func checkNow() {
        guard !isChecking else { return }
        isChecking = true
        runWatcher(["--force"]) { [weak self] _ in
            self?.isChecking = false
            self?.reload()
        }
    }

    func sendTestAlert() {
        runWatcher(["--test-notify"]) { [weak self] status in
            self?.flash(status == 0 ? "Test alert sent to your phone" : "Couldn't send the test alert")
        }
    }

    func copyTopic() {
        guard let topic = config.ntfyTopic, !topic.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(topic, forType: .string)
        flash("Topic copied. Subscribe to it in the ntfy app")
    }

    func flash(_ message: String) {
        toast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.toast == message { self?.toast = nil }
        }
    }

    private func runWatcher(_ args: [String], done: @escaping (Int32) -> Void) {
        guard let script = config.watcher, FileManager.default.fileExists(atPath: script) else {
            flash("Script not found. Run install-mac.sh again")
            done(-1)
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: config.node ?? "/opt/homebrew/bin/node")
        process.arguments = [script] + args
        process.currentDirectoryURL = URL(fileURLWithPath: script).deletingLastPathComponent()
        let logURL = Self.dataDir.appendingPathComponent("watch.log")
        if !FileManager.default.fileExists(atPath: logURL.path) { FileManager.default.createFile(atPath: logURL.path, contents: nil) }
        if let log = try? FileHandle(forWritingTo: logURL) {
            log.seekToEndOfFile()
            process.standardOutput = log
            process.standardError = log
        }
        process.terminationHandler = { p in DispatchQueue.main.async { done(p.terminationStatus) } }
        do { try process.run() } catch {
            flash("Couldn't start the watcher: \(error.localizedDescription)")
            done(-1)
        }
    }
}
