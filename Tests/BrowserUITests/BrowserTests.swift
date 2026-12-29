import LibraryCore
import SwiftUI
import XCTest

@testable import BrowserUI

final class BrowserTests: XCTestCase {
  @MainActor func testVersionUsesMarketingNumber() {
    XCTAssertEqual(
      LibraryView.versionLabel(["CFBundleShortVersionString": "2.10.3", "CFBundleVersion": "56"]),
      "v2.10.3")
    XCTAssertEqual(LibraryView.versionLabel(nil), "开发版")
  }
  @MainActor func testRestoreBrowseRemove() async throws {
    let key = UUID().uuidString
    let prefs = UserDefaults(suiteName: key)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(key)
      .appendingPathComponent("阅读资料")
    let folder = root.appendingPathComponent("研究报告")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
      prefs.removePersistentDomain(forName: key)
      try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }
    for name in ["个人信息保护办法.docx", "年度统计.xlsx", "哲学读书笔记.md", "项目介绍.pptx"] {
      try Data("示例".utf8).write(to: root.appendingPathComponent(name))
    }
    try save([Source(root)], prefs)
    let b = Browser(store: prefs)
    for _ in 0..<100 where b.busy { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertEqual(b.items.count, 5)
    b.selected = b.items.last?.id
    try snapshot(b, "browser", false)
    try snapshot(b, "browser-auto-dark", true)
    b.filter = "统计"
    XCTAssertEqual(b.visible.count, 1)
    b.show(folder)
    for _ in 0..<100 where b.busy { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertFalse(b.busy)
    XCTAssertNil(b.problem)
    XCTAssertTrue(b.items.isEmpty)
    b.remove()
    XCTAssertTrue(try LibraryCore.load(prefs).isEmpty)
    XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
    try snapshot(b, "welcome", true)
  }
  @MainActor func testRetryMissingFolder() async throws {
    let key = UUID().uuidString
    let prefs = UserDefaults(suiteName: key)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(key)
    let folder = root.appendingPathComponent("missing")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
      prefs.removePersistentDomain(forName: key)
      try? FileManager.default.removeItem(at: root)
    }
    try save([Source(root)], prefs)
    let b = Browser(store: prefs)
    b.show(folder)
    XCTAssertTrue(b.busy)
    for _ in 0..<100 where b.busy { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertNotNil(b.problem)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    b.refresh()
    for _ in 0..<100 where b.busy { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertNil(b.problem)
    XCTAssertFalse(b.busy)
    b.remove()
  }
  @MainActor private func snapshot(_ b: Browser, _ name: String, _ dark: Bool) throws {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
    let info =
      try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
      as? [String: Any]
    try capture(LibraryView(model: b, info: info), name, dark)
  }
  @MainActor private func capture<V: View>(_ content: V, _ name: String, _ dark: Bool) throws {
    _ = NSApplication.shared
    let size = NSSize(width: dark ? 780 : 960, height: dark ? 490 : 540)
    let view = NSHostingView(
      rootView: content.environment(\.colorScheme, dark ? .dark : .light).frame(
        width: size.width, height: size.height))
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
      defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try data.write(to: dir.appendingPathComponent(name + ".png"))
  }
}

extension BrowserTests {
  @MainActor func testOrganizer() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = tmp.appendingPathComponent("文稿")
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }
    try Data("可用".utf8).write(to: root.appendingPathComponent("文稿.txt"))
    try Data("损坏".utf8).write(to: root.appendingPathComponent("文稿.docx"))
    let organizer = Organizer()
    organizer.start(root, id: UUID(), base: tmp.appendingPathComponent("生成"))
    XCTAssertTrue(organizer.running)
    for _ in 0..<200 where organizer.running { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertFalse(organizer.running)
    XCTAssertEqual(organizer.issues.count, 1)
    XCTAssertTrue(organizer.message.contains("生成 1"))
    let dir = try XCTUnwrap(organizer.destination)
    XCTAssertTrue(fm.fileExists(atPath: dir.appendingPathComponent("文稿.txt.md").path))
  }
}

extension BrowserTests {
  @MainActor func testSourceChange() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = tmp.appendingPathComponent("文稿")
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }
    let id = UUID()
    let job = Organizer()
    let base = tmp.appendingPathComponent("生成")
    job.start(root, id: id, base: base)
    for _ in 0..<100 where job.running { try await Task.sleep(for: .milliseconds(20)) }
    let previous = try XCTUnwrap(job.destination)
    job.restore(root, id: UUID(), base: base)
    XCTAssertNil(job.destination)
    XCTAssertTrue(job.message.isEmpty)
    job.restore(root, id: id, base: base)
    XCTAssertEqual(job.destination, previous)
  }
}

