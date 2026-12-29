import LibraryCore
import SwiftUI

enum LibraryCopy {
  static let title = "我的电脑资料"
  static let allFolders = "所有已添加的文件夹"
  static func scope(_ count: Int) -> String {
    count == 0 ? "添加电脑上的文件夹，整理后即可搜索。" : "已添加 \(count) 个文件夹 · 仅搜索已整理的资料"
  }
}

struct Overview {
  static let formats = ["pdf", "docx", "pptx", "xlsx", "md", "txt"]
  static let titles = [
    "pdf": "PDF", "docx": "Word 文档", "pptx": "演示文稿", "xlsx": "电子表格", "md": "Markdown", "txt": "纯文本",
  ]
  let counts: [String: Int]
  let recent: [SearchFile]
  init(_ files: [SearchFile], modified: [String: Date]) {
    counts = Dictionary(grouping: files) { ($0.path as NSString).pathExtension.lowercased() }
      .mapValues(\.count)
    recent = Array(
      files.filter { modified[$0.id] != nil }.sorted {
        modified[$0.id, default: .distantPast] > modified[$1.id, default: .distantPast]
      }.prefix(5))
  }
}

extension SearchModel {
  func destination(_ text: String = "", format: String = "", tab: Int = 0, ai: Bool = false)
    -> SearchModel
  {
    let next = SearchModel(sources, missing: unavailable, index: index)
    next.format = format
    next.tab = tab
    next.natural = ai
    if ai { next.question = text } else { next.query = text }
    if ready && text.isEmpty && format.isEmpty {
      next.result = result
      next.coverage = coverage
      next.ready = true
    }
    return next
  }
}

