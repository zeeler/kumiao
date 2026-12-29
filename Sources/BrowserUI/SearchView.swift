import LibraryCore
import QuickLook
import SwiftUI

struct SearchView: View {
  @ObservedObject var model: SearchModel
  let close: () -> Void
  let read: (SearchFile) -> Void
  var store = EndpointStore()
  @State private var report = false
  @State private var related: SearchFile?
  @State private var editing: SearchFile?
  @State private var preview: URL?
  @State private var details = false
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Button(action: close) { Label("返回", systemImage: "chevron.left") }.keyboardShortcut(
          .cancelAction
        ).accessibilityIdentifier("search.back")
        Picker("查询方式", selection: $model.natural) {
          Text("关键词").tag(false)
          Text("AI 筛选").tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 162).disabled(
          model.busy || model.planning
        ).accessibilityIdentifier("search.mode")
          .onChange(of: model.natural) {
            model.tab = 0
            submit()
          }

        Spacer()
        Button("导出报告") { report = true }.accessibilityIdentifier("report.open").disabled(
          !model.ready || model.busy || model.planning || (model.natural && model.plan == nil)
            || (!model.natural && model.submitted != model.query))
        Menu {
          Button("刷新索引") { Task { await model.execute(refresh: true) } }.accessibilityIdentifier(
            "search.refresh")
          Button("重建索引") { Task { await model.execute(rebuild: true) } }.accessibilityIdentifier(
            "search.rebuild")
        } label: {
          Image(systemName: "arrow.triangle.2.circlepath")
        }.menuStyle(.borderlessButton).fixedSize().disabled(model.busy || model.planning)
          .accessibilityIdentifier(
            "search.update")
      }.padding(.horizontal, 20).padding(.vertical, 10)
      Divider()
      VStack(spacing: 9) {
        if model.natural {
          QuestionBar(model: model, store: store)
        } else {
          HStack {
            TextField("搜索已整理的资料，多个词用空格分开", text: $model.query).textFieldStyle(.roundedBorder)
              .onSubmit {
                submit()
              }.accessibilityIdentifier("search.input")
            Picker("匹配", selection: $model.every) {
              Text("任一词").tag(false)
              Text("全部词").tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 154).accessibilityIdentifier(
              "search.match")
            Button("搜索") { submit() }.buttonStyle(.borderedProminent).accessibilityIdentifier(
              "search.run")
          }.controlSize(.large)
        }
        HStack {
          Picker("文件夹", selection: $model.scope) {
            Text(LibraryCopy.allFolders).tag("")
            ForEach(model.sources, id: \.id) { s in
              Text(s.root.lastPathComponent + " · " + s.id.prefix(4)).tag(s.id)
            }
          }.frame(maxWidth: 235).accessibilityIdentifier("search.scope")
          if !model.natural {
            Picker("类型", selection: $model.format) {
              Text("全部格式").tag("")
              ForEach(Overview.formats, id: \.self) {
                Text($0.uppercased()).tag($0)
              }
            }.frame(width: 155).accessibilityIdentifier("search.type")
          }
          Spacer()
          if model.natural, let plan = model.plan {
            Text(plan.summary).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
              .help(plan.summary).accessibilityIdentifier("ai.conditions")
          }
        }
        .disabled(model.planning)
      }.padding(.horizontal, 20).padding(.vertical, 12).background(Color.mint.opacity(0.05))
        .disabled(model.busy)
        .onChange(of: model.scope) { submit() }.onChange(of: model.format) { submit() }.onChange(
          of: model.every
        ) { submit() }
      if model.natural && model.plan == nil && model.errorText.isEmpty {
        ContentUnavailableView(
          "用一句话查找或统计电脑资料", systemImage: "text.magnifyingglass",
          description: Text("试试“查找隐私和安全相关的文档，有多少份、几个版本？”\n只查询已整理的资料。未配置模型时仍可使用关键词搜索。"))
      } else {
        HStack(spacing: 19) {
          tab("文件", 0, model.shown.count)
          tab("重复组", 1, model.result.duplicates.count)
          tab("多版本", 2, model.result.confirmed.count)
          tab("待核对", 3, model.result.pending.count)
          Spacer(minLength: 4)
          if model.ready && !model.busy {
            Text(summary).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(
              model.result.answer
            ).accessibilityIdentifier("ai.answer")
          }
        }.padding(.horizontal, 20).background(Color(nsColor: .textBackgroundColor))
          .accessibilityElement(children: .contain).accessibilityIdentifier("search.tabs")
        Divider()
        if !model.natural && model.submitted != model.query && !model.busy {
          Text("输入已修改，按回车更新结果").foregroundStyle(.secondary)
        }
        if !model.omitted.isEmpty {
          HStack {
            Text("本次已排除 " + String(model.omitted.count) + " 份，重新查询时恢复")
            Spacer()
            Button("恢复全部") { model.restoreResults() }.accessibilityIdentifier("search.restore")
          }.padding(.horizontal, 20).padding(.vertical, 6).background(Color.orange.opacity(0.08))
        }
        content.disabled(model.planning).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      Divider()
      HStack {
        let missing = model.coverage.issues.count + model.unavailable
        Text("可搜索 \(model.coverage.indexed) 份")
        if model.coverage.partial > 0 { Text("· 部分解析 \(model.coverage.partial)") }
        Button(missing > 0 ? "需检查 \(missing) 项" : "查看整理情况") { details = true }.buttonStyle(.link)
          .accessibilityIdentifier("search.coverage")
        Spacer()
        Text("仅显示已整理的资料")
      }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.vertical, 8)
    }.background(Color(nsColor: .windowBackgroundColor)).tint(
      Color(red: 0.12, green: 0.52, blue: 0.38)
    )
    .task { if !model.ready { await model.execute() } }
    .sheet(isPresented: $report) { ReportView(text: model.report()) }
    .quickLookPreview($preview)
    .sheet(item: $related) { file in
      RelatedFiles(model: model, file: file) { item in
        related = nil
        read(item)
      }
    }
    .sheet(item: $editing) { file in
      VersionEditor(file: file) { name, tag in
        Task { await model.execute(edit: file, group: name, revision: tag) }
      }
    }
    .sheet(isPresented: $details) {
      VStack(alignment: .leading) {
        Text("资料整理情况").font(.title2.bold())
        Text("无法访问的文件夹 \(model.unavailable) 个。可在左侧打开文件夹，手动整理并查看提示。")
        List(model.coverage.issues.indices, id: \.self) { i in
          Text(model.coverage.issues[i]).textSelection(.enabled)
        }
        Button("完成") { details = false }.keyboardShortcut(.defaultAction).accessibilityIdentifier(
          "search.done")
      }.padding().frame(width: 530, height: 330)
    }
  }
  func submit() { Task { await model.execute() } }
  var groups: [VersionGroup] {
    switch model.tab {
    case 1: return model.result.duplicates
    case 2: return model.result.confirmed
    default: return model.result.pending
    }
  }
  @ViewBuilder var content: some View {
    if model.busy {
      ProgressView("正在搜索电脑资料…")
    } else if !model.errorText.isEmpty {
      ContentUnavailableView(
        "索引不可用", systemImage: "exclamationmark.triangle",
        description: Text(model.errorText + " · 请尝试右上角重建索引"))
    } else if model.coverage.indexed == 0 {
      ContentUnavailableView(
        "还没有可搜索的资料", systemImage: "books.vertical", description: Text("请返回并选择文件夹，点击「整理为 Markdown」。")
      )
    } else if model.tab == 0 && model.result.files.isEmpty {
      ContentUnavailableView(
        "没有匹配的文件", systemImage: "magnifyingglass", description: Text("试试更短的关键词或调整筛选条件。"))
    } else if model.tab != 0 && groups.isEmpty {
      ContentUnavailableView("当前范围没有符合条件的分组", systemImage: "square.stack")
    } else {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if model.tab == 0 {
            let shown = model.shown
            let paths = shown.filter { $0.location == "文件路径" }
            ForEach(shown.filter { $0.location != "文件路径" }) { row($0) }
            if !paths.isEmpty {
              Text("仅文件名或路径命中 · " + String(paths.count) + " 份").font(.headline).frame(
                maxWidth: .infinity, alignment: .leading
              ).padding(8).background(Color.mint.opacity(0.1)).accessibilityIdentifier(
                "search.pathMatches")
              ForEach(paths) { row($0) }
            }
          } else {
            ForEach(groups) { group in
              let title =
                model.tab == 1
                ? "相同内容 · \(group.count) 份 · "
                  + ((group.files.first?.path ?? "") as NSString).lastPathComponent
                : group.id
                  + (model.tab == 2
                    ? " · \(group.count) 个版本" : group.conflict ? " · 同一修订号内容冲突" : " · 请核实关联")
              Text(title).font(.headline).lineLimit(1).truncationMode(.middle).help(group.id)
                .padding(10).frame(
                  maxWidth: .infinity, alignment: .leading
                ).background(Color.mint.opacity(0.12))
              ForEach(group.files) { row($0) }
            }
          }
        }.padding(.horizontal, 20)
      }.background(Color(nsColor: .textBackgroundColor)).accessibilityIdentifier("search.results")
    }
  }
  var summary: String {
    let count = model.result.files.count
    let n = model.result.confirmed.reduce(0) { $0 + $1.count }
    return "命中 \(count) 份 · 去重后 \(model.result.unique) 份" + (n > 0 ? " · 多版本组内 \(n) 版" : "")
  }
  func tab(_ title: String, _ index: Int, _ count: Int) -> some View {
    let active = model.tab == index
    return Button {
      model.tab = index
    } label: {
      HStack(spacing: 5) {
        Text(title).fontWeight(active ? .semibold : .regular)
        Text(String(count)).font(.caption.monospacedDigit()).padding(.horizontal, 5).padding(
          .vertical, 1
        ).background(Color.secondary.opacity(0.10), in: Capsule())
      }.foregroundStyle(active ? Color(red: 0.12, green: 0.55, blue: 0.40) : Color.secondary)
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) { if active { Rectangle().fill(.tint).frame(height: 2) } }
        .contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityIdentifier("search.tab." + String(index))
      .accessibilityAddTraits(active ? .isSelected : [])
  }
  func row(_ file: SearchFile) -> some View {
    let source = model.origin(file)?.root
    let terms =
      model.natural
      ? model.plan?.topics.flatMap { $0 } ?? []
      : model.submitted.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    return ResultRow(
      file: file, root: source, terms: terms, reviewing: model.tab >= 2, read: { read(file) },
      preview: { preview = source?.appendingPathComponent(file.path) }, edit: { editing = file },
      omit: { model.omit(file) }, related: { related = file })
  }
}
private struct VersionEditor: View {
  let file: SearchFile
  let apply: (String, String) -> Void
  @Environment(\.dismiss) var dismiss
  @State private var name = ""
  @State private var revision = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("核对版本").font(.title2.bold())
      Text(file.path).textSelection(.enabled)
      Text("依据 · " + file.evidence).foregroundStyle(.secondary)
      TextField("文档组名或制度编号", text: $name).accessibilityIdentifier("version.group")
      TextField("版本号", text: $revision).accessibilityIdentifier("version.revision")
      Text("同一文档使用相同组名。确认会应用到内容完全相同的副本。若资料无关，请填写不同组名。").font(.callout)
      HStack {
        if file.manual {
          Button("恢复自动判断") {
            apply("", "")
            dismiss()
          }.accessibilityIdentifier("version.reset")
        }
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier(
          "version.cancel")
        Button("确认") {
          apply(name, revision)
          dismiss()
        }.keyboardShortcut(.defaultAction).disabled(name.isEmpty || revision.isEmpty)
          .accessibilityIdentifier("version.save")
      }
    }.padding(24).frame(width: 440).onAppear {
      name = file.group
      revision = file.revision
    }
  }
}

private struct RelatedFiles: View {
  @ObservedObject var model: SearchModel
  let file: SearchFile
  let read: (SearchFile) -> Void
  @Environment(\.dismiss) var dismiss
  @State private var files: [SearchFile]?
  @State private var message = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("全库同组资料").font(.title2.bold())
        Spacer()
        Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier(
          "related.close")
      }
      Text("只显示当前结果以外的同组文件，含待核对的版本线索，不计入本次统计。").foregroundStyle(.secondary)
      if let files {
        if files.isEmpty {
          Text("暂未找到其他同组文件。")
        } else {
          List(files) { item in
            Button {
              read(item)
            } label: {
              VStack(alignment: .leading) {
                Text((model.origin(item)?.root.lastPathComponent ?? "") + "/" + item.path)
                  .lineLimit(2)
                Text(item.revision + " · " + item.evidence).foregroundStyle(.secondary)
              }
            }.buttonStyle(.plain).accessibilityIdentifier("related.file." + item.id)
          }
        }
      } else if !message.isEmpty {
        Text(message)
      } else {
        ProgressView()
      }
      Spacer()
    }.padding(20).frame(width: 520, height: 340).task {
      do { files = try await model.related(file) } catch { message = error.localizedDescription }
    }
  }
}
