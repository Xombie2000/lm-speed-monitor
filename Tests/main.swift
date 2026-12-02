import Foundation

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

var passed = 0
var failed = 0

func test(_ name: String, _ body: () throws -> Void) {
    do {
        try body()
        passed += 1
        print("PASS  \(name)")
    } catch {
        failed += 1
        print("FAIL  \(name): \(error)")
    }
}

func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else { throw TestFailure(description: message) }
}

func expectNear(_ actual: Double?, _ expected: Double, tolerance: Double = 0.000_001) throws {
    guard let actual else { throw TestFailure(description: "Expected \(expected), got nil") }
    try expect(abs(actual - expected) <= tolerance, "Expected \(expected), got \(actual)")
}

func sample(
    speed: Double,
    prompt: Int? = 100,
    generated: Int? = 20,
    total: Int? = 120,
    ttft: Double? = 0.25,
    model: String? = "test-model",
    timestamp: Date = Date(timeIntervalSince1970: 1_700_000_000)
) -> GenerationSample {
    GenerationSample(
        timestamp: timestamp,
        tokensPerSecond: speed,
        promptTokens: prompt,
        generatedTokens: generated,
        totalTokens: total,
        timeToFirstToken: ttft,
        modelName: model
    )
}

test("parses exact LM Studio JSON statistics") {
    let json = #"{"type":"prediction","payload":{"stats":{"totalTokensCount":12419,"predictedTokensCount":195,"timeToFirstTokenSec":4.387,"tokensPerSecond":104.7491543316068,"promptTokensCount":12224}}}"#
    let result = LMStatsParser.parseJSONLine(json)
    try expectNear(result?.tokensPerSecond, 104.7491543316068)
    try expect(result?.promptTokens == 12_224, "Incorrect prompt count")
    try expect(result?.generatedTokens == 195, "Incorrect generated count")
    try expect(result?.totalTokens == 12_419, "Incorrect total count")
    try expectNear(result?.timeToFirstToken, 4.387)
}

test("parses reordered and string-valued JSON fields") {
    let json = #"{"stats":{"promptTokensCount":"50", "tokensPerSecond":"88.25", "timeToFirstTokenSec":"0.45", "predictedTokensCount":"25", "totalTokensCount":"75"}}"#
    let result = LMStatsParser.parseJSONLine(json)
    try expectNear(result?.tokensPerSecond, 88.25)
    try expect(result?.promptTokens == 50, "String prompt count was not parsed")
    try expect(result?.generatedTokens == 25, "String generated count was not parsed")
    try expectNear(result?.timeToFirstToken, 0.45)
}

test("parses aliases, prefixes, and nested model names") {
    let line = #"LM Studio output: {"event":{"metrics":{"tokens_per_second":71.5,"context_tokens":4096,"completion_tokens_count":128,"ttft":0.3},"model":{"model_display_name":"Nemotron Lightning"}}}"#
    let result = LMStatsParser.parseJSONLine(line)
    try expectNear(result?.tokensPerSecond, 71.5)
    try expect(result?.promptTokens == 4_096, "Context alias was not parsed")
    try expect(result?.generatedTokens == 128, "Completion alias was not parsed")
    try expect(result?.modelName == "Nemotron Lightning", "Nested model name was not parsed")
}

