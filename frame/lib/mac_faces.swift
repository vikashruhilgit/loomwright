// The Mac's own face finder, so nothing is downloaded. Prints one line per picture: each face's box and a description of it in numbers.
import AppKit
import Vision
for path in CommandLine.arguments.dropFirst() {
  var rows: [[String: Any]] = []
  if let c = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
    let find = VNDetectFaceRectanglesRequest()
    do { try VNImageRequestHandler(cgImage: c).perform([find]) } catch { exit(3) }
    let W = Double(c.width), H = Double(c.height)
    for f in find.results ?? [] {
      let b = f.boundingBox
      let r = CGRect(x: b.minX * W, y: (1 - b.maxY) * H, width: b.width * W, height: b.height * H)
      guard let face = c.cropping(to: r.insetBy(dx: -0.1 * r.width, dy: -0.1 * r.height)) else { continue }
      let like = VNGenerateImageFeaturePrintRequest()
      do { try VNImageRequestHandler(cgImage: face).perform([like]) } catch { exit(3) }
      guard let o = like.results?.first as? VNFeaturePrintObservation, o.elementType == .float else { continue }
      rows.append(["box": [r.minX, r.minY, r.width, r.height], "like": o.data.base64EncodedString()])
    }
  }
  print(String(data: try! JSONSerialization.data(withJSONObject: rows), encoding: .utf8)!)
}
