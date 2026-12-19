import Testing

@testable import RedOSCore

@Suite struct AgentTimingTests {
    @Test func stepLinesNameTheActionAndTheFourDurations() {
        let line = AgentTiming.step(
            (turn: 2, step: 3), action: "ui.press", observe: .milliseconds(120), inference: .milliseconds(640),
            dispatch: .milliseconds(35)
        )
        #expect(line == "agent turn 2 step 3 ui.press · observe 0.120 · inference 0.640 · dispatch 0.035")
    }

    @Test func turnAndResponseLines() {
        let turn = AgentTiming.turn(1, observe: .milliseconds(80), firstLine: .milliseconds(410), lines: 3,
                                    inference: .seconds(1.2))
        #expect(turn == "agent turn 1 · observe 0.080 · first line 0.410 · 3 lines in 1.200")
        let silent = AgentTiming.turn(1, observe: .zero, firstLine: nil, lines: 0, inference: .seconds(2))
        #expect(silent.contains("first line - · 0 lines"))
        #expect(AgentTiming.response(turn: 1, after: "ui.press", settle: .milliseconds(210))
            == "agent turn 1 · app response 0.210 after ui.press")
        #expect(AgentTiming.response(turn: 4, after: nil, settle: .zero) == "agent turn 4 · app response 0.000")
    }

    @Test func durationsAreReadBackFromTheLog() {
        let log = [
            "10:00:00 agent turn 1 step 1 ui.press · observe 0.120 · inference 0.640 · dispatch 0.035",
            "10:00:01 agent turn 1 · app response 0.210 after ui.press",
            "10:00:02 dictation early start",
            "10:00:03 agent turn 2 step 2 key.press · observe 0.100 · inference 0.500 · dispatch 0.010",
        ]
        #expect(AgentTiming.durations("inference", in: log) == [0.64, 0.5])
        #expect(AgentTiming.durations("response", in: log) == [0.21])
        #expect(AgentTiming.durations("dispatch", in: log) == [0.035, 0.01])
    }
}
