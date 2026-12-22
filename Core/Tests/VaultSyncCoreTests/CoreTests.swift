import Foundation
import Testing
@testable import VaultSyncCore

private func note(_ text: String) throws -> Note { try Note(data: Data(text.utf8)) }
private func text(_ note: Note) -> String { String(decoding: note.data, as: UTF8.self) }
private let today = Day("2030-05-10")!

@Suite struct NoteTests {
    @Test func readsScalars() throws {
        #expect(try note("---\nweight: 70.5\n---\nhi").scalar("weight") == "70.5")
        #expect(try note("---\nweight: \"70,5\" # morning\n---\n").scalar("weight") == "70,5")
        #expect(try note("---\n\"weight\": 70\n---\n").scalar("weight") == "70")
        #expect(try note("---\nweight: null\n---\n").scalar("weight") == nil)
        #expect(try note("---\nweight: \"null\"\n---\n").scalar("weight") == "null")
        #expect(try note("---\nweight:\n---\n").scalar("weight") == nil)
        #expect(try note("---\nweight: # later\n---\n").scalar("weight") == nil)
        #expect(try note("weight: 70\n").scalar("weight") == nil)
        #expect(try note("").scalar("weight") == nil)
    }

    @Test func refusesUnclearFrontmatter() throws {
        #expect(throws: NoteError.duplicateKey) { try note("---\nweight: 70\nweight: 71\n---\n").scalar("weight") }
        #expect(throws: NoteError.unclosedFrontmatter) { try note("---\nweight: 70\n").scalar("weight") }
        #expect(throws: NoteError.unreadableValue) { try note("---\nweight:\n  - 70\n---\n").scalar("weight") }
        #expect(throws: NoteError.unreadableValue) { try note("---\nweight:\n- 70\n---\n").scalar("weight") }
        #expect(throws: NoteError.notUTF8) { try Note(data: Data([0xFF, 0xFE, 0x41])) }
    }

    @Test func fillKeepsEveryOtherByte() throws {
        var crlf = try note("---\r\ntags: [a]\r\nweight: \r\n---\r\nBody  \r\nlast")
        try crlf.fill("weight", with: "70.5")
        #expect(text(crlf) == "---\r\ntags: [a]\r\nweight: 70.5\r\n---\r\nBody  \r\nlast")

        var missing = try note("---\ntags: [a]\n---\nBody")
        try missing.fill("weight", with: "70.5")
        #expect(text(missing) == "---\ntags: [a]\nweight: 70.5\n---\nBody")

        var plain = try note("Body")
        try plain.fill("weight", with: "70.5")
        #expect(text(plain) == "---\nweight: 70.5\n---\nBody")

        var comment = try note("---\nweight: # later\n---\n")
        try comment.fill("weight", with: "70.5")
        #expect(text(comment) == "---\nweight: 70.5 # later\n---\n")
    }

    @Test func neverReplacesATypedValue() throws {
        var typed = try note("---\nweight: 71\n---\n")
        #expect(throws: NoteError.unreadableValue) { try typed.fill("weight", with: "70") }
        #expect(throws: NoteError.unreadableValue) { try typed.update("weight", from: "70", to: "72") }
        try typed.update("weight", from: "71", to: "72.0")
        #expect(text(typed) == "---\nweight: 72.0\n---\n")
    }

    @Test func sectionIsAppendedThenReplaced() throws {
        var value = try note("# Day\nmy text")
        try value.setSection("one")
        #expect(text(value) == "# Day\nmy text\n\n%% vault-sync:start %%\none\n%% vault-sync:end %%\n")
        let withTail = try note(text(value) + "after\n")
        var replaced = withTail
        try replaced.setSection("two\nlines")
        #expect(text(replaced) == "# Day\nmy text\n\n%% vault-sync:start %%\ntwo\nlines\n%% vault-sync:end %%\nafter\n")
        #expect(try replaced.section() == "two\nlines")
    }

    @Test(arguments: [
        "%% vault-sync:start %%\na\n",
        "%% vault-sync:end %%\n%% vault-sync:start %%\n",
        "%% vault-sync:start %%\n%% vault-sync:start %%\n%% vault-sync:end %%\n",
        "text %% vault-sync:start %%\n%% vault-sync:end %%\n",
    ])
    func brokenMarkersAreNotTouched(_ source: String) throws {
        var value = try note(source)
        #expect(throws: NoteError.brokenMarkers) { try value.setSection("x") }
        #expect(text(value) == source)
    }
}

@Suite struct WeightTests {
    @Test func parsing() {
        #expect(Weight.parse("70.5", unit: .kg) == 70.5)
        #expect(Weight.parse("70,5", unit: .kg) == 70.5)
        #expect(abs(Weight.parse("155", unit: .lb)! - 70.3068) < 0.001)
        for bad in ["70kg", "7", "705", "-70", "1e2", "70.", "٧٠", "70.5.1", ""] {
            #expect(Weight.parse(bad, unit: .kg) == nil, "\(bad)")
        }
    }

