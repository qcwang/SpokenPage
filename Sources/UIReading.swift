import SwiftUI

// A presentation-only interpretation of native drafts and simple Markdown.
// Edits, search, generation and TXT export always use the unmodified source.
enum ReadingBlock: Equatable {
    case heading(String, Int)
    case item(String, BriefSection?, [String])
    case quote(String)
    case speech(String, String)
    case paragraph(String, indented: Bool)

    static func parse(_ text: String, kind: DraftKind) -> [ReadingBlock] {
        var section: BriefSection?
        var inSpeech = false
        var blocks = [ReadingBlock]()
        for part in text.split(whereSeparator: { $0.isNewline }) {
            let line = part.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let marks = line.prefix(while: { $0 == "#" })
            let marked = (1...6).contains(marks.count) && line.dropFirst(marks.count).first == " "
            let title = marked ? String(line.dropFirst(marks.count + 1)) : line
            if marked || (kind == .minutes && BriefSection(rawValue: title) != nil) {
                section = BriefSection(rawValue: title)
                inSpeech = false
                blocks.append(.heading(title, marked ? marks.count : 2))
            } else if line.hasPrefix("说话人"), let colon = line.firstIndex(where: { $0 == "：" || $0 == ":" }),
                      line[..<colon].range(of: "^说话人[A-Z]+$", options: .regularExpression) != nil {
                inSpeech = true
                blocks.append(.speech(String(line[..<colon].dropFirst(3)),
                                      line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)))
            } else if ["- ", "* ", "+ "].contains(String(line.prefix(2))) {
                let body = String(line.dropFirst(2))
                if section == .tasks, body.hasSuffix("）"), let start = body.range(of: "（负责人：", options: .backwards) {
                    let fields = body[start.lowerBound...].dropFirst().dropLast().components(separatedBy: "，")
                    if fields.allSatisfy({ $0.hasPrefix("负责人：") || $0.hasPrefix("期限：") || $0.hasPrefix("发言：") }) {
                        blocks.append(.item(String(body[..<start.lowerBound]), section, fields))
                        continue
                    }
                }
                blocks.append(.item(body, section, []))
            } else if line.hasPrefix("> ") {
                blocks.append(.quote(String(line.dropFirst(2))))
            } else {
                blocks.append(.paragraph(line, indented: inSpeech))
            }
        }
        return blocks
    }
}

private extension BriefSection {
    var icon: String {
        switch self {
        case .discussion: return "text.bubble"
        case .decisions: return "checkmark.seal"
        case .tasks: return "checklist"
        case .questions: return "questionmark.bubble"
        }
    }

    var accent: Color {
        switch self {
        case .discussion: return Ink.teal
        case .decisions: return Color(red: 0.14, green: 0.40, blue: 0.60)
        case .tasks: return Color(red: 0.34, green: 0.32, blue: 0.65)
        case .questions: return Color(red: 0.61, green: 0.35, blue: 0.08)
        }
    }
}

struct DraftReader: View {
    let text: String
    let kind: DraftKind
    let compact: Bool
    @UIState private var blocks = [ReadingBlock]()

    private var typeSize: CGFloat {
        switch kind {
        case .minutes: return compact ? 15 : 17
        case .polish: return compact ? 17 : 20
        case .transcript: return compact ? 16 : 18
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(blocks.indices, id: \.self) { index in
                    row(blocks[index], first: index == 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if kind != .transcript {
                    Text("AI 整理，请对照原音核对")
                        .font(.system(size: 12)).foregroundStyle(Ink.secondary)
                        .padding(.top, 8)
                }
            }
            .padding(.horizontal, 5)
            .padding(.trailing, 10)
            .padding(.top, compact ? 14 : 21).padding(.bottom, 32)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity)
            .textSelection(.enabled)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onChange(of: text, initial: true) { _, value in
            blocks = ReadingBlock.parse(value, kind: kind)
        }
        .accessibilityLabel(kind.rawValue)
    }

    // Render inline emphasis locally. Never load embedded resources or interpret HTML.
    static func inline(_ string: String) -> Text {
        guard string.contains("*") || string.contains("`") || string.contains("~~"),
              !string.contains("<"), !string.contains("["),
              let styled = try? AttributedString(markdown: string, options: .init(
                interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return Text(verbatim: string) }
        return Text(styled)
    }

    private func prose(_ string: String) -> some View {
        Self.inline(string)
            .font(.system(size: typeSize))
            .lineSpacing(compact ? 5 : 7)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func row(_ block: ReadingBlock, first: Bool) -> some View {
        switch block {
        case .heading(let title, let level):
            let section = BriefSection(rawValue: title)
            HStack(spacing: 10) {
                if let section {
                    Image(systemName: section.icon)
                        .font(.system(size: compact ? 15 : 17, weight: .semibold))
                        .foregroundStyle(section.accent)
                        .frame(width: compact ? 27 : 31, height: compact ? 27 : 31)
                        .background(section.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)
                }
                Self.inline(title)
                    .font(.system(size: typeSize + (level == 1 ? 7 : level == 2 ? 3 : 1), weight: .semibold))
                    .foregroundStyle(section?.accent ?? Ink.text)
                    .accessibilityAddTraits(.isHeader)
                    .layoutPriority(1)
                Rectangle().fill(Ink.hairline).frame(height: 1).padding(.leading, 4)
            }
            .padding(.top, first ? 0 : (compact ? 10 : 12))
            .padding(.bottom, compact ? 9 : 11)
        case .item(let string, let section, let fields):
            let accent = section?.accent ?? Ink.teal
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: section == .decisions ? "checkmark" : "circle.fill")
                    .font(.system(size: section == .decisions ? 12 : 6, weight: .bold))
                    .foregroundStyle(accent).frame(width: 16)
                    .baselineOffset(section == .decisions ? 1 : 3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    prose(string)
                    if !fields.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { metadata(fields, accent: accent) }.fixedSize()
                            VStack(alignment: .leading, spacing: 5) { metadata(fields, accent: accent) }
                        }
                    }
                }
            }
            .padding(.leading, 7)
            .padding(.bottom, compact ? 9 : 10)
        case .quote(let string):
            prose(string).foregroundStyle(Ink.secondary)
                .padding(.horizontal, 15).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Ink.selected.opacity(0.42))
                .overlay(alignment: .leading) { Capsule().fill(Ink.teal).frame(width: 3) }
                .padding(.bottom, 14)
        case .speech(let id, let body):
            let palette = [Ink.teal, BriefSection.decisions.accent, BriefSection.tasks.accent,
                           BriefSection.questions.accent, Color(red: 0.61, green: 0.23, blue: 0.36)]
            let index = id.utf8.reduce(0) { ($0 * 26 + Int($1) - 64) % palette.count }
            let tint = palette[(index + palette.count - 1) % palette.count]
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("说话人" + id)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(minWidth: 62).padding(.horizontal, 8).padding(.vertical, 5)
                    .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                prose(body)
            }
            .padding(.bottom, compact ? 16 : 21)
        case .paragraph(let body, let indented):
            prose(body).padding(.leading, indented ? 92 : 0)
                .padding(.bottom, compact ? 13 : 18)
        }
    }

    private func metadata(_ fields: [String], accent: Color) -> some View {
        ForEach(fields.indices, id: \.self) { i in
            let field = fields[i]
            let icon = field.hasPrefix("期限") ? "calendar" : field.hasPrefix("发言") ? "waveform" : "person"
            Label(field, systemImage: icon).font(.system(size: 13))
                .foregroundStyle(field.hasSuffix("未提及") ? Ink.secondary : accent)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(accent.opacity(0.065), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}
