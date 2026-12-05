import ADBridgeKit
import ADPrivacy
import Foundation

/// Passive display values from normalized approval details. This layer has
/// no hook, authorization, filesystem, or response operations.
public enum IslandApprovalDetails: Equatable, Sendable {
    case write(target: String, contents: String, truncated: Bool)
    public struct DiffRow: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case metadata, context, removal, addition }
        public let kind: Kind
        public let oldNumber, newNumber: Int?
        public let text: String
    }

    case diff([DiffRow], hasMore: Bool)
    case command(text: String, directory: String?)
    case mcp(server: String, tool: String, arguments: String, hasMore: Bool)
    case unavailable

    private static let maximumInput = 256 * 1024
    private static let diffLimit = 200
    private static let mcpLimit = 40
    private static let noNewline = #"\ No newline at end of file"#

    public static func command(_ text: String, directory: String?) -> Self {
        let size = text.utf8.count
        guard size > 0, size <= maximumInput, (directory?.utf8.count ?? 0) <= maximumInput-size else { return .unavailable }
        return .command(text:SecretMasker.mask(text),directory:directory.map(SecretMasker.mask))
    }

    public static func mcp(server: String, tool: String, argumentsJSON: String) -> Self {
        guard !server.isEmpty, !tool.isEmpty, server.utf8.count <= 256, tool.utf8.count <= 256,
              argumentsJSON.utf8.count <= maximumInput,
              let object = try? JSONSerialization.jsonObject(with:Data(argumentsJSON.utf8)) as? [String:Any],
              let formatted = try? JSONSerialization.data(withJSONObject:IndexSecretMasker.approvalArguments(object),
                                                          options:[.sortedKeys,.prettyPrinted,.withoutEscapingSlashes]) else {
            return .unavailable
        }
        let lines = String(decoding:formatted,as:UTF8.self).split(omittingEmptySubsequences:false,whereSeparator:\.isNewline)
        return .mcp(server:SecretMasker.mask(server),tool:SecretMasker.mask(tool),
                    arguments:lines.prefix(mcpLimit).joined(separator:"\n"),hasMore:lines.count>mcpLimit)
    }

    public static func unifiedDiff(_ diff: String) -> Self {
        guard diff.utf8.count <= maximumInput else { return .unavailable }
        var old = Side(), new = Side()
        var shown: [PendingRow] = []
        var hunk: Hunk?
        var rows = 0, valid = true
        var followsBody = false
        func append(_ row: PendingRow) {
            rows += 1
            if rows <= diffLimit { shown.append(row) }
        }
        let raw = diff as NSString
        raw.enumerateSubstrings(in:NSRange(location:0,length:raw.length),options:.byLines) { value, bounds, _, stop in
            guard let line = value else { valid = false; stop.pointee = true; return }
            let canMarkBody = followsBody
            followsBody = false
            if line == noNewline {
                guard canMarkBody else { valid = false; stop.pointee = true; return }
                append(.metadata(line,bounds:bounds))
            } else if var current = hunk, !current.finished {
                guard let kind = line.first, let row = current.consume(kind,body:String(line.dropFirst()),raw:bounds,
                                                                       old:&old,new:&new) else {
                    valid = false; stop.pointee = true; return
                }
                hunk = current
                followsBody = true
                append(row)
            } else if line.hasPrefix("@@ ") {
                guard let next = Hunk(line) else { valid = false; stop.pointee = true; return }
                hunk = next
                append(.metadata(next.heading,bounds:bounds))
            } else if let prefix = metadataPrefix(line) {
                // Paths and other free-form metadata are not source lines.
                // Keep the marker and omit its payload from this preview.
                append(.metadata(prefix,bounds:bounds,suffix:SecretMasker.placeholder))
            } else {
                valid = false; stop.pointee = true
            }
        }
        guard valid, hunk?.finished == true else { return .unavailable }

        // A private key or continued assignment can cross the preview cap.
        // Match against each full side without the diff prefixes, then
        // project the intersections into the display rows, not vice versa.
        let before = SecretMasker.maskingRanges(in:old.text)
        let after = SecretMasker.maskingRanges(in:new.text)
        let original = SecretMasker.maskingRanges(in:diff)
        let display = shown.map { row in
            let ranges = row.clipped(original,in:row.rawBounds)+row.clipped(before,in:row.oldBounds)
                + row.clipped(after,in:row.newBounds)
            let text = SecretMasker.applyingMask(to:row.text,ranges:ranges)
            return DiffRow(kind:row.kind,oldNumber:row.oldNumber,newNumber:row.newNumber,text:text+row.suffix)
        }
        return .diff(display,hasMore:rows>diffLimit)
    }

    private static func metadataPrefix(_ line: String) -> String? {
        return ["diff --git ","index ","--- ","+++ ","old mode ","new mode ","new file mode ","deleted file mode ",
                "rename from ","rename to ","similarity index "].first { line.hasPrefix($0) }
    }

    private struct Side {
        var text = ""
        var units = 0

        mutating func append(_ line: String) -> NSRange {
            let length = line.utf16.count
            let bounds = NSRange(location:units,length:length)
            text.append(line); text.append("\n")
            units += length+1
            return bounds
        }
    }

    private struct PendingRow {
        let kind: DiffRow.Kind
        let text: String
        let rawBounds: NSRange
        var suffix = ""
        var oldNumber, newNumber: Int?
        var oldBounds, newBounds: NSRange?

        static func metadata(_ prefix: String, bounds: NSRange, suffix: String = "") -> Self {
            .init(kind:.metadata,text:prefix,rawBounds:NSRange(location:bounds.location,length:prefix.utf16.count),suffix:suffix)
        }

        func clipped(_ ranges: [NSRange], in bounds: NSRange?) -> [NSRange] {
            guard let bounds else { return [] }
            return ranges.compactMap {
                let overlap = NSIntersectionRange($0,bounds)
                return overlap.length == 0 ? nil : NSRange(location:overlap.location-bounds.location,length:overlap.length)
            }
        }
    }

    private struct Hunk {
        private static let header = try? NSRegularExpression(
            pattern:#"^(@@ -([0-9]{1,9})(?:,([0-9]{1,9}))? \+([0-9]{1,9})(?:,([0-9]{1,9}))? @@)(?: .*)?$"#)
        let heading: String
        var oldNumber, newNumber, oldLeft, newLeft: Int
        var finished: Bool { oldLeft == 0 && newLeft == 0 }

        init?(_ line: String) {
            let s = line as NSString
            guard let m=Self.header?.firstMatch(in:line,range:NSRange(location:0,length:s.length)),
                  let old=Int(s.substring(with:m.range(at:2))),let new=Int(s.substring(with:m.range(at:4))) else { return nil }
            func count(_ i: Int) -> Int {
                let range=m.range(at:i)
                return range.location==NSNotFound ? 1 : (Int(s.substring(with:range)) ?? 0)
            }
            heading=s.substring(with:m.range(at:1))
            oldNumber=old; newNumber=new; oldLeft=count(3); newLeft=count(5)
            guard (old > 0 || oldLeft == 0), (new > 0 || newLeft == 0) else { return nil }
        }

        mutating func consume(_ prefix: Character, body: String, raw: NSRange,
                              old: inout Side, new: inout Side) -> PendingRow? {
            let kind: DiffRow.Kind
            switch prefix {
            case " ": kind = .context
            case "-": kind = .removal
            case "+": kind = .addition
            default: return nil
            }
            guard (kind == .addition || oldLeft > 0), (kind == .removal || newLeft > 0) else { return nil }
            var row = PendingRow(kind:kind,text:body,rawBounds:NSRange(location:raw.location+1,length:raw.length-1))
            if kind != .addition {
                row.oldNumber = oldNumber; row.oldBounds = old.append(body); oldNumber += 1; oldLeft -= 1
            }
            if kind != .removal {
                row.newNumber = newNumber; row.newBounds = new.append(body); newNumber += 1; newLeft -= 1
            }
            return row
        }
    }
}
