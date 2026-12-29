import XCTest

@testable import LibraryCore

final class SearchTests: XCTestCase {
  let fm = FileManager.default
  let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  var root: URL { base.appendingPathComponent("资料") }
  var out: URL { base.appendingPathComponent("整理稿") }
  var index: SearchIndex { SearchIndex(directory: base.appendingPathComponent("索引")) }
  var scope: SearchScope { SearchScope(id: "A", root: root, output: out) }
  override func setUpWithError() throws {
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
  }
  override func tearDownWithError() throws { try fm.removeItem(at: base) }
  func put(_ name: String, _ text: String) throws {
    let u = root.appendingPathComponent(name)
    try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: u)
  }
  func prepare() throws {
    _ = try exportFolder(root, to: out)
    _ = try index.sync([scope])
  }
  func testFullResultsAndDifferentBlocks() throws {
    for i in 0..<30 {
      try put(
        "\(i).txt", "编号 \(i)\n" + (i < 12 ? "隐私 隐私\n" : "") + (i >= 8 && i < 18 ? "安全" : "其他"))
    }
    try prepare()
    XCTAssertEqual(try index.search("隐私 安全").files.count, 18)
    XCTAssertEqual(try index.search("隐私 安全", all: true).files.count, 4)
    XCTAssertEqual(try index.search("隐私").files.count, 12)
    let matches = try index.search("安全").files
    XCTAssertEqual(matches.count, 10)
    for item in matches {
      let n = try XCTUnwrap(Int((item.path as NSString).deletingPathExtension))
      XCTAssertEqual(item.location, n < 12 ? "paragraph:3" : "paragraph:2")
    }
  }
  func testLiteralSearch() throws {
    try put("研究/书.md", "隐私保护政策\n\n100% _ OR AND \"hello\"")
    try prepare()
    for q in ["隐私保护", "保", "100%", "_", "研究", "HELLO", "\"hello\""] {
      XCTAssertEqual(try index.search(q).files.count, 1, q)
    }
    XCTAssertEqual(try index.search("kumio:block").files.count, 0)
    XCTAssertEqual(try index.search("sha256").files.count, 0)
  }
  func testCopiesAndVersions() throws {
    for i in 1...3 { try put("政策v\(i).txt", "制度编号：KB-01\n版本号：V\(i).0\n隐私") }
    try put("其他/副本.txt", "制度编号：KB-01\n版本号：V2.0\n隐私")
    try prepare()
    let r = try index.search("")
    XCTAssertEqual(r.files.count, 4)
    XCTAssertEqual(r.unique, 3)
    XCTAssertEqual(r.duplicates.count, 1)
    XCTAssertEqual(r.confirmed.count, 1)
    XCTAssertEqual(r.confirmed.first?.count, 3)
  }
  func testManualAndRebuild() throws {
    try put("指南_v1.txt", "旧")
    try put("指南_v2.txt", "新")
    try prepare()
    let r = try index.search("")
    XCTAssertTrue(r.confirmed.isEmpty)
    XCTAssertEqual(r.pending.count, 1)
    for (i, f) in r.files.enumerated() {
      try index.setVersion(f, group: "指南", revision: String(i + 1))
    }
    _ = try index.sync([scope], force: true)
    XCTAssertEqual(try index.search("").confirmed.count, 1)
    try put("指南_v2.txt", "变更后的文本")
    _ = try index.sync([scope])
    XCTAssertEqual(try index.search("").files.count, 1)
    try prepare()
    XCTAssertTrue(try index.search("").confirmed.isEmpty)
  }
  func testConflictAndRemovedSource() throws {
    try put("a.txt", "制度编号：KB-02\n修订号：1\n文本甲")
    try put("b.txt", "制度编号：KB-02\n修订号：1\n文本乙")
    try prepare()
    XCTAssertEqual(try index.search("").pending.count, 1)
    XCTAssertTrue(try index.search("").confirmed.isEmpty)
    _ = try index.sync([])
    XCTAssertEqual(try index.search("文本").files.count, 0)
  }
}

