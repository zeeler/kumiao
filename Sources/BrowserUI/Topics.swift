import LibraryCore
import SwiftUI

@MainActor final class TopicBoard: ObservableObject {
  @Published var groups = [String: [SearchFile]]()
  @Published var pending = [SearchFile]()
  @Published var error = ""
  @Published var running = false
  @Published var completed = 0
  @Published var total = 0
  private var files = [SearchFile]()
  private var labels = [String: [String]]()
  func load(_ index: SearchIndex, _ files: [SearchFile]) {
    self.files = files
    error = ""
    do { labels = try index.topics() } catch {
      labels = [:]
      self.error = "无法读取已保存的主题。" + error.localizedDescription
    }
    update()
  }
  func names(_ file: SearchFile) -> String { labels[file.hash]?.joined(separator: "、") ?? "" }
  func copies(_ file: SearchFile) -> Int { files.filter { $0.hash == file.hash }.count }
  func edit(_ index: SearchIndex, files targets: [SearchFile], old: String?, input: String) throws {
    try index.editTopics(files: targets, replacing: old, with: input)
    load(index, files)
  }
  private func update() {
    var seen = Set<String>()
    var map = [String: [SearchFile]]()
    var queue = [SearchFile]()
    for f in files {
      if let tags = labels[f.hash] {
        for tag in tags { map[tag, default: []].append(f) }
      } else if seen.insert(f.hash).inserted {
        queue.append(f)
      }
    }
    groups = map
    pending = queue
  }
  func run(_ index: SearchIndex, _ client: Planner) async {
    guard !running else { return }
    running = true
    error = ""
    total = pending.count
    completed = 0
    defer {
      running = false
      update()
    }
    for f in pending {
      do {
        try Task.checkCancellation()
        labels[f.hash] = try await index.assign(f, using: client)
        completed += 1
      } catch {
        if !Task.isCancelled { self.error = error.localizedDescription }
        return
      }
    }
  }
}

struct TopicProgress: View {
  @ObservedObject var board: TopicBoard
  let stop: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if board.running {
        Text("正在分类 · 已完成 \(board.completed) / \(board.total) 份")
        ProgressView(value: Double(board.completed), total: Double(max(board.total, 1)))
        Button("停止并保留进度", action: stop).accessibilityIdentifier("topics.stop")
      } else if !board.error.isEmpty {
        Text(board.error).foregroundStyle(.orange).accessibilityIdentifier("topics.error")
      }
    }
  }
}

struct TopicList: View {
  let name: String
  @ObservedObject var board: TopicBoard
  var files: [SearchFile] { board.groups[name] ?? [] }
  @State private var editing = false
  @State private var target: SearchFile?
  @ObservedObject var model: SearchModel
  let select: (SearchFile) -> Void
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading) {
      HStack {
        Text(name).font(.title2.bold()).lineLimit(1).help(name)
        Text("\(files.count) 份").foregroundStyle(.secondary)
        Spacer()
        Button("改名或合并") {
          target = nil
          editing = true
        }.accessibilityIdentifier("topics.rename")
        Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier(
          "topics.close")
      }
      Text("选择文件，阅读整理稿").foregroundStyle(.secondary)
      List(files) { file in
        HStack {
          Button {
            select(file)
          } label: {
            HStack {
              Image(systemName: "doc.text").foregroundStyle(.teal)
              VStack(alignment: .leading) {
                Text((file.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text((model.origin(file)?.root.lastPathComponent ?? "") + "/" + file.path).font(
                  .caption
                ).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
              }
              Spacer()
              Image(systemName: "chevron.right")
            }.padding(.vertical, 4).contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityIdentifier("topics.file." + file.id)
          Button {
            target = file
            editing = true
          } label: {
            Image(systemName: "tag")
          }.buttonStyle(.borderless).help("修改文件的主题").accessibilityLabel("修改文件的主题")
            .accessibilityIdentifier("topics.edit." + file.id)
        }
      }
    }.sheet(isPresented: $editing) { [target] in
      TopicEditor(board: board, index: model.index, name: name, file: target) {
        if target == nil || board.groups[name] == nil { dismiss() }
      }
    }.padding(20).frame(width: 520, height: 370).background(Color(nsColor: .windowBackgroundColor))
  }
}

struct TopicSection: View {
  @ObservedObject var model: SearchModel
  let read: (SearchFile, SearchScope) -> Void
  @StateObject var board = TopicBoard()
  private struct Topic: Identifiable { let id: String }
  private struct Consent: Identifiable {
    let id = UUID()
    let address: String
    let name: String
  }
  @State private var selected: Topic?
  @State private var confirm: Consent?
  @State private var job: Task<Void, Never>?
  @State private var expanded = false
  @Environment(\.openSettings) private var settings
  var store = EndpointStore()
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("按主题浏览").font(.headline)
        Spacer()
        if !board.pending.isEmpty {
          Button {
            if store.address.isEmpty {
              settings()
            } else {
              confirm = Consent(address: store.address, name: store.model)
            }
          } label: {
            Label(
              board.groups.isEmpty ? "AI 自动分类" : "继续分类（\(board.pending.count)）",
              systemImage: "sparkles")
          }.accessibilityIdentifier("topics.start")
        }
      }
      if board.groups.isEmpty {
        Text("用 AI 按正文归类，同一份资料可以属于多个主题。").foregroundStyle(.secondary)
      } else {
        let names = board.groups.keys.sorted { a, b in
          let x = board.groups[a]?.count ?? 0
          let y = board.groups[b]?.count ?? 0
          return x == y ? a.localizedStandardCompare(b) == .orderedAscending : x > y
        }
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 148), alignment: .leading)], alignment: .leading,
          spacing: 8
        ) {
          ForEach(Array(names.prefix(expanded ? names.count : 6)), id: \.self) { tag in
            Button {
              selected = Topic(id: tag)
            } label: {
              HStack {
                Text(tag).lineLimit(1)
                Spacer()
                Text("\(board.groups[tag]?.count ?? 0)").foregroundStyle(.secondary)
              }.padding(9).background(
                Color.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).help(tag).accessibilityIdentifier("topics.tag." + tag)
          }
        }
        if names.count > 6 {
          Button(expanded ? "收起" : "全部 \(names.count) 个主题") { expanded.toggle() }.buttonStyle(.link)
            .accessibilityIdentifier("topics.expand")
        }
      }
      if confirm == nil && !board.error.isEmpty { Text(board.error).foregroundStyle(.orange) }
    }.onAppear { board.load(model.index, model.result.files) }
      .onChange(of: model.result.files.map { $0.id + $0.hash }) {
        if confirm == nil && selected == nil { board.load(model.index, model.result.files) }
      }
      .sheet(item: $selected, onDismiss: { board.load(model.index, model.result.files) }) { topic in
        TopicList(name: topic.id, board: board, model: model) { file in
          selected = nil
          if let scope = model.origin(file) { read(file, scope) }
        }
      }
      .sheet(item: $confirm, onDismiss: { board.load(model.index, model.result.files) }) {
        consent in
        VStack(alignment: .leading, spacing: 14) {
          Text("按内容自动分类").font(.title2.bold())
          Text(consent.name + " · " + consent.address).textSelection(.enabled)
          Text(
            "将处理所有已添加文件夹中尚未分类的 \(board.pending.count) 份不同资料。每份向上面的模型发送整理稿正文开头最多 1,200 个字符。片段可能含私人信息，服务商可能收费。"
          )
          Text("重复文件只处理一次。主题保存在这台电脑上，原文件留在原处。").foregroundStyle(.secondary)
          TopicProgress(board: board) { job?.cancel() }
          if !board.running {
            HStack {
              Button("取消") { confirm = nil }.keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("topics.cancel")
              Spacer()
              Button(board.error.isEmpty ? "确认并开始" : "重试") {
                do {
                  let config = try ModelEndpoint(address: consent.address, model: consent.name)
                  let client = Planner(config: config, token: try store.stored(config))
                  job = Task {
                    await board.run(model.index, client)
                    if board.error.isEmpty { confirm = nil }
                  }
                } catch { board.error = error.localizedDescription }
              }.buttonStyle(.borderedProminent).accessibilityIdentifier("topics.confirm")
            }
          }
        }.padding(24).frame(width: 460).fixedSize(horizontal: false, vertical: true)
          .interactiveDismissDisabled(board.running)
      }.onDisappear { job?.cancel() }
  }
}

