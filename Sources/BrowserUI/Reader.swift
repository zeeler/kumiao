import LibraryCore
import SwiftUI

@MainActor final class ReaderModel: ObservableObject {
  @Published var docs = [Draft]()
  @Published var selection: String?
  @Published var query = ""
  @Published var source = ""
  @Published var blocks = [Reading]()
  @Published var problem: String?
  @Published var loading = false
  @Published var raw = false
  private var loaded: String?
  var filtered: [Draft] { docs.filter { $0.matches(query) } }
  var current: Draft? { docs.first { $0.path == selection } }
  let root: URL
  let preferred: String?
  let hit: String
  let location: String
  @Published var hitIndex: Int?
  init(_ root: URL, preferred: String?, hit: String = "", location: String = "") {
    self.location = location
    self.hit = hit
    self.root = root
    self.preferred = preferred
  }
  func load() async {
    problem = nil
    loading = true
    do {
      let files = try await Task.detached { try Draft.active(self.root) }.value
      docs = files
      if let preferred, files.contains(where: { $0.path == preferred }) {
        selection = preferred
      } else if let preferred {
        selection = nil
        problem = "未找到「" + preferred + "」的整理稿，请在左侧选择其他资料或返回重新整理。"
      } else {
        selection = files.first?.id
      }
    } catch { problem = error.localizedDescription }
    loading = false
  }
  func read() async {
    guard let doc = current else {
      if !docs.isEmpty { loading = false }
      return
    }
    if loaded == doc.id { return }
    loaded = nil
    problem = nil
    loading = true
    blocks = []
    source = ""
    let loc = selection == preferred ? location : ""
    let fragment = hit
    let worker = Task.detached(priority: .userInitiated) {
      let text = try String(contentsOf: doc.url, encoding: .utf8)
      let result = Reading.parseLocated(text, location: loc, fragment: fragment)
      return (text, result.0, result.1)
    }
    do {
      let result = try await withTaskCancellationHandler(
        operation: { try await worker.value }, onCancel: { worker.cancel() })
      guard !Task.isCancelled, selection == doc.id else { return }
      loaded = doc.id
      source = result.0
      blocks = result.1
      hitIndex = result.2
    } catch {
      guard !Task.isCancelled else { return }
      problem = error.localizedDescription
    }
    loading = false
  }
}

