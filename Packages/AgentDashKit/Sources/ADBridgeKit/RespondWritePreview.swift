import Foundation

/// One line from the review panel, never the proposed file contents.
package enum RespondWriteDenial {
    package static let reasonByteLimit = 1024

    package static func protectedReason(_ text: String) -> String? {
        guard text.utf8.count <= reasonByteLimit, !text.allSatisfy(\.isWhitespace),
              text.unicodeScalars.allSatisfy({ scalar in
                  switch scalar.properties.generalCategory {
                  case .control, .format, .lineSeparator, .paragraphSeparator: false
                  default: true
                  }
              }) else { return nil }
        let masked = SecretMasker.approvalText(text)
        return masked.utf8.count <= reasonByteLimit ? masked : nil
    }
}

/// Display-only data for a verified Write. Never read or save the old file
/// or put the original tool arguments in the mailbox.
package struct RespondWritePreview: Codable, Equatable, Sendable {
    package let target: String
    package let project: String?
    package let contents: String
    package let truncated: Bool

    package var valid: Bool {
        !target.isEmpty && target.utf8.count <= 512 && contents.utf8.count <= 1400
            && (project?.utf8.count ?? 0) <= 120
            && Self.cleaned(target, multiline:false) == target
            && Self.cleaned(contents, multiline:true) == contents
            && project.map { Self.cleaned($0,multiline:false) == $0 } != false
    }

    package init?(target: String, directory: String?, contents: String) {
        guard target.hasPrefix("/"), !target.utf8.contains(0), target.utf8.count <= 4096,
              contents.utf8.count <= 256 * 1024 else { return nil }
        let displayedPath = Self.cleaned(target,multiline:false)
        let displayedSource = Self.stripControls(contents)
        let path = Self.bound(displayedPath, bytes:512)
        let text = Self.bound(SecretMasker.mask(displayedSource), bytes:1400)
        self.target = path.text
        self.project = directory.flatMap { directory in
            guard directory.hasPrefix("/"), directory.utf8.count <= 4096,
                  !directory.utf8.contains(0) else { return nil }
            let name = Self.bound(Self.cleaned(URL(fileURLWithPath:directory).lastPathComponent,multiline:false),bytes:120).text
            return name.isEmpty ? nil : name
        }
        self.contents = text.text
        // A path changed by masking or whitespace normalization can name a
        // different file. Likewise do not approve content whose control bytes
        // had to be removed. Masking known credentials in visible content is
        // deliberate and independent of these structural losses.
        truncated = path.truncated || text.truncated
            || !target.utf8.elementsEqual(displayedPath.utf8)
            || !contents.utf8.elementsEqual(displayedSource.utf8)
        guard valid else { return nil }
    }

    private static func stripControls(_ raw: String) -> String {
        let lines = raw.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
        return String(String.UnicodeScalarView(lines.unicodeScalars.map { scalar in
            switch scalar.value {
            case 0x85, 0x2028, 0x2029: return Unicode.Scalar(10) ?? scalar
            default: return scalar
            }
        }.filter { scalar in
            if scalar.value == 9 || scalar.value == 10 { return true }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return false
            default: return true
            }
        }))
    }

    private static func cleaned(_ raw: String, multiline: Bool) -> String {
        let masked = SecretMasker.mask(stripControls(raw))
        return multiline ? masked : masked.split(whereSeparator:\.isWhitespace).joined(separator:" ")
    }

    private static func bound(_ value: String, bytes: Int) -> (text: String, truncated: Bool) {
        if value.utf8.count <= bytes { return (value,false) }
        var used = 0, text = String.UnicodeScalarView()
        for scalar in value.unicodeScalars {
            used += String(scalar).utf8.count
            guard used <= bytes else { break }
            text.append(scalar)
        }
        return (String(text),true)
    }
}
