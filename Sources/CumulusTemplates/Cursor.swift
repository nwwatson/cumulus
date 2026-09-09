/// A read head over template source that advances offset, line, and column
/// together, so a token's position can never drift from its offset.
///
/// Everything that scans template or Swift source goes through this type;
/// nothing else is allowed to index the character array directly.
struct Cursor {
    /// The whole source, materialised once. Template files are small enough
    /// for M0 that a single array copy beats index gymnastics on `String`.
    let characters: [Character]

    private(set) var offset: Int = 0
    private(set) var line: Int = 1
    private(set) var column: Int = 1

    init(_ source: String) {
        characters = Array(source)
    }

    var isAtEnd: Bool { offset >= characters.count }

    /// Where the read head is now.
    var position: SourcePosition {
        SourcePosition(line: line, column: column, offset: offset)
    }

    /// The character `ahead` positions from the read head, or `nil` past the end.
    func peek(_ ahead: Int = 0) -> Character? {
        let index = offset + ahead
        guard index >= 0, index < characters.count else { return nil }
        return characters[index]
    }

    /// True when the source from the read head starts with `text`.
    func matches(_ text: String) -> Bool {
        for (distance, character) in text.enumerated() where peek(distance) != character {
            return false
        }
        return offset + text.count <= characters.count
    }

    /// Consumes one character, tracking line breaks. `\r\n` is a single
    /// `Character` in Swift and therefore a single line break here.
    @discardableResult
    mutating func advance() -> Character? {
        guard let character = peek() else { return nil }
        offset += 1
        if character.isNewline {
            line += 1
            column = 1
        } else {
            column += 1
        }
        return character
    }

    /// Consumes `count` characters, or as many as remain.
    mutating func advance(_ count: Int) {
        for _ in 0..<count where !isAtEnd { advance() }
    }

    /// Consumes `character` if it is next.
    @discardableResult
    mutating func match(_ character: Character) -> Bool {
        guard peek() == character else { return false }
        advance()
        return true
    }

    /// Consumes `text` if the source starts with it.
    @discardableResult
    mutating func match(_ text: String) -> Bool {
        guard matches(text) else { return false }
        advance(text.count)
        return true
    }

    /// The source between two offsets, sliced once rather than accumulated
    /// character by character.
    func slice(from start: Int, to end: Int) -> String {
        guard start < end, start >= 0, end <= characters.count else { return "" }
        return String(characters[start..<end])
    }
}
