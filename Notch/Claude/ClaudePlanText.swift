import SwiftUI

/// Plan de Claude Code (Markdown) mis en forme pour l'encoche : titres, listes, cases, code.
enum ClaudePlanText {
    enum Kind: Equatable {
        case heading
        case bullet
        case numbered(String)
        case code
        case text
    }

    struct Line: Identifiable, Equatable {
        let id: Int
        let kind: Kind
        let text: String
    }

    static func lines(_ markdown: String) -> [Line] {
        var result: [Line] = []
        var inCode = false
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                inCode.toggle()
                continue
            }
            if inCode {
                result.append(Line(id: result.count, kind: .code, text: raw))
                continue
            }
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#") {
                result.append(Line(id: result.count, kind: .heading, text: line.trimmingCharacters(in: CharacterSet(charactersIn: "# "))))
            } else if let match = line.firstMatch(of: /^[-*+]\s+(?:\[[ xX]\]\s+)?(.+)$/) {
                result.append(Line(id: result.count, kind: .bullet, text: String(match.1)))
            } else if let match = line.firstMatch(of: /^(\d+)[.)]\s+(.+)$/) {
                result.append(Line(id: result.count, kind: .numbered(String(match.1)), text: String(match.2)))
            } else {
                result.append(Line(id: result.count, kind: .text, text: line))
            }
        }
        return result
    }

    /// Le début du plan sur une ligne : son titre, sinon sa première phrase.
    static func preview(_ markdown: String) -> String {
        let all = lines(markdown).filter { $0.kind != .code }
        let first = all.first { $0.kind == .heading } ?? all.first
        let text = (first?.text ?? "").replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        return text.count > 140 ? String(text.prefix(140)) + "…" : text
    }
}

/// Le plan en entier, lisible dans l'onglet Claude.
struct ClaudePlanView: View {
    let plan: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(ClaudePlanText.lines(plan)) { line in
                switch line.kind {
                case .heading:
                    Text(claudeMarkdown(line.text))
                        .font(.system(size: 12.5, weight: .bold))
                        .padding(.top, line.id == 0 ? 0 : 4)
                case .bullet:
                    row("•", line.text)
                case .numbered(let number):
                    row("\(number).", line.text)
                case .code:
                    Text(line.text)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.7))
                        .lineLimit(1)
                case .text:
                    Text(claudeMarkdown(line.text))
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func row(_ marker: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(marker)
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.claude)
            Text(claudeMarkdown(text))
                .font(.system(size: 12))
                .foregroundStyle(.primary.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
