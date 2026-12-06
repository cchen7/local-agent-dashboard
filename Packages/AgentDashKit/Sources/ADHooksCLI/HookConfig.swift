#if !ADBRIDGE_EMBEDDED
import ADBridgeKit
#endif
import Foundation

/// Retain byte ranges so adding a hook does not reserialize unrelated JSON
/// (notably comments are not JSON, duplicate keys are ambiguous: refuse both).
private struct JSONSpan {
    var range: Range<Int>
    var fields: [String:JSONSpan]? = nil
    var items: [JSONSpan]? = nil
    var fieldRanges: [String:Range<Int>] = [:]
}
private struct SpanParser {
    let b: [UInt8]
    var at = 0
    mutating func ws() { while at < b.count, [9,10,13,32].contains(b[at]) { at += 1 } }
    mutating func string() throws -> Range<Int> {
        let start = at
        guard at < b.count && b[at] == 34 else { throw BridgeFailure.badConfiguration }
        at += 1
        while at < b.count {
            let c = b[at]; at += 1
            if c == 34 { return start..<at }
            if c == 92 { at += 1 }
        }
        throw BridgeFailure.badConfiguration
    }
    mutating func node(_ depth: Int = 0) throws -> JSONSpan {
        ws(); let start = at
        guard at < b.count && depth < 64 else { throw BridgeFailure.badConfiguration }
        if b[at] == 123 {
            at += 1; ws(); var fields: [String:JSONSpan] = [:], ranges: [String:Range<Int>] = [:]
            while at < b.count && b[at] != 125 {
                let keyRange = try string()
                guard let key = try JSONSerialization.jsonObject(with: Data(b[keyRange]),options:.fragmentsAllowed) as? String,
                      fields[key] == nil else { throw BridgeFailure.badConfiguration }
                ws(); guard at < b.count && b[at] == 58 else { throw BridgeFailure.badConfiguration }
                at += 1; let value = try node(depth+1); fields[key] = value
                ranges[key] = keyRange.lowerBound..<value.range.upperBound; ws()
                if at < b.count && b[at] == 44 { at += 1; ws() } else { break }
            }
            guard at < b.count && b[at] == 125 else { throw BridgeFailure.badConfiguration }; at += 1
            return .init(range:start..<at,fields:fields,fieldRanges:ranges)
        }
        if b[at] == 91 {
            at += 1; ws(); var items: [JSONSpan] = []
            while at < b.count && b[at] != 93 {
                items.append(try node(depth+1)); ws()
                if at < b.count && b[at] == 44 { at += 1; ws() } else { break }
            }
            guard at < b.count && b[at] == 93 else { throw BridgeFailure.badConfiguration }; at += 1
            return .init(range:start..<at,items:items)
        }
        if b[at] == 34 { let range = try string(); return .init(range:range) }
        while at < b.count && ![9,10,13,32,44,93,125].contains(b[at]) { at += 1 }
        guard at > start else { throw BridgeFailure.badConfiguration }
        return .init(range:start..<at)
    }
}
struct HookConfig {
    static let limit = 2*1024*1024
    let agent: BridgeAgent
    let installation: UUID?
    private(set) var data: Data
    private func root() throws -> JSONSpan {
        guard data.count <= Self.limit, (try JSONSerialization.jsonObject(with:data)) is [String:Any] else { throw BridgeFailure.badConfiguration }
        var p = SpanParser(b:Array(data)); let root = try p.node(); p.ws()
        guard p.at == data.count, root.fields != nil else { throw BridgeFailure.badConfiguration }
        if agent == .copilot, let version = root.fields?["version"] {
            guard data[version.range] == Data("1".utf8) else { throw BridgeFailure.unsupported }
        }
        if let h = root.fields?["hooks"], h.fields == nil { throw BridgeFailure.badConfiguration }
        return root
    }
    init(agent: BridgeAgent, existing: Data?, installation: UUID?) throws {
        self.agent=agent; self.data=existing ?? Data((agent == .copilot ? "{\"version\":1}\n" : "{}\n").utf8)
        self.installation = installation
        _ = try root()
    }
    static func command(_ agent: BridgeAgent, _ event: String) -> String {
        #""$HOME/.agent-dashboard/bin/adb-hook" --agent "# + agent.rawValue + " --event " + event
    }
    static func entry(_ agent: BridgeAgent, _ event: String, installation: UUID) -> [String:Any] {
        let cmd = Self.command(agent,event) + " --installation " + installation.uuidString
        // Codex CLI reads the same matcher-group shape as Claude Code.
        if agent != .copilot { return ["hooks":[["type":"command","command":cmd]]] }
        return ["type":"command","bash":cmd]
    }
    private func serialized(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject:value, options:[.sortedKeys,.withoutEscapingSlashes,.fragmentsAllowed]),as:UTF8.self)
    }
    private mutating func append(_ value: String, into parent: JSONSpan) {
        let hasValues = !(parent.items?.isEmpty ?? parent.fields?.isEmpty ?? true)
        data.insert(contentsOf: ((hasValues ? ", " : "") + value).utf8,at:parent.range.upperBound-1)
    }
    private struct Owned {
        let array: JSONSpan
        let index: Int
        var fieldOnly: (JSONSpan,String)? = nil
        var modified = false
        var foreign = false
    }
    private func owned(_ event: String) throws -> [Owned] {
        let r = try root()
        guard let a = r.fields?["hooks"]?.fields?[event] else { return [] }
        guard let items = a.items else { throw BridgeFailure.badConfiguration }
        let key = agent == .copilot ? "bash" : "command"
        let prefix = Self.command(agent,event)
        // The pre-release unversioned shape and another registration's exact
        // command are recognizable, but never owned by this receipt.
        func ownership(_ entry: JSONSpan) -> Bool? {
            guard let command = stringValue(entry,key) else { return nil }
            if command == prefix { return false }
            let marker = prefix + " --installation "
            guard command.hasPrefix(marker), let id = UUID(uuidString:String(command.dropFirst(marker.count))) else { return nil }
            return id == installation
        }
        var result:[Owned]=[]
        for (i, item) in items.enumerated() {
            if agent == .copilot {
                if let matches = ownership(item) {
                    if !matches { result.append(.init(array:a,index:i,foreign:true)); continue }
                    let exact = item.fields?.keys.sorted() == ["bash","type"] && stringValue(item,"type") == "command"
                    if exact { result.append(.init(array:a,index:i)) }
                    else if stringValue(item,"powershell")?.isEmpty == false && stringValue(item,"type") == "command" {
                        result.append(.init(array:a,index:i,fieldOnly:(item,"bash"),modified:true))
                    } else { result.append(.init(array:a,index:i,modified:true)) }
                }
            } else if let inner = item.fields?["hooks"], let hooks = inner.items {
                for (j,h) in hooks.enumerated() {
                    guard let matches = ownership(h) else { continue }
                    if !matches { result.append(.init(array:inner,index:j,foreign:true)); continue }
                    let exact = h.fields?.keys.sorted() == ["command","type"] && stringValue(h,"type") == "command"
                    if !exact { result.append(.init(array:inner,index:j,modified:true)) }
                    else if hooks.count == 1 && item.fields?.count == 1 { result.append(.init(array:a,index:i)) }
                    else { result.append(.init(array:inner,index:j)) }
                }
            }
        }
        return result
    }
    private func stringValue(_ item:JSONSpan,_ key:String) -> String? {
        guard let span=item.fields?[key] else {return nil}
        return (try? JSONSerialization.jsonObject(with:Data(data[span.range]),options:.fragmentsAllowed)) as? String
    }
    func managedCount() throws -> Int { try agent.callbacks.reduce(0) { try $0 + owned($1).count } }
    func has(_ event: String) throws -> Bool { try owned(event).contains { !$0.foreign } }
    /// The original callbacks are present exactly once and unmodified; a later
    /// callback is either absent (an older registration) or present the same way.
    func namesInstalled() throws -> Bool { try agent.callbacks.allSatisfy { name in
        let rows=try owned(name)
        if rows.isEmpty { return !agent.requiredCallbacks.contains(name) }
        return rows.count == 1 && rows.first?.modified == false && rows.first?.foreign == false
    } }
    func missingCallbacks() throws -> [String] { try agent.callbacks.filter { try owned($0).isEmpty } }
    /// Adds the owned entry for each callback, or only for `names`.
    mutating func add(only names: [String]? = nil) throws {
        guard let installation else { throw BridgeFailure.unowned }
        if agent == .copilot, try root().fields?["version"] == nil {
            append("\"version\":1",into:try root())
        }
        if try root().fields?["hooks"] == nil { append("\"hooks\":{}",into:try root()) }
        for name in agent.callbacks where names?.contains(name) ?? true {
            let owners = try owned(name); guard owners.count < 2 else { throw BridgeFailure.unowned }
            if let owner=owners.first { if owner.modified || owner.foreign {throw BridgeFailure.unowned}; continue }
            guard let hooks = try root().fields?["hooks"] else { throw BridgeFailure.badConfiguration }
            let value = try serialized(Self.entry(agent,name,installation:installation))
            if let arr = hooks.fields?[name] { guard arr.items != nil else { throw BridgeFailure.badConfiguration }; append(value,into:arr) }
            else { append(try serialized(name) + ":[" + value + "]",into:hooks) }
        }
        _ = try root()
    }
    mutating func remove() throws {
        for name in agent.callbacks {
            let found = try owned(name).filter { !$0.foreign }
            guard found.count < 2 else { throw BridgeFailure.unowned }
            guard let o = found.first, let items = o.array.items else { continue }
            if let (object,key) = o.fieldOnly {
                let ranges=object.fieldRanges.values.sorted { $0.lowerBound < $1.lowerBound }
                guard let field=object.fieldRanges[key],let index=ranges.firstIndex(of:field),ranges.count>1 else {throw BridgeFailure.unowned}
                let range = index+1 < ranges.count ? field.lowerBound..<ranges[index+1].lowerBound : ranges[index-1].upperBound..<field.upperBound
                data.removeSubrange(range); continue
            }
            // Preserve any independently authored semantics on that object.
            // Claude has no second OS-specific command to keep independently:
            // ambiguous customized commands require manual reconciliation.
            guard !o.modified else {throw BridgeFailure.unowned}
            let range: Range<Int>
            if o.index+1 < items.count { range = items[o.index].range.lowerBound..<items[o.index+1].range.lowerBound }
            else if o.index > 0 { range = items[o.index-1].range.upperBound..<items[o.index].range.upperBound }
            else { range = items[o.index].range }
            data.removeSubrange(range)
        }
        _ = try root()
    }
}
