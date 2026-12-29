import LibraryCore
import SwiftUI

struct QuestionBar: View {
  @ObservedObject var model: SearchModel
  let store: EndpointStore
  @Environment(\.openSettings) private var openSettings
  @State private var editing = false
  @State private var history = false
  @AppStorage private var address: String
  @AppStorage private var modelID: String
  init(model: SearchModel, store: EndpointStore) {
    self.model = model
    self.store = store
    _address = AppStorage(wrappedValue: "", "ai.endpoint", store: store.defaults)
    _modelID = AppStorage(wrappedValue: "", "ai.model", store: store.defaults)
  }
  @State private var request: Task<Void, Never>?
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        TextField(
          model.follow ? "追问，例如：其中只看 PDF，排除副本" : "例如：查找隐私和安全相关资料，有多少份、几个版本？", text: $model.question
        ).onSubmit { ask() }.textFieldStyle(.roundedBorder).accessibilityIdentifier("ai.input")
          .disabled(model.planning)
        if model.planning {
          ProgressView().controlSize(.small)
          Button("取消") { request?.cancel() }.accessibilityIdentifier("ai.cancel")
        } else {
          Button("提问") { ask() }.buttonStyle(.borderedProminent).accessibilityIdentifier("ai.ask")
        }
      }.controlSize(.large)
      HStack {
        if address.isEmpty {
          SettingsLink { Label("配置模型", systemImage: "gearshape") }.accessibilityIdentifier(
            "ai.settings")
        } else {
          Text(store.displayName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            .truncationMode(.middle).frame(maxWidth: 160, alignment: .leading).help(
              store.displayName + " · 只发送问题和追问条件"
            ).accessibilityIdentifier("ai.model")
        }
        if model.plan == nil {
          Text("只发送问题和追问条件").foregroundStyle(.secondary)
        } else {
          Text(model.lastQuestion).lineLimit(1).help(model.lastQuestion)
        }
        Spacer()
        if model.plan != nil {
          Toggle("沿用上次条件", isOn: $model.follow).toggleStyle(.checkbox).accessibilityIdentifier(
            "ai.follow")
          Button("记录") { history = true }.accessibilityIdentifier("ai.history")
          Button("调整条件") { editing = true }.accessibilityIdentifier("ai.edit")
        }
      }.font(.callout).disabled(model.planning)
      if !model.aiError.isEmpty {
        Text("未能完成筛选 · " + model.aiError + " 可切回关键词搜索。").foregroundStyle(.orange)
          .accessibilityIdentifier("ai.error")
      }
    }.onChange(of: address) { model.follow = false }
      .onChange(of: modelID) { model.follow = false }
      .onDisappear { request?.cancel() }
      .sheet(isPresented: $editing) {
        if let p = model.plan { PlanEditor(plan: p) { new in Task { await model.apply(new) } } }
      }
      .sheet(isPresented: $history) {
        VStack(alignment: .leading) {
          Text("本轮提问").font(.title2.bold())
          List(model.history.indices, id: \.self) { i in
            Text(model.history[i]).textSelection(.enabled)
          }
          Button("完成") { history = false }.keyboardShortcut(.defaultAction).accessibilityIdentifier(
            "ai.history.close")
        }.padding().frame(width: 460, height: 300)
      }
  }
  func ask() {
    guard !model.planning, !model.busy else { return }
    if store.address.isEmpty {
      openSettings()
      return
    }
    do {
      let client = try store.client()
      request = Task { await model.ask(client) }
    } catch { model.aiError = error.localizedDescription }
  }
}
struct PlanEditor: View {
  @Environment(\.dismiss) private var dismiss
  @State var plan: QueryPlan
  let apply: (QueryPlan) -> Void
  @State private var terms = ""
  @State private var warning = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("调整筛选条件").font(.title2.bold())
      Text("每行一个主题，同义词用 / 隔开。留空检索全部。")
      TextEditor(text: $terms).frame(height: 88).accessibilityIdentifier("plan.terms")
      Picker("主题关系", selection: $plan.match) {
        Text("任一主题").tag("any")
        Text("全部主题").tag("all")
      }.pickerStyle(.segmented).accessibilityIdentifier("plan.match")
      HStack {
        Picker("格式", selection: $plan.format) {
          Text("全部").tag("")
          ForEach(QueryPlan.formats, id: \.self) { Text($0.uppercased()).tag($0) }
        }.accessibilityIdentifier("plan.format")
        Picker("按修改时间", selection: $plan.sort) {
          Text("默认").tag("none")
          Text("最新在前").tag("newest")
          Text("最早在前").tag("oldest")
        }.accessibilityIdentifier("plan.sort")
      }
      HStack {
        Text("排除")
        ForEach(QueryPlan.formats, id: \.self) { ext in
          Toggle(
            ext.uppercased(),
            isOn: Binding(
              get: { plan.exclude.contains(ext) },
              set: { on in
                plan.exclude.removeAll { $0 == ext }
                if on { plan.exclude.append(ext) }
              })
          ).accessibilityIdentifier("plan.exclude." + ext)
        }
      }
      HStack {
        Text("修改日期")
        TextField("YYYY-MM-DD", text: $plan.from).accessibilityIdentifier("plan.from")
        Text("至")
        TextField("YYYY-MM-DD", text: $plan.to).accessibilityIdentifier("plan.to")
      }
      Toggle("文件列表隐藏相同副本", isOn: $plan.unique).accessibilityIdentifier("plan.unique")
      if !warning.isEmpty { Text(warning).foregroundStyle(.orange) }
      HStack {
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier(
          "plan.cancel")
        Spacer()
        Button("重新筛选") {
          plan.topics = terms.split(separator: "\n").map {
            $0.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
          }
          do {
            try plan.validate()
            apply(plan)
            dismiss()
          } catch { warning = error.localizedDescription }
        }.keyboardShortcut(.defaultAction).accessibilityIdentifier("plan.apply")
      }
    }.padding(24).frame(width: 560).onAppear {
      terms = plan.topics.map { $0.joined(separator: " / ") }.joined(separator: "\n")
    }
  }
}
