import SwiftUI

struct RecordPreview: View {
    let source: String
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) {
                ForEach(Array(RecordBlock.parse(source).enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .text(let line): prose(line)
                    case .code(let language, let text): RecordCode(language: language, text: text)
                    }
                }
            }.padding(12).textSelection(.enabled)
        }.environment(\.openURL, OpenURLAction { url in
            RecordSite.web(url.absoluteString) == nil ? .discarded : .systemAction
        })
    }

    private func prose(_ line: String) -> some View {
        let level = line.prefix(while: { $0 == "#" }).count
        let heading = level > 0 && level <= 6 && line.dropFirst(level).first == " "
        let quote = line.hasPrefix("> ")
        var content = heading ? String(line.dropFirst(level + 1)) : line
        if content.hasPrefix("- ") || content.hasPrefix("* ") { content = "•  " + content.dropFirst(2) }
        if quote { content = "┃  " + content.dropFirst(2) }
        let value = try? AttributedString(markdown: content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return Text(value ?? AttributedString(content))
            .font(heading ? (level == 1 ? .title2.bold() : .headline) : .body)
            .foregroundStyle(quote ? Color.secondary : .primary)
            .padding(.top, heading ? 6 : 0)
    }
}

private struct RecordCode: View {
    let language: String
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(language.isEmpty ? "代码" : language).font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                Button(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(text, forType: .string)
                }.controlSize(.small).buttonStyle(.glass)
                .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: copied)
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { copied = false }
                }
            }
            ScrollView(.horizontal) {
                Text(highlighted).font(.system(.body, design: .monospaced)).fixedSize().padding(.bottom, 6)
            }
        }.padding(12).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
    }

    private var highlighted: AttributedString {
        var result = AttributedString(text)
        let python = ["py", "python", "python3"].contains(language.lowercased())
        let comment = python ? "#.*" : #"//.*|/\*[\s\S]*?\*/"#
        let tokens = #"|\x22(?:\\.|[^\x22\\\n])*\x22|\b(?:int|char|bool|double|class|let|var|const|long|auto|void|vector|return|if|else|for|in|while|break|continue|def|import|from|as|func|struct|public|private|static|using|namespace|include|new|true|false|True|False|None|and|or|not|fn|mut|package|range|switch|case|String|float|unsigned|template|typedef|main)\b|\b[0-9]+\b"#
        guard text.utf8.count < 100_000, let regex = try? NSRegularExpression(pattern: comment + tokens) else { return result }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text), let span = Range(range, in: result) else { continue }
            let first = text[range].first
            result[span].foregroundColor = (first == "/" || first == "#") ? .secondary :
                (first == "\"" ? .green : (first?.isNumber == true ? .orange : .purple))
        }
        return result
    }
}
