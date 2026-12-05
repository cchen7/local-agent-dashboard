import Foundation

/// SEC-8 / SPEC §12.2: make a display copy of text with common credentials hidden.
public enum SecretMasker {
    package static let placeholder = "••••••"
    private static let tokens = try? NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_])(?:sk-[A-Za-z0-9_-]{16,}|(?:ghp_|github_pat_)[A-Za-z0-9_]{20,}|AKIA[A-Z0-9]{16}(?![A-Za-z0-9_])|xox[bp]-[A-Za-z0-9-]{12,})"#
    )
    private static let assignments = try? NSRegularExpression(
        pattern: #"(?m)^[ \t]*(?:export[ \t]+)?([A-Za-z_][A-Za-z0-9_]*)[ \t]*=[ \t]*"#
    )
    private static let privateKeyMarkers = try? NSRegularExpression(
        pattern: #"-----(BEGIN|END) ((?:[A-Z0-9-]+ )*PRIVATE KEY)-----"#
    )
    private static let approvalHeaders = try? NSRegularExpression(
        pattern: #"(?im)(?<![A-Za-z0-9_-])(?:authorization|proxy-authorization|cookie|set-cookie)[ \t]*:[ \t]*([^\r\n]+)"#
    )
    /// Shared with stored index redaction: changing it changes what a redacted index keeps.
    package static let sensitiveSuffixes = ["KEY", "TOKEN", "SECRET", "PASSWORD"]

    /// Return the original text if no known pattern matched. No files are read
    /// or changed. Callers should apply this to raw text before formatting it.
    public static func mask(_ text: String) -> String {
        applyingMask(to:text,ranges:maskingRanges(in:text))
    }

    /// Approval text can contain a serialized header map, credential record
    /// or another JSON string. Apply the same projection before any spool write.
    package static func approvalText(_ text: String) -> String { approvalText(text,depth:0) }

    package static func approvalArguments(_ object: [String:Any]) -> Any {
        approvalProjection(object,depth:0).value
    }

    private static func approvalText(_ text: String, depth: Int) -> String {
        guard let first = text.utf8.first(where: { ![9,10,13,32].contains($0) }), first == 0x7B || first == 0x5B,
              let value = try? JSONSerialization.jsonObject(with:Data(text.utf8)) else {
            guard let approvalHeaders else { return placeholder }
            let range = NSRange(text.startIndex...,in:text)
            let fields = approvalHeaders.matches(in:text,range:range).map { $0.range(at:1) }
            return applyingMask(to:text,ranges:maskingRanges(in:text)+fields)
        }
        let safe = approvalProjection(value,depth:depth)
        guard safe.changed else { return text }
        guard let data = try? JSONSerialization.data(withJSONObject:safe.value,options:[.sortedKeys,.fragmentsAllowed])
        else { return placeholder }
        return String(decoding:data,as:UTF8.self)
    }

    private static func approvalProjection(_ value: Any, depth: Int) -> (value: Any, changed: Bool) {
        guard depth < 32 else { return (placeholder,true) }
        if let text = value as? String {
            let safe = approvalText(text,depth:depth+1)
            return (safe,!safe.utf8.elementsEqual(text.utf8))
        }
        if let array = value as? [Any] {
            let parts = array.map { approvalProjection($0,depth:depth+1) }
            return (parts.map(\.value),parts.contains(where:\.changed))
        }
        guard let object = value as? [String:Any] else { return (value,false) }
        let namedCredential = object.contains {
            $0.key.lowercased() == "name" && ($0.value as? String).map(approvalCredentialName) == true
        }
        var result: [String:Any] = [:], changed = false
        for (key, field) in object {
            if mask(key) != key { changed = true }
            else if !(field is NSNull), approvalCredentialName(key) || (namedCredential && key.lowercased() == "value") {
                result[key] = placeholder
                changed = changed || (field as? String) != placeholder
            } else {
                let safe = approvalProjection(field,depth:depth+1)
                result[key] = safe.value
                changed = changed || safe.changed
            }
        }
        return (result,changed)
    }

    private static func approvalCredentialName(_ key: String) -> Bool {
        let name = String(decoding:key.utf8.filter {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        },as:UTF8.self).uppercased()
        return ["AUTHORIZATION","PROXYAUTHORIZATION","COOKIE","SETCOOKIE"].contains(name)
            || sensitiveSuffixes.contains { name.hasSuffix($0) }
    }

    // UTF-16 ranges, which may overlap. The diff preview uses them to mask
    // a secret spanning source lines without renumbering the display rows.
    package static func maskingRanges(in text: String) -> [NSRange] {
        guard !text.isEmpty else { return [] }
        let utf16 = text as NSString
        let whole = NSRange(location: 0, length: utf16.length)
        guard let tokens, let assignments, let privateKeyMarkers else { return [whole] }
        var matches = tokens.matches(in: text, range: whole).map(\.range)

        var valueEnd = 0
        for assignment in assignments.matches(in: text, range: whole) where assignment.range.location >= valueEnd {
            let name = utf16.substring(with: assignment.range(at: 1)).uppercased()
            guard sensitiveSuffixes.contains(where: name.hasSuffix),
                  let value = assignmentValue(in: utf16, from: NSMaxRange(assignment.range)) else { continue }
            matches.append(value)
            valueEnd = NSMaxRange(value)
        }

        var openLabels: [String] = []
        var blockStart = 0
        for marker in privateKeyMarkers.matches(in: text, range: whole) {
            let label = utf16.substring(with: marker.range(at: 2))
            if utf16.substring(with: marker.range(at: 1)) == "BEGIN" {
                if openLabels.isEmpty { blockStart = marker.range.location }
                openLabels.append(label)
            } else if openLabels.last == label {
                openLabels.removeLast()
                if openLabels.isEmpty {
                    matches.append(NSRange(location: blockStart, length: NSMaxRange(marker.range) - blockStart))
                }
            }
        }
        if !openLabels.isEmpty {
            matches.append(NSRange(location: blockStart, length: whole.length - blockStart))
        }

        return matches
    }

    package static func applyingMask(to text: String, ranges: [NSRange]) -> String {
        guard !ranges.isEmpty else { return text }
        // All detectors see the raw text. Merge their ranges before replacing
        // so an assignment containing a recognized token is masked only once.
        let matches = ranges.sorted { $0.location < $1.location }
        let utf16 = text as NSString
        var output = ""
        var end = 0
        for match in matches {
            if match.location >= end {
                output += utf16.substring(with: NSRange(location: end, length: match.location - end))
                output += placeholder
            }
            end = max(end, NSMaxRange(match))
        }
        output += utf16.substring(from: end)
        return output
    }

    private static func assignmentValue(in text: NSString, from start: Int) -> NSRange? {
        guard start < text.length else { return nil }
        let first = text.character(at: start)
        let quoted = first == 0x22 || first == 0x27 || first == 0x60
        let valueStart = quoted ? start + 1 : start
        var cursor = valueStart
        var precededBySpace = true
        var lastValueEnd = valueStart
        while cursor < text.length {
            let unit = text.character(at: cursor)
            if quoted {
                if unit == first { break }
            } else if isLineBreak(unit) || (unit == 0x23 && precededBySpace) {
                break
            }
            cursor += 1
            if unit == 0x5C, cursor < text.length {
                // Include one escaped character, or a continued CRLF, in the value.
                if text.character(at: cursor) == 0x0D, cursor + 1 < text.length,
                   text.character(at: cursor + 1) == 0x0A {
                    cursor += 1
                }
                cursor += 1
                precededBySpace = false
            } else {
                precededBySpace = unit == 0x20 || unit == 0x09
            }
            if quoted || !precededBySpace { lastValueEnd = cursor }
        }
        guard lastValueEnd > valueStart else { return nil }
        return NSRange(location: valueStart, length: lastValueEnd - valueStart)
    }

    private static func isLineBreak(_ unit: unichar) -> Bool {
        switch unit {
        case 0x0A...0x0D, 0x85, 0x2028, 0x2029: true
        default: false
        }
    }
}
