import AppKit

@MainActor enum StackOutput {
 // Inputs are the same flattened bitmaps used for PNG export. Never reload a
 // capture here, since the original may contain material covered by a redaction.
 static func combined(_ images: [NSImage]) -> NSImage? {
  guard !images.isEmpty else { return nil }
  let sizes = images.compactMap { image -> CGSize? in
   guard let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
   return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
  }
  guard sizes.count == images.count else { return nil }

  // Put wide captures above each other and tall ones side by side. Bound the
  // output to 64 MiB of RGBA pixels before allocating the backing bitmap.
  let aspect = sizes.map { $0.width / $0.height }.sorted()[sizes.count / 2]
  let columns = min(images.count, max(1, Int(sqrt(CGFloat(images.count) / min(2, max(0.5, aspect))).rounded())))
  let rows = (images.count + columns - 1) / columns
  let gap: CGFloat = 20, header: CGFloat = 44, limit: CGFloat = 4096
  let maxWidth = floor((limit - gap) / CGFloat(columns)) - gap
  let maxHeight = floor((limit - gap) / CGFloat(rows)) - gap - header
  guard maxWidth >= 160, maxHeight >= 80 else { return nil }
  let tiles = sizes.map { size -> CGSize in
   let factor = min(1, maxWidth / size.width, maxHeight / size.height)
   return CGSize(width: max(1, (size.width * factor).rounded()), height: max(1, (size.height * factor).rounded()))
  }
  let width = max(160, tiles.map(\.width).max() ?? 0)
  let heights = stride(from: 0, to: tiles.count, by: columns).map { start in
   tiles[start..<min(start + columns, tiles.count)].map(\.height).max() ?? 0
  }
  let canvas = CGSize(width: gap + CGFloat(columns) * (width + gap),
                      height: gap + CGFloat(rows) * (header + gap) + heights.reduce(0, +))
  guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width), pixelsHigh: Int(canvas.height),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  NSGraphicsContext.current = context
  context.imageInterpolation = .high
  NSColor(calibratedWhite: 0.94, alpha: 1).setFill()
  CGRect(origin: .zero, size: canvas).fill()
  let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24, weight: .semibold),
                                              .foregroundColor: NSColor(calibratedWhite: 0.13, alpha: 1)]
  var top = canvas.height - gap
  for i in images.indices {
   let column = i % columns
   if column == 0, i > 0 { top -= heights[i / columns - 1] + header + gap }
   let x = gap + CGFloat(column) * (width + gap)
   ("Image \(i + 1)" as NSString).draw(at: CGPoint(x: x, y: top - header + 8), withAttributes: style)
   let frame = CGRect(origin: CGPoint(x: x, y: top - header - tiles[i].height), size: tiles[i])
   images[i].draw(in: frame)
  }
  let result = NSImage(size: canvas)
  result.addRepresentation(bitmap)
  return result
 }

 static func prompt(_ entries: [(name: String, marks: [Mark], note: String)]) -> String {
  entries.enumerated().map { index, entry in
   let name = entry.name.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
   var lines = ["Image \(index + 1)" + (name.isEmpty ? "" : " — \(name)")]
   let instruction = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
   if !instruction.isEmpty { lines.append(instruction) }
   // Keep the visible badge numbers, even when some counters have no text.
   let notes = entry.marks.filter { $0.tool == "number.circle" }
    .sorted { (Int($0.text) ?? 0) < (Int($1.text) ?? 0) }
   for mark in notes {
    let note = mark.note.trimmingCharacters(in: .whitespacesAndNewlines)
    if !note.isEmpty { lines.append("\(mark.text). \(note)") }
   }
   return lines.joined(separator: "\n")
  }.joined(separator: "\n\n")
 }
}
