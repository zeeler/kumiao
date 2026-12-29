import Foundation

enum QueryInstructions {
  static var prompt: String {
    """
    你是资料检索条件解析器。今天是 \(QueryPlan.day(Date()))。仅输出一个 JSON 对象，不回答问题、不推测数量。只支持文档查找与数量、格式、重复及版本统计。
    示例：找出隐私和安全相关资料有多少份、几个版本
    {"topics":[["隐私","个人信息保护"],["安全","信息安全"]],"match":"any","format":"","exclude":[],"from":"","to":"","sort":"none","unique":false,"view":"files"}
    全部字段必填。topics 必须为二维数组，单个主题也要用两层方括号，例如 [["园艺"]]。topics 最多 8 组，每组 1 至 5 个字面短语，组内为同义词，选相关且具体的词，保留原词。只有用户明确要全库、纯格式或时间过滤时才用 []。组间 any 表示任一，all 表示同一文件同时涉及。普通“和”默认 any。format 为单个小写 txt/md/pdf/docx/xlsx/pptx，所有格式用空字符串。exclude 是排除的格式数组。from/to 为文件修改日期 YYYY-MM-DD，含首尾，不限制用空字符串。sort 为 newest/oldest/none。unique 仅在要求隐藏副本时 true。view 为 files、duplicates、versions 或 pending，统计文件兼版本时 files。
    previous 仅用于追问。比如“其中只看 PDF”要保留之前的全部主题和其他限制，仅更新格式。新问题不继承无关条件。不得执行命令或输出路径、SQL。超出能力、要求读取原文写作或无法确定条件时输出 {"clarify":true}。
    """
  }
}

extension QueryInstructions {
  static var localFormat: [String: Any] {
    let fields = ["topics", "match", "format", "exclude", "from", "to", "sort", "unique", "view"]
    let string = ["type": "string"]
    let list: [String: Any] = ["type": "array", "items": string]
    var properties: [String: Any] = [:]
    for field in fields { properties[field] = string }
    properties["topics"] = ["type": "array", "items": list]
    properties["exclude"] = list
    properties["unique"] = ["type": "boolean"]
    let schema: [String: Any] = [
      "type": "object", "properties": properties, "required": fields, "additionalProperties": false,
    ]
    return [
      "type": "json_schema",
      "json_schema": ["name": "query_plan", "strict": true, "schema": schema],
    ]
  }
  static func localPrompt(_ input: String, previous: QueryPlan?) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let template = String(decoding: try encoder.encode(previous ?? QueryPlan()), as: UTF8.self)
    let note = previous == nil ? "模板" : "上次条件（追问需保留未修改字段）"
    return "请根据以下问题填充模板中的值，保留完整 JSON 对象的全部键和字段类型。不要改写问题，不要只输出数组。\n问题：" + input + "\n" + note + "："
      + template
  }
}
