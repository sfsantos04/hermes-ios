import SwiftUI

struct MessageRow: View {
    let message: HermesMessage

    var body: some View {
        if message.role == "user" {
            HStack {
                Spacer(minLength: 36)
                Text(message.content)
                    .font(.system(size: 15))
                    .foregroundColor(Theme.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Theme.userBubble)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if let r = message.reasoning, !r.isEmpty {
                    DisclosureGroup {
                        Text(r)
                            .font(.system(size: 12.5))
                            .foregroundColor(Theme.muted)
                            .textSelection(.enabled)
                            .padding(.top, 4)
                    } label: {
                        Text("Raciocínio")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Theme.muted)
                    }
                    .tint(Theme.muted)
                }
                if !message.content.isEmpty {
                    MarkdownText(text: message.content)
                }
                if let calls = message.toolCalls, !calls.isEmpty,
                   message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(calls.enumerated()), id: \.offset) { item in
                            HStack(spacing: 6) {
                                Image(systemName: "wrench.and.screwdriver")
                                    .font(.system(size: 10))
                                Text(item.element.name)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                Text(Self.shortArgs(item.element.arguments))
                                    .font(.system(size: 11, design: .monospaced))
                                    .lineLimit(1)
                            }
                            .foregroundColor(Theme.muted)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static func shortArgs(_ raw: String) -> String {
        let s = raw.replacingOccurrences(of: "\n", with: " ")
        return String(s.prefix(90))
    }
}

struct WorklogCard: View {
    let messages: [HermesMessage]
    @State private var expanded = false

    private var calls: [ToolCall] {
        messages.flatMap { $0.toolCalls ?? [] }
    }

    private var results: [(String, String)] {
        messages.filter { $0.role == "tool" }.map { ($0.toolName ?? "ferramenta", $0.content) }
    }

    private var count: Int {
        max(calls.count, results.count)
    }

    private var summary: String {
        let names = calls.map { $0.name }
        var unique: [String] = []
        for n in names where !unique.contains(n) { unique.append(n) }
        if unique.isEmpty, let first = results.first { unique = [first.0] }
        let label = unique.isEmpty ? "" : " · " + unique.joined(separator: ", ")
        return "\(count) ferramenta\(count == 1 ? "" : "s")\(label)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.system(size: 10))
                    Text(summary)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
                .foregroundColor(Theme.muted)
            }
            .buttonStyle(.plain)

            if expanded {
                ForEach(Array(calls.enumerated()), id: \.offset) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: "wrench.and.screwdriver")
                                .font(.system(size: 10))
                                .foregroundColor(Theme.accent)
                            Text(item.element.name)
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(Theme.text)
                        }
                        if !item.element.arguments.isEmpty {
                            Text(Self.pretty(item.element.arguments, limit: 700))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(Theme.muted)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.codeBg)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                ForEach(Array(results.enumerated()), id: \.offset) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("resultado · \(item.element.0)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(Theme.muted)
                        Text(Self.pretty(item.element.1, limit: 1400))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Theme.muted)
                            .textSelection(.enabled)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.codeBg)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
    }

    private static func pretty(_ raw: String, limit: Int) -> String {
        var text = raw
        if let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: []),
           let prettyData = try? JSONSerialization.data(withJSONObject: obj,
                                                        options: [.prettyPrinted, .sortedKeys]),
           let pretty = String(data: prettyData, encoding: .utf8) {
            text = pretty
        }
        if text.count > limit {
            return String(text.prefix(limit)) + "\n…"
        }
        return text
    }
}

struct LiveToolsView: View {
    let tools: [LiveTool]

    var body: some View {
        if !tools.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(tools) { tool in
                    HStack(spacing: 6) {
                        Image(systemName: icon(tool.state))
                            .font(.system(size: 10))
                            .foregroundColor(color(tool.state))
                        Text(tool.name)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(Theme.text)
                        if !tool.preview.isEmpty {
                            Text(tool.preview.replacingOccurrences(of: "\n", with: " "))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(Theme.muted)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }

    private func icon(_ state: LiveTool.State) -> String {
        switch state {
        case .running: return "circle.dotted"
        case .done: return "checkmark.circle"
        case .failed: return "xmark.circle"
        }
    }

    private func color(_ state: LiveTool.State) -> Color {
        switch state {
        case .running: return Theme.accent
        case .done: return Theme.ok
        case .failed: return Theme.danger
        }
    }
}

struct StreamingRow: View {
    @ObservedObject var model: ChatModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.streamingReasoning.isEmpty && model.streamingText.isEmpty {
                DisclosureGroup {
                    Text(model.streamingReasoning)
                        .font(.system(size: 12.5))
                        .foregroundColor(Theme.muted)
                        .textSelection(.enabled)
                        .padding(.top, 4)
                } label: {
                    Text("Raciocínio")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.muted)
                }
                .tint(Theme.muted)
            }
            if !model.streamingText.isEmpty {
                MarkdownText(text: model.streamingText)
            }
            LiveToolsView(tools: model.liveTools)
            if let status = model.statusLine {
                HStack(spacing: 6) {
                    ProgressView()
                        .scaleEffect(0.6)
                        .tint(Theme.accent)
                    Text(status)
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
