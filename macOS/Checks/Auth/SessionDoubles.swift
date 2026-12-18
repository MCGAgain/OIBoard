import SwiftUI
@MainActor final class EventsStore { func reset() {}; func bind(_ session: Session) {}; func refresh(api: API) async {} }
enum WidgetSnapshot { static func clear() {}; static func update(api: API) async {} }