extension BrowserTests {
  @MainActor func testReaderPreviewAndSource() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = base.appendingPathComponent("来源")
    let out = base.appendingPathComponent("整理稿")
    try fm.createDirectory(at: root.appendingPathComponent("研究"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: base) }
    let sample = """
      # 个人信息保护办法

      ## 第一章  基本原则

      收集个人信息前，应向用户说明**使用目的**和保存期限。

      - 仅收集必要的信息。
      - 每季度复核访问权限。

      ## 第二章  审核记录

      | 审核项目 | 频率 | 负责人 |
      | --- | --- | --- |
      | 权限检查 | 每季度 | 安全团队 |
      | 备份检查 | 每月 | 运维团队 |
      """
    try Data(sample.utf8).write(to: root.appendingPathComponent("研究/隐私.md"))
    try Data("第二份内容".utf8).write(to: root.appendingPathComponent("备忘.txt"))
    _ = try exportFolder(root, to: out)
    let folder = out.appendingPathComponent("方案.docx")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(sample.utf8).write(to: folder.appendingPathComponent("index.md"))
    let docx = ReaderModel(out, preferred: "方案.docx")
    await docx.load()
    await docx.read()
    XCTAssertEqual(docx.current?.displayName, "方案.md")
    XCTAssertEqual(docx.current?.originalName, "方案.docx")
    XCTAssertEqual(docx.source, sample)
    try capture(Reader(model: docx, close: {}), "reader-label", false)
    let reader = ReaderModel(out, preferred: "研究/隐私.md")
    await reader.load()
    await reader.read()
    XCTAssertEqual(reader.selection, "研究/隐私.md")
    XCTAssertTrue(reader.source.contains("schema_version:"))
    XCTAssertEqual(reader.blocks.first, .heading("个人信息保护办法", 1))
    try capture(Reader(model: reader, close: {}), "reader", false)
    XCTAssertFalse(reader.loading)
    reader.raw = true
    try capture(Reader(model: reader, close: {}), "source", true)
    reader.selection = "备忘.txt"
    await reader.read()
    XCTAssertEqual(reader.blocks, [.text("第二份内容")])
    let missing = ReaderModel(out, preferred: "不存在.pdf")
    await missing.load()
    XCTAssertNil(missing.selection)
    XCTAssertNotNil(missing.problem)
  }
}

extension BrowserTests {
  @MainActor func testSearchFlow() async throws {
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = tmp.appendingPathComponent("工作资料")
    let out = tmp.appendingPathComponent("整理稿")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }
    for (name, rev) in [
      ("隐私政策_v1", 1), ("隐私政策_v2", 2), ("归档副本", 1), ("个人信息管理办法_v1", 3), ("个人信息管理办法_v2", 4),
    ] {
      let text =
        rev < 3 ? "制度编号：KB-12\n版本号：\(rev)\n隐私政策应明确说明个人信息的使用目的。" : "隐私保护与信息安全管理 · 第 \(rev) 稿"
      try Data(text.utf8).write(to: root.appendingPathComponent(name + ".txt"))
    }
    _ = try exportFolder(root, to: out)
    let ui = SearchModel(
      [SearchScope(id: "test", root: root, output: out)],
      index: SearchIndex(directory: tmp.appendingPathComponent("索引")))
    ui.query = "隐私"
    await ui.execute()
    XCTAssertEqual(ui.result.files.count, 5)
    XCTAssertEqual(ui.result.unique, 4)
    XCTAssertEqual(ui.result.pending.count, 1)
    XCTAssertEqual(ui.result.confirmed.first?.count, 2)
    try capture(SearchView(model: ui, close: {}, read: { _ in }), "search", false)
    ui.tab = 1
    try capture(SearchView(model: ui, close: {}, read: { _ in }), "duplicate-groups", false)
    ui.tab = 3
    try capture(SearchView(model: ui, close: {}, read: { _ in }), "pending-groups", true)
    ui.tab = 2
    try capture(SearchView(model: ui, close: {}, read: { _ in }), "versions", true)
    let file = try XCTUnwrap(ui.result.files.first)
    let reader = ReaderModel(out, preferred: file.path, hit: file.snippet, location: file.location)
    await reader.load()
    await reader.read()
    XCTAssertNotNil(reader.hitIndex)
    ui.query = "不存在的主题"
    await ui.execute()
    XCTAssertEqual(ui.result.files.count, 0)
    ui.tab = 0
    try capture(SearchView(model: ui, close: {}, read: { _ in }), "search-empty", false)
  }
}

