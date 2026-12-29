# 库苗 v0.10.0 首期验收

在 macOS 的 Kumio 目录运行 `./build.sh`。用临时目录生成测试资料，模型接口使用模拟响应。测试代码见 [核心测试](../Tests/LibraryCoreTests) 和 [界面测试](../Tests/BrowserUITests)。

| 阶段 | 验收重点 | 代表用例 |
| --- | --- | --- |
| 1 文件夹授权与范围 | 预览、排除私密子目录、恢复授权、无权限后恢复 | testScopePreviewAndRestore、testPermissionRecovery |
| 2 本地整理与阅读 | 六种格式、表格、三处图片引用共用一个资源、移动后读取、手工稿冲突、失败重试 | testFirstReleaseTwoFoldersSixFormats、testEdits、testPreviewExclusionAndRetry |
| 3 搜索与版本 | 去重、版本纠正、索引重建、临时排除和恢复 | testCopiesAndVersions、testManualAndRebuild、testReviewAndOfflineRecovery |
| 4 自然语言查询 | 追问、报告、请求边界、超时与错误密钥、回答引用 | testNaturalFlow、testRequestBoundary、testRequestTimeout、testFailure、testCitedAnswerFlow |
| 5 增量整理 | 变更检测、暂停恢复、目录暂时不可用后恢复 | testAutomaticChanges、testWatchPauseAndResume、testReviewAndOfflineRecovery |

## 可复现的统计结果

两个目录共 30 份文档。隐私 12 份，安全 10 份，任一主题 18 份，同时涉及 4 份。取前 5 条不改变总数。重建索引后交集仍为 4 份，替换一份原件并增量更新后变为 3 份。

## 人工复核

- 真实外接盘断开再连接，重启应用后检查授权。自动化使用临时目录移走再恢复。
- 在目标 Mac 使用键盘操作授权弹窗和访达，确认大字号下的实际显示。截图测试使用 SwiftUI 宿主窗口。
- 用可丢弃的测试资料验证取消关联后可选的移入废纸篓操作。用第三方 Markdown 阅读器离线打开含图整理稿。
- 按需连接实际模型服务验证自然语言理解，先核对发送范围。模拟接口仅验证请求和响应处理。