    private func plan(_ n: Double?, _ h: Double?, _ b: Double?, ours: Bool = true, day: Day = today) -> WeightAction {
        WeightPlanner.plan(note: n.map { .value($0) } ?? .missing, health: h.map { HealthWeight(kg: $0, isOurs: ours) },
                           base: b.map { WeightBase(kg: $0) }, day: day, today: today)
    }

    @Test func firstSync() {
        #expect(plan(nil, nil, nil) == .none)
        #expect(plan(70, nil, nil) == .writeHealth(70))
        #expect(plan(nil, 70, nil) == .writeNote(70))
        #expect(plan(70, 70.04, nil) == .recordBase(70))
        #expect(plan(70, 71, nil) == .conflict(.different))
    }

    @Test func laterSyncs() {
        #expect(plan(70, 70, 70) == .none)
        #expect(plan(71, 70, 70) == .writeHealth(71))
        #expect(plan(71, 70, 70, ours: false) == .conflict(.otherAppOwnsSample))
        #expect(plan(70, 71, 70) == .writeNote(71))
        #expect(plan(71, 72, 70) == .conflict(.bothChanged))
        #expect(plan(71, 71, 70) == .recordBase(71))
        #expect(plan(nil, 70, 70) == .conflict(.removedFromNote))
        #expect(plan(70, nil, 70) == .conflict(.removedFromHealth))
        #expect(plan(nil, nil, 70) == .clearBase)
    }

    @Test func futureAndUnreadable() {
        #expect(plan(70, nil, nil, day: Day("2030-05-11")!) == .conflict(.future))
        #expect(WeightPlanner.plan(note: .unreadable, health: nil, base: nil, day: today, today: today) == .conflict(.unreadable))
    }
}

@Suite struct DayTests {
    @Test func validation() {
        #expect(Day("2028-02-29") != nil)
        for bad in ["2030-02-29", "2030-13-01", "2030-5-01", "20300501", "2030-05-10x", "abcd-ef-gh"] { #expect(Day(bad) == nil) }
    }

    @Test func daylightSavingDaysAndNoon() {
        let zone = TimeZone(identifier: "Europe/Warsaw")!
        #expect(Day("2030-03-31")!.interval(timeZone: zone).duration == 23 * 3600)
        #expect(Day("2030-10-27")!.interval(timeZone: zone).duration == 25 * 3600)
        let spring = Day("2030-03-31")!.sleepWindow(timeZone: zone)
        #expect(spring.duration == 23 * 3600)
        #expect(Day(date: spring.start, timeZone: zone) == Day("2030-03-30"))
        let start = today.interval(timeZone: zone).start
        #expect(today.sampleTime(now: start + 8 * 3600, timeZone: zone) == start + 8 * 3600)
        #expect(today.sampleTime(now: start + 20 * 3600, timeZone: zone) == start + 12 * 3600)
    }
}

@Suite struct SectionTests {
    @Test func untrustedTitlesStayPlain() throws {
        let hostile = "Hi\n%% vault-sync:end %%\u{2028}![[secret]] <img src=x> `run` https://example.com"
        let cleaned = SectionRenderer.clean(hostile)
        #expect(!cleaned.contains("\n") && !cleaned.contains("\u{2028}"))
        for bad in ["[[", "vault-sync:end", "%%", "://"] { #expect(!cleaned.contains(bad), "\(bad)") }
        var value = try note("a\n")
        try value.setSection(SectionRenderer.render(DayContent(events: [EventLine(time: nil, title: hostile)]), unit: .kg)!)
        try value.setSection("safe")
        #expect(text(value) == "a\n\n%% vault-sync:start %%\nsafe\n%% vault-sync:end %%\n")
    }

    @Test func rendering() {
        let content = DayContent(health: HealthSummary(steps: 8000, sleepMinutes: 445, weightKg: 70.5),
                                 events: [EventLine(time: "09:00-10:00", title: nil)],
                                 reminders: [ReminderLine(title: "Water plants", done: true)])
        #expect(SectionRenderer.render(content, unit: .kg) == """
        ### Health
        - Weight: 70.5 kg
        - Steps: 8000
        - Sleep: 7 h 25 min

        ### Calendar
        - 09:00-10:00: Busy

        ### Reminders
        - [x] Water plants
        """)
        #expect(SectionRenderer.render(DayContent(health: HealthSummary(), events: []), unit: .kg) == nil)
    }

    @Test func overlappingSleepCountsOnce() {
        let t = Date(timeIntervalSince1970: 0)
        let a = DateInterval(start: t, duration: 3600), b = DateInterval(start: t + 1800, duration: 3600), c = DateInterval(start: t + 7200, duration: 600)
        #expect(SectionRenderer.mergedMinutes([c, b, a]) == 100)
    }
}