extension BrowserTests {
  @MainActor func testNaturalFlow() async throws {
    let key = UUID().uuidString
    let prefs = UserDefaults(suiteName: key)!
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent(key)
    let root = tmp.appendingPathComponent("仅本机目录")
    let out = tmp.appendingPathComponent("稿")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
      prefs.removePersistentDomain(forName: key)
      try? fm.removeItem(at: tmp)
    }
    let store = EndpointStore(prefs)
    let config = try ModelEndpoint(address: "https://example.org/v1", model: "演示模型")
    try store.save(config, token: "")
    for name in ["隐私政策.txt", "副本.txt", "安全手册.md"] {
      try Data("个人信息保护和安全\n不会外发的原文".utf8).write(to: root.appendingPathComponent(name))
    }
    _ = try exportFolder(root, to: out)
    let ui = SearchModel(
      [SearchScope(id: key, root: root, output: out)],
      index: SearchIndex(directory: tmp.appendingPathComponent("索引")))
    let client = Planner(config: config, token: "dummy") { request in
      let raw = String(decoding: request.httpBody!, as: UTF8.self)
      XCTAssertFalse(raw.contains("不会外发的原文"))
      XCTAssertFalse(raw.contains("仅本机目录"))
      XCTAssertFalse(raw.contains("安全手册.md"))
      var plan = QueryPlan()
      plan.topics = [["隐私", "个人信息保护"], ["安全"]]
      if raw.contains("只看文本") {
        XCTAssertTrue(raw.contains("previous"))
        plan.format = "txt"
        plan.unique = true
      }
      let reply = String(decoding: try JSONEncoder().encode(plan), as: UTF8.self)
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]]),
        200
      )
    }
    ui.natural = true
    ui.question = "有哪些隐私和安全资料？有多少份，几个版本？"
    await ui.ask(client)
    XCTAssertEqual(ui.result.files.count, 3)
    XCTAssertTrue(ui.follow)
    let screen = SearchView(model: ui, close: {}, read: { _ in }, store: store)
    try capture(screen, "natural", false)
    ui.question = "其中只看文本，隐藏副本"
    await ui.ask(client)
    XCTAssertEqual(ui.result.files.count, 2)
    XCTAssertEqual(ui.shown.count, 1)
    XCTAssertEqual(ui.history.count, 2)
    try capture(screen, "follow", true)
    let report = ui.report()
    let url = try ReportView.save(report, in: tmp.appendingPathComponent("报告"))
    XCTAssertEqual(try String(contentsOf: url), report)
    XCTAssertTrue(report.contains("命中 2 份，去重后 1 份"))
    XCTAssertFalse(report.contains("安全手册.md"))
    var changed = try XCTUnwrap(ui.plan)
    changed.topics = [["未命中"]]
    await ui.apply(changed)
    XCTAssertEqual(ui.result.files.count, 0)
    ui.question = "失败的提问"
    await ui.ask(
      Planner(config: config, token: "dummy") { _ in throw URLError(.notConnectedToInternet) })
    XCTAssertEqual(ui.question, "失败的提问")
    XCTAssertFalse(ui.aiError.isEmpty)
    XCTAssertEqual(ui.lastQuestion, "其中只看文本，隐藏副本")
    try capture(screen, "offline", true)
    try capture(KumioSettings(store: store), "api-settings", false)
  }
}

extension BrowserTests {
  @MainActor func testLongResultsLayout() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = tmp.appendingPathComponent("公司制度")
    let folder = root.appendingPathComponent("信息安全/2026 年度修订/内部合规管理制度与操作规程")
    let out = tmp.appendingPathComponent("整理稿")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let name = "隐私保护及个人信息使用授权审核流程与相关服务提供方信息安全管理办法（内部征求意见版）"
    for i in 1...2 {
      let text =
        "制度编号：INFO-2026-1289\n版本号：V" + String(i) + "\n"
        + String(repeating: "收集个人信息前应明确告知使用目的和范围，定期复核隐私保护措施。", count: 6)
      try Data(text.utf8).write(to: folder.appendingPathComponent(name + "_v" + String(i) + ".txt"))
    }
    _ = try exportFolder(root, to: out)
    let model = SearchModel(
      [SearchScope(id: "demo", root: root, output: out)],
      index: SearchIndex(directory: tmp.appendingPathComponent("索引")))
    model.query = "隐私 个人信息"
    await model.execute()
    XCTAssertEqual(model.result.confirmed.count, 1)
    model.tab = 2
    try capture(
      SearchView(model: model, close: {}, read: { _ in }).environment(\.dynamicTypeSize, .xxxLarge),
      "results-long", true)
  }
}

extension BrowserTests {
  @MainActor func testSettingsPreserveModelConfiguration() throws {
    let name = UUID().uuidString
    let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { prefs.removePersistentDomain(forName: name) }
    let store = EndpointStore(prefs)
    XCTAssertEqual(store.displayName, "未配置模型")
    let cfg = try ModelEndpoint(address: "http://127.0.0.1:9898/v1", model: "Demo")
    try store.save(cfg, token: "")
    XCTAssertEqual(store.displayName, "Demo · 127.0.0.1")
    try capture(KumioSettings(store: store), "settings", false)
    try capture(KumioSettings(store: store), "settings-dark", true)
    XCTAssertEqual(store.address, cfg.url.absoluteString)
    XCTAssertEqual(store.model, "Demo")
  }
}

