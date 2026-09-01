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

    static func modelName(fromProcessOutput output: String) -> String? {
        if let object = jsonObject(from: output) {
            for keys in [
                ["displayname", "modeldisplayname"],
                ["modelkey", "modelname"],
                ["identifier", "modelidentifier"],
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
            for (key, value) in dictionary where wanted.contains(normalized(key)) {
                if !(value is NSNull) { return value }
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
            let component = URL(fileURLWithPath: value).deletingPathExtension().lastPathComponent
            if !component.isEmpty { value = component }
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
