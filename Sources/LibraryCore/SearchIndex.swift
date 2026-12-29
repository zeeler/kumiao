import Foundation
import SQLite3

public struct SearchScope: Sendable {
  public let id: String
  public let root, output: URL
  public let exclusions: Set<String>
  public init(id: String, root: URL, output: URL, exclusions: Set<String> = []) {
    self.exclusions = exclusions
    self.id = id
    self.root = root
    self.output = output
  }
}
public struct Coverage: Sendable {
  public var modified = [String: Date]()
  public var indexed = 0, partial = 0
  public var issues = [String]()
  public init() {}
}
private final class SQL {
  private var db: OpaquePointer?
  private var prepared = [String: OpaquePointer]()
  init(_ path: URL) throws {
    guard
      sqlite3_open_v2(
        path.path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
        == SQLITE_OK
    else { throw Issue("无法打开本地索引") }
    sqlite3_busy_timeout(db, 10000)
    try run(
      "CREATE TABLE IF NOT EXISTS docs(id TEXT PRIMARY KEY,scope TEXT,path TEXT,hash TEXT,signature TEXT,partial TEXT,family TEXT,revision TEXT,evidence TEXT,trusted TEXT)"
    )
    try run(
      "CREATE VIRTUAL TABLE IF NOT EXISTS blocks USING fts5(doc UNINDEXED, loc UNINDEXED, body, tokenize='trigram')"
    )
  }
  deinit {
    for stmt in prepared.values { sqlite3_finalize(stmt) }
    sqlite3_close(db)
  }
  @discardableResult func run(_ sql: String, _ args: [String] = []) throws -> [[String]] {
    var stmt: OpaquePointer?
    func error() -> Issue { Issue(String(cString: sqlite3_errmsg(db))) }
    if let cached = prepared[sql] {
      stmt = cached
    } else {
      guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw error() }
      prepared[sql] = stmt
    }
    defer {
      sqlite3_reset(stmt)
      sqlite3_clear_bindings(stmt)
    }
    for (i, arg) in args.enumerated() {
      guard
        sqlite3_bind_text(
          stmt, Int32(i + 1), arg, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
          == SQLITE_OK
      else { throw error() }
    }
    var rows = [[String]]()
    while true {
      try Task.checkCancellation()
      let rc = sqlite3_step(stmt)
      if rc == SQLITE_DONE { return rows }
      guard rc == SQLITE_ROW else { throw error() }
      rows.append(
        (0..<sqlite3_column_count(stmt)).map { String(cString: sqlite3_column_text(stmt, $0)) })
    }
  }
}
public struct SearchIndex: Sendable {
  let directory: URL
  public init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("Kumio/检索")) {
    self.directory = directory
  }
  private var decisions: URL { directory.appendingPathComponent("版本确认.json") }
  private var database: URL { directory.appendingPathComponent("index.sqlite") }
  private func open() throws -> SQL {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return try SQL(database)
  }
  private func saved() throws -> [String: Revision] {
    guard FileManager.default.fileExists(atPath: decisions.path) else { return [:] }
    return try JSONDecoder().decode([String: Revision].self, from: Data(contentsOf: decisions))
  }
  public func setVersion(_ file: SearchFile, group: String, revision: String) throws {
    var map = try saved()
    let name = group.trimmingCharacters(in: .whitespacesAndNewlines)
    let tag = revision.trimmingCharacters(in: .whitespacesAndNewlines)
    if name.isEmpty && tag.isEmpty {
      map[file.key] = nil
    } else {
      guard !name.isEmpty, !tag.isEmpty else { throw Issue("请填写文档组名和版本号") }
      map[file.key] = Revision(group: name, revision: tag, evidence: "人工确认", trusted: true)
    }
    try JSONEncoder().encode(map).write(to: decisions, options: .atomic)
  }
  private func extract(_ draft: Draft, _ hash: String) throws -> [(String, String)] {
    let md = try String(contentsOf: draft.url, encoding: .utf8)
    guard let end = md.range(of: "\n---\n"),
      md[..<end.lowerBound].contains("sha256: \"" + hash + "\"")
    else { throw Issue("整理稿与清单版本不一致") }
    var blocks = [(String, String)]()
    var loc = "正文"
    var lines = [String]()
    func flush() {
      let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
      if !body.isEmpty { blocks.append((loc, body)) }
      lines = []
    }
    for line in md[end.upperBound...].components(separatedBy: "\n") {
      if line.hasPrefix("<!-- kumio:block "), let span = line.range(of: " loc=") {
        flush()
        loc = String(line[span.upperBound...].prefix(while: { $0 != " " }))
      } else {
        lines.append(line)
      }
    }
    flush()
    if draft.url.lastPathComponent == "index.md" {
      let meta = draft.url.deletingLastPathComponent().appendingPathComponent("metadata.json")
      if (try? meta.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
        let data = try? Data(contentsOf: meta),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      {
        for a in json["assets"] as? [[String: Any]] ?? [] {
          if let name = a["original_name"] as? String { blocks.append(("图片名", name)) }
        }
      }
    }
    if let line = md[..<end.lowerBound].split(separator: "\n").first(where: {
      $0.hasPrefix("title: ")
    }),
      let title = try? JSONDecoder().decode(String.self, from: Data(line.dropFirst(7).utf8)),
      !title.isEmpty, title != draft.originalName
    {
      blocks.append(("文档标题", title))
    }
    return blocks
  }
  public func sync(_ sources: [SearchScope], force: Bool = false) throws -> Coverage {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let temp = directory.appendingPathComponent(UUID().uuidString + ".sqlite")
    defer { if force { try? FileManager.default.removeItem(at: temp) } }
    let db = try SQL(force ? temp : database)
    try db.run("BEGIN IMMEDIATE")
    var existing = Dictionary(
      uniqueKeysWithValues: try db.run("SELECT id,signature FROM docs").map { ($0[0], $0[1]) })
    var report = Coverage()
    for scope in sources {
      let drafts: [Draft]
      let manifest: [String: [String: String]]
      do {
        let data = try Data(contentsOf: scope.output.appendingPathComponent(".kumio-manifest.json"))
        manifest = try JSONDecoder().decode([String: [String: String]].self, from: data)
        drafts = try Draft.catalog(scope.output)
      } catch is CancellationError { throw CancellationError() } catch {
        report.issues.append(scope.root.lastPathComponent + " · 请先整理或检查文件夹权限")
        continue
      }
      let files = Dictionary(drafts.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
      for (path, m) in manifest where !isExcluded(path, from: scope.exclusions) {
        try Task.checkCancellation()
        guard let uuid = m["id"], let hash = m["sha256"], let draft = files[path],
          m["status"] != "failed"
        else {
          report.issues.append(path + " · " + (m["reason"] ?? "缺少整理稿"))
          continue
        }
        let id = scope.id + ":" + uuid
        let file = scope.root.appendingPathComponent(path)
        let signature: String
        let chunks: [(String, String)]
        do {
          guard contains(scope.root, file) else { throw Issue("路径超出目录") }
          let keys: Set<URLResourceKey> = [
            .contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
          ]
          func stamp(_ u: URL) throws -> String {
            let v = try u.resourceValues(forKeys: keys)
            guard v.isRegularFile == true, v.isSymbolicLink != true else { throw Issue("文件不可用") }
            if u == file { report.modified[id] = v.contentModificationDate }
            return "\(v.contentModificationDate?.timeIntervalSince1970 ?? 0):\(v.fileSize ?? 0)"
          }

          signature =
            try "title-v1|" + path + "|" + hash + "|" + stamp(file) + "|" + stamp(draft.url)
          if existing[id] == signature {
            existing[id] = nil
            report.indexed += 1
            if m["status"] == "partial" { report.partial += 1 }
            continue
          }
          guard digest(try Data(contentsOf: file, options: .mappedIfSafe)) == hash else {
            throw Issue("原件已变化，请重新整理")
          }
          chunks = try extract(draft, hash)
        } catch {
          report.issues.append(path + " · " + error.localizedDescription)
          continue
        }
        if existing.removeValue(forKey: id) != nil {
          try db.run("DELETE FROM blocks WHERE doc=?", [id])
        }
        let rev = Revision.identify(path, chunks.prefix(30).map { $0.1 }.joined(separator: "\n"))
        let partial = m["status"] == "partial"
        try db.run(
          "INSERT OR REPLACE INTO docs VALUES(?,?,?,?,?,?,?,?,?,?)",
          [
            id, scope.id, path, hash, signature, partial ? "1" : "0", rev.group, rev.revision,
            rev.evidence, rev.trusted ? "1" : "0",
          ])
        for (loc, body) in chunks + [("文件路径", path)] {
          try db.run("INSERT INTO blocks(doc,loc,body) VALUES(?,?,?)", [id, loc, body])
        }
        report.indexed += 1
        if partial { report.partial += 1 }
      }
    }
    if !existing.isEmpty {
      try db.run("CREATE TEMP TABLE removed(id TEXT PRIMARY KEY)")
      for id in existing.keys { try db.run("INSERT INTO removed VALUES(?)", [id]) }
      try db.run("DELETE FROM blocks WHERE doc IN (SELECT id FROM removed)")
      try db.run("DELETE FROM docs WHERE id IN (SELECT id FROM removed)")
    }
    try db.run("COMMIT")
    if force {
      if FileManager.default.fileExists(atPath: database.path) {
        _ = try FileManager.default.replaceItemAt(database, withItemAt: temp)
      } else {
        try FileManager.default.moveItem(at: temp, to: database)
      }
    }
    return report
  }
  public func search(
    _ query: String, all: Bool = false, scope: String? = nil, format: String? = nil,
    topics: [[String]]? = nil
  ) throws -> SearchResults {
    let db = try open()
    let manual = try saved()
    let terms = Set(
      query.split(whereSeparator: { $0.isWhitespace }).map { String($0).lowercased() })
    let groups = topics?.map { Set($0.map { $0.lowercased() }) } ?? terms.map { Set([$0]) }
    var hits = [String: Set<String>]()
    var snippets = [String: (String, String)]()
    for term in Set(groups.flatMap { $0 }).sorted() {
      let long = term.unicodeScalars.count >= 3
      let filter = long ? "body MATCH ?" : "instr(lower(body),?)>0"
      let literal = long ? "\"" + term.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : term
      let matches = try db.run(
        "SELECT doc,loc,substr(body,max(1,instr(lower(body),?)-35),120),min(rowid) FROM blocks WHERE "
          + filter + " GROUP BY doc", [term, literal])
      for r in matches {
        hits[r[0], default: []].insert(term)
        if snippets[r[0]] == nil || snippets[r[0]]?.0 == "文件路径" { snippets[r[0]] = (r[1], r[2]) }
      }
    }
    var result = [SearchFile]()
    for r in try db.run(
      "SELECT id,scope,path,hash,partial,family,revision,evidence,trusted FROM docs ORDER BY path COLLATE NOCASE,id"
    ) {
      if let scope, r[1] != scope { continue }
      if let format, (r[2] as NSString).pathExtension.lowercased() != format { continue }
      if !groups.isEmpty {
        let found = hits[r[0]] ?? []
        if all ? groups.contains(where: { $0.isDisjoint(with: found) }) : found.isEmpty { continue }
      }
      let v =
        manual[r[3]] ?? Revision(group: r[5], revision: r[6], evidence: r[7], trusted: r[8] == "1")
      let snippet = snippets[r[0]]
      result.append(
        SearchFile(
          id: r[0], scope: r[1], path: r[2], hash: r[3], snippet: snippet?.1 ?? "",
          location: snippet?.0 ?? "", partial: r[4] == "1", key: r[3], version: v))
    }
    return SearchResults(result)
  }
}

extension SearchIndex {
  public func topicSample(_ file: SearchFile) throws -> String {
    let db = try open()
    guard try !db.run("SELECT 1 FROM docs WHERE id=? AND hash=?", [file.id, file.hash]).isEmpty
    else { throw Issue("资料有变动，请刷新首页后重试。") }
    let rows = try db.run(
      """
      SELECT substr(body,1,1200) FROM blocks
      WHERE doc=? AND loc NOT IN ('文件路径','图片名')
      AND EXISTS(SELECT 1 FROM docs WHERE id=? AND hash=?)
      ORDER BY rowid LIMIT 80
      """, [file.id, file.id, file.hash])
    return String(rows.compactMap { $0.first }.joined(separator: "\n").prefix(1200))
  }
}

extension SearchIndex {
  public func evidence(_ plan: QueryPlan, sources: [SearchScope], question: String = "") throws
    -> [Evidence]
  {
    guard !plan.topics.isEmpty else { return [] }
    let entity = EntityRole(question)
    let products = entity == .product
    var scopePlan = plan
    if let entity {
      let labels = Set(
        entity.cues + [
          entity.rawValue, "公司", "部门", "项目", "项目名称", "企业", "团队", "机构", "名称", "名字", "文档", "资料", "哪些",
          "什么", "负责人", "应用", "产品",
        ])
      let anchors = plan.topics.compactMap { $0.first }.filter {
        question.contains($0) && !labels.contains($0)
      }
      if !anchors.isEmpty {
        scopePlan.topics = anchors.map { [$0] }
        scopePlan.match = "any"
      }
      if question.contains("隐私") {
        scopePlan.topics = [["隐私", "个人信息保护"]]
      }
    }
    let matches = try search(plan: scopePlan, scope: nil, sources: sources).files
    let allowed = Set(sources.map(\.id))
    let candidates = Dictionary(
      uniqueKeysWithValues: matches.filter { allowed.contains($0.scope) }.map { ($0.id, $0) })
    guard !candidates.isEmpty else { return [] }
    let db = try open()
    var ranked = [Int: [String]]()
    if entity != nil {
      try db.run("CREATE TEMP TABLE question_docs(id TEXT PRIMARY KEY)")
      for id in candidates.keys { try db.run("INSERT INTO question_docs VALUES(?)", [id]) }
    }
    let restriction = entity != nil ? " AND doc IN (SELECT id FROM question_docs)" : ""
    var terms = Set(plan.topics.flatMap { $0 })
    if let entity { terms.formUnion(entity.cues) }
    for term in terms.sorted() {
      try Task.checkCancellation()
      let word = term.lowercased()
      let long = word.unicodeScalars.count >= 3
      let condition = long ? "body MATCH ?" : "instr(lower(body),?)>0"
      let literal = long ? "\"" + word.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : word
      let sql =
        "SELECT rowid,doc,loc,substr(body,max(1,instr(lower(body),?)-220),700) FROM blocks WHERE loc NOT IN ('文件路径','图片名') AND "
        + condition + restriction + " ORDER BY rowid LIMIT 300"
      for row in try db.run(sql, [word, literal]) {
        guard candidates[row[1]] != nil, let id = Int(row[0]) else { continue }
        ranked[id] = row
      }
    }
    var rows = [(Int, Int, Evidence)]()
    let identity = ["产品", "名称", "名字", "标题", "文件名", "应用名", "软件名", "品牌", "哪款", "叫什么", "哪个项目", "哪个平台"]
      .contains { question.contains($0) }
    let words = plan.topics.flatMap { $0 }
    func score(_ value: String) -> Int {
      words.filter { value.localizedCaseInsensitiveContains($0) }.count
    }
    if identity {
      let bodyIDs = Set(ranked.values.map { $0[1] })
      let eligible = matches.filter {
        allowed.contains($0.scope)
          && (bodyIDs.contains($0.id) || score(($0.path as NSString).lastPathComponent) > 0)
      }
      let prioritized = eligible.sorted {
        score(($0.path as NSString).lastPathComponent)
          > score(($1.path as NSString).lastPathComponent)
      }
      for (i, file) in prioritized.prefix(12).enumerated() {
        let name = (file.path as NSString).lastPathComponent
        let n = score(name)
        rows.append(((n > 0 ? 16 : 5) + n, i, Evidence(file: file, location: "文件名", body: name)))
        let context = try db.run(
          "SELECT loc,substr(body,1,700) FROM blocks WHERE doc=? AND loc NOT IN ('文件路径','图片名') ORDER BY loc='文档标题' DESC,rowid LIMIT 2",
          [file.id])
        for row in context.prefix(context.first?.first == "文档标题" ? 2 : 1) {
          rows.append(
            (
              (row[0] == "文档标题" ? 14 : 4) + n, i,
              Evidence(file: file, location: row[0], body: row[1])
            ))
        }
      }
    }
    for (id, row) in ranked {
      guard let file = candidates[row[1]] else { continue }
      let count = plan.topics.filter { terms in
        terms.contains { row[3].localizedCaseInsensitiveContains($0) }
      }.count
      let roleHit =
        entity?.cues.contains(where: { row[3].localizedCaseInsensitiveContains($0) }) == true
      guard count > 0 || roleHit else { continue }
      let heading =
        row[2] == "文档标题" || row[3].hasPrefix("#") || row[2] == "paragraph:1" || row[2] == "page:1"
        || row[2] == "slide:1"
      rows.append(
        (
          count + (identity && heading ? 12 : 0) + (roleHit && !products ? 20 : 0), id,
          Evidence(file: file, location: row[2], body: row[3])
        ))
    }
    if products {
      rows = rows.map { score, id, hit in
        let metadata = ["文件名", "文档标题"].contains(hit.location)
        let bonus = ProductQuestion.explicit(hit.body) ? (metadata ? 30 : 60) : 0
        return (score + bonus, id, hit)
      }
    }
    rows.sort { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }
    if rows.count > 1 && !question.isEmpty {
      rows = try SemanticRanking.rerank(
        rows, question: question, similarity: SemanticRanking.scorer(question))
    }
    var chosen = [Evidence]()
    var used = Set<String>()
    var checks = [String: Bool]()
    var perDoc = [String: Int]()
    if products {
      var seen = Set<String>()
      var first = [(Int, Int, Evidence)]()
      var rest = [(Int, Int, Evidence)]()
      for row in rows {
        if seen.insert(row.2.file.hash).inserted { first.append(row) } else { rest.append(row) }
      }
      rows =
        first.filter { $0.0 >= 30 } + rest.filter { $0.0 >= 30 } + first.filter { $0.0 < 30 }
        + rest.filter { $0.0 < 30 }
    }
    for (_, _, hit) in rows {
      try Task.checkCancellation()
      let file = hit.file
      if perDoc[file.hash, default: 0] >= 3 || used.contains(hit.body) { continue }
      if checks[file.id] == nil { checks[file.id] = hit.current(in: sources) }
      guard checks[file.id] == true else { continue }
      used.insert(hit.body)
      perDoc[file.hash, default: 0] += 1
      chosen.append(hit)
      if chosen.count == 8 { break }
    }
    return chosen
  }
}
