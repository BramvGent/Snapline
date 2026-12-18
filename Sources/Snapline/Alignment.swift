import SwiftUI

// Work in source points. The acquisition distance is measured on screen so
// pinching to zoom in also makes it possible to place marks more precisely.
@MainActor enum MarkAlignment {
 enum Operation {
  case move, endpoint(MarkGeometry.Handle)
 }
 struct Guides: Equatable {
  var vertical: CGFloat?
  var horizontal: CGFloat?
 }
 struct Result {
  let mark: Mark
  let guides: Guides
 }

 private static func box(_ geometry: MarkGeometry) -> CGRect? {
  switch geometry.mark.tool {
  case "rectangle","circle","highlighter","flashlight.on.fill","line.diagonal","arrow.up.right":
   return geometry.area
  case "number.circle":
   return CGRect(origin:geometry.place(geometry.mark.start),size:.zero)
  case "textformat": return geometry.bounds
  // Leave masks, crops, fills and freehand strokes exactly where the user placed them.
  default: return nil
  }
 }

 private struct Axis {
  let length: CGFloat
  let tolerance: CGFloat
  var correction: CGFloat = 0
  var guide: CGFloat?

  mutating func compare(_ source: [CGFloat], with target: [CGFloat], fixed: CGFloat?, extents: ClosedRange<CGFloat>) {
   for a in source {
    for b in target where b >= 0 && b <= length {
     let delta = b-a
     guard abs(delta) <= tolerance, guide == nil || abs(delta) < abs(correction) else { continue }
     // Don't collapse a shape or push an otherwise visible edge out of the image.
     if let fixed, abs(b-fixed) < 0.5 { continue }
     guard extents.lowerBound + delta >= min(0,extents.lowerBound) - 0.001,
           extents.upperBound + delta <= max(length,extents.upperBound) + 0.001 else { continue }
     correction = delta
     guide = b
    }
   }
  }
 }

 static func snap(_ candidate: Mark, operation: Operation, among marks: [Mark],
                  image: CGSize, scale: CGSize, bypass: Bool) -> Result {
  let unchanged = Result(mark:candidate,guides:Guides())
  guard !bypass, !marks.isEmpty, image.width > 0, image.height > 0, scale.width > 0, scale.height > 0 else { return unchanged }
  let geometry = MarkGeometry(mark:candidate,image:image)
  guard let box = Self.box(geometry) else { return unchanged }
  var x = Axis(length:image.width,tolerance:min(12,4/scale.width))
  var y = Axis(length:image.height,tolerance:min(12,4/scale.height))
  let source: CGRect
  var fixed: CGPoint?
  switch operation {
  case .move: source = box
  case .endpoint(let handle):
   // Corner resize writes the opposite (fixed) corner into start and the
   // dragged corner into end even after dragging through the opposite edge.
   guard handle != .size else { return unchanged }
   source = CGRect(origin:geometry.place(handle == .start ? candidate.start : candidate.end),size:.zero)
   if candidate.tool != "line.diagonal" && candidate.tool != "arrow.up.right" {
    fixed = geometry.place(candidate.start)
   }
  }
  let xs = [source.midX,source.minX,source.maxX]
  let ys = [source.midY,source.minY,source.maxY]
  for other in marks.reversed() where other.id != candidate.id {
   guard let target = Self.box(MarkGeometry(mark:other,image:image)),
         target.maxX >= 0, target.minX <= image.width, target.maxY >= 0, target.minY <= image.height else { continue }
   x.compare(xs,with:[target.midX,target.minX,target.maxX],fixed:fixed?.x,extents:source.minX...source.maxX)
   y.compare(ys,with:[target.midY,target.minY,target.maxY],fixed:fixed?.y,extents:source.minY...source.maxY)
  }
  guard x.guide != nil || y.guide != nil else { return unchanged }
  let adjusted: Mark
  switch operation {
  case .move: adjusted = geometry.moved(by:CGSize(width:x.correction,height:y.correction))
  case .endpoint(let handle):
   var mark = candidate
   var point = handle == .start ? candidate.start : candidate.end
   if let target = x.guide { point.x = target/image.width }
   if let target = y.guide { point.y = target/image.height }
   if handle == .start { mark.start = point } else { mark.end = point }
   adjusted = mark
  }
  return Result(mark:adjusted,guides:Guides(vertical:x.guide,horizontal:y.guide))
 }

 static func selfTest() -> Bool {
  let image = CGSize(width:1000,height:500)
  let target = Mark(tool:"rectangle",start:CGPoint(x:0.2,y:0.2),end:CGPoint(x:0.4,y:0.4))
  let other = Mark(tool:"circle",start:CGPoint(x:0.403,y:0.196),end:CGPoint(x:0.503,y:0.296))
  func resolve(_ mark: Mark, _ op: Operation = .move, scale: CGFloat = 1, bypass: Bool = false) -> Result {
   snap(mark,operation:op,among:[target,mark],image:image,scale:CGSize(width:scale,height:scale),bypass:bypass)
  }
  let move = resolve(other)
  guard move.guides == Guides(vertical:400,horizontal:100),
        abs(move.mark.start.x-0.4) < 1e-8, abs(move.mark.start.y-0.2) < 1e-8,
        abs(move.mark.end.x-0.5) < 1e-8, resolve(other,bypass:true).mark == other,
        resolve(other,scale:3).guides == Guides() else { return false }
  var arrow = Mark(tool:"arrow.up.right",start:.zero,end:CGPoint(x:0.298,y:0.304))
  let endpoint = resolve(arrow,.endpoint(.end))
  guard endpoint.mark.start == .zero, endpoint.mark.end == CGPoint(x:0.3,y:0.3) else { return false }
  arrow.tool = "rectangle"; arrow.start = CGPoint(x:0.3,y:0.3)
  guard resolve(arrow,.endpoint(.end)).guides == Guides() else { return false }
  for tool in ["drop.halffull","rectangle.fill","aqi.medium","squareshape.split.3x3","pencil","plus.magnifyingglass"] {
   var mask = other; mask.tool = tool
   guard resolve(mask).mark == mask, resolve(mask,.endpoint(.end)).guides == Guides() else { return false }
  }
  return true
 }
}

// These lines belong only to the editing overlay, never the bitmap or export.
struct AlignmentGuides: View {
 let guides: MarkAlignment.Guides
 let image: CGSize
 let scale: CGSize
 var body: some View {
  let path = Path { p in
   if let x = guides.vertical {
    p.move(to:CGPoint(x:x*scale.width,y:0))
    p.addLine(to:CGPoint(x:x*scale.width,y:image.height*scale.height))
   }
   if let y = guides.horizontal {
    p.move(to:CGPoint(x:0,y:y*scale.height))
    p.addLine(to:CGPoint(x:image.width*scale.width,y:y*scale.height))
   }
  }
  ZStack {
   path.stroke(.white.opacity(0.65),lineWidth:2)
   path.stroke(Color.accentColor,lineWidth:1)
  }.allowsHitTesting(false).accessibilityHidden(true)
 }
}