struct HomeView: View {
  @StateObject var model: SearchModel
  let open: (SearchModel) -> Void
  let browse: () -> Void
  let read: (SearchFile, SearchScope) -> Void
  @State var text = ""
  @StateObject var answer = AnswerSession()
  @AppStorage("ai.endpoint") private var address = ""
  @AppStorage("ai.model") private var modelName = ""
  @Environment(\.openSettings) private var settings
  func ask() {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      focused = true
      return
    }
    guard !address.isEmpty else {
      settings()
      return
    }
    answer.submit(text, model: model) {
      do {
        let config = try ModelEndpoint(address: address, model: modelName)
        return Planner(config: config, token: try EndpointStore().stored(config))
      } catch {
        answer.visible = true
        answer.asked = text
        answer.issue = error.localizedDescription
        return nil
      }
    }
  }
  @State var overview = Overview([], modified: [:])
  @State private var refresh = 0
  var focusRequest = 0
  var revision = 0
  @FocusState private var focused: Bool
  func find() { open(model.destination(text)) }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        HStack {
          VStack(alignment: .leading, spacing: 5) {
            Text(LibraryCopy.title).font(.title.bold()).accessibilityIdentifier("home.title")
            Text(LibraryCopy.scope(model.sources.count + model.unavailable)).font(.callout)
              .foregroundStyle(.secondary).accessibilityIdentifier("home.scope")
          }
          Spacer()
          if model.ready {
            Text("可搜索 \(model.result.files.count) 份 · 去重后 \(model.result.unique) 份")
              .foregroundStyle(.secondary)
          }
          Button {
            refresh += 1
          } label: {
            Image(systemName: "arrow.clockwise")
          }.disabled(model.busy).help("刷新已整理的资料").accessibilityIdentifier("home.refresh")
        }
        HStack(spacing: 10) {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
          TextField("输入关键词或问题", text: $text).textFieldStyle(.plain).focused($focused).onSubmit(
            find
          ).accessibilityIdentifier("home.input")
          Button(action: ask) {
            Label("AI 问答", systemImage: "text.bubble")
          }.disabled(!model.ready || model.busy || !answer.phase.isEmpty).accessibilityIdentifier(
            "home.ask")
          Button("搜索", action: find).buttonStyle(.borderedProminent).accessibilityIdentifier(
            "home.find")
          Button {
            open(model.destination(text, ai: true))
          } label: {
            Label("AI 筛选", systemImage: "sparkles")
          }.help("用一句话查找或统计资料。点击「提问」才会发送给模型。").accessibilityIdentifier("home.ai")
        }.controlSize(.large).padding(12).background(
          .background, in: RoundedRectangle(cornerRadius: 12)
        ).overlay(
          RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor.opacity(focused ? 0.7 : 0.18))
        )
        if !address.isEmpty {
          Text("AI 问答会向 " + (URL(string: address)?.host ?? address) + " 发送问题及最多 8 条相关文件名、标题或正文片段。")
            .font(.caption).foregroundStyle(.secondary).help(modelName + " · " + address)
            .accessibilityIdentifier("answer.endpoint")
        }
        if answer.visible { AnswerPanel(model: model, session: answer) }
        if model.busy && !model.ready {
          ProgressView("正在更新资料概览…").controlSize(.small).frame(maxWidth: .infinity)
        } else if !model.errorText.isEmpty {
          Text(model.errorText).foregroundStyle(.orange)
          Button("重试") { refresh += 1 }.accessibilityIdentifier("home.retry")
        } else if model.ready {
          if !model.coverage.issues.isEmpty || model.unavailable > 0 {
            DisclosureGroup("有 \(model.coverage.issues.count) 项需检查，\(model.unavailable) 个文件夹无法访问") {
              ForEach(Array(model.coverage.issues.prefix(10).enumerated()), id: \.offset) { entry in
                Text(entry.element).frame(maxWidth: .infinity, alignment: .leading)
              }
            }.foregroundStyle(.secondary).accessibilityIdentifier("home.issues")
          }
          if model.result.files.isEmpty {
            ContentUnavailableView {
              Label("还没有可搜索的资料", systemImage: "folder")
            } description: {
              Text("自动整理开启后会检查已添加的文件夹。也可以打开文件夹，点击「整理为 Markdown」。")
            } actions: {
              Button("浏览文件夹", action: browse).accessibilityIdentifier("home.organize")
            }
          } else {
            sections
          }
        }
      }.padding(26).frame(maxWidth: 960)
    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(
      Color(nsColor: .windowBackgroundColor)
    )
    .onDisappear { answer.stop() }
    .onChange(of: focusRequest, initial: true) { if focusRequest > 0 { focused = true } }
    .onChange(of: revision) { refresh += 1 }
    .task(id: refresh) {
      while model.busy { do { try await Task.sleep(for: .milliseconds(100)) } catch { return } }
      if !model.ready || refresh > 0 { await model.execute(refresh: true) }
      overview = Overview(model.result.files, modified: model.coverage.modified)
    }
  }
  var sections: some View {
    let data = model.result
    return VStack(alignment: .leading, spacing: 16) {
      TopicSection(model: model, read: read)
      HStack {
        Text("按文件类型浏览").font(.headline)
        Spacer()
        Button("全部资料 ›") { open(model.destination()) }.buttonStyle(.link).accessibilityIdentifier(
          "home.all")
      }
      LazyVGrid(
        columns: Array(
          repeating: GridItem(.flexible(), spacing: 10),
          count: min(3, max(1, overview.counts.count))), spacing: 10
      ) {
        ForEach(Overview.formats, id: \.self) { ext in
          if let count = overview.counts[ext] {
            Button {
              open(model.destination(format: ext))
            } label: {
              HStack {
                Image(
                  systemName: [
                    "xlsx": "tablecells", "pptx": "rectangle.on.rectangle", "pdf": "doc.richtext",
                  ][ext] ?? "doc.text"
                ).foregroundStyle(.teal).font(.title2)
                Text(Overview.titles[ext] ?? ext.uppercased()).fontWeight(.medium).lineLimit(1)
                  .minimumScaleFactor(0.8)
                Spacer()
                Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
              }.padding(14).background(.background, in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain).accessibilityIdentifier("home.type." + ext)
          }
        }
      }
      HStack(spacing: 18) {
        Text("重复与版本").font(.headline)
        metric("重复组", data.duplicates.count, 1)
        metric("多版本", data.confirmed.count, 2)
        metric("待核对", data.pending.count, 3)
      }
      Divider()
      Text("最近修改的文件").font(.headline)
      ForEach(overview.recent) { file in
        if let scope = model.origin(file), let date = model.coverage.modified[file.id] {
          Button {
            read(file, scope)
          } label: {
            HStack {
              Image(systemName: "doc.text").foregroundStyle(.secondary)
              Text((file.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
              Spacer()
              Text(scope.root.lastPathComponent).lineLimit(1).foregroundStyle(.secondary)
              Text(date, format: .dateTime.year().month().day().hour().minute()).foregroundStyle(
                .secondary
              ).fixedSize()
            }.contentShape(Rectangle())
          }.buttonStyle(.plain).help("阅读整理稿 · " + file.path).accessibilityIdentifier(
            "home.recent." + file.id)
        }
      }
    }
  }
  func metric(_ title: String, _ count: Int, _ tab: Int) -> some View {
    Button("\(title)  \(count)") { open(model.destination(tab: tab)) }.buttonStyle(.link).disabled(
      count == 0
    ).accessibilityIdentifier("home.group.\(tab)")
  }
}
