import AppKit
import SwiftUI

extension Color {
    /// System green is too pale for small text on a light panel.
    static let go = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .systemGreen : NSColor(srgbRed: 0.05, green: 0.45, blue: 0.17, alpha: 1)
    })
}

// MARK: - Panel

struct PanelView: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderView(store: store)

            if case .stale(let since) = store.health {
                Divider()
                NoticeView(title: "Checks aren't getting through",
                           detail: "The last good check was \(Time.ago(since, now: store.now)). \(store.problem)")
            }

            Divider()
            WatcherRow(store: store, watcher: .appReview, icon: "calendar", title: "App Review", status: store.summary,
                       highlight: !store.openEvents.isEmpty) {
                VStack(spacing: 2) {
                    ForEach(store.events) { event in
                        EventRow(event: event, now: store.now) { store.open(event.link) }
                    }
                }
            }

            if store.hasDomain {
                Divider()
                WatcherRow(store: store, watcher: .domain, icon: "globe", title: store.config.domain ?? "",
                           status: (store.state.domain ?? DomainInfo()).summary, highlight: store.domainAvailable) {
                    if store.domainAvailable {
                        Button("Register on Porkbun") { store.open(store.registerURL) }
                            .buttonStyle(.borderedProminent)
                            .tint(.green)
                            .controlSize(.small)
                    }
                }
            }

            if !store.recentAlerts.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recent").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.bottom, 4)
                    ForEach(store.recentAlerts) { alert in
                        AlertRow(alert: alert, unseen: store.isUnseen(alert), now: store.now) {
                            store.open(alert.url.flatMap(URL.init(string:)))
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }

            if let toast = store.toast {
                Divider()
                Text(toast)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            }
        }
        .frame(width: 300)
    }
}

// MARK: - Header

struct HeaderView: View {
    @ObservedObject var store: Store

    private var checked: String {
        if store.isChecking { return "Checking…" }
        if store.allOff { return "All off" }
        return store.lastCheck == nil ? "" : "Checked \(Time.ago(store.lastCheck, now: store.now))"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "pawprint.fill").font(.system(size: 13)).frame(width: 18).accessibilityHidden(true)
            Text("Pounce").font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 8)
            Text(checked).font(.system(size: 11)).foregroundStyle(.secondary)

            Button(action: store.checkNow) {
                Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.isChecking || store.allOff)
            .help("Check now")
            .accessibilityLabel("Check now")

            Menu {
                Button("Send Test Alert to Phone") { store.sendTestAlert() }.disabled(!store.phoneAlertsOn)
                Button("Copy Phone Alert Topic") { store.copyTopic() }.disabled(!store.phoneAlertsOn)
                Divider()
                Button("Open Apple's Schedule") { store.open(Store.scheduleURL) }
                if let repo = store.config.repo, let url = URL(string: "https://github.com/\(repo)/actions") {
                    Button("Open Cloud Runs on GitHub") { store.open(url) }
                }
                Button("View Log") { store.open(Store.dataDir.appendingPathComponent("watch.log")) }
                Divider()
                Button("Quit Pounce") { NSApplication.shared.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - Watchers

/// One watcher: what it watches, how that's going, and its switch. `details` only shows while it's on.
struct WatcherRow<Details: View>: View {
    @ObservedObject var store: Store
    let watcher: Watcher
    let icon: String
    let title: String
    let status: String
    let highlight: Bool
    @ViewBuilder let details: () -> Details

    var body: some View {
        let on = store.isOn(watcher)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .frame(width: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(on ? status : "Off")
                        .font(.system(size: 11, weight: highlight ? .semibold : .regular))
                        .foregroundStyle(highlight ? AnyShapeStyle(Color.go) : AnyShapeStyle(.secondary))
                }
                Spacer(minLength: 8)
                Toggle(title, isOn: Binding(get: { store.isOn(watcher) }, set: { store.set(watcher, on: $0) }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .disabled(store.savingOff != nil)
            }
            if on { details().padding(.leading, 26) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

struct EventRow: View {
    let event: EventInfo
    let now: Date
    let action: () -> Void

    private var status: String {
        switch event.status {
        case "open": return "Open"
        case "waitlist": return "Waitlist"
        case "full": return "Full"
        case "closed": return "Closed"
        default: return "Changed"
        }
    }
    private var timeLeft: String? {
        guard event.isOpen, let deadline = event.deadlineDate, deadline > now else { return nil }
        return Time.left(until: deadline, now: now)
    }

    var body: some View {
        HoverButton(action: action) {
            HStack(spacing: 6) {
                Text(event.dateTitle).font(.system(size: 12, weight: event.isOpen ? .semibold : .regular))
                if let timeLeft { Text(timeLeft).font(.system(size: 11)).foregroundStyle(.secondary) }
                Spacer(minLength: 6)
                Text(status)
                    .font(.system(size: 11, weight: event.isOpen ? .semibold : .regular))
                    .foregroundStyle(event.isOpen ? AnyShapeStyle(Color.go) : AnyShapeStyle(.secondary))
                if event.isOpen { Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.go) }
            }
        }
        .help("Open this appointment on Apple's site")
    }
}

// MARK: - Supporting views

/// A full-width row that lights up under the pointer.
struct HoverButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label()
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(hovering ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(.horizontal, -6)
    }
}

struct AlertRow: View {
    let alert: AlertInfo
    let unseen: Bool
    let now: Date
    let action: () -> Void

    var body: some View {
        HoverButton(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    if unseen { Circle().fill(Color.accentColor).frame(width: 6, height: 6).accessibilityLabel("New") }
                    Text(alert.title).font(.system(size: 12, weight: unseen ? .semibold : .regular)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(Time.ago(Time.parse(alert.time), now: now)).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                }
                Text(alert.message).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .help(alert.message)
    }
}

struct NoticeView: View {
    let title: String
    let detail: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
