import Foundation

/// The system calendar permission, owned by the EventKit source. Kept apart
/// from `CalendarSource` because only the system calendars have a macOS
/// permission; an online account is signed in to instead.
@MainActor
protocol CalendarPermission: AnyObject {
    /// The person answered the question with "Don't Allow" (or a profile
    /// forbids it). An unanswered question is not a refusal.
    var wasRefused: Bool { get }

    /// Puts up the consent dialog when the question is still unanswered;
    /// otherwise returns at once. The source's status follows the answer.
    func requestAccess() async
}
