# Kumio · 库苗

[简体中文](README.md) · English

Kumio is a native macOS app for finding information in files you already have. Add a folder to search documents, review duplicates and versions, or ask questions with citations. Your originals stay where they are.

![An answer with quotes and clickable sources from sample documents](docs/images/qa.png)

*The screenshot uses sample data. The app interface is in Chinese. The repository is named kumiao, while the Swift package and app bundle use Kumio.*

Preview file counts and exclude private subfolders before adding a source. Retry individual failures and keep manually edited drafts alongside new copies. Search lists path-only matches separately. Excluding or restoring results updates both totals and exported reports.

[Open format specification](docs/KUMIO-MD.md) · [Markdown example](docs/examples/policy.txt.md) · [Acceptance checks](docs/ACCEPTANCE.md)

## System and hardware

| Use case | Recommended setup |
| --- | --- |
| Current release, v0.10.0 | macOS 14 Sonoma or later on Apple silicon (arm64) |
| Organizing files, searching and connecting to an external model service | Apple M1 with 8 GB of unified memory as a starting point |
| Planning for future built-in MLX inference | Consider 16 GB or more of unified memory, or 24 GB or more for larger models or longer contexts |

The minimum deployment target and arm64 architecture were checked on the current build. Intel Macs and minimum RAM configurations have not been tested. Storage needs vary with the size of your library, extracted images and search index.

**Kumio does not bundle a language model today.** You can connect a separately running local model server or a cloud API. Built-in inference using [MLX Swift](https://github.com/ml-explore/mlx-swift) is planned. The memory figures are buying guidance. Actual requirements will depend on model size, quantization and context length. Minimum requirements for that release are still open.

## Build and run

Install Xcode with a Swift 5.10 or newer toolchain and complete its first launch setup. Then run

```bash
git clone https://github.com/zeeler/kumiao.git
cd kumiao
./build.sh
open build/Kumio.app
```

The build script runs tests, compiles a release build, generates the app icon and signs the bundle locally with an ad hoc signature. Run the packaged app to exercise sandboxed folder access. You can also open `Package.swift` in Xcode or run `swift test` separately.

## First steps

1. Press **⌘O** to add a folder. Automatic processing is enabled by default while the app runs. Supported formats include TXT, Markdown, PDF, DOCX, PPTX and XLSX. Scanned PDFs without a text layer may not be searchable.
2. After the first scan, press **⇧⌘F** to return home. Search filenames, paths and document text. Browse by file type, see recent changes and review duplicate groups and versions.
3. For AI features, press **⌘,** to open Settings. Enter a Chat Completions-compatible endpoint that supports JSON output, a model ID and an optional API key. Remote endpoints require HTTPS. For a local server, an example URL is `http://127.0.0.1:8000/v1`. Test the connection and save.
4. Type a question and click **AI 问答** to see an answer with excerpts. Click a citation to locate it in the Markdown copy or **查看原文件** to inspect the original. Use **AI 筛选** to find or count files. Use **AI 自动分类** to group documents by topic, then rename, merge or edit the topics.

## Data and privacy

- Document processing and keyword search work offline. Kumio has read-only access to selected folders. Markdown copies, extracted assets, the SQLite full-text index and topic data live in the app sandbox. Checks repeat about 15 seconds after each pass. Pause them in the sidebar or quit the app to stop monitoring.
- When a source is deleted or renamed, its old path leaves search results. Earlier Markdown copies may remain on disk. Removing folder access leaves originals intact. Kumio preserves manually edited copies and flags conflicts.
- Check the configured endpoint before using AI. Keys are stored in macOS Keychain. AI filtering sends your question and applicable filters. Q&A sends the question and up to eight pieces of evidence, which may include filenames, titles and excerpts. Once you confirm automatic classification, it sends up to the first 1,200 characters of each distinct document’s text. Cloud providers may charge for requests.
- Q&A combines keyword matches, alternative wording and on-device semantic ranking, then checks quotes against sources. Retrieval can miss documents, and a model can misinterpret the text. Check important claims against the original and the applicable version.

## Repository layout

| Path | Purpose |
| --- | --- |
| [Sources/LibraryCore](Sources/LibraryCore) | Parsing, Markdown, SQLite, version detection and model clients |
| [Sources/BrowserUI](Sources/BrowserUI) | SwiftUI views, folder monitoring, search and Q&A |
| [Sources/Kumio](Sources/Kumio) | macOS app entry point |
| [Tests](Tests) · [Tools](Tools) | Automated tests and icon tooling |

## License

[Apache License 2.0](LICENSE)
