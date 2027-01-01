// Finds people and objects in a picture with macOS's own Vision, so nothing is downloaded. picture_check.py builds and runs it.
//   mac_finder people IMAGE MASKDIR     prints JSON; saves one outline picture per person in MASKDIR
//   mac_finder object IMAGE MASKDIR     the same for whatever stands out in the picture
//   mac_finder hands IMAGE...           each hand's side and joints, one line per picture
//   mac_finder writing IMAGE            any words it can read
//   mac_finder mouths CLIP              every face's lips and eyes, one line per frame
import AppKit
import AVFoundation
import CoreImage
import Vision

let args = CommandLine.arguments
if args.count > 2, args[1] == "hands" {
  for path in args.dropFirst(2) {
    guard let c = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { exit(2) }
    let r = VNDetectHumanHandPoseRequest()
    r.maximumHandCount = 8
    try VNImageRequestHandler(cgImage: c).perform([r])
    let out: [[String: Any]] = (r.results ?? []).map { h in
      let p = (try? h.recognizedPoints(.all)) ?? [:]
      return ["side": h.chirality == .left ? "left" : h.chirality == .right ? "right" : "?",
              "pts": Dictionary(uniqueKeysWithValues: p.map { ($0.key.rawValue.rawValue, [Double($0.value.x) * Double(c.width), (1 - Double($0.value.y)) * Double(c.height)]) })]
    }
    print(String(data: try JSONSerialization.data(withJSONObject: out), encoding: .utf8)!)
  }
  exit(0)
}
if args.count == 3, args[1] == "mouths" {
  Task {
    do {
      let clip = AVURLAsset(url: URL(fileURLWithPath: args[2]))
      guard let track = try await clip.loadTracks(withMediaType: .video).first else { exit(2) }
      let reader = try AVAssetReader(asset: clip)
      let frames = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
      reader.add(frames)
      reader.startReading()
      while let s = frames.copyNextSampleBuffer() {
        guard let px = CMSampleBufferGetImageBuffer(s) else { continue }
        let size = CGSize(width: CVPixelBufferGetWidth(px), height: CVPixelBufferGetHeight(px))
        let r = VNDetectFaceLandmarksRequest()
        try VNImageRequestHandler(cvPixelBuffer: px).perform([r])
        func dots(_ g: VNFaceLandmarkRegion2D?) -> [[Double]] {
          (g?.pointsInImage(imageSize: size) ?? []).map { [Double($0.x), Double(size.height - $0.y)] }
        }
        let faces: [[String: Any]] = (r.results ?? []).map { f in
          ["lips": dots(f.landmarks?.innerLips), "left": dots(f.landmarks?.leftEye), "right": dots(f.landmarks?.rightEye),
           "yaw": f.yaw?.doubleValue ?? 0]
        }
        let row: [String: Any] = ["t": CMSampleBufferGetPresentationTimeStamp(s).seconds, "faces": faces]
        print(String(data: try JSONSerialization.data(withJSONObject: row), encoding: .utf8)!)
      }
      exit(reader.status == .completed ? 0 : 3)
    } catch {
      FileHandle.standardError.write("Vision failed: \(error)\n".data(using: .utf8)!)
      exit(3)
    }
  }
  dispatchMain()
}
if args.count == 3, args[1] == "writing" {
  guard let c = NSImage(contentsOfFile: args[2])?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { exit(2) }
  let r = VNRecognizeTextRequest()
  r.recognitionLevel = .accurate
  try VNImageRequestHandler(cgImage: c).perform([r])
  let out: [[String: Any]] = (r.results ?? []).compactMap { t in
    guard let w = t.topCandidates(1).first else { return nil }
    return ["text": w.string, "sure": Double(w.confidence), "at": [t.boundingBox.midX, 1 - t.boundingBox.midY]]
  }
  print(String(data: try JSONSerialization.data(withJSONObject: out), encoding: .utf8)!)
  exit(0)
}
guard args.count == 4, let img = NSImage(contentsOfFile: args[2]),
      let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
  FileHandle.standardError.write("can't read the picture\n".data(using: .utf8)!)
  exit(2)
}
let W = Double(cg.width), H = Double(cg.height)
let handler = VNImageRequestHandler(cgImage: cg)

func save(_ r: VNInstanceMaskObservation?) -> [String] {
  var out: [String] = []
  for i in r?.allInstances ?? IndexSet() {
    guard let r = r, let buf = try? r.generateScaledMaskForImage(forInstances: IndexSet(integer: i), from: handler) else { continue }
    let to = URL(fileURLWithPath: args[3]).appendingPathComponent("mask\(i).png")
    try? CIContext().writePNGRepresentation(of: CIImage(cvPixelBuffer: buf), to: to, format: .L8, colorSpace: CGColorSpace(name: CGColorSpace.linearGray)!)
    out.append(to.path)
  }
  return out
}
func say(_ d: [String: Any]) throws {
  print(String(data: try JSONSerialization.data(withJSONObject: d), encoding: .utf8)!)
}
if args[1] == "object" {
  let r = VNGenerateForegroundInstanceMaskRequest()
  try handler.perform([r])
  try say(["masks": save(r.results?.first)])
  exit(0)
}
let face = VNDetectFaceLandmarksRequest(), body = VNDetectHumanBodyPoseRequest(), hand = VNDetectHumanHandPoseRequest()
let mask = VNGeneratePersonInstanceMaskRequest()
hand.maximumHandCount = 8
do { try handler.perform([face, body, hand]) } catch {
  FileHandle.standardError.write("Vision failed: \(error)\n".data(using: .utf8)!)
  exit(3)
}
try? handler.perform([mask])

func dots(_ all: [String: VNRecognizedPoint]) -> [String: [Double]] {
  all.filter { $0.value.confidence > 0.3 }.mapValues { [Double($0.x) * W, (1 - Double($0.y)) * H] }
}

var faces: [[String: Any]] = []
for f in face.results ?? [] {
  let b = f.boundingBox
  var d: [String: Any] = ["box": [b.minX * W, (1 - b.maxY) * H, b.width * W, b.height * H], "yaw": f.yaw?.doubleValue ?? 0]
  if let c = f.landmarks?.faceContour {
    let p = c.pointsInImage(imageSize: CGSize(width: W, height: H)).map { [Double($0.x), H - Double($0.y)] }
    if let low = p.max(by: { $0[1] < $1[1] }) { d["chin"] = low }
  }
  faces.append(d)
}
var bodies: [[String: [Double]]] = []
for b in body.results ?? [] {
  let p = (try? b.recognizedPoints(.all)) ?? [:]
  bodies.append(dots(Dictionary(uniqueKeysWithValues: p.map { ($0.key.rawValue.rawValue, $0.value) })))
}
var hands: [[String: [Double]]] = []
for h in hand.results ?? [] {
  let p = (try? h.recognizedPoints(.all)) ?? [:]
  hands.append(dots(Dictionary(uniqueKeysWithValues: p.map { ($0.key.rawValue.rawValue, $0.value) })))
}
try say(["size": [W, H], "faces": faces, "bodies": bodies, "hands": hands, "masks": save(mask.results?.first)])
