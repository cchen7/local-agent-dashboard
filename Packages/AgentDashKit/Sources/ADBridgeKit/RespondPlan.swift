import Darwin
import Foundation

/// The profile from which the prepared launcher will run Claude. Never
/// derive a readable directory from the tool's callback arguments.
package struct RespondPlanDirectory: Codable, Equatable, Sendable {
    private let path: String
    private let identity: BridgeSpoolIdentity

    package static func captureConfiguredProfile(home: URL, environment: [String:String]) throws -> Self {
        guard home.isFileURL, home.path != "/" else { throw BridgeFailure.invalidPath }
        let base = environment["CLAUDE_CONFIG_DIR"] ?? home.appendingPathComponent(".claude",isDirectory:true).path
        let parts = base.split(separator:"/")
        guard base.hasPrefix("/"), !parts.isEmpty, parts.allSatisfy({ $0 != "." && $0 != ".." }),
              base.utf8.count < Int(MAXPATHLEN)-256, !base.utf8.contains(0),
              base.utf8.elementsEqual(("/" + parts.joined(separator:"/")).utf8) else { throw BridgeFailure.invalidPath }
        let directory = try BridgeDirectory.anchor(URL(fileURLWithPath:base,isDirectory:true))
        try directory.checkPath(base,privateMode:false)
        return .init(path:base,identity:try directory.identity())
    }

    fileprivate func open() throws -> (BridgeDirectory, String) {
        let config = try BridgeDirectory.anchor(URL(fileURLWithPath:path,isDirectory:true))
        try config.checkPath(path,privateMode:false)
        guard try config.identity() == identity else { throw BridgeFailure.changed }
        let plans = try config.child("plans")
        let planPath = path + "/plans"
        try plans.checkPath(planPath,privateMode:false)
        return (plans,planPath)
    }
}

