import AppKit

// Conservative evidence for a translation on an otherwise aligned capture.
// Compare the whole selected patch. Repeated matches are ambiguous.
enum MoveReview {
 static func measure(_ before: CGImage, _ after: CGImage, size: CGSize, source: CGRect, edit: Proposal) -> String? {
  let w = before.width, h = before.height
  guard edit.kind == .move, edit.valid(source,in:size), w == after.width, h == after.height,
        w*h <= 16_000_000, size.width > 0, size.height > 0 else { return nil }
  let sx = CGFloat(w)/size.width, sy = CGFloat(h)/size.height
  let box = source.applying(CGAffineTransform(scaleX:sx,y:sy)).integral
  let x = Int(box.minX), y = Int(box.minY), width = Int(box.width), height = Int(box.height)
  guard width >= 4, height >= 4, width*height <= 500_000, x >= 0, y >= 0, x+width <= w, y+height <= h else { return nil }
  func pixels(_ image: CGImage) -> CGContext? {
   guard let context = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
   context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
   return context
  }
  guard let a = pixels(before), let b = pixels(after) else { return nil }
  defer { withExtendedLifetime((a,b)) {} }
  guard let original = a.data?.assumingMemoryBound(to:UInt32.self),
        let revision = b.data?.assumingMemoryBound(to:UInt32.self) else { return nil }
  let start = y*w+x
  var contrast = 0
  for row in 0..<height {
   for col in 0..<width where original[start+row*w+col] != original[start] { contrast = row*w+col; break }
   if contrast != 0 { break }
  }
  guard contrast != 0 else { return nil }
  var found: (Int,Int)?
  var budget = 32_000_000
  for j in 0...(h-height) {
   if Task.isCancelled { return nil }
   for i in 0...(w-width) {
    let candidate = j*w+i
    guard revision[candidate] == original[start], revision[candidate+contrast] == original[start+contrast] else { continue }
    var equal = true
    for row in 0..<height {
     budget -= width
     if budget < 0 { return nil }
     if memcmp(original+start+row*w,revision+candidate+row*w,width*4) != 0 { equal = false; break }
    }
    if equal {
     guard found == nil else { return nil }
     found = (i,j)
    }
   }
  }
  guard let (i,j) = found else { return nil }
  let dx = Int((CGFloat(i-x)/sx).rounded()), dy = Int((CGFloat(j-y)/sy).rounded())
  let observed = dx == 0 && dy == 0 ? "Unchanged." : "Moved \(Proposal.direction(dx,dy))."
  if dx == edit.x && dy == edit.y { return observed + " Matches request." }
  return observed + " Remaining move: " + Proposal.direction(edit.x-dx,edit.y-dy) + "."
 }
}

extension Studio {
 func movementEvidence(_ before: Shot, _ after: Shot) async -> [UUID:String] {
  let moves = before.marks.filter { $0.proposal?.kind == .move }
  guard !moves.isEmpty, !isPrivate, privateDraft == nil, before.size == after.size else { return [:] }
  func sanitized(_ shot: Shot) -> CGImage? {
   guard let image = shot.detachedImage else { return nil }
   let privacy = shot.marks.filter { ["drop.halffull","aqi.medium","squareshape.split.3x3","rectangle.fill"].contains($0.tool) }
   return (render(image,marks:privacy).representations.first as? NSBitmapImageRep)?.cgImage
  }
  guard let a = sanitized(before), let b = sanitized(after) else { return [:] }
  var result: [UUID:String] = [:]
  let size = before.size
  for mark in moves {
   guard !Task.isCancelled, let edit = mark.proposal else { break }
   let source = MarkGeometry(mark:mark,image:size).area
   let task = Task.detached(priority:.utility) { MoveReview.measure(a,b,size:size,source:source,edit:edit) }
   result[mark.id] = await withTaskCancellationHandler(operation:{ await task.value },onCancel:{ task.cancel() })
  }
  return result
 }
}
