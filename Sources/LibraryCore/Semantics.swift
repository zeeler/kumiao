import Foundation
import NaturalLanguage

enum EntityRole: String {
  case owner = "负责人"
  case company = "机构"
  case project = "项目"
  case department = "部门"
  case product = "产品"
  init?(_ text: String) {
    guard ["谁", "哪", "什么", "名称", "名字", "列出", "涉及", "叫"].contains(where: text.contains) else {
      return nil
    }
    if ["负责人是谁", "谁负责", "负责人叫", "哪位负责", "由谁负责", "谁是负责人", "负责人有哪些", "谁牵头", "负责人是哪个人"].contains(
      where: text.contains)
    {
      self = .owner
    } else if ["哪个部门", "哪些部门", "什么部门", "部门名称", "哪个团队", "哪些团队"].contains(where: text.contains) {
      self = .department
    } else if [
      "哪家公司", "哪些公司", "哪家企业", "哪个机构", "哪些机构", "什么公司", "哪个单位", "运营主体是", "哪个公司", "公司名称", "由谁运营",
      "哪家单位",
    ].contains(where: text.contains) {
      self = .company
    } else if ["哪个项目", "哪些项目", "什么项目", "项目名称", "项目叫什么", "哪项工程"].contains(where: text.contains) {
      self = .project
    } else if ProductQuestion.matches(text) {
      self = .product
    } else {
      return nil
    }
  }
  var cues: [String] {
    switch self {
    case .owner: return ["负责人", "责任人", "牵头人", "负责", "牵头"]
    case .company: return ["运营主体", "运营方", "有限公司", "公司名称", "开发者", "承办单位", "运营商"]
    case .project: return ["项目名称", "项目名", "项目：", "工程名称", "项目为"]
    case .department: return ["负责部门", "归口部门", "部门名称", "责任部门", "团队", "部门"]
    case .product: return ["产品名称", "适用于", "应用名称", "软件名称", "客户端", "小程序", "app", "隐私政策", "产品："]
    }
  }
  func supports(_ name: String, _ quote: String) -> Bool {
    if self == .product { return ProductQuestion.supports(name, quote: quote) }
    guard (2...80).contains(name.count), quote.contains(name), !cues.contains(name),
      name.rangeOfCharacter(from: .newlines) == nil
    else { return false }
    let escaped = NSRegularExpression.escapedPattern(for: name)
    let before: String
    let after: String
    switch self {
    case .owner:
      before = "负责人|责任人|牵头人|负责人姓名"
      after = "负责|牵头|担任负责人"
    case .company:
      before = "运营主体|运营方|公司名称|开发者|承办单位|运营商|公司|机构"
      after = "运营|开发|承办"
    case .project:
      before = "项目名称|项目名|工程名称|项目|工程"
      after = "项目|工程"
    case .department:
      before = "负责部门|归口部门|部门名称|责任部门|团队|部门"
      after = "负责|牵头"
    case .product: return false
    }
    if self == .company && ["公司", "集团", "研究院", "大学", "事务所"].contains(where: name.hasSuffix) {
      return true
    }
    if self == .department && ["部", "处", "科", "团队"].contains(where: name.hasSuffix) { return true }
    if self == .owner && ["公司", "团队", "项目", "工程", "部门"].contains(where: name.hasSuffix) {
      return false
    }
    let pattern =
      "(?:" + before + ")[：:是为\\s《「“|]*" + escaped + "(?=$|[\\s，。、；：:》」”|,.])|" + escaped
      + "\\s*(?:" + after + ")"
    return quote.range(of: pattern, options: .regularExpression) != nil
  }
}

enum SemanticRanking {
  typealias Row = (Int, Int, Evidence)
  static func rerank(_ rows: [Row], question: String, similarity: ((String) -> Double)?) throws
    -> [Row]
  {
    guard let similarity, !question.isEmpty, rows.count > 1 else { return rows }
    var scored = [(Double, Int, Row)]()
    for (i, row) in rows.prefix(64).enumerated() {
      try Task.checkCancellation()
      let value = similarity(String(row.2.body.prefix(220)))
      let score = Double(row.0) + max(0, min(2.5, (value - 0.55) * 6))
      scored.append((score, i, row))
    }
    scored.sort { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }
    return scored.map { $0.2 } + Array(rows.dropFirst(64))
  }
  static func scorer(_ question: String) -> ((String) -> Double)? {
    guard !question.isEmpty, let model = NLEmbedding.sentenceEmbedding(for: .simplifiedChinese)
    else { return nil }
    let input = String(question.prefix(200))
    return { text in 1 - model.distance(between: input, and: text) }
  }
}
