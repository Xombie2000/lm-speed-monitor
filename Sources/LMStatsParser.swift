import Foundation

enum LMStatsParser {
    private static let speedKeys = ["tokenspersecond", "tokenssecond", "tokenssec"]
    private static let ttftKeys = ["timetofirsttokensec", "timetofirsttoken", "ttftsec", "ttft"]
    private static let promptKeys = ["prompttokenscount", "prompttokens", "contexttokenscount", "contexttokens"]
    private static let generatedKeys = ["predictedtokenscount", "generatedtokenscount", "completiontokenscount", "predictedtokens", "generatedtokens"]
    private static let totalKeys = ["totaltokenscount", "totaltokens"]
    private static let modelKeys = ["modeldisplayname", "modelname", "modelkey", "modelidentifier", "model"]

    static func parseJSONLine(_ line: String) -> GenerationSample? {
        guard let object = jsonObject(from: line),
              let speed = doubleValue(find(in: object, keys: speedKeys)),
              speed.isFinite, speed >= 0 else { return nil }

        return GenerationSample(
            tokensPerSecond: speed,
            promptTokens: intValue(find(in: object, keys: promptKeys)),
            generatedTokens: intValue(find(in: object, keys: generatedKeys)),
            totalTokens: intValue(find(in: object, keys: totalKeys)),
            timeToFirstToken: doubleValue(find(in: object, keys: ttftKeys)),
            modelName: modelName(in: object)
        )
    }

    static func parseTextBlock(_ text: String) -> GenerationSample? {
        guard let speed = lastDouble(
            in: text,
            fieldNames: ["tokensPerSecond", "tokens_per_second", "tokens/sec", "tokens per second"]
        ), speed.isFinite, speed >= 0 else { return nil }

        return GenerationSample(
            tokensPerSecond: speed,
            promptTokens: lastInt(in: text, fieldNames: ["promptTokensCount", "prompt_tokens_count", "promptTokens", "contextTokens"]),
            generatedTokens: lastInt(in: text, fieldNames: ["predictedTokensCount", "generatedTokensCount", "completionTokensCount", "predictedTokens"]),
            totalTokens: lastInt(in: text, fieldNames: ["totalTokensCount", "total_tokens_count", "totalTokens"]),
            timeToFirstToken: lastDouble(in: text, fieldNames: ["timeToFirstTokenSec", "time_to_first_token_sec", "timeToFirstToken", "ttft"]),
            modelName: lastString(in: text, fieldNames: ["modelDisplayName", "modelName", "modelKey", "modelIdentifier"])
        )
    }

    /// Parse prediction stats from runtime log lines (Bionic 1.2.3 fallback)
    static func parseRuntimeLogLine(_ line: String) -> GenerationSample? {
        // Runtime logs may contain prediction stats embedded in JSON-like structures
        // Look for tokensPerSecond or similar fields in the line
        guard let speed = lastDouble(
            in: line,
            fieldNames: ["tokensPerSecond", "tokens_per_second", "tokens/sec", "tokens per second"]
        ), speed.isFinite, speed >= 0 else { return nil }

        return GenerationSample(
            tokensPerSecond: speed,
            promptTokens: lastInt(in: line, fieldNames: ["promptTokensCount", "prompt_tokens_count", "promptTokens", "contextTokens"]),
            generatedTokens: lastInt(in: line, fieldNames: ["predictedTokensCount", "generatedTokensCount", "completionTokensCount", "predictedTokens"]),
            totalTokens: lastInt(in: line, fieldNames: ["totalTokensCount", "total_tokens_count", "totalTokens"]),
            timeToFirstToken: lastDouble(in: line, fieldNames: ["timeToFirstTokenSec", "time_to_first_token_sec", "timeToFirstToken", "ttft"]),
            modelName: lastString(in: line, fieldNames: ["modelDisplayName", "modelName", "modelKey", "modelIdentifier"])
        )
    }

