/// A session identity that compares the stored id bytes.
///
/// `SessionKey` compares native ids as Swift strings, which treat canonically
/// equivalent spellings (NFC `é` and NFD `e` + U+0301) as equal, while the
/// index keeps byte-distinct ids as separate sessions. Claude prompt-history
/// ids hold the recorded project path unchanged, so two sessions can differ
/// only by normalization. Use this wherever the UI must tell such sessions
/// apart: lookups, grouping, row identity, selection and task identity. The
/// wrapped key keeps its original bytes.
public struct ExactSessionKey: Hashable, Sendable {
    public let key: SessionKey

    public init(_ key: SessionKey) { self.key = key }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.key.agent == rhs.key.agent && lhs.key.nativeID.utf8.elementsEqual(rhs.key.nativeID.utf8)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(key.agent)
        var id = key.nativeID
        id.withUTF8 { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
    }
}

public extension SessionKey {
    /// This key compared by id bytes instead of Swift string equality.
    var exact: ExactSessionKey { ExactSessionKey(self) }
}

public extension Sequence where Element: Identifiable, Element.ID == SessionKey {
    /// Items keyed by byte-exact id. Byte-identical duplicates keep the first
    /// item instead of trapping.
    func keyedByExactID() -> [ExactSessionKey: Element] {
        Dictionary(map { ($0.id.exact, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
