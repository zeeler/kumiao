import LibraryCore
import SwiftUI

struct ResultRow: View {
  let file: SearchFile
  let root: URL?
  let terms: [String]
  let reviewing: Bool
  let read: () -> Void
  let preview: () -> Void
  let edit: () -> Void
  var omit: (() -> Void)? = nil
  var related: (() -> Void)? = nil
  @Environment(\.colorScheme) private var scheme
  private var name: String { (file.path as NSString).lastPathComponent }
  private var kind: String { (name as NSString).pathExtension.uppercased() }
  private var color: Color {
    switch kind {
    case "PDF": return .red
    case "DOCX": return .blue
    case "PPTX": return .orange
    case "XLSX": return .green
    case "MD": return .teal
    default: return .secondary
    }
  }
  private func highlighted(_ s: String) -> Text {
    var value = AttributedString()
    var start = s.startIndex
    for r in ResultPresentation.ranges(s, terms) {
      value.append(AttributedString(String(s[start..<r.lowerBound])))
      var highlight = AttributedString(String(s[r]))
      highlight.foregroundColor =
        scheme == .dark ? Color.mint : Color(red: 0.02, green: 0.37, blue: 0.27)
      highlight.backgroundColor = Color.mint.opacity(0.18)
      value.append(highlight)
      start = r.upperBound
    }
    value.append(AttributedString(String(s[start...])))
    return Text(value)
  }
  var body: some View {
    let full = root?.appendingPathComponent(file.path).path ?? file.path
    let path = ResultPresentation.folder(root?.lastPathComponent ?? "", file.path)
    let excerpt = ResultPresentation.clean(file.snippet)
    HStack(alignment: .top, spacing: 13) {
      Text(kind).font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(color)
        .frame(width: 42, height: 32).background(
          color.opacity(0.1), in: RoundedRectangle(cornerRadius: 7)
        ).padding(.top, 2)
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 9) {
          Button(action: read) {
            highlighted(name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
              .truncationMode(.middle)
          }
          .buttonStyle(.plain).help("阅读整理稿 · " + name).accessibilityIdentifier(
            "search.read." + file.id)
          if file.partial { Text("部分解析").font(.caption).foregroundStyle(.orange) }
          Spacer(minLength: 4)
          if reviewing {
            Text(
              file.evidence
                + (file.revision.isEmpty || file.evidence.contains("修订号 ")
                  ? "" : " · " + file.revision)
            ).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(file.evidence)
            Button("核对版本", action: edit).accessibilityIdentifier("search.edit." + file.id)
          }
          Button(action: preview) { Image(systemName: "eye").frame(width: 23, height: 20) }
            .buttonStyle(.plain).foregroundStyle(.secondary).help("查看原文件").accessibilityLabel(
              "查看原文件"
            )
            .accessibilityIdentifier("search.original." + file.id)
          Menu {
            Button("阅读整理稿", action: read).accessibilityIdentifier("search.menu.read." + file.id)
            Button("查看原文件", action: preview).accessibilityIdentifier(
              "search.menu.original." + file.id)
            if let related, !file.group.isEmpty {
              Button("查看全库同组资料", action: related).accessibilityIdentifier(
                "search.related." + file.id)
            }
            if let omit {
              Button("从本次统计中排除", action: omit).accessibilityIdentifier("search.omit." + file.id)
            }
            if !reviewing {
              Button("核对版本", action: edit).accessibilityIdentifier("search.edit." + file.id)
            }
          } label: {
            Image(systemName: "ellipsis").frame(width: 22, height: 20)
          }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("更多操作")
            .accessibilityLabel("更多操作").accessibilityIdentifier("search.more." + file.id)
        }
        if !excerpt.isEmpty && file.location != "文件路径" {
          highlighted(excerpt).font(.body).lineSpacing(3).lineLimit(2).textSelection(.enabled).help(
            file.snippet)
        }
        HStack(spacing: 8) {
          Image(systemName: "folder").accessibilityHidden(true)
          highlighted(path).lineLimit(1).truncationMode(.middle)
          if !file.position.isEmpty {
            Text("·")
            Text(file.location == "文件路径" ? "路径匹配" : file.position).lineLimit(1).layoutPriority(1)
          }
        }.font(.caption).foregroundStyle(.secondary).help(full)
      }
    }.padding(.vertical, 12).overlay(alignment: .bottom) { Divider() }
  }
}
