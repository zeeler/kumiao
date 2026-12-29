import LibraryCore
import QuickLook
import SwiftUI

@MainActor final class AnswerSession: ObservableObject {
  @Published var answers = [CitedAnswer]()
  @Published var phase = ""
  @Published var issue = ""
  @Published var insufficient = false
  @Published var asked = ""
  @Published var clues = [Evidence]()
  @Published var searched = ""
  @Published var count = 0
  @Published var preview: URL?
  @Published var reader: ReaderModel?
  private var job: Task<Void, Never>?
  @Published var visible = false
  func stop() {
    job?.cancel()
    visible = false
  }
  @discardableResult func submit(_ question: String, model: SearchModel, client: () -> Planner?)
    -> Task<Void, Never>?
  {
    let input = question.trimmingCharacters(in: .whitespacesAndNewlines)
    guard phase.isEmpty, !input.isEmpty, let service = client() else { return nil }
    job?.cancel()
    asked = input
    visible = true
    phase = "正在准备…"
    let work = Task {
      guard !Task.isCancelled else {
        phase = ""
        return
      }
      phase = ""
      await run(input, client: service, index: model.index, sources: model.sources)
    }
    job = work
    return work
  }
  func run(_ question: String, client: Planner, index: SearchIndex, sources: [SearchScope]) async {
    guard phase.isEmpty else { return }
    asked = question
    answers = []
    issue = ""
    clues = []
    count = 0
    searched = ""
    insufficient = false
    phase = "正在理解问题…"
    defer { phase = "" }
    do {
      let plan = try await client.evidencePlan(question)
      try Task.checkCancellation()
      phase = "正在电脑上查找原文…"
      let worker = Task.detached(priority: .userInitiated) {
        try index.evidence(plan, sources: sources, question: question)
      }
      let hits = try await withTaskCancellationHandler(
        operation: { try await worker.value }, onCancel: { worker.cancel() })
      try Task.checkCancellation()
      count = hits.count
      let keys = plan.topics.compactMap { $0.first }.joined(separator: "、")
      let expanded = plan.topics.flatMap { $0.dropFirst() }.joined(separator: "、")
      if !keys.isEmpty {
        searched =
          "关键词  " + keys + (expanded.isEmpty ? "" : "  ·  近义表达  " + expanded) + "  ·  参考 "
          + String(Set(hits.map { $0.file.hash }).count) + " 份资料"
      }
      guard !hits.isEmpty else {
        insufficient = true
        return
      }
      phase = "正在整理回答并核对出处…"
      let result = try await client.answer(question, evidence: hits)
      try Task.checkCancellation()
      guard !result.isEmpty else {
        clues = hits.filter { ["文件名", "文档标题"].contains($0.location) || $0.body.hasPrefix("# ") }
        insufficient = true
        return
      }
      let valid = await Task.detached { result.allSatisfy { $0.source.current(in: sources) } }.value
      try Task.checkCancellation()
      guard valid else {
        issue = "引用的文件已有变化，请等自动整理完成后重新提问。"
        return
      }
      answers = result
    } catch { if !Task.isCancelled { issue = error.localizedDescription } }
  }
  func open(_ answer: CitedAnswer, sources: [SearchScope], original: Bool) async {
    await openSource(answer.source, sources: sources, original: original, quote: answer.quote)
  }
  func openSource(_ source: Evidence, sources: [SearchScope], original: Bool, quote: String? = nil)
    async
  {
    let valid = await Task.detached { source.current(in: sources) }.value
    guard valid, let scope = sources.first(where: { $0.id == source.file.scope }) else {
      issue = "文件已更改或移除，请重新提问。"
      answers = []
      return
    }
    if original {
      preview = scope.root.appendingPathComponent(source.file.path)
    } else {
      reader = ReaderModel(
        scope.output, preferred: source.file.path, hit: quote ?? source.body,
        location: source.location)
    }
  }
}

struct AnswerPanel: View {
  @ObservedObject var model: SearchModel
  @ObservedObject var session: AnswerSession
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(session.asked.isEmpty ? "正在查询…" : session.asked).font(.headline).lineLimit(2)
        Spacer()
        Button(session.phase.isEmpty ? "收起回答" : "停止") { session.stop() }.accessibilityIdentifier(
          "answer.close")
      }
      if !session.searched.isEmpty {
        Text(session.searched).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(
          session.searched
        ).accessibilityIdentifier("answer.retrieval")
      }
      if !session.phase.isEmpty {
        HStack {
          ProgressView().controlSize(.small)
          Text(session.phase)
        }.accessibilityIdentifier("answer.progress")
      } else if !session.issue.isEmpty {
        Text(session.issue).foregroundStyle(.orange).accessibilityIdentifier("answer.error")
      } else if session.insufficient && !session.clues.isEmpty {
        Text("暂时无法确认答案，找到以下线索供核对").font(.headline)
        Group {
          VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(session.clues.enumerated()), id: \.offset) { i, item in
              Button {
                Task { await session.openSource(item, sources: model.sources, original: false) }
              } label: {
                Label(
                  item.position + " · " + String(item.body.prefix(100)), systemImage: "book"
                ).lineLimit(2)
              }.buttonStyle(.link).help(item.file.path).accessibilityIdentifier(
                "answer.clue.\(i)")
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
      } else if session.insufficient {
        ContentUnavailableView(
          "资料不足，暂时无法确认", systemImage: "doc.text.magnifyingglass",
          description: Text(
            session.count == 0
              ? "没有找到可核对的资料。请确认文件已整理，或补充人名、地点等关键词。" : "找到相关片段，但无法核实回答。请补充具体时间、对象或文件版本。")
        ).accessibilityIdentifier("answer.insufficient")
      } else if !session.answers.isEmpty {
        Group {
          VStack(alignment: .leading, spacing: 14) {

            ForEach(Array(session.answers.enumerated()), id: \.offset) { i, answer in
              VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: answer.text).font(.body).textSelection(.enabled)
                Text(verbatim: answer.quote).foregroundStyle(.secondary).textSelection(.enabled)
                  .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(
                    Color.mint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                HStack {
                  Button {
                    Task { await session.open(answer, sources: model.sources, original: false) }
                  } label: {
                    Label(
                      "[\(i+1)] " + (answer.source.file.path as NSString).lastPathComponent
                        + " · " + answer.source.position, systemImage: "book"
                    ).lineLimit(1).truncationMode(.middle)
                  }.buttonStyle(.link).help(answer.source.file.path).accessibilityIdentifier(
                    "answer.cite.\(i)")
                  Spacer()
                  Button("查看原文件") {
                    Task { await session.open(answer, sources: model.sources, original: true) }
                  }.accessibilityIdentifier("answer.original.\(i)")
                }
                Divider()
              }
            }
            Text("回答仅依据本次检索到的片段，重要信息请核对原文。").font(.caption).foregroundStyle(.secondary)
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        ContentUnavailableView(
          "从已整理的资料中找答案", systemImage: "books.vertical",
          description: Text("回答会附上原文摘录和出处。需要统计文件数量时，请使用「AI 筛选」。"))
      }
    }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(
      .background, in: RoundedRectangle(cornerRadius: 12)
    )
    .quickLookPreview($session.preview)
    .sheet(
      isPresented: Binding(get: { session.reader != nil }, set: { if !$0 { session.reader = nil } })
    ) {
      if let reader = session.reader {
        Reader(model: reader) { session.reader = nil }.frame(width: 720, height: 430)
      }
    }
  }
}
