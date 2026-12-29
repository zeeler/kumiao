import LibraryCore
import QuickLook
import SwiftUI

@MainActor public struct LibraryView: View {
  @StateObject private var model: Browser
  private let version: String
  static func versionLabel(_ info: [String: Any]?) -> String {
    guard let number = info?["CFBundleShortVersionString"] as? String, !number.isEmpty else {
      return "开发版"
    }
    return "v" + number
  }
  @AppStorage("autoUpdate") private var automatic = true
  private let monitor: Bool
  public init() {
    monitor = true
    _model = StateObject(wrappedValue: Browser())
    version = Self.versionLabel(Bundle.main.infoDictionary)
  }
  init(model: Browser, info: [String: Any]? = nil) {
    monitor = false
    _automatic = AppStorage(wrappedValue: true, "autoUpdate", store: model.store)
    _home = State(initialValue: false)
    _model = StateObject(wrappedValue: model)
    version = Self.versionLabel(info)
  }
  @StateObject private var organizer = Organizer()
  @State private var home = true
  @State private var focusRequest = 0
  @State private var removing = false
  @State private var preview: URL?
  @State private var search: SearchModel?
  @State private var reader: ReaderModel?
  public var body: some View {
    screen.task(id: automatic ? model.sources.map(\.id) : []) {
      guard monitor, automatic, !model.sources.isEmpty else { return }
      await organizer.watch(index: SearchIndex()) { model.searchScopes(organizer) }
    }.onChange(of: organizer.revision) {
      if !home && !organizer.running && search == nil && reader == nil { model.refresh() }
      if let search, !search.busy && !search.planning && search.query == search.submitted {
        Task { await search.execute(refresh: true) }
      }
    }
  }
  @ViewBuilder private var screen: some View {
    if let reader {
      Reader(model: reader) { self.reader = nil }
    } else if let search {
      SearchView(
        model: search, close: { self.search = nil },
        read: { file in
          if let origin = search.origin(file) {
            reader = ReaderModel(
              origin.output, preferred: file.path, hit: file.snippet, location: file.location)
          }
        })
    } else {
      browser
    }
  }
  @State private var selection: FolderSelection?
  func addSource() { selection = model.choose() }
  func read() {
    guard let output = organizer.destination else { return }
    var path: String?
    if let root = model.root, let item = model.chosen, item.supported {
      path = item.url.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
    }
    reader = ReaderModel(output, preferred: path)
  }
  var browser: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 20) {
        Button {
          home = true
          focusRequest += 1
        } label: {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label {
              Text("库苗")
            } icon: {
              LeafMark().frame(width: 25, height: 23).alignmentGuide(.firstTextBaseline) { d in
                d.height - 2
              }
            }.font(.title.bold()).foregroundStyle(.green)
            Text(verbatim: version).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
              .lineLimit(1).minimumScaleFactor(0.8).accessibilityIdentifier("library.version")
          }
        }.buttonStyle(.plain).disabled(organizer.running)
          .keyboardShortcut("f", modifiers: [.command, .shift])
          .help("返回首页并搜索（⇧⌘F）").accessibilityLabel("库苗，返回首页并搜索").accessibilityIdentifier(
            "library.home")
        Text("已添加的文件夹").font(.headline).foregroundStyle(.secondary)
        ScrollView {
          ForEach(model.sources) { s in
            Button {
              home = false
              model.select(s)
            } label: {
              Label(s.name, systemImage: "folder.fill").lineLimit(1).truncationMode(.middle).frame(
                maxWidth: .infinity, alignment: .leading
              ).padding(9)
                .background(
                  !home && model.active == s.id ? Color.mint.opacity(0.2) : .clear,
                  in: RoundedRectangle(cornerRadius: 8))
            }.disabled(organizer.running).buttonStyle(.plain).accessibilityIdentifier(
              "source." + s.id.uuidString)
          }
        }
        VStack(alignment: .leading, spacing: 8) {
          if !model.sources.isEmpty {
            Toggle("自动整理", isOn: $automatic).toggleStyle(.switch).controlSize(.small)
              .accessibilityIdentifier("library.auto").help(
                "库苗运行时每 15 秒检查所有已添加的文件夹。仅在本机整理，不发送给 AI。")
            Text(!automatic ? "已暂停" : organizer.checking ? "正在检查文件…" : organizer.status).font(
              .caption
            ).foregroundStyle(.secondary).lineLimit(2).help(organizer.status)
              .accessibilityIdentifier("library.auto.status")
          }
          Divider()
          HStack(spacing: 8) {
            SettingsLink {
              Image(systemName: "gearshape").font(.system(size: 17)).frame(width: 28, height: 28)
                .contentShape(Rectangle())
            }.help("设置（⌘,）").accessibilityLabel("设置").accessibilityIdentifier("library.settings")
            Spacer()
            if !home && model.active != nil {
              Button {
                removing = true
              } label: {
                Image(systemName: "minus").frame(width: 24, height: 28).contentShape(Rectangle())
              }
              .disabled(organizer.running || organizer.checking).help("移除当前文件夹…")
              .accessibilityLabel("移除当前文件夹")
              .accessibilityIdentifier("source.remove")
            }
            Button {
              addSource()
            } label: {
              Image(systemName: "folder.badge.plus").font(.system(size: 16)).frame(
                width: 28, height: 28
              ).contentShape(Rectangle())
            }
            .disabled(organizer.running).keyboardShortcut("o").help("添加文件夹（⌘O）").accessibilityLabel(
              "添加文件夹"
            ).accessibilityIdentifier("source.add")
          }.buttonStyle(.plain).foregroundStyle(.secondary)
        }
      }.padding(18).frame(width: 194).background(.regularMaterial)
      Divider()
      if model.sources.isEmpty {
        ContentUnavailableView {
          Label("我的电脑资料", systemImage: "folder.badge.plus")
        } description: {
          Text(
            automatic ? "添加文件夹后，库苗会在本机整理文档。原文件留在原处，自动整理不会调用 AI。" : "自动整理已暂停。添加文件夹后，可手动整理或开启自动整理。")
        } actions: {
          Button("添加文件夹…") { addSource() }.buttonStyle(.borderedProminent).controlSize(.large)
            .accessibilityIdentifier("welcome.choose")
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if home {
        let roots = model.searchScopes(organizer)
        HomeView(
          model: SearchModel(roots, missing: model.sources.count - roots.count),
          open: { search = $0 }, browse: { home = false },
          read: { file, scope in
            reader = ReaderModel(scope.output, preferred: file.path)
          }, focusRequest: focusRequest, revision: organizer.revision)
      } else {
        VStack(spacing: 0) {
          HStack {
            let atRoot = model.backReturnsHome
            Button {
              if atRoot {
                home = true
              } else if let f = model.folder {
                model.show(f.deletingLastPathComponent())
              }
            } label: {
              Label(atRoot ? "首页" : "上一级", systemImage: "chevron.left")
            }.disabled(atRoot && organizer.running).accessibilityIdentifier("browser.back").help(
              atRoot ? "返回首页" : "上一级")
            Text(model.folder?.lastPathComponent ?? LibraryCopy.title).font(.headline).lineLimit(1)
              .help(
                model.folder?.path ?? "")
            Spacer()
            TextField("按文件名筛选当前文件夹", text: $model.filter).frame(maxWidth: 220).onChange(
              of: model.filter
            ) { model.selected = nil }.accessibilityIdentifier("browser.filter")
            Button {
              model.refresh()
            } label: {
              Image(systemName: "arrow.clockwise")
            }.keyboardShortcut("r").accessibilityIdentifier("browser.reload").help("刷新")
          }.padding()
          Divider()
          OrganizeBar(organizer: organizer, browser: model, read: read)
          content.frame(maxWidth: .infinity, maxHeight: .infinity)
          Divider()
          HStack {
            Text("共 \(model.visible.count) 项").foregroundStyle(.secondary)
            Spacer()
            if let item = model.chosen {
              Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                .accessibilityIdentifier("browser.reveal")
              Button(item.folder ? "进入文件夹" : "快速查看") { open(item) }.keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("browser.open")
            }
          }.padding(12).frame(height: 52)
        }
      }
    }.background(Color(nsColor: .windowBackgroundColor)).tint(
      Color(red: 0.12, green: 0.52, blue: 0.38)
    )
    .onChange(of: model.active, initial: true) { organizer.restore(model.root, id: model.active) }
    .sheet(item: $selection) { draft in
      FolderPreview(selection: draft) { rules in
        let before = model.sources.count
        model.add(rules)
        if model.sources.count > before { home = false }
      }
    }
    .quickLookPreview($preview)
    .alert("移除当前文件夹？", isPresented: $removing) {
      Button("取消", role: .cancel) {}
      if let destination = organizer.destination {
        Button("移除并将整理稿移到废纸篓", role: .destructive) {
          do {
            guard let root = model.root, let id = model.active,
              organizer.folder(root, id, nil) == destination, !overlap(root, destination)
            else { return }
            try FileManager.default.trashItem(at: destination, resultingItemURL: nil)
            model.remove()
          } catch { model.notice = error.localizedDescription }
        }.accessibilityIdentifier("source.trash")
      }
      Button("仅移除文件夹", role: .destructive) { model.remove() }.accessibilityIdentifier(
        "source.confirm")
    } message: {
      Text("原文件始终保留。若同时移走整理稿，手工修改和冲突副本也会移到废纸篓。")
    }
    .alert(
      "文件夹提示",
      isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })
    ) {
      Button("好") { model.notice = nil }
    } message: {
      Text(model.notice ?? "")
    }
  }
  func open(_ item: Entry) { if item.folder { model.show(item.url) } else { preview = item.url } }
  @ViewBuilder var content: some View {
    if model.busy {
      ProgressView("正在读取文件夹…")
    } else if let issue = model.problem {
      ContentUnavailableView {
        Label("暂时无法读取", systemImage: "externaldrive.badge.exclamationmark")
      } description: {
        Text(issue)
      } actions: {
        Button("重试") { model.refresh() }.accessibilityIdentifier("browser.retry")
      }
    } else if model.visible.isEmpty {
      ContentUnavailableView(model.filter.isEmpty ? "没有可显示的项目" : "没有匹配的文件名", systemImage: "folder")
    } else {
      List(model.visible, selection: $model.selected) { item in
        HStack(spacing: 12) {
          Image(systemName: item.folder ? "folder.fill" : item.supported ? "doc.text.fill" : "doc")
            .foregroundStyle(item.folder ? Color.blue : item.supported ? .mint : .secondary).font(
              .title2
            ).frame(width: 28)
          VStack(alignment: .leading, spacing: 4) {
            Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(
              item.url.lastPathComponent)
            if let date = item.modified {
              Text(date, format: .dateTime.year().month().day().hour().minute()).font(.caption)
                .foregroundStyle(.secondary)
            }
          }
          Spacer()
          Text(
            item.folder
              ? "文件夹"
              : ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file)
          ).foregroundStyle(.secondary)
        }.padding(.vertical, 5).contentShape(Rectangle()).tag(item.id).accessibilityIdentifier(
          "entry." + item.url.lastPathComponent)
      }.listStyle(.inset).contextMenu(forSelectionType: URL.self) { _ in
      } primaryAction: { ids in
        if let item = model.items.first(where: { ids.contains($0.id) }) { open(item) }
      }.accessibilityIdentifier("browser.list")
    }
  }
}