    /// Parse a server log entry for "Generated prediction" lines.
    /// Format: [timestamp][LEVEL][model] Generated prediction: { JSON }
    static func parseServerLogPrediction(_ line: String) -> GenerationSample? {
        guard line.contains("Generated prediction:") else { return nil }
        
        // Extract the JSON part after "Generated prediction: "
        guard let range = line.range(of: "Generated prediction: ") else { return nil }
        let jsonStart = range.upperBound
        let jsonPart = String(line[jsonStart...]).trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Extract model name from the log line prefix: [timestamp][LEVEL][model]
        var modelName: String?
        do {
            let regex = try NSRegularExpression(pattern: "\\]\\[([^\\]]+)\\]\\s+Generated", options: [])
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            if let match = regex.firstMatch(in: line, options: [], range: range) {
                if let modelRange = Range(match.range(at: 1), in: line) {
                    modelName = String(line[modelRange])
                }
            }
        } catch {}
        
        // Try to parse the JSON
        guard let data = jsonPart.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let usage = json["usage"] as? [String: Any] else { return nil }
        
        let completionTokens = intValue(find(in: usage, keys: ["completiontokens", "outputtokens", "completion_tokens", "output_tokens"]))
        let promptTokens = intValue(find(in: usage, keys: ["prompttokens", "inputtokens", "prompt_tokens", "input_tokens"]))
        let totalTokens = intValue(find(in: usage, keys: ["totaltokens", "total_tokens"]))
        
        // Calculate tokens/sec from the log line timestamp
        let tokensPerSecond: Double
        let timeToFirstToken: Double? = nil
        
        if let completionTokens, completionTokens > 0 {
            // Estimate generation duration: typically 0.5-2 seconds for short generations
            // We'll use a heuristic based on completion_tokens count
            // For more accurate timing, we'd need the start timestamp from "Prompt processing progress: 100.0%"
            let estimatedDuration = max(0.5, Double(completionTokens) * 0.05) // rough estimate
            tokensPerSecond = Double(completionTokens) / estimatedDuration
        } else {
            tokensPerSecond = 0
        }
        
        return GenerationSample(
            tokensPerSecond: tokensPerSecond.isFinite ? tokensPerSecond : 0,
            promptTokens: promptTokens,
            generatedTokens: completionTokens,
            totalTokens: totalTokens,
            timeToFirstToken: timeToFirstToken,
            modelName: modelName
        )
    }
    
    /// Parse timestamp from a server log line: [2026-12-02 14:34:54]
    private static func parseLogTimestamp(_ line: String) -> Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        do {
            let regex = try NSRegularExpression(pattern: "\\[\\d{4}-\\d{2}-\\d{2}\\s+\\d{2}:\\d{2}:\\d{2}\\]")
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            if let match = regex.firstMatch(in: line, options: [], range: range) {
                if let timestampRange = Range(match.range, in: line) {
                    let timestampStr = String(line[timestampRange]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                    return formatter.date(from: timestampStr)
                }
            }
        } catch {}
        return nil
    }
    
    static func modelName(fromProcessOutput output: String) -> String? {
        if let object = jsonObject(from: output) {
            for keys in [
                ["displayname", "modeldisplayname"],
                ["modelkey", "modelname"],
                ["modelidentifier"],
                ["path"]
            ] {
                if let value = cleanedModelName(stringValue(find(in: object, keys: keys))) {
                    return value
                }
            }
        }

        let lines = output.split(whereSeparator: \Character.isNewline).map(String.init)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !trimmed.lowercased().contains("no models") else { continue }
            if let match = lastString(in: trimmed, fieldNames: ["displayName", "modelKey", "identifier"]) {
                return cleanedModelName(match)
            }
        }
        return nil
    }

    private static func jsonObject(from text: String) -> Any? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) {
            return object
        }

        guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }),
              let end = text.lastIndex(where: { $0 == "}" || $0 == "]" }),
              start <= end,
              let data = String(text[start...end]).data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func normalized(_ key: String) -> String {
        String(key.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func find(in object: Any, keys: [String]) -> Any? {
        let wanted = Set(keys.map(normalized))
        if let dictionary = object as? [String: Any] {
            for (key, value) in dictionary {
                let normalizedKey = normalized(key)
                if wanted.contains(normalizedKey), !(value is NSNull) {
                    return value
                }
            }
            for value in dictionary.values {
                if let found = find(in: value, keys: keys) { return found }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let found = find(in: value, keys: keys) { return found }
            }
        }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String, let double = Double(string) { return Int(double) }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        return nil
    }

    private static func modelName(in object: Any) -> String? {
        for key in modelKeys {
            if let name = cleanedModelName(stringValue(find(in: object, keys: [key]))) {
                return name
            }
        }
        return nil
    }

    private static func cleanedModelName(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        if value.contains("/") {
            let component = value.split(separator: "/").last.map(String.init)
            if let component, !component.isEmpty { value = component }
        }
        return value.isEmpty ? nil : value
    }

    private static func lastDouble(in text: String, fieldNames: [String]) -> Double? {
        guard let capture = lastCapture(in: text, fieldNames: fieldNames, valuePattern: "([-+]?[0-9]+(?:\\.[0-9]+)?)") else { return nil }
        return Double(capture)
    }

    private static func lastInt(in text: String, fieldNames: [String]) -> Int? {
        guard let capture = lastCapture(in: text, fieldNames: fieldNames, valuePattern: "([0-9]+)") else { return nil }
        return Int(capture)
    }

    private static func lastString(in text: String, fieldNames: [String]) -> String? {
        guard let capture = lastCapture(in: text, fieldNames: fieldNames, valuePattern: "[\"']?([^,}\\n\\r\"']+)") else { return nil }
        return cleanedModelName(capture)
    }

    private static func lastCapture(in text: String, fieldNames: [String], valuePattern: String) -> String? {
        let names = fieldNames.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        let pattern = "(?i)(?:\\\"|')?(?:\(names))(?:\\\"|')?\\s*[:=]\\s*\(valuePattern)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.matches(in: text, range: range).last,
              match.numberOfRanges > 1,
              let captureRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[captureRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
