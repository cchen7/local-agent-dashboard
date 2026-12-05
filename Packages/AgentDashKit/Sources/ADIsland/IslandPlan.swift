import ADBridgeKit
import Foundation

/// Read-only display projection for a plan. The caller owns request identity
/// and consent; this value contains neither an action nor a response.
public struct IslandPlan: Sendable {
    public enum Column: Equatable, Sendable { case leading, center, trailing }
    public struct Row: Equatable, Sendable {
        public let header: Bool
        public fileprivate(set) var cells: [AttributedString]
    }
    public enum Block: Equatable, Sendable {
        case heading(Int, AttributedString)
        case paragraph(AttributedString, listDepth: Int, marker: String?)
        case code(String)
        case table(columns: [Column], rows: [Row])
    }

    public let blocks: [Block]
    public let isOversized: Bool

    public init(_ markdown: String) {
        isOversized = markdown.utf8.count > 256 * 1024
        guard !isOversized else { blocks = []; return }
        let safe = SecretMasker.mask(markdown)
        guard let parsed = try? AttributedString(markdown:safe,options:.init(interpretedSyntax:.full)) else {
            // Without a parsed comparison there is no way to detect
            // a partial raw mask at the edge of a markup run.
            blocks = safe == markdown ? [.paragraph(AttributedString(safe),listDepth:0,marker:nil)] : []
            return
        }
        let segments = Self.segments(parsed)
        let protected = SecretMasker.mask(Self.visibleText(segments))
        if safe != markdown {
            // Inspect the unmasked projection only in memory. An initial
            // mask can remove the identifier of a credential without
            // removing its formatted suffix. Never show a conflicting view.
            guard let raw = try? AttributedString(markdown:markdown,options:.init(interpretedSyntax:.full)) else {
                blocks = []; return
            }
            let original = Self.visibleText(Self.segments(raw))
            let expected = SecretMasker.mask(original)
            guard expected == original || expected == protected else { blocks = []; return }
        }
        let maskedSegments = segments.map { segment in
            let visible = String(segment.text.characters), masked = SecretMasker.mask(visible)
            return Segment(intent:segment.intent,text:masked == visible ? segment.text : AttributedString(masked))
        }
        // A key can span several blocks. If block-level masking would not
        // produce the full redaction, show only the masked plain-text copy.
        blocks = Self.visibleText(maskedSegments) == protected
            ? Self.project(maskedSegments) : [.paragraph(AttributedString(protected),listDepth:0,marker:nil)]
    }

    private struct Segment {
        let intent: PresentationIntent?
        var text: AttributedString
    }

    private static func visibleText(_ segments: [Segment]) -> String {
        segments.map { String($0.text.characters) }.joined(separator:"\n")
    }

    private static func segments(_ parsed: AttributedString) -> [Segment] {
        var result: [Segment] = []
        for run in parsed.runs {
            // Rebuild using only text and supported inline styles. Link,
            // image, and other attributes cannot reach the renderer.
            var display = AttributedString(String(parsed[run.range].characters))
            display.inlinePresentationIntent = run.inlinePresentationIntent?.intersection(
                [.stronglyEmphasized,.emphasized,.code,.strikethrough])
            if let last = result.indices.last, result[last].intent == run.presentationIntent {
                result[last].text.append(display)
            } else {
                result.append(.init(intent:run.presentationIntent,text:display))
            }
        }
        return result
    }

    private struct Table {
        let id: Int
        let columns: [Column]
        var rowID: Int?
        var rows: [Row] = []

        mutating func append(_ cell: Cell, text: AttributedString) {
            if rowID != cell.rowID {
                rowID = cell.rowID
                rows.append(.init(header:cell.header,cells:Array(repeating:AttributedString(),count:columns.count)))
            }
            rows[rows.count-1].cells[cell.column] = text
        }
    }

    private struct Cell {
        let tableID, rowID, column: Int
        let header: Bool
        let columns: [Column]

        init?(_ path: [PresentationIntent.IntentType]) {
            guard path.count == 3, case .tableCell(let column) = path[0].kind,
                  case .table(let alignment) = path[2].kind, alignment.indices.contains(column),
                  alignment.count <= 16 else { return nil }
            switch path[1].kind {
            case .tableHeaderRow: header = true
            case .tableRow: header = false
            default: return nil
            }
            self.column = column; tableID = path[2].identity; rowID = path[1].identity
            columns = alignment.map {
                switch $0.alignment {
                case .left: .leading
                case .right: .trailing
                case .center: .center
                @unknown default: .leading
                }
            }
        }
    }

    private static func project(_ segments: [Segment]) -> [Block] {
        var result: [Block] = []
        var seenItems: Set<Int> = []
        var table: Table?
        func finishTable() {
            if let table { result.append(.table(columns:table.columns,rows:table.rows)) }
            table = nil
        }
        for segment in segments {
            let path = segment.intent?.components ?? []
            let text = segment.text
            if let cell = Cell(path) {
                if table?.id != cell.tableID {
                    finishTable()
                    table = .init(id:cell.tableID,columns:cell.columns)
                }
                table?.append(cell,text:text)
                continue
            }
            finishTable()
            switch path.first?.kind {
            case .header(let level): result.append(.heading(level,text))
            case .codeBlock: result.append(.code(String(text.characters)))
            default:
                let depth = path.filter { $0.kind == .orderedList || $0.kind == .unorderedList }.count
                var marker: String?
                if let i = path.firstIndex(where:{ if case .listItem = $0.kind {true} else {false} }),
                   case .listItem(let ordinal) = path[i].kind, seenItems.insert(path[i].identity).inserted {
                    marker = path.dropFirst(i+1).first?.kind == .orderedList ? "\(ordinal)." : "•"
                }
                result.append(.paragraph(text,listDepth:depth,marker:marker))
            }
        }
        finishTable()
        return result
    }
}
