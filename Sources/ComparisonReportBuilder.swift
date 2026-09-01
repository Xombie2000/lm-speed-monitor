import Foundation

enum ComparisonReportBuilder {
    static func build(
        history: [GenerationSample],
        generationsObserved: Int,
        displayModelName: String
    ) -> String {
        guard let latest = history.last else {
            return "## LM Studio Inference Benchmark\n\nNo generations have been captured yet."
        }

        func exactSpeed(_ value: Double?) -> String {
            guard let value else { return "—" }
            return String(format: "%.6f", value)
        }

        func exactCount(_ value: Int?) -> String {
            value.map(String.init) ?? "—"
        }

        func exactDuration(_ value: Double?) -> String {
            guard let value else { return "—" }
            return String(format: "%.3f s", value)
        }

        let recent = Array(history.suffix(10))
        let average = recent.reduce(0) { $0 + $1.tokensPerSecond } / Double(recent.count)
        let firstRun = max(1, generationsObserved - recent.count + 1)
        let rows = recent.enumerated().map { offset, sample in
            "| \(firstRun + offset) | \(exactSpeed(sample.tokensPerSecond)) | \(exactCount(sample.promptTokens)) | \(exactCount(sample.generatedTokens)) | \(exactCount(sample.totalTokens)) | \(exactDuration(sample.timeToFirstToken)) |"
        }.joined(separator: "\n")

        let timestamp = ISO8601DateFormatter().string(from: latest.timestamp)
        return """
        ## LM Studio Inference Benchmark

        - **Model:** \(displayModelName)
        - **Latest tokens/sec:** \(exactSpeed(latest.tokensPerSecond))
        - **Rolling average (last \(recent.count)):** \(exactSpeed(average)) tokens/sec
        - **Prompt/context tokens:** \(exactCount(latest.promptTokens))
        - **Generated tokens:** \(exactCount(latest.generatedTokens))
        - **Total tokens:** \(exactCount(latest.totalTokens))
        - **Time to first token:** \(exactDuration(latest.timeToFirstToken))
        - **Generations observed:** \(generationsObserved)
        - **Captured:** \(timestamp)
        - **Measurement source:** LM Studio `tokensPerSecond` from `lms log stream --source model --filter output --stats` (not estimated)

        ### Recent generations

        | Run | Tokens/sec | Context | Generated | Total | TTFT |
        |---:|---:|---:|---:|---:|---:|
        \(rows)
        """
    }
}
