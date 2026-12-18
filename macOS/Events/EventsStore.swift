import Foundation
import Observation
import UserNotifications

struct EventFeed<Value: Decodable & Sendable> {
    var value: Value?
    var updated: Date?
    var failed = false

    mutating func accept(_ next: Self?) {
        if let next { self = next } else { failed = true }
    }
}

@MainActor @Observable final class EventsStore {
    private(set) var schedule = EventFeed<EventSchedule>()
    private(set) var inbox = EventFeed<EventInbox>()
    private(set) var overview = EventFeed<EventOverview>()
    private(set) var history = EventFeed<EventHistory>()
    private(set) var refreshing = false
    private(set) var denied = false
    private(set) var notificationError = false
    private(set) var contestsEnabled = UserDefaults.standard.bool(forKey: "events.contests")
    private(set) var reviewsEnabled = UserDefaults.standard.bool(forKey: "events.reviews")
    private(set) var advance = UserDefaults.standard.object(forKey: "events.advance") as? Int ?? 30

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private weak var session: Session?
    @ObservationIgnored private var waiting: String?
    private let delegate = EventDelegate()
    private let center = UNUserNotificationCenter.current()

    init() {
        delegate.onOpen = { [weak self] in self?.route($0) }
        center.delegate = delegate
    }

    func bind(_ session: Session) {
        self.session = session
        if let waiting { route(waiting) }
    }

    private func route(_ link: String) {
        guard let session else { waiting = link; return }
        waiting = nil
        if link == "due" { session.showDue() }
        else if link.isEmpty { session.openPage(.contests) }
        else { session.openContest(link) }
    }

    func reset() {
        generation += 1
        revision += 1
        session = nil
        waiting = nil
        refreshing = false
        notificationError = false
        schedule = .init()
        inbox = .init()
        overview = .init()
        history = .init()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    func refresh(api: API) async {
        guard !Task.isCancelled else { return }
        generation += 1
        refreshing = true
        let token = generation
        async let a: Void = load(api, token, "/api/contests", ["limit": "200"]) { self.schedule.accept($0) }
        async let b: Void = load(api, token, "/api/notifications/summary", ["contest_limit": "20"]) { self.inbox.accept($0) }
        async let c: Void = load(api, token, "/api/stats/overview") { self.overview.accept($0) }
        async let d: Void = load(api, token, "/api/stats/submissions", ["limit": "3"]) { self.history.accept($0) }
        _ = await (a,b,c,d)
        guard token == generation else { return }
        refreshing = false
        if !Task.isCancelled { await reconcile() }
    }

    private func load<T>(_ api: API, _ token: Int,
                         _ path: String, _ query: [String: String] = [:],
                         publish: @MainActor (EventFeed<T>?) -> Void) async {
        do {
            let value: T = try await api.get(path, query: query)
            guard generation == token, !Task.isCancelled else { return }
            publish(EventFeed(value: value, updated: .now))
        } catch {
            guard generation == token, !Task.isCancelled else { return }
            publish(nil)
        }
    }

    func configure(contests: Bool? = nil, reviews: Bool? = nil, minutes: Int? = nil) {
        if let contests {
            contestsEnabled = contests
            UserDefaults.standard.set(contests, forKey: "events.contests")
        }
        if let reviews {
            reviewsEnabled = reviews
            UserDefaults.standard.set(reviews, forKey: "events.reviews")
        }
        if let minutes {
            advance = minutes
            UserDefaults.standard.set(minutes, forKey: "events.advance")
        }
        Task {
            guard session != nil else { return }
            await reconcile(requestPermission: contests == true || reviews == true)
        }
    }

    private func reconcile(requestPermission: Bool = false) async {
        revision += 1
        let current = revision
        notificationError = false
        guard contestsEnabled || reviewsEnabled else {
            center.removeAllPendingNotificationRequests()
            return
        }
        if requestPermission {
            do { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
            catch { if current == revision { notificationError = true }; return }
        }
        let settings = await center.notificationSettings()
        let pending = await center.pendingNotificationRequests()
        guard revision == current else { return }
        denied = settings.authorizationStatus == .denied
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            center.removeAllPendingNotificationRequests()
            return
        }

        // Keep already queued reminders across an offline cold start.
        var stale = Set(pending.map(\.identifier))
        if contestsEnabled {
            if let entries = schedule.value?.contests ?? inbox.value?.upcoming_contests {
                for item in EventContest.alerts(entries, advance: advance, now: .now).prefix(60) {
                    let key = "contest." + item.id
                    stale.remove(key)
                    let fire = item.start.addingTimeInterval(-Double(advance) * 60)
                    var cal = Calendar(identifier: .gregorian)
                    cal.timeZone = .gmt
                    let parts = cal.dateComponents([.timeZone,.year,.month,.day,.hour,.minute,.second], from: fire)
                    enqueue(key, item.name, "比赛将在 \(advance) 分钟后开始", item.link ?? "", parts)
                }
            } else { stale = stale.filter { !$0.hasPrefix("contest.") } }
        }
        if reviewsEnabled {
            if let due = inbox.value?.mistakes.due_today {
                if due > 0 {
                    stale.remove("reviews")
                    enqueue("reviews", "错题复习", "上次同步时有 \(due) 道题待复习，点击查看。", "due", DateComponents(hour: 9, minute: 0))
                }
            } else { stale.remove("reviews") }
        }
        center.removePendingNotificationRequests(withIdentifiers: Array(stale))
    }

    private func enqueue(_ id: String, _ title: String, _ body: String, _ link: String, _ time: DateComponents) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["route": link]
        let trigger = UNCalendarNotificationTrigger(dateMatching: time, repeats: false)
        let token = revision
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { [weak self] error in
            if error != nil {
                Task { @MainActor in
                    if self?.revision == token { self?.notificationError = true }
                }
            }
        }
    }
}

@MainActor private final class EventDelegate: NSObject, UNUserNotificationCenterDelegate {
    @MainActor var onOpen: ((String) -> Void)?

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let link = response.notification.request.content.userInfo["route"] as? String else { return }
        await MainActor.run { self.onOpen?(link) }
    }
}
