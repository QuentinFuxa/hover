import DiveKit
import SwiftUI

/// The Terms of Use or the Privacy Policy, over the setup window. The link from one to the other changes the page.
struct LegalPage: View {
    @State private var document: Terms.Document
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p

    init(_ document: Terms.Document) { _document = State(initialValue: document) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LegalBlocks(blocks: blocks)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 32).padding(.vertical, 28)
            }
            .id(document)  // the other document opens at its top
            Rectangle().fill(p.hairline).frame(height: 1)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(PrimaryButton()).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24).frame(height: 60)
        }
        .frame(width: 640, height: 500)
        .background(p.ground)
        .environment(
            \.openURL,
            OpenURLAction { url in
                guard let other = Terms.Document(link: url) else { return .systemAction }
                document = other
                return .handled
            })
    }

    private var blocks: [LegalText.Block] {
        guard let text = document.text() else {
            return [.paragraph("This copy of Hover is missing this document. Install Hover again, or ask for it at privacy@hcompany.ai.")]
        }
        return LegalText.blocks(text)
    }
}

private struct LegalBlocks: View {
    let blocks: [LegalText.Block]
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in row(block) }
        }
    }

    @ViewBuilder private func row(_ block: LegalText.Block) -> some View {
        switch block {
        case .title(let text, let level):
            Text(text).font(SetupTheme.sans(level == 1 ? 20 : level == 2 ? 15 : 13, .semibold)).foregroundStyle(p.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, level == 1 ? 0 : 8)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            words(text)
        case .item(let text, let marker):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker).font(SetupTheme.sans(12.5)).foregroundStyle(p.faint).frame(width: 18, alignment: .trailing)
                words(text)
            }
        case .table(let rows):
            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 8) {
                ForEach(rows.indices, id: \.self) { i in
                    if i > 0 { Rectangle().fill(p.hairline).frame(height: 1) }
                    GridRow {
                        ForEach(rows[i].indices, id: \.self) { j in words(i == 0 ? "**\(rows[i][j])**" : rows[i][j]) }
                    }
                }
            }
            .padding(14)
            .panel()
        }
    }

    private func words(_ markdown: String) -> some View {
        Text(styled(markdown)).font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func styled(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var text = try? AttributedString(markdown: markdown, options: options) else { return AttributedString(markdown) }
        for run in text.runs where run.link != nil { text[run.range].swiftUI.foregroundColor = p.accent }
        return text
    }
}
