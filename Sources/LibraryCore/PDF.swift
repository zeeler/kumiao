import ImageIO
import PDFKit

func readPDF(_ bytes: Data) throws -> Document {
  guard let pdf = PDFDocument(data: bytes), !pdf.isLocked else { throw Issue("PDF 已加密或损坏") }
  var d = Document()
  for (attr, key) in [
    (PDFDocumentAttribute.titleAttribute, "title"), (.authorAttribute, "author"),
    (.creatorAttribute, "software"), (.subjectAttribute, "subject"),
  ] {
    if let value = pdf.documentAttributes?[attr] as? String { d.properties[key] = value }
  }
  for i in 0..<pdf.pageCount {
    try Task.checkCancellation()
    let loc = "page:\(i+1)"
    guard let page = pdf.page(at: i) else {
      d.warnings.append(loc + " 无法读取")
      continue
    }
    let s = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty { d.warnings.append(loc + " 无文本层，需检查或 OCR") } else { d.add(s, loc) }
    guard let ref = page.pageRef, let ops = CGPDFOperatorTableCreate() else { continue }
    let stream = CGPDFContentStreamCreateWithPage(ref)
    defer {
      CGPDFContentStreamRelease(stream)
      CGPDFOperatorTableRelease(ops)
    }
    let collector = PDFImages()
    CGPDFOperatorTableSetCallback(ops, "Do") { scanner, ptr in
      guard let ptr else { return }
      let target = Unmanaged<PDFImages>.fromOpaque(ptr).takeUnretainedValue()
      var name: UnsafePointer<CChar>?
      guard CGPDFScannerPopName(scanner, &name), let name,
        let obj = CGPDFContentStreamGetResource(
          CGPDFScannerGetContentStream(scanner), "XObject", name)
      else { return }
      var resource: CGPDFStreamRef?
      guard CGPDFObjectGetValue(obj, .stream, &resource), let resource else { return }
      target.read(resource, name: String(cString: name))
    }
    do {
      let scanner = CGPDFScannerCreate(stream, ops, Unmanaged.passUnretained(collector).toOpaque())
      defer { CGPDFScannerRelease(scanner) }
      if !CGPDFScannerScan(scanner) || collector.partial { d.warnings.append(loc + " 部分图形或位图未提取") }
      for (name, data) in collector.results { d.image(data, name: name, loc: loc) }
    }
  }
  return d
}
private final class PDFImages {
  var results = [(String, Data)]()
  var partial = false
  func read(_ stream: CGPDFStreamRef, name: String) {
    guard let dict = CGPDFStreamGetDictionary(stream) else { return }
    var sub: UnsafePointer<CChar>?
    guard CGPDFDictionaryGetName(dict, "Subtype", &sub), let sub, String(cString: sub) == "Image"
    else {
      partial = true
      return
    }
    var w = 0
    var h = 0
    var bits = 0
    guard CGPDFDictionaryGetInteger(dict, "Width", &w),
      CGPDFDictionaryGetInteger(dict, "Height", &h), w > 0, h > 0, w < 32000, h < 32000,
      w * h <= 40_000_000
    else {
      partial = true
      return
    }
    var format = CGPDFDataFormat.raw
    guard let data = CGPDFStreamCopyData(stream, &format) else {
      partial = true
      return
    }
    if format != .raw {
      results.append((name, data as Data))
      return
    }
    var space: UnsafePointer<CChar>?
    guard CGPDFDictionaryGetName(dict, "ColorSpace", &space), let space,
      CGPDFDictionaryGetInteger(dict, "BitsPerComponent", &bits), bits == 8
    else {
      partial = true
      return
    }
    let cs = String(cString: space)
    let channels = cs == "DeviceRGB" ? 3 : cs == "DeviceGray" ? 1 : 0
    let output = NSMutableData()
    guard channels > 0, CFDataGetLength(data) == w * h * channels,
      let provider = CGDataProvider(data: data),
      let image = CGImage(
        width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8 * channels,
        bytesPerRow: w * channels,
        space: channels == 3 ? CGColorSpaceCreateDeviceRGB() : CGColorSpaceCreateDeviceGray(),
        bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false,
        intent: .defaultIntent),
      let dest = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil)
    else {
      partial = true
      return
    }
    CGImageDestinationAddImage(dest, image, nil)
    if CGImageDestinationFinalize(dest) {
      results.append((name, output as Data))
    } else {
      partial = true
    }
  }
}
