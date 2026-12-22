import Foundation
import Testing
@testable import VaultSyncCore

@Suite struct DemoDataTests {
    private let today = Day("2030-03-01")!

    @Test func sampleCoversConsecutiveDaysNewestFirst() {
        let sample = DemoData.sample(endingOn: today)
        #expect(sample.map(\.day.description) == ["2030-03-01", "2030-02-28", "2030-02-27"])
        #expect(DemoData.fileName(sample[0].day) == "2030-03-01.md")
    }

    @Test func everyNoteIsReadableAndHasNoSectionYet() throws {
        for item in DemoData.sample(endingOn: today) {
            let note = try Note(data: Data(item.note.utf8))
            #expect(try note.section() == nil)
        }
    }

    @Test func weightsExerciseBothDirections() throws {
        let sample = DemoData.sample(endingOn: today)
        let typed = try Note(data: Data(sample[0].note.utf8)).scalar("weight")
        #expect(typed == "71.2" && sample[0].health.weightKg == nil)
        #expect(try Note(data: Data(sample[1].note.utf8)).scalar("weight") == nil && sample[1].health.weightKg == 71.6)
        #expect(try Note(data: Data(sample[2].note.utf8)).scalar("weight") == nil && sample[2].health.weightKg == nil)
    }

    @Test func plannerSavesTypedWeightAndFillsEmptyOne() throws {
        let sample = DemoData.sample(endingOn: today)
        let first = WeightPlanner.plan(note: .value(71.2), health: nil, base: nil, day: sample[0].day, today: today)
        #expect(first == .writeHealth(71.2))
        let second = WeightPlanner.plan(note: .missing, health: HealthWeight(kg: 71.6, isOurs: false), base: nil, day: sample[1].day, today: today)
        #expect(second == .writeNote(71.6))
    }

    @Test func healthValuesRenderIntoASection() {
        let text = SectionRenderer.render(DayContent(health: DemoData.sample(endingOn: today)[0].health), unit: .kg)
        #expect(text?.contains("- Steps: 8240") == true)
    }
}
