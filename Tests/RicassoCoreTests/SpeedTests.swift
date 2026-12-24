import Foundation
import RicassoCore
import RicassoStandIns
import Testing

/// Compares the work with itself where it can: the seconds depend on what else this Mac is doing.
@Suite(.serialized) struct SpeedTests {
    func filled(_ count: Int) -> ClipHistory {
        let history = ClipHistory(store: StandInClips(), countLimit: count, ageLimit: nil)
        let paragraph = String(repeating: "Встречу перенесли на четверг, ссылка та же. ", count: 90)
        for index in 0..<count { history.add(ClipContents(text: "\(index) \(paragraph)"), source: nil) }
        return history
    }

    @Test func `after the first letter, typing in a full history of long texts costs next to nothing`() {
        let history = filled(1000)
        let clock = ContinuousClock()
        let first = clock.measure { _ = history.search("четверг") }
        let next = clock.measure { _ = history.search("четверг 777") }
        #expect(next < first / 4, "first \(first), next \(next)")
        #expect(first < .seconds(5), "\(first)")
    }

    @Test func `a copy is remembered at once even when the history is full`() {
        let history = filled(1000)
        let time = ContinuousClock().measure { history.add(ClipContents(text: "новая"), source: nil) }
        #expect(time < .milliseconds(300), "\(time)")
    }
}