extension BrowserTests {
  @MainActor func testHomeBrowsing() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = tmp.appendingPathComponent("项目档案")
    let out = tmp.appendingPathComponent("整理稿")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let model = SearchModel(
      [SearchScope(id: "home", root: root, output: out)],
      index: SearchIndex(directory: tmp.appendingPathComponent("index")))
    await model.execute()
    XCTAssertTrue(model.ready)
    XCTAssertTrue(model.result.files.isEmpty)
    XCTAssertEqual(model.coverage.issues.count, 1)
    try capture(
      HomeView(model: model, open: { _ in }, browse: {}, read: { _, _ in }), "home-empty", true)
    for (i, name) in ["会议纪要.txt", "讲座笔记.md", "副本.txt", "安全清单.md", "项目总结.txt", "研究计划.md"]
      .enumerated()
    {
      let file = root.appendingPathComponent(name)
      try Data((i == 2 ? "资料0" : "资料" + String(i)).utf8).write(to: file)
      try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSinceNow: Double(i - 6) * 86400)],
        ofItemAtPath: file.path)
    }
    _ = try exportFolder(root, to: out)
    await model.execute(refresh: true)
    let summary = Overview(model.result.files, modified: model.coverage.modified)
    XCTAssertEqual(summary.counts, ["txt": 3, "md": 3])
    XCTAssertEqual(summary.recent.count, 5)
    XCTAssertEqual(summary.recent.first?.path, "研究计划.md")
    XCTAssertEqual(model.destination(tab: 1).result.duplicates.count, 1)
    XCTAssertEqual(model.destination(tab: 1).tab, 1)
    let search = model.destination("讲座")
    await search.execute()
    XCTAssertEqual(search.shown.map(\.path), ["讲座笔记.md"])
    let filter = model.destination(format: "txt")
    await filter.execute()
    XCTAssertEqual(filter.shown.count, 3)
    XCTAssertTrue(filter.shown.allSatisfy { $0.path.hasSuffix(".txt") })
    let ai = model.destination("哪些讲座", ai: true)
    XCTAssertTrue(ai.natural)
    XCTAssertEqual(ai.question, "哪些讲座")
    XCTAssertNil(ai.plan)
    for dark in [false, true] {
      try capture(
        HomeView(model: model, open: { _ in }, browse: {}, read: { _, _ in }, overview: summary)
          .frame(width: dark ? 585 : 765).tint(.teal),
        dark ? "home-dark" : "home", dark)
    }
  }
}

extension BrowserTests {
  @MainActor func testPersonalLibraryScopeCopy() {
    XCTAssertEqual(LibraryCopy.title, "我的电脑资料")
    XCTAssertEqual(LibraryCopy.scope(2), "已添加 2 个文件夹 · 仅搜索已整理的资料")
    XCTAssertTrue(LibraryCopy.scope(0).contains("添加"))
    XCTAssertTrue(SearchModel([]).conditions.hasPrefix("所有已添加的文件夹"))
  }
}

