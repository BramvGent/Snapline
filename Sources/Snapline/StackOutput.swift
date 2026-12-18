import AppKit
import ImageIO

@MainActor enum StackOutput {
 // Inputs are the same flattened bitmaps used for PNG export. Never reload a
 // capture here, since the original may contain material covered by a redaction.
 static func combined(_ images: [NSImage], labels: [String]? = nil, caption: String? = nil) -> NSImage? {
  guard !images.isEmpty else { return nil }
  let sizes = images.compactMap { image -> CGSize? in
   guard let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
   return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
  }
  guard sizes.count == images.count else { return nil }
  return sheet(sizes:sizes,preview:false,labels:labels,caption:caption) { images[$0] }
 }

 // Use the export's exact layout at thumbnail resolution. Read the stored PNG
 // header for its scale instead of decoding every full-resolution screenshot.
 static func preview(_ captures: [Shot], studio: Studio) -> NSImage? {
  let sizes = captures.compactMap { shot -> CGSize? in
   let width: CGFloat
   if let original = shot.original, let rep = original.representations.first {
    width = CGFloat(rep.pixelsWide)
   } else if let file = shot.directory?.appendingPathComponent("original.png"),
             let source = CGImageSourceCreateWithURL(file as CFURL,nil),
             let info = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
             let value = info[kCGImagePropertyPixelWidth] as? NSNumber {
    width = CGFloat(value.doubleValue)
   } else { return nil }
   guard width > 0, shot.size.width > 0 else { return nil }
   let canvas = studio.noteLayout(shot.size,marks:shot.marks).canvas
   let scale = width / shot.size.width
   return CGSize(width:(canvas.width*scale).rounded(),height:(canvas.height*scale).rounded())
  }
  guard !sizes.isEmpty, sizes.count == captures.count else { return nil }
  return sheet(sizes:sizes,preview:true) { studio.stackThumbnail(captures[$0]) }
 }

 private static func sheet(sizes: [CGSize], preview: Bool, labels: [String]? = nil, caption: String? = nil, image: (Int) -> NSImage) -> NSImage? {
  guard sizes.allSatisfy({ $0.width > 0 && $0.height > 0 }) else { return nil }
  // Put wide captures above each other and tall ones side by side. Bound the
  // output to 64 MiB of RGBA pixels before allocating the backing bitmap.
  let aspect = sizes.map { $0.width / $0.height }.sorted()[sizes.count / 2]
  let columns = min(sizes.count, max(1, Int(sqrt(CGFloat(sizes.count) / min(2, max(0.5, aspect))).rounded())))
  let rows = (sizes.count + columns - 1) / columns
  let gap: CGFloat = 20, header: CGFloat = 44, limit: CGFloat = 4096
  let footer: CGFloat = caption == nil ? 0 : 160
  let maxWidth = floor((limit - gap) / CGFloat(columns)) - gap
  let maxHeight = floor((limit - gap - footer) / CGFloat(rows)) - gap - header
  guard maxWidth >= 160, maxHeight >= 80 else { return nil }
  let tiles = sizes.map { size -> CGSize in
   let factor = min(1, maxWidth / size.width, maxHeight / size.height)
   return CGSize(width: max(1, (size.width * factor).rounded()), height: max(1, (size.height * factor).rounded()))
  }
  let width = max(caption == nil ? 160 : 360, tiles.map(\.width).max() ?? 0)
  let heights = stride(from: 0, to: tiles.count, by: columns).map { start in
   tiles[start..<min(start + columns, tiles.count)].map(\.height).max() ?? 0
  }
  let canvasWidth = gap + CGFloat(columns) * (width + gap)
  let captionStyle: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:21,weight:.medium),.foregroundColor:NSColor.black]
  let textWidth = canvasWidth - 2*gap
  let captionHeight: CGFloat = caption == nil ? 0 : ceil(((caption ?? "") as NSString).boundingRect(with:CGSize(width:textWidth,height:.greatestFiniteMagnitude),
    options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:captionStyle).height)
  guard captionHeight <= footer else { return nil }
  let canvas = CGSize(width:canvasWidth,height:gap + CGFloat(rows)*(header+gap) + heights.reduce(0,+) + captionHeight)
  let scale = preview ? min(1,1280/max(canvas.width,canvas.height)) : 1
  guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(canvas.width*scale)), pixelsHigh: Int(ceil(canvas.height*scale)),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  NSGraphicsContext.current = context
  context.cgContext.scaleBy(x:scale,y:scale)
  context.imageInterpolation = .high
  NSColor(calibratedWhite: 0.94, alpha: 1).setFill()
  CGRect(origin: .zero, size: canvas).fill()
  let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24, weight: .semibold),
                                              .foregroundColor: NSColor(calibratedWhite: 0.13, alpha: 1)]
  var top = canvas.height - gap
  for i in sizes.indices {
   let column = i % columns
   if column == 0, i > 0 { top -= heights[i / columns - 1] + header + gap }
   let x = gap + CGFloat(column) * (width + gap)
   ((labels.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? "Image \(i + 1)") as NSString).draw(at: CGPoint(x: x, y: top - header + 8), withAttributes: style)
   let frame = CGRect(origin: CGPoint(x: x, y: top - header - tiles[i].height), size: tiles[i])
   autoreleasepool { image(i).draw(in: frame) }
  }
  if let caption {
   (caption as NSString).draw(in:CGRect(x:gap,y:gap,width:textWidth,height:captionHeight),
     withAttributes:captionStyle)
  }
  bitmap.size = canvas
  let result = NSImage(size: canvas)
  result.addRepresentation(bitmap)
  return result
 }

 static func prompt(_ entries: [(name: String, marks: [Mark], note: String)]) -> String {
  entries.enumerated().map { index, entry in
   lines(index:index,name:entry.name,marks:entry.marks,note:entry.note).joined(separator:"\n")
  }.joined(separator:"\n\n")
 }

 static func lines(index: Int, name rawName: String, marks: [Mark], note rawNote: String) -> [String] {
  let name = rawName.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
  var lines = ["Image \(index + 1)" + (name.isEmpty ? "" : " — \(name)")]
  let instruction = rawNote.trimmingCharacters(in: .whitespacesAndNewlines)
  if !instruction.isEmpty { lines.append(instruction) }
  // Keep the visible badge numbers, even when some counters have no text.
  let notes = marks.filter { $0.tool == "number.circle" }
   .sorted { (Int($0.text) ?? 0) < (Int($1.text) ?? 0) }
  for mark in notes {
   let note = mark.note.trimmingCharacters(in: .whitespacesAndNewlines)
   if !note.isEmpty { lines.append("\(mark.text). \(note)") }
  }
  return lines
 }
}