struct TopicEditor: View {
  @ObservedObject var board: TopicBoard
  let index: SearchIndex
  let name: String
  let file: SearchFile?
  let done: () -> Void
  @State private var input = ""
  @State private var error = ""
  @State private var confirming = false
  @Environment(\.dismiss) var dismiss
  var value: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }
  var merging: Bool { file == nil && value != name && board.groups[value] != nil }
  func save() {
    do {
      try board.edit(
        index, files: file.map { [$0] } ?? board.groups[name] ?? [], old: file == nil ? name : nil,
        input: value)
      dismiss()
      done()
    } catch { self.error = error.localizedDescription }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(file == nil ? "改名或合并主题" : "修改文件的主题").font(.title2.bold())
      if let file {
        Text((file.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
        Text("多个主题用顿号分开。内容相同的文件共用主题，本次会更新 \(board.copies(file)) 份文件。").foregroundStyle(.secondary)
      } else {
        Text("修改「\(name)」下的 \(board.groups[name]?.count ?? 0) 份资料。选择已有主题可以合并，其他主题会保留。")
          .foregroundStyle(.secondary)
      }
      HStack {
        TextField("主题名称", text: $input).textFieldStyle(.roundedBorder).accessibilityIdentifier(
          "topics.input")
        Menu(file == nil ? "合并到" : "添加主题") {
          ForEach(board.groups.keys.sorted().filter { file != nil || $0 != name }, id: \.self) {
            item in
            Button(item) { input = file == nil || value.isEmpty ? item : value + "、" + item }
              .accessibilityIdentifier("topics.choose." + item)
          }
        }.fixedSize().disabled(file == nil && board.groups.count < 2).accessibilityIdentifier(
          "topics.picker")
      }
      if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      HStack {
        Text("仅在本机保存，不改动原文件").font(.caption).foregroundStyle(.secondary)
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier(
          "topics.abort")
        Button(merging ? "合并…" : "保存") { if merging { confirming = true } else { save() } }
          .buttonStyle(.borderedProminent).disabled(value.isEmpty || (file == nil && value == name))
          .accessibilityIdentifier("topics.save")
      }
    }.padding(24).frame(width: 460).fixedSize(horizontal: false, vertical: true).background(
      Color(nsColor: .windowBackgroundColor)
    )
    .onAppear { input = file.map { board.names($0) } ?? name }
    .alert("将「\(name)」合并到「\(value)」？", isPresented: $confirming) {
      Button("取消", role: .cancel) {}
      Button("确认合并") { save() }.accessibilityIdentifier("topics.merge")
    } message: {
      Text("合并后不再单独显示原主题。已在两个主题里的文件只列一次。")
    }
  }
}
