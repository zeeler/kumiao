import SwiftUI

struct ReportView: View {
  let text: String
  @State private var saved: URL?
  @State private var issue = ""
  @Environment(\.dismiss) var dismiss
  static func save(_ content: String, in folder: URL) throws -> URL {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("检索报告-" + String(UUID().uuidString.prefix(8)) + ".md")
    try Data(content.utf8).write(to: url, options: .withoutOverwriting)
    return url
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("导出资料搜索报告（Markdown）").font(.title2.bold())
      Text("报告包含文件路径信息和原文摘录，分享前请检查。").foregroundStyle(.secondary)
      ScrollView {
        Text(verbatim: text).textSelection(.enabled).font(.system(.body, design: .monospaced))
          .frame(maxWidth: .infinity, alignment: .leading).padding()
      }.background(Color(nsColor: .textBackgroundColor))
      if !issue.isEmpty { Text(issue).foregroundStyle(.orange) }
      HStack {
        Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier(
          "report.close")
        Spacer()
        if let saved {
          Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
            .accessibilityIdentifier("report.reveal")
        } else {
          Button("保存到库苗报告文件夹") {
            do {
              saved = try Self.save(
                text, in: URL.applicationSupportDirectory.appendingPathComponent("Kumio/报告"))
            } catch { issue = error.localizedDescription }
          }.keyboardShortcut(.defaultAction).accessibilityIdentifier("report.save")
        }
      }
    }.padding(20).frame(width: 620, height: 430)
  }
}
