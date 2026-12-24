import Foundation

/// Reads Dockerfiles and Containerfiles: the build stages with their arguments and variables, and where each is used.
struct DockerfileReader {
    private static let instructions: Set<String> = [
        "ADD", "ARG", "CMD", "COPY", "ENTRYPOINT", "ENV", "EXPOSE", "FROM", "HEALTHCHECK", "LABEL", "MAINTAINER", "ONBUILD", "RUN",
        "SHELL", "STOPSIGNAL", "USER", "VOLUME", "WORKDIR",
    ]
    private static let parserDirective = TextPattern(#"^#\s*(?:syntax|escape|check)\s*=\s*(\S+)"#)
    private static let heredoc = TextPattern(#"<<-?\s*["']?([A-Za-z_][A-Za-z0-9_]*)["']?"#)

    /// A part of an instruction between blanks, without the quotes, brackets and commas of the list form.
    private struct Word {
        let range: Range<Int>
        let text: String
    }

    private let text: ConfigText
    private var contents: ConfigContents
    private var index = 0
    /// What joins a line with the next one. A Dockerfile for Windows can say that it is a backtick.
    private var escape = UInt16.backslash
    /// The name of each stage so far. One without a name goes by its image.
    private var stages: [(name: String, isNamed: Bool)] = []
    private var variables: Set<String> = []

    static func read(_ source: String, path: String) -> ConfigContents {
        var reader = DockerfileReader(text: ConfigText(source), path: path)
        reader.run()
        return reader.contents
    }

    private init(text: ConfigText, path: String) {
        self.text = text
        contents = ConfigContents(text: text, language: .dockerfile, path: path)
    }

    private mutating func run() {
        var isAtTop = true
        while index < text.count {
            let start = text.skippingBlanks(from: index)
            let end = text.lineEnd(from: start)
            if text[start] == .hash {
                let directive = isAtTop ? Self.parserDirective.firstCapture(in: text[start..<end]) : nil
                contents.color(start..<end, directive == nil ? .comment : .directive)
                if directive == "`" { escape = .backtick }
                moveToNextLine(from: end)
            } else if start == end {
                moveToNextLine(from: end)
            } else {
                isAtTop = false
                index = start
                readInstruction()
            }
        }
    }

    private mutating func moveToNextLine(from end: Int) {
        index = text.units[min(end, text.count)...].firstIndex(of: .lineFeed).map { $0 + 1 } ?? text.count
    }

    // MARK: - Instructions

    private mutating func readInstruction() {
        let start = index
        while text[index]?.isASCIILetter == true { index += 1 }
        let name = text[start..<index].uppercased()
        guard Self.instructions.contains(name) else {
            moveToNextLine(from: text.lineEnd(from: start))
            return
        }
        contents.color(start..<index, .keyword)
        if name == "ONBUILD" {
            index = text.skippingBlanks(from: index)
            if text[index]?.isASCIILetter == true { return readInstruction() }
        }
        let lines = readLines()
        var words: [Word] = []
        for line in lines { words += readWords(of: line) }
        read(name, words)
        for line in lines { readVariables(in: line) }
        for line in lines { readHeredocs(in: line) }
    }

    /// The lines of one instruction, without the marks that join them and the comments between them.
    private mutating func readLines() -> [Range<Int>] {
        var lines: [Range<Int>] = []
        while index < text.count {
            let start = index
            let end = text.lineEnd(from: start)
            let content = text.trimmed(start..<end)
            moveToNextLine(from: end)
            // After the first line, comments and empty lines do not end the instruction.
            if !lines.isEmpty, content.isEmpty { continue }
            if !lines.isEmpty, text[content.lowerBound] == .hash {
                contents.color(content, .comment)
                continue
            }
            let isJoined = !content.isEmpty && text[content.upperBound - 1] == escape
            lines.append(isJoined ? content.lowerBound..<content.upperBound - 1 : content)
            if !isJoined { break }
        }
        return lines
    }

    private mutating func readWords(of line: Range<Int>) -> [Word] {
        var words: [Word] = []
        var position = line.lowerBound
        while position < line.upperBound {
            position = min(text.skippingBlanks(from: position), line.upperBound)
            guard position < line.upperBound, let unit = text[position] else { break }
            if unit == .openBracket || unit == .closeBracket || unit == .ascii(",") {
                position += 1
                continue
            }
            let start = position
            var content = ""
            while position < line.upperBound, let unit = text[position], !unit.isBlank {
                if unit == .doubleQuote || unit == .singleQuote {
                    let opening = position
                    position += 1
                    while position < line.upperBound, text[position] != unit { position += text[position] == escape ? 2 : 1 }
                    position = min(position, line.upperBound)
                    content += text[opening + 1..<max(opening + 1, position)]
                    position = min(position + 1, line.upperBound)
                    contents.color(opening..<position, .string)
                } else {
                    if text[start] == .doubleQuote, unit == .ascii(",") || unit == .closeBracket { break }
                    content += text[position..<position + 1]
                    position += 1
                }
            }
            words.append(Word(range: start..<position, text: content))
        }
        return words
    }

    private mutating func read(_ instruction: String, _ words: [Word]) {
        let flags = words.prefix { $0.text.hasPrefix("--") }
        let arguments = Array(words.dropFirst(flags.count))
        for flag in flags { readFlag(flag) }
        switch instruction {
        case "FROM": readStage(arguments)
        case "ARG": for word in arguments { declareVariable(word) }
        case "ENV": readEnvironment(arguments)
        case "COPY", "ADD":
            guard !flags.contains(where: { $0.text.hasPrefix("--from=") }) else { break }
            for word in arguments.dropLast() where ConfigPath.isPlain(word.text) && word.text.contains(where: { $0 != "." && $0 != "/" }) {
                contents.refer(toFile: word.text, at: withoutQuotes(word))
            }
        case "CMD", "ENTRYPOINT":
            for word in arguments where ConfigPath.namesFile(word.text) { contents.refer(toFile: word.text, at: withoutQuotes(word)) }
        case "EXPOSE":
            for word in arguments { contents.color(word.range, .number) }
        default: break
        }
    }

    private func withoutQuotes(_ word: Word) -> Range<Int> {
        let isQuoted = text[word.range.lowerBound] == .doubleQuote && word.range.count >= 2
        return isQuoted ? word.range.lowerBound + 1..<word.range.upperBound - 1 : word.range
    }

    // MARK: - Stages

    /// `FROM image AS name`. The image can be an earlier stage.
    private mutating func readStage(_ words: [Word]) {
        guard let image = words.first else { return }
        if !referToStage(image.text, at: image.range) { contents.color(image.range, .type) }
        let named = words.count >= 3 && words[1].text.uppercased() == "AS" ? words[2] : nil
        if named != nil { contents.color(words[1].range, .keyword) }
        let word = named ?? image
        contents.color(word.range, .type)
        // Several stages without a name can start from one image, and each is reached by its number.
        let isTaken = stages.contains { $0.name == word.text }
        let name = isTaken ? "\(word.text) (stage \(stages.count))" : word.text
        contents.declare(name, at: word.range, as: .module)
        stages.append((name, named != nil))
    }

    /// Links a stage by its name or number. Returns `false` when there is none, since images are named the same way.
    private mutating func referToStage(_ name: String, at range: Range<Int>) -> Bool {
        let found = stages.last { $0.isNamed && $0.name.lowercased() == name.lowercased() }?.name
            ?? Int(name).flatMap { stages.indices.contains($0) ? stages[$0].name : nil }
        guard let found else { return false }
        contents.refer(to: found, at: range, in: .nearest)
        return true
    }

    /// `--from=builder`, and the same inside `--mount=type=bind,from=builder`.
    private mutating func readFlag(_ flag: Word) {
        contents.color(flag.range, .identifier)
        var start = flag.range.lowerBound
        for part in flag.text.split(separator: ",", omittingEmptySubsequences: false) {
            let pieces = part.components(separatedBy: "=")
            let stage = pieces.last ?? ""
            if pieces.count >= 2, ["--from", "from"].contains(pieces[pieces.count - 2]) {
                let end = start + part.utf16.count
                _ = referToStage(stage, at: end - stage.utf16.count..<end)
            }
            start += part.utf16.count + 1
        }
    }

    // MARK: - Variables

    private mutating func declareVariable(_ word: Word) {
        let name = String(word.text.prefix { $0 != "=" })
        guard name.first?.isLetter == true || name.first == "_", word.range.count >= name.utf16.count else { return }
        let range = word.range.prefix(name.utf16.count)
        contents.color(range, .identifier)
        contents.declare(name, at: range, as: .variable, in: stages.last?.name)
        variables.insert(name)
    }

    /// `ENV a=1 b=2`, or the old form `ENV a 1`.
    private mutating func readEnvironment(_ words: [Word]) {
        let isOldForm = words.first?.text.contains("=") == false
        for word in isOldForm ? words.prefix(1) : words[...] where isOldForm || word.text.contains("=") { declareVariable(word) }
    }

    /// `$NAME`, `${NAME}` and `${NAME:-other}`. In single quotes a dollar is a dollar.
    private mutating func readVariables(in line: Range<Int>) {
        var isLiteral = false
        var position = line.lowerBound
        while position < line.upperBound {
            let unit = text[position]
            defer { position += unit == escape ? 2 : 1 }
            if unit == .singleQuote { isLiteral.toggle() }
            guard unit == .dollar, !isLiteral else { continue }
            let start = text[position + 1] == .openBrace ? position + 2 : position + 1
            guard let first = text[start], first.isASCIILetter || first == .underscore else { continue }
            var end = start
            while end < line.upperBound, let unit = text[end], unit.isASCIILetter || unit.isDigit || unit == .underscore { end += 1 }
            let name = text[start..<end]
            contents.color(position..<end, .identifier)
            // Any other name is set by the shell or when the image is built.
            if variables.contains(name) { contents.refer(to: name, at: start..<end, in: .nearest) }
        }
    }

    // MARK: - Heredocs

    /// The lines after `RUN <<EOF`, up to the one that says `EOF`.
    private mutating func readHeredocs(in line: Range<Int>) {
        for mark in Self.heredoc.captures(in: text[line]) {
            let start = index
            while index < text.count {
                let end = text.lineEnd(from: index)
                let isLast = text[index..<end].trimmingCharacters(in: .whitespaces) == mark
                moveToNextLine(from: end)
                if isLast { break }
            }
            contents.color(start..<index, .string)
        }
    }
}
