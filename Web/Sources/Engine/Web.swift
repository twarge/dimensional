// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// What the page calls. Files go in by name, `web_build` reads and builds all of them, and the answer is a glTF binary,
// with a line of JSON about how it went. A drawing's sheet is worked out when it is asked for.
import DimensionalCore
import Foundation

nonisolated(unsafe) var files = [String: Data](), answer = Data(), said = Data()
let evaluator = Evaluator()

/// Runs what is asked at once, on the one thread there is.
final class Here: TaskExecutor, @unchecked Sendable {
    var waiting = [UnownedJob]()
    func enqueue(_ job: consuming ExecutorJob) { waiting.append(UnownedJob(job)) }
    func drain() { while !waiting.isEmpty { waiting.removeFirst().runSynchronously(on: asUnownedTaskExecutor()) } }
}
final class Kept<T>: @unchecked Sendable { var value: T?; var error: (any Error)? }
func now<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) throws -> T {
    let here = Here(), kept = Kept<T>()
    Task(executorPreference: here) { do { kept.value = try await work() } catch { kept.error = error } }
    here.drain()
    if let error = kept.error { throw error }
    guard let value = kept.value else { throw KernelError("The work did not end.") }
    return value
}

@_expose(wasm, "web_alloc") @_cdecl("web_alloc") public func webAlloc(_ n: Int) -> UnsafeMutableRawPointer { .allocate(byteCount: max(n, 1), alignment: 16) }
@_expose(wasm, "web_free") @_cdecl("web_free") public func webFree(_ p: UnsafeMutableRawPointer) { p.deallocate() }
@_expose(wasm, "web_file") @_cdecl("web_file") public func webFile(_ name: UnsafeRawPointer, _ n: Int, _ bytes: UnsafeRawPointer, _ m: Int) {
    files[String(decoding: UnsafeRawBufferPointer(start: name, count: n), as: UTF8.self)] = Data(bytes: bytes, count: m)
}
@_expose(wasm, "web_clear") @_cdecl("web_clear") public func webClear() { files = [:] }
/// Whether there is a picture. Either way `web_said` tells of it.
@_expose(wasm, "web_build") @_cdecl("web_build") public func webBuild() -> Int32 { hold = nil; return make { try DocumentPackage(files: files).contents() } }
func make(_ start: [String: Any] = [:], of read: () throws -> DocumentContents) -> Int32 {
    var told = start; let began = Date(); var made: Int32 = 0
    func ms(_ from: Date) -> Double { (Date().timeIntervalSince(from) * 1e4).rounded() / 10 }
    built = nil
    do {
        let read = try read()
        let done = try now { await evaluator.evaluate(settling: read, fileName: "document", solving: .apart) }
        let contents = done.contents, evaluation = done.evaluation
        answer = try picture(of: contents, evaluation); made = 1
        built = (contents, evaluation)
        told["errors"] = contents.features.compactMap { f in evaluation.states[f.id]?.error.map { "\(f.label): \($0)" } }
            + (done.isSettled ? [] : [DocumentContents.unsettledMates]) + valueProblems(contents, evaluation)
        told["volumes"] = contents.features.compactMap { f in evaluation.states[f.id]?.info.map { "\(f.name) \($0.volume)" } }
        told["drawings"] = contents.drawings.map(\.title)
        told["values"] = values(contents, evaluation)
        told["lists"] = contents.boms.lists.map { ["name": $0.name, "csv": contents.table(of: $0).csv(for: $0)] }
    } catch { told["error"] = error.localizedDescription }
    told["ms"] = ms(began)
    tell(told)
    return made
}

/// The named values and what each comes to, as `dimensional values` lists them (Headless.swift).
func values(_ contents: DocumentContents, _ evaluation: Evaluation) -> [[String: Any]] {
    let report = contents.valueReport(measuring: evaluation)
    return contents.valueScopeTitles.flatMap { scope, title in
        (report.scopes[scope]?.names ?? []).map { value in
            ["name": value.name, "in": scope == .document ? "" : title, "value": value.error ?? value.value, "bad": value.error != nil]
        }
    } + report.measured.map { ["name": $0.name, "in": "", "value": $0.value ?? $0.error ?? "", "bad": $0.value == nil] }
}

/// What is wrong with the values, a line each: `Headless.valueProblems`, the names that come to nothing, and the
/// sizes that do.
func valueProblems(_ contents: DocumentContents, _ evaluation: Evaluation) -> [String] {
    let report = contents.valueReport(measuring: evaluation)
    return contents.valueScopeTitles.flatMap { scope, title -> [String] in
        guard let told = report.scopes[scope] else { return [] }
        let named = Set(told.names.map(\.line))
        let said = told.names.compactMap { name in name.error.map { (name.line, $0) } } + told.problems.map { ($0.line, $0.message) }
            + told.answers.filter { $0.error && !named.contains($0.line) }.map { ($0.line, $0.text) }
        return said.sorted { $0.0 < $1.0 }.map { "\(scope == .document ? "Values" : "\(title)'s values"), line \($0.0 + 1): \($0.1)" }
    } + Set(report.formulas.values.compactMap { formula in formula.error.map { "\(formula.text): \($0)" } }).sorted()
}

/// The sheet of the drawing at `index`, as SVG, for `web_answer`.
@_expose(wasm, "web_sheet") @_cdecl("web_sheet") public func webSheet(_ index: Int32) -> Int32 {
    guard let (contents, evaluation) = built, contents.drawings.indices.contains(Int(index)) else { return 0 }
    let drawing = contents.drawings[Int(index)]
    guard let sources = try? now({ await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents) }) else { return 0 }
    let geometry = DrawingGeometry.build(drawing, sources: sources, values: contents.sheetValues(for: drawing, measuring: evaluation))
    answer = Data(drawing.rendered(geometry).svg().utf8)
    return 1
}
func give(_ data: Data, _ p: UnsafeMutableRawPointer) { data.withUnsafeBytes { if let b = $0.baseAddress { p.copyMemory(from: b, byteCount: $0.count) } } }
@_expose(wasm, "web_answer_size") @_cdecl("web_answer_size") public func webAnswerSize() -> Int { answer.count }
@_expose(wasm, "web_answer") @_cdecl("web_answer") public func webAnswer(_ p: UnsafeMutableRawPointer) { give(answer, p) }
@_expose(wasm, "web_said_size") @_cdecl("web_said_size") public func webSaidSize() -> Int { said.count }
@_expose(wasm, "web_said") @_cdecl("web_said") public func webSaid(_ p: UnsafeMutableRawPointer) { give(said, p) }
