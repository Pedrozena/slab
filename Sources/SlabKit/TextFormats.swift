import Foundation

/// Converts settings to and from the plain text shown in the editor.
public enum TextFormats {
    /// Splits a command line the way a shell would for simple cases: whitespace separates
    /// arguments, single and double quotes group, and a backslash escapes the next character.
    public static func splitArguments(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inArgument = false
        var quote: Character?
        var escaping = false
        for character in text {
            if escaping {
                current.append(character)
                escaping = false
                inArgument = true
                continue
            }
            if character == "\\" && quote != "'" {
                escaping = true
                inArgument = true
                continue
            }
            if let open = quote {
                if character == open { quote = nil } else { current.append(character) }
                continue
            }
            if character == "\"" || character == "'" {
                quote = character
                inArgument = true
                continue
            }
            if character.isWhitespace {
                if inArgument {
                    result.append(current)
                    current = ""
                    inArgument = false
                }
                continue
            }
            current.append(character)
            inArgument = true
        }
        if inArgument { result.append(current) }
        return result
    }

    /// The inverse of `splitArguments`, quoting only where needed.
    public static func joinArguments(_ arguments: [String]) -> String {
        arguments.map { argument in
            if argument.isEmpty { return "''" }
            let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_=+./:,@%")
            if argument.unicodeScalars.allSatisfy({ safe.contains($0) }) { return argument }
            return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined(separator: " ")
    }

    /// Parses `NAME=value` lines. Blank lines and `#` comments are skipped, and quotes around a
    /// whole value are removed.
    public static func parseEnvironment(_ text: String) -> [EnvironmentVariable] {
        var result: [EnvironmentVariable] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let name = line[..<equals].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" {
                value = String(value.dropFirst().dropLast())
            }
            guard isValidVariableName(name) else { continue }
            result.append(EnvironmentVariable(name: name, value: value))
        }
        return result
    }

    public static func formatEnvironment(_ variables: [EnvironmentVariable]) -> String {
        variables.map { "\($0.name)=\($0.value)" }.joined(separator: "\n")
    }

    public static func isValidVariableName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, !CharacterSet.decimalDigits.contains(first) else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
        return name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// Comma or newline separated names, trimmed.
    public static func parseList(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
