import Foundation

public enum MarkdownBlock: Equatable {
    case paragraph(String)
    case code(language: String?, text: String)
}

/// Parser minimo de blocos: separa cercas ```lang ... ``` do texto corrido.
/// Texto com cerca aberta (streaming em andamento) vira bloco de codigo.
public enum MarkdownParser {
    public static func blocks(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var codeLines: [String] = []
        var inCode = false
        var language: String?

        func flushParagraph() {
            if !paragraph.isEmpty {
                let joined = paragraph.joined(separator: "\n")
                if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    blocks.append(.paragraph(joined))
                }
                paragraph = []
            }
        }

        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCode {
                    blocks.append(.code(language: language, text: codeLines.joined(separator: "\n")))
                    inCode = false
                    language = nil
                    codeLines = []
                } else {
                    flushParagraph()
                    inCode = true
                    let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    language = lang.isEmpty ? nil : lang
                }
                continue
            }
            if inCode {
                codeLines.append(line)
            } else {
                paragraph.append(line)
            }
        }

        if inCode {
            blocks.append(.code(language: language, text: codeLines.joined(separator: "\n")))
        } else {
            flushParagraph()
        }
        return blocks
    }
}
