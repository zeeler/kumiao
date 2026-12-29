import LibraryCore
import SwiftUI

@MainActor final class Organizer: ObservableObject {
  @Published var conflicts = [String: URL]()
  @Published var failures = [String]()
  @Published var checking = false
  @Published var revision = 0
  @Published var status = "等待检查"
  private var needsSync = true
  private var reports = [String: Report]()
  private var active: UUID?
  private var offline = Set<String>()
  private var lastScopes = [String]()
  func watch(index: SearchIndex, interval: Duration = .seconds(15), scopes: () -> [SearchScope])
    async
  {
    while !Task.isCancelled {
      await check(scopes(), index: index)
      do { try await Task.sleep(for: interval) } catch { return }
    }
  }
  func check(_ scopes: [SearchScope], index: SearchIndex) async {
    guard !running, !checking, !scopes.isEmpty, !Task.isCancelled else { return }
    if lastScopes != scopes.map(\.id) { needsSync = true }
    checking = true
    defer { checking = false }
    var problems = 0
    var failure = ""
    for scope in scopes {
      if Task.isCancelled { return }
      let worker = Task.detached(priority: .utility) {
        try exportFolder(scope.root, to: scope.output, automatic: true, excluding: scope.exclusions)
      }
      do {
        let result = try await withTaskCancellationHandler(
          operation: { try await worker.value }, onCancel: { worker.cancel() })
        reports[scope.id] = result
        if offline.remove(scope.id) != nil || result.changed { needsSync = true }
        problems += result.issues.count
        if scope.id == active?.uuidString {
          destination = scope.output
          conflicts = result.conflicts
          failures = result.failures
          issues = result.issues
          if result.changed || message.isEmpty { message = "自动整理 · " + result.summary }
        }
      } catch is CancellationError { return } catch {
        if offline.insert(scope.id).inserted { needsSync = true }
        problems += 1
        failure = scope.root.lastPathComponent + " · " + error.localizedDescription
        if scope.id == active?.uuidString {
          issues = [failure]
          message = "自动整理未完成"
        }
      }
    }
    if needsSync && !Task.isCancelled {
      let worker = Task.detached(priority: .utility) { try index.sync(scopes) }
      do {
        _ = try await withTaskCancellationHandler(
          operation: { try await worker.value }, onCancel: { worker.cancel() })
        lastScopes = scopes.map(\.id)
        needsSync = false
        revision += 1
      } catch { failure = error.localizedDescription }
    }
    status =
      !failure.isEmpty
      ? failure
      : problems > 0
        ? "有 " + String(problems) + " 项需检查"
        : "已检查 " + Date().formatted(date: .omitted, time: .shortened)
  }
  @Published var running = false
  @Published var message = ""
  @Published var issues = [String]()
  @Published var destination: URL?
  private var task: Task<Report, Error>?
  func folder(_ root: URL, _ id: UUID, _ base: URL?) -> URL {
    let dir = base ?? URL.applicationSupportDirectory.appendingPathComponent("Kumio/整理稿")
    return dir.appendingPathComponent(
      root.lastPathComponent + "-" + id.uuidString.prefix(8), isDirectory: true)
  }
  func restore(_ root: URL?, id: UUID?, base: URL? = nil) {
    guard !running else { return }
    conflicts = [:]
    failures = []
    active = id
    destination = nil
    message = ""
    issues = []
    guard let root, let id else { return }
    let dest = folder(root, id, base)
    if FileManager.default.fileExists(atPath: dest.path) { destination = dest }
    if let result = reports[id.uuidString] {
      issues = result.issues
      conflicts = result.conflicts
      failures = result.failures
      message = result.summary
    }
  }
  func start(
    _ root: URL, id: UUID, base: URL? = nil, includeNotes: Bool = false,
    excluding rules: Set<String> = [], retry: String? = nil
  ) {
    guard !running, !checking else { return }
    let dest = folder(root, id, base)
    running = true
    message = "正在读取 " + root.lastPathComponent
    issues = []
    destination = nil
    let worker = Task.detached(priority: .utility) {
      let total = try retry == nil ? Inventory(root, excluding: rules).paths.count : 1
      let progress = Progress(totalUnitCount: Int64(total))
      return try exportFolder(
        root, to: dest, includeNotes: includeNotes, excluding: rules, retry: retry
      ) { path in
        let done = Int(progress.completedUnitCount)
        progress.completedUnitCount += 1

        Task { @MainActor in
          if self.running {
            self.message =
              "已处理 " + String(done) + " · 待处理 " + String(max(0, total - done)) + " · " + path
          }
        }
      }
    }
    task = worker
    Task {
      defer {
        running = false
        task = nil
      }
      do {
        let result = try await worker.value
        reports[id.uuidString] = result
        needsSync = true
        revision += 1
        message = root.lastPathComponent + " · " + result.summary
        conflicts = result.conflicts
        failures = result.failures
        issues = result.issues
      } catch is CancellationError { message = "已停止，下次可继续整理" } catch {
        message = "整理未完成"
        issues = [error.localizedDescription]
      }
      if FileManager.default.fileExists(atPath: dest.path) { destination = dest }
    }
  }
  func stop() { task?.cancel() }
}

