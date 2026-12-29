import LibraryCore
import SwiftUI

struct FolderSelection: Identifiable {
  let id = UUID()
  let urls: [URL]
}
struct FolderPreview: View {
  let selection: FolderSelection
  let confirm: ([URL: Set<String>]) -> Void
  @Environment(\.dismiss) var dismiss
  @State var scans = [URL: Inventory]()
  @State var excluded = [URL: Set<String>]()
  @State private var problems = [URL: String]()
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("选择要整理的资料").font(.title2.bold())
      Text("取消勾选私密子文件夹。确认前只检查文件列表，不提取正文。").foregroundStyle(.secondary)
      List(selection.urls, id: \.self) { url in
        VStack(alignment: .leading, spacing: 8) {
          Text(url.path).font(.headline).lineLimit(2).truncationMode(.middle)
          if let scan = scans[url] {
            let skip = excluded[url] ?? []
            let included = scan.paths.filter { !isExcluded($0, from: skip) }
            let counts = Dictionary(grouping: included) {
              ($0 as NSString).pathExtension.uppercased()
            }.mapValues(\.count)
            Text(
              "将整理 " + String(included.count) + " 份  ·  "
                + counts.keys.sorted().map { $0 + " " + String(counts[$0]!) }.joined(
                  separator: "   ")
            ).foregroundStyle(.secondary)
            if !scan.inaccessible.isEmpty {
              Text("有 " + String(scan.inaccessible.count) + " 个子文件夹无法访问").foregroundStyle(.orange)
            }
            ForEach(scan.folders, id: \.self) { folder in
              Toggle(
                folder,
                isOn: Binding(
                  get: { !isExcluded(folder, from: skip) },
                  set: { on in
                    if on {
                      excluded[url, default: []].remove(folder)
                    } else {
                      excluded[url, default: []].insert(folder)
                    }
                  })
              ).disabled(isExcluded(folder, from: skip.subtracting([folder])))
                .accessibilityIdentifier("preview.folder." + url.lastPathComponent + "." + folder)
            }
          } else if let msg = problems[url] {
            Text(msg).foregroundStyle(.orange)
          } else {
            ProgressView("正在统计文件…").controlSize(.small)
          }
        }.padding(.vertical, 6)
      }
      let location = URL.applicationSupportDirectory.appendingPathComponent("Kumio/整理稿").path
      Text("原文件保持不变。整理稿保存在本机").foregroundStyle(.secondary)
      Text(location).font(.caption).lineLimit(1).truncationMode(.middle).help(location)
        .textSelection(.enabled)
      HStack {
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier(
          "preview.cancel")
        Spacer()
        Button("确认添加") {
          let rules = Dictionary(uniqueKeysWithValues: scans.keys.map { ($0, excluded[$0] ?? []) })
          dismiss()
          confirm(rules)
        }.buttonStyle(.borderedProminent).disabled(
          scans.isEmpty || scans.count + problems.count != selection.urls.count
        ).accessibilityIdentifier("preview.confirm")
      }
    }.padding(20).frame(width: 580, height: 414).background(Color(nsColor: .windowBackgroundColor))
      .task {
        for url in selection.urls where scans[url] == nil {
          if Task.isCancelled { return }
          let worker = Task.detached(priority: .utility) { try Inventory(url) }
          do {
            scans[url] = try await withTaskCancellationHandler(
              operation: { try await worker.value }, onCancel: { worker.cancel() })
          } catch { problems[url] = error.localizedDescription }
        }
      }
  }
}