extension BrowserTests {
  @MainActor func testTopicFlow() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let root = tmp.appendingPathComponent("私人目录")
    let out = tmp.appendingPathComponent("输出")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    for name in ["私密甲", "私密乙", "私密丙"] {
      try Data(
        ((name == "私密乙" ? "数据保护" : "隐私条款") + String(repeating: "内容", count: 800) + "不能发送").utf8
      ).write(to: root.appendingPathComponent(name + ".txt"))
    }
    _ = try exportFolder(root, to: out)
    let index = SearchIndex(directory: tmp.appendingPathComponent("索引"))
    let model = SearchModel([SearchScope(id: "a", root: root, output: out)], index: index)
    await model.execute()
    let files = model.shown
    XCTAssertEqual(files.count, 3)
    let config = try ModelEndpoint(address: "http://localhost:9898/v1", model: "Demo")
    let good = Planner(config: config, token: "") { request in
      let raw = String(decoding: request.httpBody!, as: UTF8.self)
      XCTAssertFalse(raw.contains("私密"))
      XCTAssertFalse(raw.contains("私人目录"))
      XCTAssertFalse(raw.contains("不能发送"))
      XCTAssertTrue(raw.contains("隐私条款") || raw.contains("数据保护"))
      return (
        Data(
          #"{"choices":[{"message":{"content":"{\"labels\":[\"法律\",\"隐私保护\",\"法律\"]}"}}]}"#.utf8),
        200
      )
    }
    let board = TopicBoard()
    board.load(index, files)
    XCTAssertEqual(board.pending.count, 2)
    let broken = Planner(config: config, token: "") { _ in (Data(), 429) }
    await board.run(index, broken)
    XCTAssertFalse(board.error.isEmpty)
    XCTAssertEqual(board.pending.count, 2)
    try capture(TopicProgress(board: board, stop: {}), "topics-error", true)
    let stopped = Task { await board.run(index, good) }
    stopped.cancel()
    await stopped.value
    XCTAssertEqual(board.pending.count, 2)
    _ = try await index.assign(try XCTUnwrap(files.first), using: good)
    board.load(index, files)
    XCTAssertEqual(board.pending.count, 1)
    try capture(
      TopicSection(model: model, read: { _, _ in }, board: board).padding().background(
        Color(nsColor: .windowBackgroundColor)), "topics-resume", true)
    await board.run(index, good)
    XCTAssertEqual(board.completed, 1)
    XCTAssertEqual(board.pending.count, 0)
    XCTAssertEqual(board.groups["法律"]?.count, 3)
    XCTAssertEqual(board.groups.count, 2)
    let restored = TopicBoard()
    restored.load(index, files)
    XCTAssertEqual(restored.pending.count, 0)
    XCTAssertEqual(restored.groups["隐私保护"]?.count, 3)
    try capture(
      TopicList(name: "法律", board: restored, model: model, select: { _ in }), "topics-list", false)
    try capture(
      HomeView(
        model: model, open: { _ in }, browse: {}, read: { _, _ in },
        overview: Overview(files, modified: model.coverage.modified)
      ).frame(width: 765), "topics-home", false)
    let first = try XCTUnwrap(files.first)
    try capture(
      TopicEditor(board: restored, index: index, name: "法律", file: first, done: {}), "topic-edit",
      true)
    try capture(
      TopicEditor(board: restored, index: index, name: "法律", file: nil, done: {}), "topic-rename",
      false)
    try restored.edit(index, files: files, old: "法律", input: " 法律法规 ")
    XCTAssertNil(restored.groups["法律"])
    XCTAssertEqual(restored.groups["法律法规"]?.count, 3)
    XCTAssertThrowsError(try restored.edit(index, files: files, old: "法律法规", input: "甲、乙"))
    XCTAssertThrowsError(try restored.edit(index, files: files, old: "法律法规", input: " "))
    try restored.edit(index, files: files, old: "法律法规", input: "隐私保护")
    XCTAssertEqual(restored.groups.count, 1)
    XCTAssertEqual(restored.groups["隐私保护"]?.count, 3)
    try restored.edit(index, files: [first], old: nil, input: "阅读、学习，阅读")
    let check = TopicBoard()
    check.load(index, files)
    XCTAssertEqual(check.names(first), "阅读、学习")
    XCTAssertEqual(check.groups["阅读"]?.count, files.filter { $0.hash == first.hash }.count)
    XCTAssertEqual(check.pending.count, 0)
    restored.load(index, [])
    XCTAssertTrue(restored.groups.isEmpty)
    let bad = Planner(config: config, token: "") { _ in
      (
        Data(
          #"{"choices":[{"message":{"content":"{\"labels\":[\"https://example.org\"]}"}}]}"#.utf8),
        200
      )
    }
    do {
      _ = try await bad.classify("测试")
      XCTFail()
    } catch {}
  }
}

extension BrowserTests {
  @MainActor func testFolderBackReturnsToHomeOnlyAtRoot() throws {
    let id = UUID().uuidString
    let prefs = UserDefaults(suiteName: id)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
    let child = root.appendingPathComponent("子文件夹")
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
    defer {
      prefs.removePersistentDomain(forName: id)
      try? FileManager.default.removeItem(at: root)
    }
    let browser = Browser(store: prefs)
    XCTAssertTrue(browser.backReturnsHome)
    let source = try Source(root)
    try browser.connect(source)
    browser.select(source)
    XCTAssertTrue(browser.backReturnsHome)
    browser.show(child)
    XCTAssertFalse(browser.backReturnsHome)
    browser.show(child.deletingLastPathComponent())
    XCTAssertTrue(browser.backReturnsHome)
    browser.reset()
  }
}

extension BrowserTests {
  @MainActor func testAutomaticSearchRefresh() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let index = SearchIndex(directory: tmp.appendingPathComponent("db"))
    let id = UUID()
    let root = tmp.appendingPathComponent("资料")
    let output = tmp.appendingPathComponent("out")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let scope = SearchScope(id: id.uuidString, root: root, output: output)
    let job = Organizer()
    job.restore(root, id: id, base: tmp)
    let file = root.appendingPathComponent("日记.txt")
    try Data("公园".utf8).write(to: file)
    await job.check([scope], index: index)
    XCTAssertEqual(try index.search("公园").files.count, 1)
    let first = job.revision
    await job.check([scope], index: index)
    XCTAssertEqual(job.revision, first)
    try Data("会议".utf8).write(to: file)
    await job.check([scope], index: index)
    XCTAssertTrue(try index.search("公园").files.isEmpty)
    XCTAssertEqual(try index.search("会议").files.count, 1)
    try FileManager.default.removeItem(at: file)
    await job.check([scope], index: index)
    XCTAssertTrue(try index.search("").files.isEmpty)
    XCTAssertFalse(job.checking)
  }
}