extension SearchTests {
  func testCrossSourceAndRemovedPaths() throws {
    let other = base.appendingPathComponent("旧稿")
    let dest = base.appendingPathComponent("旧稿整理")
    try fm.createDirectory(at: other, withIntermediateDirectories: true)
    try put("A.txt", "中文资料")
    try put("B.md", "中文资料")
    try put("坏.docx", "bad")
    try prepare()
    try Data("中文资料".utf8).write(to: other.appendingPathComponent("A.txt"))
    _ = try exportFolder(other, to: dest)
    let both = [scope, SearchScope(id: "B", root: other, output: dest)]
    let coverage = try index.sync(both)
    XCTAssertEqual(coverage.indexed, 3)
    XCTAssertEqual(coverage.issues.count, 1)
    let same = try index.search("中文资料")
    XCTAssertEqual(same.unique, 1)
    XCTAssertEqual(same.duplicates.first?.count, 3)
    XCTAssertEqual(try index.search("中文", scope: "A", format: "md").files.count, 1)
    try fm.removeItem(at: root.appendingPathComponent("A.txt"))
    _ = try index.sync(both)
    XCTAssertEqual(try index.search("中文").files.count, 2)
  }
}

extension SearchTests {
  func testPositionAndRepeatedText() throws {
    let text =
      "<!-- kumio:block id=b1 origin=extracted_text loc=page:1 -->\n同一句话\n<!-- kumio:block id=b2 origin=extracted_text loc=page:2 -->\n同一句话"
    XCTAssertEqual(Reading.parseLocated(text, location: "page:2", fragment: "同一句话").1, 1)
    try put("隐私.txt", "介绍\n隐私")
    try prepare()
    let item = try XCTUnwrap(index.search("隐私").files.first)
    XCTAssertEqual(item.position, "第 2 段")
  }
  func testDamagedIndexCanRebuild() throws {
    try put("例子.txt", "知识库")
    try prepare()
    try Data("损坏".utf8).write(to: base.appendingPathComponent("索引/index.sqlite"))
    XCTAssertThrowsError(try index.search("知识库"))
    _ = try index.sync([scope], force: true)
    XCTAssertEqual(try index.search("知识库").files.count, 1)
  }
}
extension SearchTests {
  func testNaturalPlanAndReport() throws {
    try put("A.txt", "个人信息保护\n安全")
    try put("副本.txt", "个人信息保护\n安全")
    try put("B.md", "隐私")
    try put("C.md", "安全")
    try prepare()
    var p = QueryPlan()
    p.topics = [["隐私", "个人信息保护"], ["安全"]]
    let any = try index.search(plan: p, scope: nil, sources: [scope])
    XCTAssertEqual(any.files.count, 4)
    p.match = "all"
    let r = try index.search(plan: p, scope: nil, sources: [scope])
    XCTAssertEqual(r.files.count, 2)
    XCTAssertEqual(r.displayed(true).count, 1)
    let report = r.markdown(
      question: "隐私", conditions: p.summary, coverage: try index.sync([scope]), missing: 0,
      sources: [scope])
    XCTAssertTrue(report.contains("命中 2 份，去重后 1 份"))
    XCTAssertTrue(report.contains("副本.txt"))
    p.exclude = ["txt"]
    XCTAssertEqual(try index.search(plan: p, scope: nil, sources: [scope]).files.count, 0)
    p.exclude = []
    p.to = "2000-01-01"
    XCTAssertEqual(try index.search(plan: p, scope: nil, sources: [scope]).files.count, 0)
  }
}