private struct DraftLabel: View {
  let doc: Draft
  var header = false
  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(verbatim: doc.displayName).font(header ? .headline : .body).lineLimit(1).truncationMode(
        .middle)
      HStack(spacing: 5) {
        Text(verbatim: "原文件 " + doc.originalName).lineLimit(1).truncationMode(.middle)
          .layoutPriority(1)
        let parent = (doc.path as NSString).deletingLastPathComponent
        if !parent.isEmpty { Text(verbatim: "· " + parent).lineLimit(1).truncationMode(.middle) }
      }.font(.caption).foregroundStyle(.secondary)
    }.help(doc.path)
  }
}
struct Reader: View {
  @ObservedObject var model: ReaderModel
  let close: () -> Void
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 14) {
        Button(action: close) { Label("返回", systemImage: "chevron.left") }.keyboardShortcut(
          .cancelAction
        ).accessibilityIdentifier("reader.back")
        if let doc = model.current {
          DraftLabel(doc: doc, header: true).accessibilityIdentifier("reader.title")
        } else {
          Text("整理稿").font(.headline)
        }
        Spacer()
        Picker("查看方式", selection: $model.raw) {
          Text("阅读").tag(false)
          Text("Markdown").tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 142).accessibilityIdentifier(
          "reader.mode")
        Button {
          NSWorkspace.shared.activateFileViewerSelecting([model.current?.url ?? model.root])
        } label: {
          Image(systemName: "folder")
        }.help("在访达中显示").accessibilityIdentifier("reader.reveal")
      }.padding(14)
      Divider()
      HStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 10) {
          Text("整理稿  ·  \(model.filtered.count)").font(.headline).padding(.horizontal, 14)
          TextField("筛选文件名或路径", text: $model.query).textFieldStyle(.roundedBorder).padding(
            .horizontal, 12
          ).accessibilityIdentifier("reader.filter")
          if model.filtered.isEmpty {
            Text("暂无匹配项").foregroundStyle(.secondary).padding()
            Spacer()
          } else {
            List(model.filtered, selection: $model.selection) { doc in
              DraftLabel(doc: doc).padding(.vertical, 5).tag(doc.id).help(doc.path)
                .accessibilityIdentifier(
                  "reader.item." + doc.id)
            }.listStyle(.inset).accessibilityIdentifier("reader.list")
          }
        }.padding(.top, 16).frame(width: 224).background(Color(nsColor: .controlBackgroundColor))
        Divider()
        detail.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }.background(Color(nsColor: .textBackgroundColor))
      .task { if model.docs.isEmpty { await model.load() } }
      .task(id: model.selection) { await model.read() }
  }
  @ViewBuilder var detail: some View {
    if model.loading {
      ProgressView("正在打开整理稿…")
    } else if let issue = model.problem {
      ContentUnavailableView {
        Label("暂时无法打开", systemImage: "doc.badge.ellipsis")
      } description: {
        Text(issue)
      } actions: {
        Button("重试") {
          Task { if model.current == nil { await model.load() } else { await model.read() } }
        }.accessibilityIdentifier("reader.retry")
      }
    } else if let doc = model.current {
      let target = model.hitIndex
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 12) {
            if doc.path == model.preferred && ["文件名", "文档标题"].contains(model.location) {
              Text(
                verbatim: model.location + " · "
                  + (model.location == "文件名" ? doc.originalName : model.hit)
              ).padding(8).background(Color.yellow.opacity(0.24)).accessibilityIdentifier(
                "reader.citation")
            }
            if model.raw {
              Text(verbatim: model.source).font(.system(.body, design: .monospaced))
                .accessibilityIdentifier("reader.source")
            } else {
              ForEach(model.blocks.indices, id: \.self) { i in
                block(model.blocks[i], doc.url.deletingLastPathComponent()).background(
                  i == target ? Color.yellow.opacity(0.25) : Color.clear
                ).id(i)
              }
            }
          }.font(.system(size: 16)).lineSpacing(4).textSelection(.enabled).frame(
            maxWidth: 800, alignment: .leading
          ).padding(28)
        }.id(doc.id + String(model.raw)).accessibilityIdentifier("reader.body")
          .environment(\.openURL, OpenURLAction { _ in .discarded }).onAppear {
            if let target, !model.raw { proxy.scrollTo(target, anchor: .center) }
          }
      }
    } else {
      ContentUnavailableView("选择一份整理稿", systemImage: "book")
    }
  }
  func rich(_ s: String) -> Text {
    if let a = try? AttributedString(
      markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
    {
      return Text(a)
    }
    return Text(verbatim: s)
  }
  @ViewBuilder func block(_ value: Reading, _ base: URL) -> some View {
    switch value {
    case .heading(let s, let n):
      rich(s).font(n == 1 ? .largeTitle : n == 2 ? .title2 : .headline).bold().padding(.top, 6)
    case .text(let s): rich(s)
    case .code(let s):
      Text(verbatim: s).font(.system(.body, design: .monospaced)).padding().background(
        .quaternary, in: RoundedRectangle(cornerRadius: 8))
    case .picture(let alt, let path):
      if let url = Reading.imageURL(path, base), let image = NSImage(contentsOf: url) {
        Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: min(740, image.size.width))
          .accessibilityLabel(alt)
      } else {
        Label("图片未载入 · " + alt, systemImage: "photo").foregroundStyle(.secondary)
      }
    case .table(let rows):
      ScrollView(.horizontal) {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
          ForEach(rows.indices, id: \.self) { r in
            GridRow {
              ForEach(rows[r].indices, id: \.self) { c in
                Text(verbatim: rows[r][c]).font(.body).fontWeight(r == 0 ? .semibold : .regular)
                  .padding(9).frame(minWidth: 86, maxWidth: 340, alignment: .leading)
              }
            }.background(
              r == 0 ? Color.mint.opacity(0.17) : Color.secondary.opacity(r % 2 == 0 ? 0.08 : 0.03))
          }
        }.clipShape(RoundedRectangle(cornerRadius: 7))
      }
    }
  }
}
