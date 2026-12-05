import ADIsland
import Foundation
import Testing

private let first = UUID(uuid:(0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1))
private let second = UUID(uuid:(0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,2))

@Test("ISL-22: a new head ignores the second click of a double-click and earlier presses")
func decisionGateRejectsCarriedOverInput() {
    var gate = IslandDecisionGate()
    let a = IslandDecisionGate.Surface(presentation:first,stage:.request)
    let changed1 = gate.present(a,at:100,delay:0.5)
    #expect(changed1)
    #expect(!gate.accepts(a,inputBegan:100.2))
    #expect(gate.accepts(a,inputBegan:100.5))
    // The head is answered; the next request appears where the first was.
    let b = IslandDecisionGate.Surface(presentation:second,stage:.request)
    let changed2 = gate.present(b,at:101,delay:0.5)
    #expect(changed2)
    #expect(!gate.accepts(b,inputBegan:101.15))   // second click of a double-click
    #expect(!gate.accepts(b,inputBegan:100.9))    // press that began before B was shown
    #expect(!gate.accepts(a,inputBegan:200))      // the old surface never decides again
    #expect(gate.accepts(b,inputBegan:101.6))
}

@Test("ISL-41/ISL-30: controls that replace another control in place re-arm")
func decisionGateRearmsReplacedControls() {
    var gate = IslandDecisionGate()
    let summary = IslandDecisionGate.Surface(presentation:first,stage:.request)
    let full = IslandDecisionGate.Surface(presentation:first,stage:.fullPlan)
    gate.present(summary,at:10,delay:0.5)
    let replaced = gate.present(full,at:20,delay:0.5)   // "Review full plan" → "Approve and review edits"
    #expect(replaced)
    #expect(!gate.accepts(full,inputBegan:20.3))
    #expect(!gate.accepts(summary,inputBegan:30))
    #expect(gate.accepts(full,inputBegan:20.5))
    let question = IslandDecisionGate.Surface(presentation:second,stage:.request)
    let prepared = IslandDecisionGate.Surface(presentation:second,stage:.preparedAnswers)
    gate.present(question,at:30,delay:0.5)
    let readied = gate.present(prepared,at:40,delay:0.5)   // "Prepare answers" → "Send answers"
    #expect(readied)
    #expect(!gate.accepts(prepared,inputBegan:40.2))
    #expect(!gate.accepts(question,inputBegan:45))
    #expect(gate.accepts(prepared,inputBegan:40.6))
}

@Test("ISL-82: a layout change that replaces a fallback with a decision re-arms")
func decisionGateRearmsWhenControlsAppear() {
    var gate = IslandDecisionGate()
    let fallback = IslandDecisionGate.Surface(presentation:first,stage:.request,controlsShown:false)
    let shown = IslandDecisionGate.Surface(presentation:first,stage:.request,controlsShown:true)
    gate.present(fallback,at:1,delay:0.5)
    let changed = gate.present(shown,at:10,delay:0.5)   // "Open Dashboard" → "Allow once"
    #expect(changed)
    #expect(!gate.accepts(shown,inputBegan:10.2))
    #expect(gate.accepts(shown,inputBegan:10.5))
}

@Test("ISL-22: re-rendering the same surface keeps its arming time")
func decisionGateKeepsTimeForSameSurface() {
    var gate = IslandDecisionGate()
    let a = IslandDecisionGate.Surface(presentation:first,stage:.request)
    let changed3 = gate.present(a,at:5,delay:0.5)
    #expect(changed3)
    let changed4 = gate.present(a,at:9,delay:0.5)
    #expect(!changed4)
    #expect(gate.accepts(a,inputBegan:5.5))
    #expect(gate.isArmed(at:5.5))
    #expect(!gate.isArmed(at:5.4))
}

@Test("ISL-22: no surface, invalid times and the delay bounds never accept early input")
func decisionGateBounds() {
    var gate = IslandDecisionGate()
    let a = IslandDecisionGate.Surface(presentation:first,stage:.request)
    #expect(!gate.accepts(a,inputBegan:1_000))
    #expect(!gate.isArmed(at:1_000))
    gate.present(a,at:1,delay:0)                  // never shorter than the minimum
    #expect(!gate.accepts(a,inputBegan:1.4))
    #expect(!gate.accepts(a,inputBegan:.nan))
    #expect(!gate.accepts(a,inputBegan:.infinity))
    gate.present(nil,at:2,delay:0.5)
    #expect(!gate.accepts(a,inputBegan:1_000))
    #expect(IslandDecisionGate.delay(doubleClickInterval:0.2) == 0.5)
    #expect(IslandDecisionGate.delay(doubleClickInterval:0.8) == 0.8)
    #expect(IslandDecisionGate.delay(doubleClickInterval:5) == 1.5)
    #expect(IslandDecisionGate.delay(doubleClickInterval:.nan) == 0.5)
}