extension SearchTests {
  func testAnswerReferences() async throws {
    let passage = "隐私培训安排在周五下午三点，地点是二楼会议室。"
    try put("内部/私有.txt", passage)
    try put("副本.txt", passage)
    try put("隐私培训.txt", "这份资料只有水果名称。")
    try prepare()
    var plan = QueryPlan()
    plan.topics = [["隐私培训"]]
    let hits = try index.evidence(plan, sources: [scope])
    XCTAssertEqual(hits.count, 1)
    let item = try XCTUnwrap(hits.first)
    XCTAssertTrue(item.body.contains(passage))
    XCTAssertTrue(item.location.hasPrefix("paragraph"))
    let config = try ModelEndpoint(address: "http://localhost:9898/v1", model: "Demo")
    let good = Planner(config: config, token: "") { request in
      let raw = String(decoding: request.httpBody!, as: UTF8.self)
      XCTAssertFalse(raw.contains("私有.txt"))
      XCTAssertFalse(raw.contains("副本.txt"))
      let answer =
        raw.contains("verify_answer")
        ? #"{"supported":true}"#
        : #"{"claims":[{"source":1,"quote":"隐私培训安排在周五下午三点，地点是二楼会议室。","answer":"周五下午三点。"}]}"#
      let data = try JSONSerialization.data(withJSONObject: [
        "choices": [["message": ["content": answer]]]
      ])
      return (data, 200)
    }
    let result = try await good.answer("隐私培训什么时候开始？", evidence: hits)
    XCTAssertEqual(result.first?.quote, passage)
    XCTAssertEqual(result.first?.source.file.id, item.file.id)
    for invalid in [
      #"{"claims":[{"source":2,"quote":"隐私培训安排在周五下午三点","answer":"周五"}]}"#,
      #"{"claims":[{"source":1,"quote":"隐私培训在周一","answer":"周一"}]}"#, #"{"claims":[]}"#,
    ] {
      let client = Planner(config: config, token: "") { _ in
        (
          try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["content": invalid]]]
          ]), 200
        )
      }
      let rejected = try await client.answer("培训时间", evidence: hits)
      XCTAssertTrue(rejected.isEmpty)
    }
    let changedNumber = Planner(config: config, token: "") { request in
      let raw = String(decoding: request.httpBody!, as: UTF8.self)
      XCTAssertFalse(raw.contains("verify_answer"))
      let invalid = #"{"claims":[{"source":1,"quote":"隐私培训安排在周五下午三点","answer":"周五17:00。"}]}"#
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": invalid]]]]
        ), 200
      )
    }
    let rejectedNumber = try await changedNumber.answer("培训时间", evidence: hits)
    XCTAssertTrue(rejectedNumber.isEmpty)
    let empty = try index.evidence(QueryPlan(), sources: [scope])
    XCTAssertTrue(empty.isEmpty)
    try put(item.file.path, "改成了周六")
    XCTAssertFalse(item.current(in: [scope]))
  }
}

extension SearchTests {
  func testProductInFilenameAndTitle() async throws {
    try put("客户机密/青禾App隐私政策_v2.txt", "本协议说明数据处理方式。")
    try put("隐私/无关.txt", "无关材料")
    try put("协议.md", "# 松果相册隐私声明\n\n请阅读以下条款。")
    try prepare()
    let question = "隐私文档中涉及的产品是什么"
    let client = Planner(
      config: try ModelEndpoint(address: "http://localhost:9898/v1", model: "Demo"), token: ""
    ) { request in
      let raw = String(decoding: request.httpBody!, as: UTF8.self)
      XCTAssertFalse(raw.contains("客户机密"))
      let reply: String
      if raw.contains("evidence_terms") {
        reply = #"{"terms":["隐私文档","产品"]}"#
      } else if raw.contains("verify_answer") {
        reply = #"{"supported":true}"#
      } else {
        XCTAssertTrue(raw.contains("青禾App隐私政策_v2.txt"))
        XCTAssertTrue(raw.contains("松果相册隐私声明"))
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let msgs = body["messages"] as! [[String: String]]
        let obj =
          try JSONSerialization.jsonObject(with: Data(msgs.last!["content"]!.utf8))
          as! [String: Any]
        let passages = obj["passages"] as! [[String: Any]]
        let id = try XCTUnwrap(
          passages.first(where: { $0["text"] as? String == "青禾App隐私政策_v2.txt" })?["source"] as? Int)
        reply =
          "{\"claims\":[{\"source\":\(id),\"answer\":\"文件名标明产品为青禾App。\",\"quote\":\"青禾App隐私政策_v2.txt\"}]}"
      }
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]]),
        200
      )
    }
    let plan = try await client.evidencePlan(question)
    XCTAssertTrue(plan.topics.flatMap { $0 }.contains("隐私"))
    let hits = try index.evidence(plan, sources: [scope], question: question)
    XCTAssertFalse(hits.contains { $0.file.path.contains("无关") })
    XCTAssertTrue(hits.contains { $0.location == "文件名" })
    let result = try await client.answer(question, evidence: hits)
    XCTAssertEqual(result.first?.source.position, "文件名")
    XCTAssertEqual(result.first?.text, "文件名标明产品为青禾App。")
  }
}