extension BrowserTests {
  @MainActor func testWatchPauseAndResume() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let root = tmp.appendingPathComponent("来源")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let scope = SearchScope(id: "test", root: root, output: tmp.appendingPathComponent("out"))
    let index = SearchIndex(directory: tmp.appendingPathComponent("index"))
    let job = Organizer()
    func start() -> Task<Void, Never> {
      Task { await job.watch(index: index, interval: .milliseconds(40)) { [scope] } }
    }
    func waitForUpdate(_ previous: Int) async throws {
      for _ in 0..<200 where job.revision == previous {
        try await Task.sleep(for: .milliseconds(10))
      }
      XCTAssertGreaterThan(job.revision, previous)
    }
    let watch = start()
    defer { watch.cancel() }
    try await waitForUpdate(0)
    let file = root.appendingPathComponent("笔记.md")
    let previous = job.revision
    try Data("旅行日程".utf8).write(to: file)
    try await waitForUpdate(previous)
    XCTAssertEqual(try index.search("旅行").files.count, 1)
    watch.cancel()
    await watch.value
    let paused = job.revision
    try Data("会议安排".utf8).write(to: file)
    try await Task.sleep(for: .milliseconds(120))
    XCTAssertEqual(job.revision, paused)
    XCTAssertTrue(try index.search("会议").files.isEmpty)
    let resume = start()
    defer { resume.cancel() }
    try await waitForUpdate(paused)
    resume.cancel()
    await resume.value
    XCTAssertEqual(try index.search("会议").files.count, 1)
  }
}

extension BrowserTests {
  @MainActor func testCitedAnswerFlow() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = tmp.appendingPathComponent("工作资料")
    let out = tmp.appendingPathComponent("整理稿")
    let key = UUID().uuidString
    let prefs = UserDefaults(suiteName: key)!
    defer {
      prefs.removePersistentDomain(forName: key)
      try? FileManager.default.removeItem(at: tmp)
    }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("会议纪要.txt")
    try Data("会议纪要\n\n隐私培训定于周五下午三点举行。".utf8).write(to: url)
    _ = try exportFolder(root, to: out)
    let index = SearchIndex(directory: tmp.appendingPathComponent("db"))
    let scopes = [SearchScope(id: "A", root: root, output: out)]
    let model = SearchModel(scopes, index: index)
    await model.execute()
    let session = AnswerSession()
    let config = try ModelEndpoint(address: "http://localhost:9898/v1", model: "Demo")
    prefs.set(config.url.absoluteString, forKey: "ai.endpoint")
    prefs.set(config.model, forKey: "ai.model")
    let question = "隐私培训什么时候举行？"
    func snapshotQA(_ name: String, _ dark: Bool) throws {
      try capture(
        AnswerPanel(model: model, session: session).defaultAppStorage(prefs),
        name, dark)
    }
    func mock(_ supported: Bool) -> Planner {
      Planner(config: config, token: "") { request in
        let raw = String(decoding: request.httpBody!, as: UTF8.self)
        let result: String
        if raw.contains("evidence_terms") {
          result = #"{"terms":["隐私培训"],"aliases":["隐私讲座"]}"#
        } else if raw.contains("verify_answer") {
          result = supported ? #"{"supported":true}"# : #"{"supported":false}"#
        } else {
          result = #"{"claims":[{"source":1,"answer":"培训时间是周五下午三点。","quote":"隐私培训定于周五下午三点举行。"}]}"#
        }
        return (
          try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": result]]]]
          ), 200
        )
      }
    }
    try snapshotQA("qa-start", false)
    let offline = Planner(config: config, token: "") { _ in throw URLError(.notConnectedToInternet)
    }
    await session.run(question, client: offline, index: index, sources: scopes)
    XCTAssertFalse(session.issue.isEmpty)
    try snapshotQA("qa-offline", true)
    await session.run(question, client: mock(false), index: index, sources: scopes)
    XCTAssertTrue(session.insufficient)
    XCTAssertTrue(session.answers.isEmpty)
    try snapshotQA("qa-empty", true)
    let job = try XCTUnwrap(session.submit(question, model: model) { mock(true) })
    XCTAssertTrue(session.visible)
    XCTAssertNil(session.submit(question, model: model) { mock(true) })
    await job.value
    XCTAssertTrue(session.visible)
    try capture(
      HomeView(
        model: model, open: { _ in }, browse: {}, read: { _, _ in }, text: question,
        answer: session, overview: Overview(model.shown, modified: model.coverage.modified)
      ).frame(width: 585).defaultAppStorage(prefs), "qa-inline", true)
    let answer = try XCTUnwrap(session.answers.first)
    XCTAssertTrue(session.searched.contains("隐私讲座"))
    XCTAssertEqual(answer.text, "培训时间是周五下午三点。")
    try snapshotQA("qa-result", false)
    try snapshotQA("qa-dark", true)
    await session.open(answer, sources: scopes, original: true)
    XCTAssertEqual(session.preview?.path, url.path)
    session.preview = nil
    await session.open(answer, sources: scopes, original: false)
    let reader = try XCTUnwrap(session.reader)
    await reader.load()
    await reader.read()
    XCTAssertNotNil(reader.hitIndex)
    try snapshotQA("qa-source", false)
    session.reader = nil
    try Data("已延期".utf8).write(to: url)
    await session.open(answer, sources: scopes, original: true)
    XCTAssertNil(session.preview)
    XCTAssertTrue(session.answers.isEmpty)
    XCTAssertFalse(session.issue.isEmpty)
  }
}