test("rejects JSON without real speed statistics") {
    try expect(LMStatsParser.parseJSONLine(#"{"promptTokensCount":42}"#) == nil, "Missing speed should be rejected")
    try expect(LMStatsParser.parseJSONLine("not JSON") == nil, "Invalid JSON should be rejected")
}

test("parses legacy multiline text regardless of field order") {
    let text = """
    Prediction stats {
      totalTokensCount : 12419,
      timeToFirstTokenSec=4.387
      promptTokensCount: 12224
      tokensPerSecond : 104.7491543316068
      predictedTokensCount: 195
    }
    """
    let result = LMStatsParser.parseTextBlock(text)
    try expectNear(result?.tokensPerSecond, 104.7491543316068)
    try expect(result?.promptTokens == 12_224, "Legacy prompt count incorrect")
    try expect(result?.generatedTokens == 195, "Legacy generated count incorrect")
    try expect(result?.totalTokens == 12_419, "Legacy total count incorrect")
}

test("prefers display name when parsing lms ps JSON") {
    let output = #"[{"identifier":"publisher/model-file.gguf","displayName":"Nemotron Lightning","modelKey":"nemotron"}]"#
    try expect(LMStatsParser.modelName(fromProcessOutput: output) == "Nemotron Lightning", "Display name was not preferred")
}

test("formats UI values consistently") {
    try expect(ValueFormat.speed(104.749) == "104.7", "Speed rounding changed")
    try expect(ValueFormat.count(12_224) == "12.2K", "Count abbreviation changed")
    try expect(ValueFormat.duration(0.388) == "388 ms", "Sub-second duration formatting changed")
    try expect(ValueFormat.duration(2.326) == "2.33 s", "Second duration formatting changed")
}

test("builds a ChatGPT-ready report with exact values and provenance") {
    let history = [
        sample(speed: 115.716924, prompt: 6_882, generated: 56, total: 6_938, ttft: 2.742),
        sample(speed: 119.722508, prompt: 54, generated: 1_178, total: 1_232, ttft: 0.213)
    ]
    let report = ComparisonReportBuilder.build(
        history: history,
        generationsObserved: 2,
        displayModelName: "nvidia-nemotron"
    )
    try expect(report.contains("**Model:** nvidia-nemotron"), "Model missing from report")
    try expect(report.contains("**Latest tokens/sec:** 119.722508"), "Exact speed missing from report")
    try expect(report.contains("117.719716 tokens/sec"), "Rolling average is incorrect")
    try expect(report.contains("not estimated"), "Measurement provenance missing")
    try expect(report.contains("| 2 | 119.722508 | 54 | 1178 | 1232 | 0.213 s |"), "History table row is incorrect")
}

test("comparison report includes only the latest ten runs with correct numbering") {
    let history = (1...12).map { sample(speed: Double($0)) }
    let report = ComparisonReportBuilder.build(
        history: history,
        generationsObserved: 42,
        displayModelName: "test-model"
    )
    try expect(!report.contains("| 32 |"), "Report included more than ten runs")
    try expect(report.contains("| 33 | 3.000000"), "First recent run number is incorrect")
    try expect(report.contains("| 42 | 12.000000"), "Last recent run number is incorrect")
    try expect(report.contains("Rolling average (last 10)"), "Average sample count is incorrect")
}

test("comparison report represents missing optional metrics safely") {
    let report = ComparisonReportBuilder.build(
        history: [sample(speed: 50, prompt: nil, generated: nil, total: nil, ttft: nil)],
        generationsObserved: 1,
        displayModelName: "LM Studio"
    )
    try expect(report.contains("**Prompt/context tokens:** —"), "Missing prompt count was not represented")
    try expect(report.contains("| 1 | 50.000000 | — | — | — | — |"), "Missing table metrics were not represented")
}

test("legacy preferences migrate without overwriting current values") {
    let suffix = UUID().uuidString
    let currentSuite = "tests.current.\(suffix)"
    let legacySuite = "tests.legacy.\(suffix)"
    guard let current = UserDefaults(suiteName: currentSuite),
          let legacy = UserDefaults(suiteName: legacySuite) else {
        throw TestFailure(description: "Could not create isolated UserDefaults suites")
    }
    defer {
        current.removePersistentDomain(forName: currentSuite)
        legacy.removePersistentDomain(forName: legacySuite)
    }

    legacy.set(Data("history".utf8), forKey: "history")
    legacy.set(27, forKey: "observed")
    legacy.set(true, forKey: "alwaysOnTop")
    current.set(false, forKey: "alwaysOnTop")

    PreferencesMigration.migrateIfNeeded(
        current: current,
        keys: ["history", "observed", "alwaysOnTop"],
        legacyDomains: [legacySuite]
    )

    try expect(current.data(forKey: "history") == Data("history".utf8), "History was not migrated")
    try expect(current.integer(forKey: "observed") == 27, "Observed count was not migrated")
    try expect(current.bool(forKey: "alwaysOnTop") == false, "Existing preference was overwritten")
}

test("reconnect backoff grows, caps, and resets") {
    var backoff = ReconnectBackoff()
    let delays = (0..<7).map { _ in backoff.nextDelay() }
    try expect(delays == [2, 4, 8, 15, 30, 30, 30], "Unexpected reconnect sequence: \(delays)")
    backoff.reset()
    try expect(backoff.nextDelay() == 2, "Backoff did not reset")
}

test("CLI candidate selection preserves priority") {
    let candidates = ["/missing/lms", "/preferred/lms", "/later/lms"]
    let selected = LMSCLIResolver.firstExecutable(in: candidates) { path in
        path == "/preferred/lms" || path == "/later/lms"
    }
    try expect(selected == "/preferred/lms", "CLI discovery priority changed")
}


// Bionic-specific tests

test("parses Bionic ps --json with displayName and engine") {
    let output = #"[{"type":"llm","modelKey":"qwen/qwen3.6-35b-a3b","format":"safetensors","displayName":"Qwen3.6 35B A3B","publisher":"qwen","engine":"splash","status":"idle","indexedModelIdentifier":"qwen/qwen3.6-35b-a3b"}]"#
    let name = LMStatsParser.modelName(fromProcessOutput: output)
    try expect(name == "Qwen3.6 35B A3B", "Bionic displayName not parsed: got \(name ?? "nil")")
}

test("parses Bionic ps --json with modelKey when displayName is absent") {
    let output = #"[{"type":"llm","modelKey":"meta-llama/Llama-3.1-8B","engine":"splash","status":"idle","indexedModelIdentifier":"meta-llama/Llama-3.1-8B"}]"#
    let name = LMStatsParser.modelName(fromProcessOutput: output)
    try expect(name == "Llama-3.1-8B", "Bionic modelKey fallback failed: got \(name ?? "nil")")
}

test("parses Bionic JSON stats with nested payload") {
    let json = "{\"type\":\"prediction\",\"payload\":{\"stats\":{\"totalTokensCount\":8432,\"predictedTokensCount\":128,\"timeToFirstTokenSec\":1.82,\"tokensPerSecond\":70.56,\"promptTokensCount\":8304}}}"
    let result = LMStatsParser.parseJSONLine(json)
    try expectNear(result?.tokensPerSecond, 70.56)
    try expect(result?.promptTokens == 8_304, "Bionic prompt count mismatch")
    try expect(result?.generatedTokens == 128, "Bionic generated count mismatch")
    try expectNear(result?.timeToFirstToken, 1.82)
}

test("parses Bionic JSON stats with alternative field names") {
    let json = "{\"type\":\"prediction\",\"payload\":{\"stats\":{\"tokensPerSecond\":55.3,\"promptTokensCount\":4096,\"generatedTokensCount\":64,\"totalTokensCount\":4160,\"ttft\":0.15}}}"
    let result = LMStatsParser.parseJSONLine(json)
    try expectNear(result?.tokensPerSecond, 55.3)
    try expect(result?.promptTokens == 4_096, "Bionic prompt count with generatedTokensCount")
    try expect(result?.generatedTokens == 64, "Bionic generatedTokensCount alias")
    try expect(result?.totalTokens == 4_160, "Bionic totalTokensCount")
}

test("comparison report uses generic provenance text") {
    let report = ComparisonReportBuilder.build(
        history: [sample(speed: 80.0, prompt: 1000, generated: 50, total: 1050, ttft: 0.5)],
        generationsObserved: 1,
        displayModelName: "Qwen3.6 35B A3B"
    )
    try expect(!report.contains("LM Studio"), "Report should not hardcode LM Studio")
    try expect(report.contains("Local Model Inference Benchmark"), "Generic benchmark title missing")
    try expect(report.contains("**Model:** Qwen3.6 35B A3B"), "Model name missing from report")
}

print("\n\(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