extension SearchTests {
  func testProductRoleAndCoverage() async throws {
    let q = "隐私相关的文档中涉及了哪些产品"
    try put("互四隐私合规实践指南.txt", "本指南由互四编写。\n\n相关规范\n\n产品名称：云舟地图。")
    try put("隐私说明.md", "使用须知\n\n背景信息\n\n本政策适用于青禾App。")
    try put("销售.txt", "产品名称：无关商城。")
    try prepare()
    var plan = QueryPlan()
    plan.topics = [["隐私"], ["产品"]]
    let hits = try index.evidence(plan, sources: [scope], question: q)
    XCTAssertTrue(hits.contains { $0.body.contains("云舟地图") })
    XCTAssertTrue(hits.contains { $0.body.contains("青禾App") })
    XCTAssertFalse(hits.contains { $0.file.path == "销售.txt" })
    let fake = try XCTUnwrap(hits.firstIndex(where: { $0.body == "互四隐私合规实践指南.txt" }))
    let config = try ModelEndpoint(address: "http://localhost:9898/v1", model: "Demo")
    let client = Planner(config: config, token: "") { req in
      let raw = String(decoding: req.httpBody!, as: UTF8.self)
      let reply =
        raw.contains("verify_answer")
        ? #"{"supported":true}"#
        : "{\"claims\":[{\"answer\":\"互四\",\"quote\":\"互四隐私合规实践指南.txt\",\"source\":\(fake+1)}]}"
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]]),
        200
      )
    }
    let rejected = try await client.answer(q, evidence: hits)
    XCTAssertTrue(rejected.isEmpty)
  }
}

extension SearchTests {
  func testParaphraseRetrieval() async throws {
    try put("操作说明.txt", "永久删除账户需要先完成身份验证。")
    try put("无关.txt", "今天的水果打折。")
    try prepare()
    let q = "如何注销账号？"
    let config = try ModelEndpoint(address: "http://localhost:9898/v1", model: "Demo")
    let client = Planner(config: config, token: "") { _ in
      let reply = #"{"terms":["注销账号"],"aliases":["删除账户","销户"]}"#
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]]),
        200
      )
    }
    let plan = try await client.evidencePlan(q)
    XCTAssertTrue(try index.search("注销账号").files.isEmpty)
    let hits = try index.evidence(plan, sources: [scope], question: q)
    XCTAssertEqual(hits.map { $0.file.path }, ["操作说明.txt"])
    XCTAssertTrue(hits.first?.body.contains("身份验证") == true)
  }
  func testWrongEntityRole() async throws {
    let sample = "项目名称：星河工程。运营主体：云舟科技有限公司。负责人：陈青。"
    try put("档案.txt", sample)
    try put("其他.txt", "项目名称：晨光工程。负责人：林风。")
    try prepare()
    var plan = QueryPlan()
    plan.topics = [["星河工程"], ["负责人", "责任人"]]
    let q = "星河工程的负责人是谁？"
    let hits = try index.evidence(plan, sources: [scope], question: q)
    XCTAssertEqual(hits.map { $0.file.path }, ["档案.txt"])
    let config = try ModelEndpoint(address: "http://localhost:9898/v1", model: "Demo")
    let client = Planner(config: config, token: "") { req in
      let raw = String(decoding: req.httpBody!, as: UTF8.self)
      let claims = ["星河工程", "云舟科技有限公司", "陈青"].map {
        ["source": 1, "quote": sample, "answer": $0] as [String: Any]
      }
      let data = try JSONSerialization.data(withJSONObject: ["claims": claims])
      let reply =
        raw.contains("verify_answer")
        ? #"{"supported":true}"# : String(decoding: data, as: UTF8.self)
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]]),
        200
      )
    }
    let result = try await client.answer(q, evidence: hits)
    XCTAssertEqual(result.map(\.text), ["陈青"])
  }
}

extension SearchTests {
  func testEntityEvidenceAndRankingFallback() throws {
    let quote = "项目名称：星河工程。运营主体：云舟科技有限公司。负责部门：研发部。负责人：陈青。"
    for (q, label) in [
      ("哪个项目", "星河工程"), ("哪家公司运营", "云舟科技有限公司"), ("哪个部门负责", "研发部"), ("负责人是谁", "陈青"),
    ] {
      let role = try XCTUnwrap(EntityRole(q))
      XCTAssertTrue(role.supports(label, quote))
      XCTAssertFalse(role.supports("云舟科技", quote))
    }
    try put("甲.txt", "如何更新申请")
    try put("乙.txt", "申请延期手续")
    try prepare()
    var plan = QueryPlan()
    plan.topics = [["申请"]]
    let hits = try index.evidence(plan, sources: [scope])
    XCTAssertEqual(hits.count, 2)
    let rows = hits.enumerated().map { (1, $0.offset, $0.element) }
    let unchanged = try SemanticRanking.rerank(rows, question: "延期手续", similarity: nil)
    XCTAssertEqual(unchanged.map { $0.1 }, [0, 1])
    let promoted = try SemanticRanking.rerank(rows, question: "延期手续") {
      $0.contains("延期") ? 0.95 : 0.5
    }
    XCTAssertEqual(promoted.first?.2.file.path, "乙.txt")
  }
}