/// Masked, complete display data only. The original path and raw file
/// never enter the permission mailbox.
package struct RespondPlanPreview: Codable, Equatable, Sendable {
    package let markdown: String
    static let sourceLimit = 96 * 1024
    static let lineLimit = 300

    var valid: Bool {
        !markdown.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
            && markdown.utf8.count <= Self.sourceLimit
            && markdown.utf8.count(where: { $0 == 10 }) + (markdown.hasSuffix("\n") ? 0 : 1) <= Self.lineLimit
            && markdown.unicodeScalars.allSatisfy {
                if $0.value == 9 || $0.value == 10 { return true }
                switch $0.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator: return false
                default: return true
                }
            }
    }

    init?(protecting original: String) {
        guard original.utf8.count <= Self.sourceLimit else { return nil }
        let normalized = original.replacingOccurrences(of:"\r\n",with:"\n")
        guard Self.inspectJSON(in:normalized,requiresProtection:false) else { return nil }
        let protected = SecretMasker.approvalText(normalized)
        markdown = protected
        guard valid, Self.acceptableMarkdown(normalized), Self.acceptableMarkdown(protected),
              let native = Self.visible(normalized), !native.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              let maskedView = Self.visible(protected), !maskedView.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              Self.inspectJSON(in:protected,requiresProtection:true),
              Self.inspectJSON(in:maskedView,requiresProtection:true)
        else { return nil }
        let expected = SecretMasker.approvalText(native)
        // Do not publish raw Markdown when formatting reveals a credential
        // that differs from the protected display. Unknown richer markup
        // and hidden link destinations stay in Claude's own review.
        guard (native.utf8.elementsEqual(expected.utf8) || expected.utf8.elementsEqual(maskedView.utf8)),
              maskedView.utf8.elementsEqual(SecretMasker.approvalText(maskedView).utf8) else { return nil }
    }

    private static func acceptableMarkdown(_ text: String) -> Bool {
        text.range(of:#"<[!/?A-Za-z]"#,options:.regularExpression) == nil
            && text.range(of:#"(?m)^[ \t]*\[[^\]\n]+\]:"#,options:.regularExpression) == nil
            && text.unicodeScalars.allSatisfy {
                if $0.value == 9 || $0.value == 10 { return true }
                switch $0.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator: return false
                default: return true
                }
            }
    }

    /// Approval text masks complete JSON documents. Markdown can contain
    /// embedded JSON, including fenced blocks, instead. If a valid embedded
    /// object still needs masking, keep the plan in Claude rather than
    /// distorting its code or publishing a credential. Bound nested work.
    private static func inspectJSON(in text: String, requiresProtection: Bool) -> Bool {
        struct Context {
            let close: UInt8
            var keys: Set<String> = []
        }
        let bytes = Array(text.utf8)
        var remaining = bytes.count * 8
        func skipWhitespace(_ offset: inout Int) -> Bool {
            while offset < bytes.count, [9,10,13,32].contains(bytes[offset]) {
                guard remaining > 0 else { return false }
                remaining -= 1; offset += 1
            }
            return true
        }
        // Visit plausible object starts independently. Surrounding Markdown
        // or malformed braces cannot conceal a nested valid object.
        for start in bytes.indices where bytes[start] == 123 {
            var next = start + 1
            guard skipWhitespace(&next) else { return false }
            guard next < bytes.count else { continue }
            // An escaped object may contain multiple encoding layers.
            // Do not publish a representation we cannot decode safely.
            if bytes[next] == 92 { return false }
            guard bytes[next] == 34 else { continue }

            var stack = [Context(close:125)], quote: Int?, escaped = false, complete = false
            for index in next..<bytes.count {
                guard remaining > 0 else { return false }
                remaining -= 1
                let byte = bytes[index]
                if let beginning = quote {
                    if escaped { escaped = false }
                    else if byte == 92 { escaped = true }
                    else if byte == 34 {
                        quote = nil
                        var after = index + 1
                        guard skipWhitespace(&after) else { return false }
                        if stack.last?.close == 125, after < bytes.count, bytes[after] == 58 {
                            let literal = Data(bytes[beginning...index])
                            guard let key = (try? JSONSerialization.jsonObject(with:literal,options:.fragmentsAllowed)) as? String,
                                  stack[stack.count-1].keys.insert(key).inserted else { return false }
                        }
                    }
                } else if byte == 34 {
                    quote = index
                } else if byte == 123 || byte == 91 {
                    guard stack.count < 32 else { return false }
                    stack.append(Context(close:byte == 123 ? 125 : 93))
                } else if byte == 125 || byte == 93 {
                    guard stack.popLast()?.close == byte else { return false }
                    if stack.isEmpty {
                        let fragment = Data(bytes[start...index])
                        guard (try? JSONSerialization.jsonObject(with:fragment)) is [String:Any] else { return false }
                        if requiresProtection {
                            let string = String(decoding:fragment,as:UTF8.self)
                            guard string.utf8.elementsEqual(SecretMasker.approvalText(string).utf8) else { return false }
                        }
                        complete = true
                        break
                    }
                }
            }
            // Incomplete JSON cannot prove that the rendered text is safe.
            guard complete else { return false }
        }
        return true
    }

    private static func visible(_ text: String) -> String? {
        guard let parsed = try? AttributedString(markdown:text,
                options:.init(interpretedSyntax:.full,failurePolicy:.throwError)),
              !parsed.runs.contains(where: { $0.link != nil || $0.imageURL != nil }) else { return nil }
        var segments: [String] = []
        var previous: PresentationIntent?
        for run in parsed.runs {
            let piece = String(parsed[run.range].characters)
            if let last = segments.indices.last, run.presentationIntent == previous {
                // In the same visible run no synthetic whitespace may hide
                // a credential split by inline Markdown styles.
                segments[last] += piece
            } else {
                segments.append(piece)
            }
            previous = run.presentationIntent
        }
        return segments.joined(separator:"\n")
    }

    package static func acceptsFeedback(_ text: String) -> Bool {
        !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && text.utf8.count <= 1024
            && text.unicodeScalars.allSatisfy {
                switch $0.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator: return false
                default: return true
                }
            } && text.utf8.elementsEqual(SecretMasker.approvalText(text).utf8)
    }
}

