import Foundation

public struct ModelEndpoint: Sendable {
  public let url: URL
  public let model: String
  public init(address: String, model: String) throws {
    let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var u = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
      let host = u.host, !host.isEmpty, u.user == nil, u.password == nil, u.query == nil,
      u.fragment == nil,
      u.scheme == "https"
        || (u.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)),
      !name.isEmpty
    else { throw Issue("请填写 HTTPS 服务地址和模型名。本机服务可用 HTTP。") }
    if !u.path.hasSuffix("/chat/completions") { u.appendPathComponent("chat/completions") }
    url = u
    self.model = name
  }
}
private final class DirectRequest: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
public struct Planner: Sendable {
  public typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)
  let config: ModelEndpoint
  let token: String
  let send: Transport
  public init(config: ModelEndpoint, token: String, send: Transport? = nil) {
    self.config = config
    self.token = token
    self.send =
      send ?? { req in
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.urlCache = nil
        settings.urlCredentialStorage = nil
        settings.timeoutIntervalForResource = 60
        let session = URLSession(configuration: settings)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: req, delegate: DirectRequest())
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
      }
  }
  public func plan(_ question: String, previous: QueryPlan? = nil) async throws -> QueryPlan {
    let input = question.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !input.isEmpty, input.count <= 2000 else { throw Issue("请填写 1 至 2000 字的问题") }
    struct Prompt: Encodable {
      let question: String
      let previous: QueryPlan?
    }
    let content = String(
      decoding: try JSONEncoder().encode(Prompt(question: input, previous: previous)), as: UTF8.self
    )
    let bytes = try await complete(
      system: QueryInstructions.prompt,
      content: local ? try QueryInstructions.localPrompt(input, previous: previous) : content,
      schema: QueryInstructions.localFormat)
    guard var dict = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
      throw Issue("模型回复不是有效的 JSON，请重试。")
    }
    if dict["clarify"] != nil {
      throw Issue("问题需要澄清。请指定主题、格式、时间或版本范围。")
    }
    // 兼容本地模型省略同义词分组的输出，每个词独立成组。
    if let terms = dict["topics"] as? [String] {
      dict["topics"] = terms.map { [$0] }
    }
    let normalized = try JSONSerialization.data(withJSONObject: dict)
    guard
      Set(dict.keys)
        == Set(["topics", "match", "format", "exclude", "from", "to", "sort", "unique", "view"]),
      let plan = try? JSONDecoder().decode(QueryPlan.self, from: normalized)
    else {
      throw Issue("已连接模型，但返回的查询字段不完整或类型不匹配。请重试或使用关键词搜索。")
    }
    try plan.validate()
    return plan
  }

  var local: Bool { ["127.0.0.1", "localhost", "[::1]"].contains(config.url.host ?? "") }
  func complete(system: String, content: String, schema: [String: Any]) async throws -> Data {
    var req = URLRequest(url: config.url, timeoutInterval: 40)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if !token.isEmpty { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }

    var body: [String: Any] = [
      "model": config.model, "response_format": ["type": "json_object"],
      "messages": [
        ["role": "system", "content": system],
        [
          "role": "user",
          "content": content,
        ],
      ],
    ]
    if local {
      body["response_format"] = schema
      body["temperature"] = 0
    }
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    let data: Data
    let status: Int
    do {
      let response = try await send(req)
      if local && [400, 422].contains(response.1) {
        try Task.checkCancellation()
        body["response_format"] = ["type": "json_object"]
        body["temperature"] = nil
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        (data, status) = try await send(req)
      } else {
        (data, status) = response
      }
    } catch let error as URLError {
      switch error.code {
      case .notConnectedToInternet: throw Issue("当前网络不可用，请检查连接。")
      case .timedOut: throw Issue("模型请求超时，请重试。")
      case .cancelled: throw Issue("已取消请求。")
      default: throw Issue("无法连接模型，请检查网络和服务地址。")
      }
    }
    switch status {
    case 200..<300: break
    case 401, 403: throw Issue("认证失败，请检查 API 密钥和模型权限。")
    case 429: throw Issue("服务限流或配额不足，请稍后重试。")
    default: throw Issue("服务返回 HTTP \(status)，请检查接口地址、模型名和 JSON 模式支持。")
    }
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let choices = obj["choices"] as? [[String: Any]],
      let msg = choices.first?["message"] as? [String: Any], let raw = msg["content"] as? String,
      raw.utf8.count < 32768
    else { throw Issue("未收到有效回复，请检查模型是否兼容。") }
    let bytes = Data(raw.utf8)
    return bytes
  }
}