extension BrowserTests {
  @MainActor func testFilenameClue() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = tmp.appendingPathComponent("资料")
    let out = tmp.appendingPathComponent("整理稿")
    let key = UUID().uuidString
    let prefs = UserDefaults(suiteName: key)!
    defer {
      prefs.removePersistentDomain(forName: key)
      try? FileManager.default.removeItem(at: tmp)
    }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("以下为说明正文。".utf8).write(to: root.appendingPathComponent("青禾App隐私政策.txt"))
    _ = try exportFolder(root, to: out)
    let index = SearchIndex(directory: tmp.appendingPathComponent("db"))
    let scopes = [SearchScope(id: "A", root: root, output: out)]
    let model = SearchModel(scopes, index: index)
    await model.execute()
    let q = "隐私文档中涉及的产品是什么"
    let session = AnswerSession()
    let client = Planner(
      config: try ModelEndpoint(address: "http://localhost:9898/v1", model: "Demo"), token: ""
    ) { r in
      let result =
        String(decoding: r.httpBody!, as: UTF8.self).contains("evidence_terms")
        ? #"{"terms":[]}"# : #"{"claims":[]}"#
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": result]]]]),
        200
      )
    }
    await session.run(q, client: client, index: index, sources: scopes)
    XCTAssertTrue(session.insufficient)
    XCTAssertTrue(session.answers.isEmpty)
    let clue = try XCTUnwrap(session.clues.first)
    XCTAssertEqual(clue.body, "青禾App隐私政策.txt")
    prefs.set("http://localhost:9898/v1", forKey: "ai.endpoint")
    prefs.set("Demo", forKey: "ai.model")
    try capture(
      AnswerPanel(model: model, session: session).defaultAppStorage(prefs), "qa-clue",
      true)
    await session.openSource(clue, sources: scopes, original: false)
    let reader = try XCTUnwrap(session.reader)
    await reader.load()
    await reader.read()
    XCTAssertEqual(reader.current?.originalName, clue.body)
    try capture(Reader(model: reader, close: {}), "qa-filename", false)
  }
}

extension BrowserTests {
  @MainActor func testProductQuestionInline() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = tmp.appendingPathComponent("资料")
    let out = tmp.appendingPathComponent("整理稿")
    let key = UUID().uuidString
    let prefs = UserDefaults(suiteName: key)!
    defer {
      prefs.removePersistentDomain(forName: key)
      try? FileManager.default.removeItem(at: tmp)
    }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    for (file, body) in [
      ("互四隐私合规实践指南.txt", "作者为互四。"), ("隐私说明.txt", "产品名称：云舟地图。"), ("隐私声明.md", "本政策适用于青禾App。"),
    ] {
      try Data(body.utf8).write(to: root.appendingPathComponent(file))
    }
    _ = try exportFolder(root, to: out)
    let index = SearchIndex(directory: tmp.appendingPathComponent("db"))
    let scopes = [SearchScope(id: "a", root: root, output: out)]
    let model = SearchModel(scopes, index: index)
    await model.execute()
    let session = AnswerSession()
    let q = "隐私相关的文档中涉及了哪些产品"
    let client = Planner(
      config: try ModelEndpoint(address: "http://localhost:9898/v1", model: "Demo"), token: ""
    ) { r in
      let raw = String(decoding: r.httpBody!, as: UTF8.self)
      let response: String
      if raw.contains("evidence_terms") {
        response = #"{"terms":["隐私","产品"]}"#
      } else if raw.contains("verify_answer") {
        response = #"{"supported":true}"#
      } else {
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: r.httpBody!) as? [String: Any])
        let msg = try XCTUnwrap(body["messages"] as? [[String: String]])
        let content = try XCTUnwrap(msg.last?["content"])
        let obj = try XCTUnwrap(
          JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
        let passages = try XCTUnwrap(obj["passages"] as? [[String: Any]])
        var claims = [[String: Any]]()
        for (name, quote) in [
          ("互四", "互四隐私合规实践指南.txt"), ("青禾App", "本政策适用于青禾App。"), ("云舟地图", "产品名称：云舟地图。"),
        ] {
          let id = try XCTUnwrap(
            passages.first(where: { ($0["text"] as? String)?.contains(quote) == true })?["source"]
              as? Int)
          claims.append(["source": id, "answer": name, "quote": quote])
        }
        response = String(
          decoding: try JSONSerialization.data(withJSONObject: ["claims": claims]), as: UTF8.self)
      }
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": response]]]]
        ), 200
      )
    }
    prefs.set("http://localhost:9898/v1", forKey: "ai.endpoint")
    let work = try XCTUnwrap(session.submit(q, model: model) { client })
    await work.value
    XCTAssertEqual(session.answers.map(\.text), ["青禾App", "云舟地图"])
    XCTAssertEqual(Set(session.answers.map { $0.source.file.path }), ["隐私说明.txt", "隐私声明.md"])
    try capture(
      HomeView(
        model: model, open: { _ in }, browse: {}, read: { _, _ in }, text: q, answer: session,
        overview: Overview(model.shown, modified: model.coverage.modified)
      ).frame(width: 765).defaultAppStorage(prefs), "qa-products", false)
  }
}

