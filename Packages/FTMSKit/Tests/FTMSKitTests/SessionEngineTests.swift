import Testing
@testable import FTMSKit

struct SessionEngineTests {
    private func record(speed: Int, distance: Int? = nil) -> TreadmillData {
        var data = TreadmillData()
        data.instantaneousSpeedCenti = speed
        data.totalDistanceM = distance
        return data
    }

    @Test func oneSpikeDoesNotOpenASession() {
        var engine = SessionEngine()
        _ = engine.receive(record(speed: 0), atMs: 0)
        let spike = engine.receive(record(speed: 300), atMs: 1000)
        #expect(spike.events.isEmpty)
        _ = engine.receive(record(speed: 0), atMs: 2000)
        #expect(engine.phase == .idle)
    }

    @Test func twoMovingSamplesOpenBackdated() {
        var engine = SessionEngine()
        _ = engine.receive(record(speed: 300), atMs: 1000)
        let second = engine.receive(record(speed: 300), atMs: 2000)
        #expect(second.events == [.opened(atMs: 1000)])
        #expect(engine.summary?.movingTimeMs == 1000)
    }

    @Test func pauseResumeAndAutoFinish() throws {
        var engine = SessionEngine()
        var t = 0
        func feed(_ speed: Int, seconds: Int) -> SessionOutput {
            var output = SessionOutput()
            for _ in 0..<seconds {
                output.append(engine.receive(record(speed: speed), atMs: t))
                t += 1000
            }
            return output
        }
        _ = feed(300, seconds: 60)
        #expect(engine.phase == .active)
        let stop = feed(0, seconds: 25)
        #expect(stop.events.contains(.paused(atMs: 60_000)))
        #expect(engine.phase == .paused)
        let resumed = feed(300, seconds: 10)
        #expect(resumed.events.contains { if case .resumed = $0 { true } else { false } })
        #expect(engine.phase == .active)
        _ = feed(0, seconds: 21)
        #expect(engine.phase == .paused)
        let finished = engine.tick(nowMs: t + 125_000)
        let (summary, reason) = try #require(finished.finished)
        #expect(reason == .autoAfterPause)
        #expect(engine.phase == .idle)
        // Moving time excludes the stop; elapsed spans the whole visit to the last stop.
        #expect(abs(summary.movingTimeMs - 69_000) <= 1000)
        #expect(summary.elapsedTimeMs == 95_000)
    }

    @Test func safetyKeyFinishesImmediately() throws {
        let (_, output) = Simulator.run(SimulatorScenario.safetyKey.events(), stopAtEnd: false)
        let (summary, reason) = try #require(output.finished)
        #expect(reason == .safetyKey)
        #expect(summary.endedAtMs == 20_500)
    }

    @Test func statusStartArmsButNeedsMotion() {
        var engine = SessionEngine()
        _ = engine.receive(status: .startedOrResumedByUser, atMs: 0)
        let stopped = engine.receive(record(speed: 0), atMs: 500)
        #expect(stopped.events.isEmpty)
        let moving = engine.receive(record(speed: 200), atMs: 1500)
        #expect(moving.events == [.opened(atMs: 1500)])
    }

    @Test func statusStopAndPause() throws {
        var engine = SessionEngine()
        _ = engine.receive(record(speed: 300), atMs: 0)
        _ = engine.receive(record(speed: 300), atMs: 1000)
        let pause = engine.receive(status: .stoppedOrPausedByUser(.pause), atMs: 1500)
        #expect(pause.events == [.paused(atMs: 1500)])
        _ = engine.receive(record(speed: 300), atMs: 2000)
        #expect(engine.phase == .active)
        let stop = engine.receive(status: .stoppedOrPausedByUser(.stop), atMs: 3000)
        #expect(try #require(stop.finished).1 == .statusStop)
    }

    @Test func manualPauseHoldsAgainstSpeed() {
        var engine = SessionEngine()
        _ = engine.manualStart(atMs: 0)
        #expect(engine.phase == .active)
        _ = engine.receive(record(speed: 300), atMs: 1000)
        _ = engine.manualPause(atMs: 1500)
        _ = engine.receive(record(speed: 300), atMs: 2000)
        _ = engine.receive(record(speed: 300), atMs: 3000)
        #expect(engine.phase == .paused)
        _ = engine.manualResume(atMs: 3500)
        #expect(engine.phase == .active)
        let stop = engine.manualStop(atMs: 4000)
        #expect(stop.finished?.1 == .manual)
    }

    @Test func earlyManualStartKeepsMovingTimeAtZero() {
        var engine = SessionEngine()
        _ = engine.manualStart(atMs: 0)
        _ = engine.receive(record(speed: 0), atMs: 1000)
        _ = engine.receive(record(speed: 0), atMs: 2000)
        #expect(engine.summary?.movingTimeMs == 0)
        #expect(engine.summary?.elapsedTimeMs == 2000)
    }

    @Test func silentLinkPausesAndTheSameSessionResumes() {
        var engine = SessionEngine()
        for second in 0...10 { _ = engine.receive(record(speed: 300, distance: 100 + second), atMs: second * 1000) }
        engine.connectionLost(atMs: 10_500)
        let quiet = engine.tick(nowMs: 31_000)
        #expect(quiet.events == [.paused(atMs: 10_000)])
        let back = engine.receive(record(speed: 300, distance: 0), atMs: 40_000)
        #expect(back.events.contains { if case .resumed = $0 { true } else { false } })
        #expect(engine.isOpen)
    }
}
