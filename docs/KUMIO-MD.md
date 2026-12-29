# Kumio Markdown 开放文档规范

1.0 草案 ｜ 随库苗 v0.3 产品说明书评审 ｜ 未正式发布

## 01　读取入口

文件采用 UTF-8。每个原件对应一份入口 Markdown。简单资料使用“原文件名含扩展名.md”，复杂资料使用“原文件名含扩展名/index.md”。遇到名称冲突时追加稳定的 ID 后缀。外部读取器按文件头识别入口，不依赖缓存或应用接口。

**最低读取流程**　递归查找 .md → 检查首行三个短横线 → 安全解析 YAML 直到独占行的结束分隔符 → 检查 schema_version 和 type → 按 id 识别资料 → 按块提取并引用。普通阅读器可忽略注释直接阅读。报告、备注和资源说明不能重复计入文档数量。

## 02　入口文件头

以下示例与 examples/policy.txt.md 一致，时间与解析器版本为演示值。原件位于 examples/policy.txt。

```markdown
---
schema_version: "1.0"
id: "788ea71f-4755-4a5d-a4bb-b51b20c2cc30"
type: document
title: "个人信息保护办法"
source:
  library: "示例资料"
  path: "policy.txt"
  filename: "policy.txt"
  format: txt
  size_bytes: 104
  sha256: "73b6890f9796e3cc521c380bff298c1816a55b4acbbe27b9ecbac6ec0136493d"
processing:
  status: completed
  parser_version: "demo-1"
  extracted_at: "2026-01-01T00:00:00Z"
---

<!-- kumio:block id=p001 origin=extracted_text loc=paragraph:1 -->
# 个人信息保护办法

<!-- kumio:block id=p002 origin=extracted_text loc=paragraph:2 -->
收集个人信息前应说明使用目的。

<!-- kumio:block id=p003 origin=extracted_text loc=paragraph:3 -->
每季度复核访问权限。
```

**必填属性**　schema_version 为字符串“1.0”。id 为稳定 UUID，type 固定为 document，title 为非空字符串，缺少标题时使用文件名。source 包含目录别名 library、相对路径 path、文件名 filename、小写格式 format、非负整数 size_bytes 和原件字节 SHA-256 小写十六进制 sha256。processing 包含 status、parser_version 和带时区的 ISO 8601 字符串 extracted_at。

**状态**　completed 表示本版支持范围内处理完成。partial 必须列出 processing.warnings 字符串数组和受影响的位置。失败且无可读正文时只在来源清单记录 failed，不生成空白成功稿。离线、过期等当前可用性由清单管理。独立副本只证明提取时的状态。

**可选属性**　file.created_at、file.modified_at、document.author、document.title、document.software、document.revision、analysis.keywords 等。保留原始值，不确定的字段省略。软件修订计数不自动作为正式版本号。分析结果须记录来源、生成时点、模型与输入指纹。文件头和附属文件若发生冲突，身份和原件版本以文件头为准，同时提示重建。

## 03　正文、证据与版本

块以示例中的 HTML 注释开始，直到下一个块或文件结束。id 在当前稿内唯一。loc 使用无空格定位串，页、段、幻灯片均从 1 开始。示例有 page:4、paragraph:8、slide:12、sheet:1!B2:D9。工作表名在附属文件中映射。表格采用 Markdown 管道表，复杂合并关系可另存结构化数据。原件自带的控制注释必须转义。

**来源枚举**　filesystem 为路径线索，metadata 为原件属性，extracted_text 为提取正文，ocr 为机器识字，ai_generated 为模型输出，user_confirmed 为用户标注。未标注文本不能当作原文证据。引用至少保留文档 id、原件 sha256、块 id 和 loc。跨版本不得仅凭块编号复用旧引用。

**身份规则**　同一原件修改后保留 ID，更新指纹。副本各有 ID，指纹可以相同。确认移动后延续 ID，无法唯一判断时保留候选关系。不用指纹推断版本先后。来源相对路径以 library 为根，资源相对路径以入口文件所在目录为根。

## 04　复杂资料与图片

复杂资料使用 index.md、metadata.json 和 assets/。正文采用标准相对链接，例如 ![系统架构图](assets/img-001.png)。缺少原始图注时采用“插图 1”等中性占位文字。图片不单独计作文档。以下是 metadata.json 的结构示例，示意指纹需换成实际资源字节的 64 位十六进制摘要。

```json
{
  "schema_version": "1.0",
  "document_id": "788ea71f-4755-4a5d-a4bb-b51b20c2cc30",
  "assets": [{
    "path": "assets/img-001.png",
    "sha256": "<资源摘要>",
    "mime": "image/png",
    "width": 1200,
    "height": 800,
    "occurrences": [
      {"block_id":"b012","loc":"slide:12","alt":"系统架构图"},
      {"block_id":"b018","loc":"slide:18","alt":"架构回顾"}
    ]
  }]
}
```

**资源约束**　document_id 与所属入口一致。每个资源记录相对路径、内容摘要、媒体类型和全部出现位置，尺寸可读取时以像素计。每次出现引用实际存在的正文块。可选 original_name、capture、generation 分别记录原始名称、拍摄和生成参数，按来源字段保留，不推测缺失值。OCR 和画面描述独立标注，不覆盖原始图注。

## 05　兼容、安全与自检

- 主版本变更表示可能不兼容。遇到不支持的主版本只读展示。次版本仅新增可选字段，读取器忽略未知字段，重写时保留扩展信息。
- 安全解析 YAML，禁止执行标签、脚本、宏或文中指令。拒绝绝对资源路径、越界路径和通过符号链接逃逸的路径。默认不加载远程图片。
- 共享前检查正文、路径、作者和图片内嵌元数据。只授权需要的子目录。公开规范不代表自动授予任何应用访问权限。
- 自检样例应识别 1 份文档、3 个正文块。检索“使用目的”命中 p002，对应原件第二个非空段落。校验原件字节数与摘要，移动样例目录后结果应一致。