extension BrowserTests {
  @MainActor func testScopePreviewAndRestore() async throws {
    let k = UUID().uuidString
    let prefs = UserDefaults(suiteName: k)!
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(k)
    let root = tmp.appendingPathComponent("资料")
    let hidden = root.appendingPathComponent("私密")
    defer {
      prefs.removePersistentDomain(forName: k)
      try? FileManager.default.removeItem(at: tmp)
    }
    try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
    try Data("公开".utf8).write(to: root.appendingPathComponent("可见.txt"))
    try Data("隐私".utf8).write(to: hidden.appendingPathComponent("不可见.txt"))
    let inventory = try Inventory(root)
    XCTAssertEqual(inventory.paths.count, 2)
    let view = FolderPreview(
      selection: FolderSelection(urls: [root]), confirm: { _ in }, scans: [root: inventory],
      excluded: [root: ["私密"]])
    try capture(view, "scope-preview", false)
    try capture(view, "scope-preview-dark", true)
    try capture(view.environment(\.dynamicTypeSize, .accessibility1), "scope-large", false)
    let browser = Browser(store: prefs)
    browser.add([root: ["私密"]])
    let restored = Browser(store: prefs)
    XCTAssertEqual(restored.excluded, ["私密"])
    let organizer = Organizer()
    XCTAssertEqual(restored.searchScopes(organizer).first?.exclusions, ["私密"])
    for _ in 0..<100 where restored.busy { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertEqual(restored.items.count, 1)
    browser.reset()
    restored.remove()
  }
}

extension BrowserTests {
  @MainActor func testReviewAndOfflineRecovery() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let root = tmp.appendingPathComponent("资料")
    let offline = tmp.appendingPathComponent("离线")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    for i in 1...3 {
      let text = "制度编号：AB-123\n版本号：" + String(i) + "\n" + (i == 1 ? "旧版" : "隐私正文")
      try Data(text.utf8).write(to: root.appendingPathComponent("制度" + String(i) + ".txt"))
    }
    try Data("无关".utf8).write(to: root.appendingPathComponent("隐私线索.txt"))
    let db = SearchIndex(directory: tmp.appendingPathComponent("db"))
    let scopes = [SearchScope(id: "a", root: root, output: tmp.appendingPathComponent("out"))]
    let job = Organizer()
    await job.check(scopes, index: db)
    let ui = SearchModel(scopes, index: db)
    ui.query = "隐私"
    await ui.execute()
    XCTAssertEqual(ui.shown.count, 3)
    let item = try XCTUnwrap(ui.shown.first { $0.location != "文件路径" })
    let related = try await ui.related(item)
    XCTAssertEqual(related.map(\.path), ["制度1.txt"])
    XCTAssertEqual(ui.result.files.count, 3)
    try capture(SearchView(model: ui, close: {}, read: { _ in }), "path-matches", false)
    ui.omit(try XCTUnwrap(ui.shown.first { $0.location == "文件路径" }))
    XCTAssertEqual(ui.result.files.count, 2)
    XCTAssertTrue(ui.report().contains("手动排除 1 份"))
    XCTAssertFalse(ui.report().contains("隐私线索.txt"))
    try capture(SearchView(model: ui, close: {}, read: { _ in }), "review-count", true)
    ui.restoreResults()
    XCTAssertEqual(ui.result.files.count, 3)
    try FileManager.default.moveItem(at: root, to: offline)
    await job.check(scopes, index: db)
    XCTAssertTrue(try db.search("").files.isEmpty)
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: scopes[0].output.appendingPathComponent("制度1.txt.md").path))
    try FileManager.default.moveItem(at: offline, to: root)
    await job.check(scopes, index: db)
    XCTAssertEqual(try db.search("").files.count, 4)
  }
}
