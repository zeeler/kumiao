import LibraryCore
import Security
import SwiftUI

struct EndpointStore {
  let defaults: UserDefaults
  init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }
  var address: String { defaults.string(forKey: "ai.endpoint") ?? "" }
  var model: String { defaults.string(forKey: "ai.model") ?? "" }
  var displayName: String {
    guard !address.isEmpty else { return "未配置模型" }
    return model + " · " + (URL(string: address)?.host ?? "")
  }
  private func query(_ config: ModelEndpoint) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "local.kumio.browser.model",
      kSecAttrAccount as String: config.url.absoluteString,
    ]
  }
  private func check(_ status: OSStatus) throws {
    guard status == errSecSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
  }
  func stored(_ config: ModelEndpoint) throws -> String {
    var req = query(config)
    req[kSecReturnData as String] = true
    var value: CFTypeRef?
    let status = SecItemCopyMatching(req as CFDictionary, &value)
    if status == errSecItemNotFound { return "" }
    try check(status)
    return String(decoding: value as? Data ?? Data(), as: UTF8.self)
  }
  func save(_ config: ModelEndpoint, token: String) throws {
    let req = query(config)
    if !token.isEmpty {
      let data = [kSecValueData as String: Data(token.utf8)]
      let status = SecItemUpdate(req as CFDictionary, data as CFDictionary)
      if status == errSecItemNotFound {
        try check(SecItemAdd(req.merging(data) { _, b in b } as CFDictionary, nil))
      } else {
        try check(status)
      }
    }
    defaults.set(config.url.absoluteString, forKey: "ai.endpoint")
    defaults.set(config.model, forKey: "ai.model")
  }
  func remove(_ config: ModelEndpoint) throws {
    let status = SecItemDelete(query(config) as CFDictionary)
    if status != errSecItemNotFound { try check(status) }
    if address == config.url.absoluteString {
      defaults.removeObject(forKey: "ai.endpoint")
      defaults.removeObject(forKey: "ai.model")
    }
  }
  func client() throws -> Planner {
    let config = try ModelEndpoint(address: address, model: model)
    return Planner(config: config, token: try stored(config))
  }
}
public struct KumioSettings: View {
  private let store: EndpointStore
  public init() { store = EndpointStore() }
  init(store: EndpointStore) { self.store = store }
  public var body: some View {
    ModelSettings(store: store).accessibilityIdentifier("settings.model")
  }
}

struct ModelSettings: View {
  let store: EndpointStore
  @Environment(\.dismiss) var dismiss
  @State private var address = ""
  @State private var model = ""
  @State private var token = ""
  @State private var status = ""
  @State private var busy = false
  @State private var deleting = false
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("模型配置", systemImage: "sparkles").font(.title2.bold())
      Text("使用兼容 Chat Completions 的服务。地址可填到 /v1，也可以填写完整接口地址。").foregroundStyle(.secondary).font(
        .callout)
      Divider()
      Grid(alignment: .leading, verticalSpacing: 12) {
        GridRow {
          Text("服务地址")
          TextField("https://example.com/v1", text: $address).accessibilityIdentifier("api.address")
        }
        GridRow {
          Text("模型名称")
          TextField("服务商提供的模型 ID", text: $model).accessibilityIdentifier("api.model")
        }
        GridRow {
          Text("API 密钥")
          SecureField("留空沿用此地址的钥匙串记录", text: $token).accessibilityIdentifier("api.key")
        }
      }.textFieldStyle(.roundedBorder).disabled(busy)
      Text(
        "密钥按接口地址存入系统钥匙串。测试只发送示例问题。AI 筛选会发送问题和上轮筛选条件，可能产生服务费用。AI 问答会发送问题及相关文件名、标题或正文片段用于回答及复核。AI 分类经确认后发送正文片段。原文件留在电脑上。"
      ).font(
        .callout
      )
      .foregroundStyle(.secondary)
      if !status.isEmpty { Text(status).textSelection(.enabled) }
      Divider()
      HStack {
        Button("测试连接") { test() }.accessibilityIdentifier("api.test")
        if busy { ProgressView().controlSize(.small) }
        Button("清除密钥", role: .destructive) { deleting = true }.accessibilityIdentifier("api.remove")
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier(
          "api.cancel")
        Button("保存") {
          do {
            try store.save(config(), token: token)
            dismiss()
          } catch { status = error.localizedDescription }
        }.keyboardShortcut(.defaultAction).accessibilityIdentifier("api.save")
      }.disabled(busy)
    }.padding(24).frame(width: 510).background(Color(nsColor: .windowBackgroundColor))
      .onAppear {
        address = store.address
        model = store.model
      }
      .onChange(of: address) {
        token = ""
        status = ""
      }
      .alert("清除此地址的密钥？", isPresented: $deleting) {
        Button("清除", role: .destructive) {
          do {
            try store.remove(config())
            dismiss()
          } catch { status = error.localizedDescription }
        }.accessibilityIdentifier("api.confirm")
        Button("取消", role: .cancel) {}
      }
  }
  func config() throws -> ModelEndpoint { try ModelEndpoint(address: address, model: model) }
  func test() {
    busy = true
    status = ""
    Task {
      defer { busy = false }
      do {
        let cfg = try config()
        let key = token.isEmpty ? try store.stored(cfg) : token
        _ = try await Planner(config: cfg, token: key).plan("查找关于园艺的 PDF")
        status = "连接成功，已收到有效查询条件。"
      } catch { status = error.localizedDescription }
    }
  }
}
