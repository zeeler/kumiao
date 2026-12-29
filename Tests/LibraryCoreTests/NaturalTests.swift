import XCTest

@testable import LibraryCore

final class NaturalTests: XCTestCase {
  func testRequestBoundary() async throws {
    let config = try ModelEndpoint(address: "https://example.org/v1/", model: "fixture")
    let api = Planner(config: config, token: "test-secret") { req in
      XCTAssertEqual(req.url?.absoluteString, "https://example.org/v1/chat/completions")
      XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer test-secret")
      let data = try XCTUnwrap(req.httpBody)
      let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
      let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
      XCTAssertEqual(messages.count, 2)
      let payload = try XCTUnwrap(
        JSONSerialization.jsonObject(with: Data(messages[1]["content"]!.utf8)) as? [String: Any])
      XCTAssertEqual(Set(payload.keys), ["question", "previous"])
      XCTAssertEqual(payload["question"] as? String, "其中只看 PDF")
      XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("test-secret"))
      let plan =
        #"{"topics":[["隐私","个人信息"]],"match":"any","format":"pdf","exclude":[],"from":"","to":"","sort":"none","unique":false,"view":"files"}"#
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": plan]]]]),
        200
      )
    }
    var old = QueryPlan()
    old.topics = [["隐私", "个人信息"]]
    let next = try await api.plan("其中只看 PDF", previous: old)
    XCTAssertEqual(next.topics, old.topics)
    XCTAssertEqual(next.format, "pdf")
  }
  func testInvalidConditions() throws {
    var p = QueryPlan()
    p.format = "exe"
    XCTAssertThrowsError(try p.validate())
    p = QueryPlan()
    p.from = "2025-02-30"
    XCTAssertThrowsError(try p.validate())
    p = QueryPlan()
    p.topics = [[""]]
    XCTAssertThrowsError(try p.validate())
    for url in [
      "http://example.org", "https://user:pass@example.org", "file:///tmp/db",
      "https://x.com/?token=a",
    ] { XCTAssertThrowsError(try ModelEndpoint(address: url, model: "demo")) }
  }
  func testFailure() async throws {
    let cfg = try ModelEndpoint(address: "https://example.org/v1", model: "fixture")
    for status in [200, 401, 429, 500] {
      let api = Planner(config: cfg, token: "fake") { _ in (Data("bad".utf8), status) }
      do {
        _ = try await api.plan("问题")
        XCTFail("应明确报错")
      } catch { XCTAssertFalse(error.localizedDescription.contains("fake")) }
    }
  }
}

extension NaturalTests {
  func testRejectUnexpectedFieldsAndOffline() async throws {
    let config = try ModelEndpoint(address: "http://127.0.0.1:8080/v1", model: "test")
    let api = Planner(config: config, token: "") { _ in
      var dict = try XCTUnwrap(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(QueryPlan())) as? [String: Any])
      dict["count"] = 100
      let content = String(
        decoding: try JSONSerialization.data(withJSONObject: dict), as: UTF8.self)
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]]
        ), 200
      )
    }
    do {
      _ = try await api.plan("统计")
      XCTFail("意外字段应拒绝")
    } catch {}
    let offline = Planner(config: config, token: "") { _ in throw URLError(.notConnectedToInternet)
    }
    do {
      _ = try await offline.plan("测试")
      XCTFail("应提示离线")
    } catch { XCTAssertTrue(error.localizedDescription.contains("网络不可用")) }
  }
}

extension NaturalTests {
  private func localReply(_ topics: String) async throws -> QueryPlan {
    let config = try ModelEndpoint(address: "http://127.0.0.1:8080/v1", model: "fixture")
    let api = Planner(config: config, token: "") { _ in
      let raw =
        #"{"topics":\#(topics),"match":"any","format":"pdf","exclude":[],"from":"","to":"","sort":"none","unique":false,"view":"files"}"#
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": raw]]]]),
        200
      )
    }
    return try await api.plan("查找关于园艺的 PDF")
  }
  func testLocalFlatTopics() async throws {
    let single = try await localReply(#"["园艺"]"#)
    XCTAssertEqual(single.topics, [["园艺"]])
    XCTAssertEqual(single.format, "pdf")
    let multiple = try await localReply(#"["园艺","安全"]"#)
    XCTAssertEqual(multiple.topics, [["园艺"], ["安全"]])
  }
  func testLocalBadTopicsRejected() async {
    for raw in [#"[1]"#, #"[""]"#, #"["园艺",null]"#] {
      do {
        _ = try await localReply(raw)
        XCTFail("非法主题不得通过")
      } catch {}
    }
  }
}

extension NaturalTests {
  func testLocalSchemaAndFallback() async throws {
    let cfg = try ModelEndpoint(address: "http://127.0.0.1:8080/v1", model: "demo")
    actor Calls {
      var count = 0
      func next() -> Int {
        count += 1
        return count
      }
    }
    let calls = Calls()
    let api = Planner(config: cfg, token: "") { req in
      let payload = try XCTUnwrap(
        JSONSerialization.jsonObject(with: req.httpBody!) as? [String: Any])
      let format = try XCTUnwrap(payload["response_format"] as? [String: Any])
      if await calls.next() == 1 {
        XCTAssertEqual(format["type"] as? String, "json_schema")
        XCTAssertEqual(payload["temperature"] as? Int, 0)
        return (Data(), 422)
      }
      XCTAssertEqual(format["type"] as? String, "json_object")
      let raw = String(decoding: try JSONEncoder().encode(QueryPlan()), as: UTF8.self)
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": raw]]]]),
        200
      )
    }
    _ = try await api.plan("统计全部文档")
    let count = await calls.count
    XCTAssertEqual(count, 2)
  }
}

extension NaturalTests {
  func testRequestTimeout() async throws {
    let config = try ModelEndpoint(address: "https://example.invalid/v1", model: "mock")
    let api = Planner(config: config, token: "private-token") { _ in throw URLError(.timedOut) }
    do {
      _ = try await api.plan("查找资料")
      XCTFail("超时不得返回计划")
    } catch { XCTAssertFalse(error.localizedDescription.contains("private-token")) }
  }
}