/// Represents an exact, stable snapshot of the file that the CLI is asking
/// the user to review. After a response, check the still-named inode and
/// bytes again. This does not lock or edit the plan on behalf of Claude.
package final class RespondPlan {
    package let preview: RespondPlanPreview
    private let binding: RespondPlanDirectory
    private let path, name: String
    private let initialDirectory: BridgeSpoolIdentity
    private let file: Snapshot

    package init?(binding: RespondPlanDirectory, arguments: [String:Any]) throws {
        guard Set(arguments.keys) == ["plan","planFilePath"], let body = arguments["plan"] as? String,
              let proposed = arguments["planFilePath"] as? String, body.utf8.count <= RespondPlanPreview.sourceLimit else { return nil }
        let (directory, path) = try binding.open()
        let prefix = path + "/"
        guard proposed.utf8.starts(with:prefix.utf8),
              let name = String(bytes:proposed.utf8.dropFirst(prefix.utf8.count),encoding:.utf8),
              name.hasSuffix(".md"), !name.hasPrefix("."), (4...180).contains(name.utf8.count),
              name.utf8.allSatisfy({
                  (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,46,95].contains($0)
              }) else { return nil }

        guard let file = try Self.snapshot(name,in:directory), file.data == Data(body.utf8),
              let preview = RespondPlanPreview(protecting:body) else { return nil }
        self.binding = binding; self.path = path; self.name = name
        initialDirectory = try directory.identity()
        self.file = file; self.preview = preview
        guard try stillMatches() else { return nil }
    }

    package func stillMatches() throws -> Bool {
        let (directory, currentPath) = try binding.open()
        guard path.utf8.elementsEqual(currentPath.utf8), try directory.identity() == initialDirectory,
              try Self.snapshot(name,in:directory) == file else { return false }
        let (confirmed, _) = try binding.open()
        return try confirmed.identity() == initialDirectory
    }

    /// Recheck the named inode after the other authorization reads without
    /// reopening its body. The earlier full read already verified its bytes.
    package func hasOriginalRevision() throws -> Bool {
        let (directory, currentPath) = try binding.open()
        guard path.utf8.elementsEqual(currentPath.utf8), try directory.identity() == initialDirectory else { return false }
        return try Self.revision(name,in:directory) == file.revision
    }

    private struct Revision: Equatable {
        let device: Int32
        let inode: ino_t
        let born, bornNS, changed, changedNS, modified, modifiedNS: Int
        let mode: mode_t
    }
    private struct Snapshot: Equatable {
        let revision: Revision
        let data: Data
    }

    private static func revision(_ name: String, in directory: BridgeDirectory) throws -> Revision {
        var info = stat()
        guard fstatat(directory.fd,name,&info,AT_SYMLINK_NOFOLLOW) == 0,
              info.st_uid == getuid(), (info.st_mode & S_IFMT) == S_IFREG,
              (info.st_mode & 0o022) == 0, info.st_nlink == 1
        else { throw BridgeFailure.unsafeFile }
        return .init(device:info.st_dev,inode:info.st_ino,born:info.st_birthtimespec.tv_sec,bornNS:info.st_birthtimespec.tv_nsec,
                     changed:info.st_ctimespec.tv_sec,changedNS:info.st_ctimespec.tv_nsec,
                     modified:info.st_mtimespec.tv_sec,modifiedNS:info.st_mtimespec.tv_nsec,mode:info.st_mode & 0o777)
    }

    private static func snapshot(_ name: String, in directory: BridgeDirectory) throws -> Snapshot? {
        let before = try revision(name,in:directory)
        guard let file = try directory.read(name,limit:RespondPlanPreview.sourceLimit,privateMode:false),
              Int64(before.device) == file.identity.device, before.inode == file.inode,
              Int64(before.born) == file.identity.born, Int64(before.bornNS) == file.identity.nanos,
              before.mode == file.mode, try revision(name,in:directory) == before else { return nil }
        return .init(revision:before,data:file.data)
    }
}
