import CoreGraphics
import Vision

/// Run on a worker queue. All results are in top-left source pixels, smallest first.
/// No app metadata or recognized strings are retained.
enum ElementDetection {
 static func candidates(in image: CGImage) -> [CGRect] {
  guard !Task.isCancelled else { return [] }
  let controls = controlBounds(in: image)
  guard !Task.isCancelled else { return [] }
  var labels = [CGRect]()
  let request = VNRecognizeTextRequest()
  request.recognitionLevel = .fast
  request.usesLanguageCorrection = false
  request.minimumTextHeight = Float(8) / Float(max(8, image.height))
  // Recognition can be unavailable. Visible edges are still useful on their own.
  if image.width >= 32, image.height >= 32,
     (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil {
   let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
   for observation in request.results ?? [] {
    guard !Task.isCancelled else { return [] }
    guard let text = observation.topCandidates(1).first, text.confidence >= 0.3 else { continue }
    let box = observation.boundingBox
    let rect = CGRect(x: box.minX * bounds.width, y: (1 - box.maxY) * bounds.height,
                      width: box.width * bounds.width, height: box.height * bounds.height)
     .integral.intersection(bounds)
    if rect.width >= 4, rect.height >= 6 { labels.append(rect) }
   }
  }
  // Letter outlines are connected components too. Inside a recognized label,
  // prefer the whole label over the "o" or "D" under the cursor.
  var boxes = labels + controls.filter { box in
   !labels.contains { label in
    box.height <= label.height * 1.25 && box.width <= label.width &&
     label.contains(CGPoint(x: box.midX, y: box.midY))
   }
  }
  boxes.sort { $0.width * $0.height < $1.width * $1.height }
  // Thin outlines sometimes produce an inner and an outer contour.
  var unique = [CGRect]()
  for box in boxes {
   if !unique.contains(where: {
    abs($0.minX - box.minX) <= 2 && abs($0.maxX - box.maxX) <= 2 &&
    abs($0.minY - box.minY) <= 2 && abs($0.maxY - box.maxY) <= 2
   }) {
    unique.append(box)
    if unique.count == 512 { break }
   }
  }
  return unique
 }

 /// Find connected outlines independently, so a button inside a panel yields both.
 /// Bound scratch space even on multi-megapixel displays. The empty one-pixel
 /// border lets the flood fill visit all eight neighbors without wrapping rows.
 private static func controlBounds(in image: CGImage) -> [CGRect] {
  let scale = min(1, 1800 / CGFloat(max(image.width, image.height)))
  let w = Int((CGFloat(image.width) * scale).rounded())
  let h = Int((CGFloat(image.height) * scale).rounded())
  guard w >= 14, h >= 10,
        let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
        let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
  context.interpolationQuality = .medium
  context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
  defer { withExtendedLifetime(context) {} }
  var edges = [UInt8](repeating: 0, count: w * h)
  for y in 1..<(h - 1) {
   guard !Task.isCancelled else { return [] }
   for i in (y * w + 1)..<(y * w + w - 1) {
    let v = Int(pixels[i])
    if abs(v - Int(pixels[i-1])) >= 12 || abs(v - Int(pixels[i-w])) >= 12 {
     edges[i] = 1
    }
   }
  }
  let offsets = [-w-1, -w, -w+1, -1, 1, w-1, w, w+1]
  let sx = CGFloat(image.width) / CGFloat(w), sy = CGFloat(image.height) / CGFloat(h)
  var result = [CGRect]()
  var component = [Int]()
  for seed in edges.indices where edges[seed] != 0 {
   guard !Task.isCancelled else { return [] }
   var left = seed % w, right = left, top = seed / w, bottom = top
   component.removeAll(keepingCapacity: true)
   component.append(seed)
   edges[seed] = 0
   var cursor = 0
   while cursor < component.count {
    if cursor.isMultiple(of:4096), Task.isCancelled { return [] }
    let i = component[cursor]
    cursor += 1
    let x = i % w, y = i / w
    left = min(left, x)
    right = max(right, x)
    bottom = max(bottom, y)
    for offset in offsets where edges[i + offset] != 0 {
     edges[i + offset] = 0
     component.append(i + offset)
    }
   }

   let width = right - left, height = bottom - top
   guard width >= 14, height >= 10, component.count < 6 * (width + height) else { continue }
   // Ignore glyphs and textured regions. Rounded switches can have short sides.
   var north = 0, south = 0, east = 0, west = 0
   for i in component {
    let x = i % w, y = i / w
    if y <= top + 1 { north += 1 }
    if y >= bottom - 1 { south += 1 }
    if x <= left + 1 { west += 1 }
    if x >= right - 1 { east += 1 }
   }
   guard min(north, south) * 2 >= width, min(east, west) * 4 >= height else { continue }
   result.append(CGRect(x: CGFloat(left) * sx, y: CGFloat(top) * sy,
                        width: CGFloat(width) * sx, height: CGFloat(height) * sy).integral)
  }
  return result
 }

 static func selfTest() -> Bool {
  // Off-center geometry catches both vertical flips and accidental point scaling.
  guard let context = CGContext(data: nil, width: 320, height: 240, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
  else { return false }
  let panel = CGRect(x: 24, y: 16, width: 264, height: 120)
  let button = CGRect(x: 176, y: 48, width: 80, height: 24)
  context.translateBy(x: 0, y: 240)
  context.scaleBy(x: 1, y: -1)
  for background in [CGFloat(0.1), CGFloat(0.9)] {
   context.setFillColor(gray: background, alpha: 1)
   context.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
   guard let blank = context.makeImage(), controlBounds(in: blank).isEmpty else { return false }
   context.setFillColor(gray: background < 0.5 ? 0.18 : 0.82, alpha: 1)
   context.fill(panel)
   context.setFillColor(gray: 0.5, alpha: 1)
   context.fill(button)
   let toggle = CGRect(x: 48, y: 58, width: 44, height: 24)
   context.addPath(CGPath(roundedRect: toggle, cornerWidth: 12, cornerHeight: 12, transform: nil))
   context.fillPath()
   guard let image = context.makeImage() else { return false }
   let boxes = controlBounds(in: image)
   guard boxes.contains(panel), boxes.contains(button), boxes.contains(toggle) else { return false }
  }
  return true
 }
}
