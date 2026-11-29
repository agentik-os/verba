#!/usr/bin/env python3
"""Actual JARVIS plan/parser/feed regressions with in-memory persistence and inert executor.

No UI, credentials, connections, external calls or writes. This is a component harness,
not end-to-end evidence for a native JARVIS action.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
def source(name):
    return (ROOT / 'Sources/Verba' / name).read_text()
def between(text, start, stop):
    a = text.index(start)
    return text[a:text.index(stop, a)]

stubs = r'''
import Foundation
import Combine
import CoreFoundation
func L(_ s: String) -> String { s }
final class AuditDefaults {
    static let shared = AuditDefaults()
    var values: [String: Any] = [:]
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func data(forKey key: String) -> Data? { values[key] as? Data }
}
enum AuditBackend { case localLLM, codex; var resolved: Self { self } }
final class Settings {
    static let shared = Settings()
    var repromptBackend = AuditBackend.codex
    var searchTargets = SearchTarget.defaults
}
'''
actions = between(source('ActionExecutor.swift'), 'enum ActionKind:', '// MARK: - ActionExecutor')
models = between(source('ActionAgentClient.swift'), 'struct VerbaPlan:', '// MARK: - Client')
pipeline = between(source('Pipeline.swift'), '    static func parseAgenticAction(', '    /// Heuristic, offline detector')
feed = between(source('ActionFeed.swift'), 'struct ActionFeedItem:', '// MARK: - Feed view')
inputs = between(source('ActionAgentClient.swift'), '    private static func inputRequest(', '\n}')
helpers = '\nenum InputBuilder {\n' + inputs.replace('private static', 'static') + '\n}\n'

probes = r'''
var assertions = 0
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    guard value() else { fatalError("FAIL: \(label)") }
    assertions += 1
    print("PASS \(label)")
}
func plan(_ value: [String: Any]) -> VerbaPlan {
    try! JSONDecoder().decode(VerbaPlan.self, from: JSONSerialization.data(withJSONObject: value))
}
func local(_ label: String) -> [String: Any] {
    ["label": label, "action": ["type": "open_app", "name": label]]
}
let feed = ActionFeedStore.shared
var executed: [VerbaAction] = []
var cancellations: [UUID] = []
feed.onConfirm = { _, action in executed.append(action) }
feed.onCancel = { cancellations.append($0) }
func state(_ id: UUID) -> ActionFeedItem.Status? { feed.items.first(where: { $0.id == id })?.status }
func row(_ id: UUID) -> ActionFeedItem { feed.items.first(where: { $0.id == id })! }

let required = (1...9).map { "field\($0)" }
let schema: [String: Any] = ["required": required, "properties": Dictionary(uniqueKeysWithValues: required.map { ($0, ["type": "string"]) })]
for slug in ["FIXTURE_CREATE", "FIXTURE_FIRST_FORM", "FIXTURE_SECOND_FORM"] {
    ComposioStore.shared.toolSchemas[slug] = schema
}
let filled: [String: Any] = Dictionary(uniqueKeysWithValues: required.dropLast().map { ($0, "value-\($0)") })
let input = InputBuilder.inputRequest(tool: "FIXTURE_CREATE", label: "Create fixture", args: filled, ip: schema, missing: ["field9"])
let rawFields = input["fields"] as! [[String: Any]]
check(rawFields.count == 9, "all nine required fields emitted by real builder")
check(rawFields.map { $0["key"] as! String } == required, "required field order preserved")
let full = plan(["summary": "Three fixture actions", "inputRequest": input,
                 "proposedWriteActions": [local("Second"), local("Third")]])
let id = feed.begin(title: "fixture three-step input")
feed.apply(full, to: id)
check(state(id) == .needsInput, "form displayed before execution")
check(feed.inputRequests[id]?.fields.count == 9, "feed retains ninth field")
check(!feed.inputReady(id), "ninth required field blocks review when empty")
feed.submitInput(id)
check(state(id) == .needsInput && executed.isEmpty, "incomplete form cannot execute")
feed.setInputDraft(id, key: "field9", value: "  ")
check(!feed.inputReady(id), "whitespace required input remains blocked")
feed.setInputDraft(id, key: "field9", value: "ninth-value")
check(feed.inputReady(id), "completed ninth field enables review")
feed.submitInput(id)
check(state(id) == .pendingConfirm, "form submit goes to explicit confirmation")
check(executed.isEmpty, "form submit does not execute any write")
let queue = feed.pendingActions[id]!
check(queue.count == 3, "form action plus two held steps retained")
check(queue.map(\.title) == ["Create fixture", "Second", "Third"], "review retains all three steps in order")
if case let .composio(tool, _, args) = queue[0].action {
    check(tool == "FIXTURE_CREATE" && args.count == 9 && args["field9"] == "ninth-value", "filled values retained in reviewed action")
} else { fatalError("Expected form Composio action") }
feed.submitInput(id)
check(feed.pendingActions[id]?.count == 3 && executed.isEmpty, "duplicate form submission cannot lose or run steps")
feed.confirm(id)
check(state(id) == .running && executed.count == 1 && executed[0] == queue[0].action, "confirm starts first action only")
feed.confirm(id)
check(executed.count == 1, "duplicate confirmation cannot run twice")
feed.succeeded(id, announce: "First complete")
check(state(id) == .running && executed == [queue[0].action, queue[1].action], "second step waits for first success")
feed.succeeded(id, announce: "Second complete")
check(state(id) == .running && executed == queue.map(\.action), "third step runs after second success")
feed.succeeded(id, announce: "Third complete")
check(state(id) == .done && row(id).messages.count == 3 && feed.pendingActions[id] == nil, "all three results retained at completion")

// A form at position 1 must stay between the two already-known actions.
var middleInput = input
middleInput["position"] = 1
middleInput["label"] = "Middle form"
let middlePlan = plan(["inputRequest": middleInput, "proposedWriteActions": [local("Before"), local("After")]])
let middle = feed.begin(title: "fixture middle form")
feed.apply(middlePlan, to: middle)
let beforeMiddle = executed.count
feed.setInputDraft(middle, key: "field9", value: "middle-value")
feed.submitInput(middle)
let middleQueue = feed.pendingActions[middle]!
check(middleQueue.map(\.title) == ["Before", "Middle form", "After"], "position-one form stays between known actions")
check(state(middle) == .pendingConfirm && executed.count == beforeMiddle, "middle form review executes nothing")
feed.confirm(middle)
check(executed.count == beforeMiddle + 1 && executed.last == middleQueue[0].action, "middle form batch begins with original first step")
feed.succeeded(middle, announce: "Before complete")
check(executed.last == middleQueue[1].action, "middle form executes in original second position")
feed.succeeded(middle, announce: "Middle complete")
check(executed.last == middleQueue[2].action, "last known step remains after middle form")
feed.succeeded(middle, announce: "After complete")
check(state(middle) == .done, "position-one form batch finishes completely")

// Two forms occupy original positions 1 and 3 in a four-step batch.
var firstForm = middleInput
firstForm["label"] = "First form"
firstForm["tool"] = "FIXTURE_FIRST_FORM"
var secondForm = input
secondForm["position"] = 3
secondForm["label"] = "Second form"
secondForm["tool"] = "FIXTURE_SECOND_FORM"
let multiPlan = plan(["inputRequest": firstForm, "additionalInputRequests": [secondForm],
                      "proposedWriteActions": [local("Position zero"), local("Position two")]])
let multi = feed.begin(title: "fixture two forms")
feed.apply(multiPlan, to: multi)
let beforeMulti = executed.count
check(multiPlan.inputRequest?.position == 1 && multiPlan.additionalInputRequests.first?.position == 3, "both form positions decoded")
feed.setInputDraft(multi, key: "field9", value: "first-form-value")
feed.submitInput(multi)
check(state(multi) == .needsInput && feed.inputRequests[multi]?.tool == "FIXTURE_SECOND_FORM", "first review advances to second form")
check(executed.count == beforeMulti && feed.pendingActions[multi] == nil, "intermediate form cannot expose or execute partial batch")
feed.confirm(multi)
check(executed.count == beforeMulti, "confirm cannot bypass remaining form")
check(!feed.inputReady(multi), "second form has its own required value")
feed.setInputDraft(multi, key: "field9", value: "second-form-value")
feed.submitInput(multi)
let multiQueue = feed.pendingActions[multi]!
check(multiQueue.map(\.title) == ["Position zero", "First form", "Position two", "Second form"], "two forms preserve original four-step order")
check(state(multi) == .pendingConfirm && executed.count == beforeMulti, "last review still waits for explicit confirmation")
if case let .composio(_, _, args) = multiQueue[1].action {
    check(args["field9"] == "first-form-value", "first form values survive second form")
} else { fatalError("First form disappeared") }
if case let .composio(_, _, args) = multiQueue[3].action {
    check(args["field9"] == "second-form-value", "second form values stay separate")
} else { fatalError("Second form disappeared") }
feed.confirm(multi)
for position in 0..<4 {
    check(executed.count == beforeMulti + position + 1 && executed.last == multiQueue[position].action,
          "two-form execution order at step \(position + 1)")
    feed.succeeded(multi, announce: "Fixture step \(position + 1) complete")
}
check(state(multi) == .done && row(multi).messages.count == 4, "four-step two-form batch preserves every outcome")
let cancelMulti = feed.begin(title: "fixture cancel second form")
feed.apply(multiPlan, to: cancelMulti)
feed.setInputDraft(cancelMulti, key: "field9", value: "first-filled")
feed.submitInput(cancelMulti)
let beforeCancelMulti = executed.count
feed.cancel(cancelMulti)
feed.setInputDraft(cancelMulti, key: "field9", value: "late-second-filled")
feed.submitInput(cancelMulti)
feed.confirm(cancelMulti)
check(state(cancelMulti) == .cancelled && executed.count == beforeCancelMulti && feed.pendingActions[cancelMulti] == nil,
      "cancelling second form discards whole batch without partial execution")

for malformed: Any in [NSNull(), ["label": "Invalid", "action": ["type": "unknown_fixture"]], ["label": "Missing action"]] {
    let invalidPlan = plan(["summary": "Malformed batch", "proposedWriteActions": [local("Valid but held"), malformed]])
    let bad = feed.begin(title: "fixture invalid batch")
    let before = executed.count
    feed.apply(invalidPlan, to: bad)
    check(invalidPlan.proposedCount == 2 && state(bad) == .failed, "malformed/null step fails entire batch")
    feed.confirm(bad)
    check(executed.count == before && feed.pendingActions[bad] == nil, "valid sibling cannot run in malformed batch")
}
let mixedInvalid = feed.begin(title: "fixture invalid form batch")
feed.apply(plan(["inputRequest": input, "proposedWriteActions": [NSNull(), local("Never")]]), to: mixedInvalid)
check(state(mixedInvalid) == .failed && feed.inputRequests[mixedInvalid] == nil, "invalid held step blocks form instead of losing sibling")

let ordinary = plan(["proposedWriteActions": [local("One"), local("Two"), local("Three")]])
let cancelled = feed.begin(title: "fixture cancelled planner")
feed.cancel(cancelled)
feed.apply(ordinary, to: cancelled)
let countBeforeCancelCheck = executed.count
feed.confirm(cancelled)
check(state(cancelled) == .cancelled && feed.pendingActions[cancelled] == nil, "late plan cannot resurrect cancelled row")
check(executed.count == countBeforeCancelCheck && cancellations.contains(cancelled), "cancellation callback fires and no action executes")
feed.succeeded(cancelled, announce: "Late result")
check(state(cancelled) == .cancelled, "late success preserves cancelled outcome")

let pendingCancel = feed.begin(title: "fixture cancelled form")
feed.apply(full, to: pendingCancel)
feed.setInputDraft(pendingCancel, key: "field9", value: "ready")
feed.cancel(pendingCancel)
feed.submitInput(pendingCancel)
feed.confirm(pendingCancel)
check(state(pendingCancel) == .cancelled && feed.inputRequests[pendingCancel] == nil && feed.pendingActions[pendingCancel] == nil,
      "cancelled form cannot restore held actions on submit")

let failedPlanner = feed.begin(title: "fixture planner timeout")
feed.failed(failedPlanner, error: "Fixture timeout")
feed.apply(ordinary, to: failedPlanner)
check(state(failedPlanner) == .failed && feed.pendingActions[failedPlanner] == nil, "late plan cannot resurrect failed row")
let removed = feed.begin(title: "fixture removed")
feed.remove(removed)
feed.apply(ordinary, to: removed)
check(state(removed) == nil && feed.pendingActions[removed] == nil, "late plan cannot resurrect removed row")

let failing = feed.begin(title: "fixture step-two failure")
feed.apply(ordinary, to: failing)
let beforeFailure = executed.count
feed.confirm(failing)
feed.succeeded(failing, announce: "One complete")
check(executed.count == beforeFailure + 2, "failure fixture starts first two steps sequentially")
feed.failed(failing, error: "Fixture action two failed")
check(state(failing) == .failed && executed.count == beforeFailure + 2, "step-two error prevents step three")
check(row(failing).messages.contains(where: { $0.contains("Stopped at step 2 of 3") }), "batch error reports exact stop point")
feed.succeeded(failing, announce: "Late second result")
feed.confirm(failing)
check(state(failing) == .failed && executed.count == beforeFailure + 2, "late result after step-two failure cannot resume third")

let runningCancel = feed.begin(title: "fixture running cancellation")
feed.apply(ordinary, to: runningCancel)
feed.confirm(runningCancel)
let beforeRunningCancel = executed.count
feed.cancel(runningCancel)
feed.succeeded(runningCancel, announce: "Late first result")
check(state(runningCancel) == .cancelled && executed.count == beforeRunningCancel, "cancelled running batch never advances on late success")

// Invalid nested and scalar form values stay editable and never become a confirmable batch.
let typedSchema: [String: Any] = ["type": "object", "required": ["count", "enabled"],
    "properties": ["count": ["type": "integer"], "enabled": ["type": "boolean"]], "additionalProperties": false]
ComposioStore.shared.toolSchemas["FIXTURE_TYPED"] = typedSchema
let typedInput = InputBuilder.inputRequest(tool: "FIXTURE_TYPED", label: "Typed form", args: [:], ip: typedSchema, missing: ["count", "enabled"])
let typed = feed.begin(title: "invalid typed form")
feed.apply(plan(["inputRequest": typedInput, "proposedWriteActions": [local("After typed form")]]), to: typed)
feed.setInputDraft(typed, key: "count", value: "wrong")
feed.setInputDraft(typed, key: "enabled", value: "also-wrong")
feed.submitInput(typed)
check(state(typed) == .needsInput && row(typed).errorText != nil && feed.pendingActions[typed] == nil,
      "invalid typed form stays editable with an error before confirmation")
feed.setInputDraft(typed, key: "count", value: "2")
feed.setInputDraft(typed, key: "enabled", value: "true")
feed.submitInput(typed)
check(state(typed) == .pendingConfirm && feed.pendingActions[typed]?.count == 2,
      "corrected form retains following step and reaches review")
ComposioStore.shared.toolSchemas["FIXTURE_TYPED"] = nil
let prior = executed.count
feed.confirm(typed)
check(state(typed) == .failed && executed.count == prior, "missing schema at confirmation blocks execution")
let missing = feed.begin(title: "missing tool schema")
feed.apply(plan(["proposedWriteActions": [["label": "Missing schema", "action": ["type": "composio", "tool": "FIXTURE_ABSENT", "arguments": [:]]]]]), to: missing)
check(state(missing) == .failed && feed.pendingActions[missing] == nil, "missing schema cannot produce a confirmation card")

print("\(assertions) JARVIS component assertions passed. Native actions not covered by this harness.")
'''
client_methods = between(source('ComposioClient.swift'), '    private func retyped(', '    /// A non-empty error string')
client_fixture = r'''
enum ComposioError: Error { case toolFailed(String, String) }
final class ComposioStore {
    static let shared = ComposioStore()
    var toolSchemas: [String: [String: Any]] = [:]
''' + client_methods + '\n}\n'
code = stubs + client_fixture + actions + models + '\nenum Pipeline {\n' + pipeline + '\n}\n' + feed + helpers + probes
code = code.replace('UserDefaults.standard', 'AuditDefaults.shared')
with tempfile.TemporaryDirectory(prefix='verba-feed-regression-') as tmp:
    fixture = Path(tmp) / 'main.swift'
    fixture.write_text(code)
    binary = Path(tmp) / 'feed-tests'
    build = subprocess.run(['swiftc', '-swift-version', '5', str(fixture), '-o', str(binary)], capture_output=True, text=True)
    if build.returncode:
        print(build.stdout + build.stderr)
        raise SystemExit(build.returncode)
    result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=45)
    print(result.stdout, end='')
    if result.returncode:
        print(result.stderr)
    raise SystemExit(result.returncode)