struct OrganizeBar: View {
  @ObservedObject var organizer: Organizer
  @ObservedObject var browser: Browser
  let read: () -> Void
  @State private var details = false
  @State private var notes = false
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        if organizer.running {
          ProgressView().controlSize(.small)
          Button("停止") { organizer.stop() }.accessibilityIdentifier("export.stop")
        } else {
          Button {
            if let root = browser.root, let id = browser.active {
              organizer.start(root, id: id, includeNotes: notes, excluding: browser.excluded)
            }
          } label: {
            Label("整理为 Markdown", systemImage: "doc.badge.gearshape")
          }
          .buttonStyle(.borderedProminent).disabled(browser.root == nil || organizer.checking)
          .accessibilityIdentifier(
            "export.start")
          Toggle("含演讲备注", isOn: $notes).toggleStyle(.checkbox).accessibilityIdentifier(
            "export.notes"
          ).help("将 PPT 演讲者备注单独写入 speaker-notes.txt，分享文件夹时请留意隐私。").onChange(of: browser.active) {
            notes = false
          }
        }
        Spacer()
        if !organizer.issues.isEmpty {
          Button("查看提示 (\(organizer.issues.count))") { details = true }.accessibilityIdentifier(
            "export.issues")
        }
        if let url = organizer.destination {
          Button("阅读整理稿", action: read).accessibilityIdentifier("export.show")
            .contextMenu {
              Button("在访达中显示整理稿目录") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                .accessibilityIdentifier("export.reveal")
            }
            .help("在库苗内浏览 " + url.lastPathComponent)
        }
      }
      let hint = organizer.message.isEmpty ? "仅整理选定范围，原文件保持不变。" : ""
      Text(hint.isEmpty ? organizer.message : hint).font(.callout).foregroundStyle(.secondary)
        .lineLimit(2).truncationMode(.middle).help(organizer.message).accessibilityIdentifier(
          "export.status")
    }.padding(14).background(Color.mint.opacity(0.075))
      .sheet(isPresented: $details) {
        VStack(alignment: .leading) {
          Text("整理提示").font(.title2.bold())
          Text("修复原文件或移开冲突的整理稿后，再次整理即可重试。")
          List {
            ForEach(organizer.failures, id: \.self) { path in
              HStack {
                Text(path).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let dir = organizer.conflicts[path] {
                  Button("查看新稿") { NSWorkspace.shared.open(dir) }.accessibilityIdentifier(
                    "conflict." + path)
                }
                Button("单独重试") {
                  guard let root = browser.root, let id = browser.active else { return }
                  details = false
                  organizer.start(
                    root, id: id, includeNotes: notes, excluding: browser.excluded, retry: path)
                }.disabled(organizer.checking || organizer.running).accessibilityIdentifier(
                  "retry." + path)
              }
            }
            ForEach(organizer.issues, id: \.self) { issue in Text(issue).textSelection(.enabled) }
          }
          if let dest = organizer.destination {
            Button("在访达中查看整理稿目录") { NSWorkspace.shared.open(dest) }.accessibilityIdentifier(
              "export.folder")
          }
          Button("完成") { details = false }.keyboardShortcut(.defaultAction).accessibilityIdentifier(
            "export.close")
        }.padding().frame(width: 540, height: 350)
      }
  }
}
