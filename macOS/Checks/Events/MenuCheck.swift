import SwiftUI

struct EventFeed<T: Decodable & Sendable> {
    var value: T?
    var failed = false
    var updated: Date?
}

@MainActor @Observable final class EventsStore {
    var refreshing = false
    var denied = false
    var notificationError = false
    var contestsEnabled = false
    var reviewsEnabled = false
    var advance = 30
    var schedule = EventFeed(value: EventSchedule(contests: (1...2).map { i in
        EventContest(id: String(i), platform: "atcoder", name: "Algorithm Contest \(i)", start_timestamp: Date.now.timeIntervalSince1970 + 3000 * Double(i), duration_seconds: 3600, url: "https://example.test")
    }))
    var inbox = EventFeed(value: EventInbox(mistakes: .init(due_today: 7, due_next_3_days: 0), upcoming_contests: []))
    var overview = EventFeed(value: EventOverview(stats: .init(today_ac: 3, streak: 12)))
    var history = EventFeed(value: EventHistory(submissions: ["AC", "WA", "CE"].map { .init(problem_title: "Example", problem_id: "A", verdict: $0, platform: "atcoder") }))
    func configure(contests: Bool? = nil, reviews: Bool? = nil, minutes: Int? = nil) {}
}

extension Session { func showSubmissions(date: String, platform: String) {} }

@main struct MenuCheck {
    @MainActor static func main() {
        let session = Session()
        session.username = "OIBoard"
        let view = MenuContent(close: {}).environment(session).environment(EventsStore())
        let renderer = ImageRenderer(content: view.background(.white).environment(\.colorScheme, .light))
        guard let image = renderer.cgImage else { fatalError("No output") }
        print("Offscreen menu: \(image.width) x \(image.height)")
        precondition(image.width == 386 && (380...660).contains(image.height))
        let rep = NSBitmapImageRep(cgImage: image)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/menu-check.png"))
        checkHostedSurface(session)
    }

    @MainActor private static func checkHostedSurface(_ session: Session) {
        _ = NSApplication.shared
        let events = EventsStore()
        let host = NSHostingView(rootView: MenuSurface(onClose: {}).environment(session).environment(events))
        host.layoutSubtreeIfNeeded()
        let signedOutHeight = host.fittingSize.height
        precondition(signedOutHeight > 60 && signedOutHeight < 180, "Unexpected signed-out menu height: \(signedOutHeight)")

        session.signedIn = true
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date.now.addingTimeInterval(0.05))
        let signedInHeight = host.fittingSize.height
        precondition(signedInHeight > signedOutHeight && signedInHeight <= 560, "Unexpected signed-in menu height: \(signedInHeight)")

        session.signedIn = false
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date.now.addingTimeInterval(0.05))
        let collapsedHeight = host.fittingSize.height
        precondition(abs(collapsedHeight - signedOutHeight) < 2, "Menu did not collapse back cleanly: \(collapsedHeight) vs \(signedOutHeight)")
        print("Hosted MenuSurface sizing transitions passed: \(Int(signedOutHeight)) -> \(Int(signedInHeight)) -> \(Int(collapsedHeight))")
    }
}
