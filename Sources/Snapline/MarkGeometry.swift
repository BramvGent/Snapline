import AppKit

// Image points measured from the top left, independent of the canvas zoom and Retina scale.
@MainActor struct MarkGeometry {
 enum Handle: Hashable {
  case corner(left: Bool, top: Bool)
  case start, end, size
 }

 let mark: Mark
 let image: CGSize

 func place(_ point: CGPoint) -> CGPoint {
  CGPoint(x:point.x*image.width,y:point.y*image.height)
 }
 private func normalized(_ point: CGPoint) -> CGPoint {
  CGPoint(x:point.x/image.width,y:point.y/image.height)
 }
 private func clamped(_ point: CGPoint) -> CGPoint {
  CGPoint(x:min(image.width,max(0,point.x)),y:min(image.height,max(0,point.y)))
 }
 private func enclosing(_ a: CGPoint, _ b: CGPoint) -> CGRect {
  CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
 }
 private var start: CGPoint { place(mark.start) }
 private var end: CGPoint { place(mark.end) }
 var area: CGRect { enclosing(start,end) }
 private var editArea: CGRect {
  guard mark.tool == "pencil", let first = mark.points.first else { return area }
  var low = first, high = first
  for p in mark.points.dropFirst() {
   low = CGPoint(x:min(low.x,p.x),y:min(low.y,p.y))
   high = CGPoint(x:max(high.x,p.x),y:max(high.y,p.y))
  }
  return enclosing(place(low),place(high))
 }

 var stroke: CGPath? {
  let path = CGMutablePath()
  switch mark.tool {
  case "rectangle": path.addRect(area)
  case "circle": path.addEllipse(in:area)
  case "pencil":
   let points = mark.points.map(place)
   guard let first = points.first else { return nil }
   path.move(to:first)
   if points.count < 3 { points.dropFirst().forEach { path.addLine(to:$0) } }
   else {
    for i in 1..<points.count-1 {
     let control = points[i], next = points[i+1]
     path.addQuadCurve(to:CGPoint(x:(control.x+next.x)/2,y:(control.y+next.y)/2),control:control)
    }
    path.addLine(to:points[points.count-1])
   }
   if points.count == 1 || points.allSatisfy({ $0 == first }) { path.addLine(to:first) }
  case "rectangle.fill", "highlighter", "textformat", "number.circle", "drop.halffull", "aqi.medium",
       "squareshape.split.3x3", "flashlight.on.fill", "plus.magnifyingglass": return nil
  default:
   path.move(to:start); path.addLine(to:end)
   if mark.tool != "line.diagonal" {
    let angle = atan2(end.y-start.y,end.x-start.x), length = max(14,mark.width*4)
    let head = [angle-0.5,angle+0.5].map { CGPoint(x:end.x-length*cos($0),y:end.y-length*sin($0)) }
    path.move(to:head[0]); path.addLine(to:end); path.addLine(to:head[1])
   }
  }
  return path
 }

 private var contentBounds: CGRect {
  switch mark.tool {
  case "textformat":
   let size = (mark.text as NSString).size(withAttributes:[.font:Studio.textFont(mark)])
   return CGRect(x:start.x,y:start.y+28-size.height,width:size.width,height:size.height)
  case "number.circle":
   let radius = mark.badgeDiameter/2
   return CGRect(x:start.x-radius,y:start.y-radius,width:2*radius,height:2*radius)
  default: return editArea
  }
 }

 var bounds: CGRect {
  guard let stroke, !stroke.boundingBoxOfPath.isNull else { return contentBounds }
  return stroke.boundingBoxOfPath.insetBy(dx:-mark.width/2,dy:-mark.width/2)
 }

 func contains(_ point: CGPoint, tolerance: CGFloat) -> Bool {
  if mark.tool == "number.circle" {
   return hypot(point.x-start.x,point.y-start.y) <= mark.badgeDiameter/2+tolerance
  }
  if let stroke {
   let radius = mark.width/2+tolerance
   guard bounds.insetBy(dx:-tolerance,dy:-tolerance).contains(point) else { return false }
   if stroke.copy(strokingWithWidth:2*radius,lineCap:.round,lineJoin:.round,miterLimit:10).contains(point) { return true }
   // A click can leave a zero-length line, pencil dot, or shape.
   let rect = contentBounds
   return rect.width == 0 && rect.height == 0 && hypot(point.x-rect.midX,point.y-rect.midY) <= radius
  }
  return contentBounds.insetBy(dx:-tolerance,dy:-tolerance).contains(point)
 }

 var handles: [(Handle, CGPoint)] {
  switch mark.tool {
  case "line.diagonal", "arrow.up.right": return [(.end,end),(.start,start)]
  case "textformat": return [(.size,CGPoint(x:contentBounds.maxX,y:contentBounds.minY))]
  case "number.circle": return [(.size,CGPoint(x:contentBounds.maxX,y:contentBounds.maxY))]
  case "pencil" where editArea.size == .zero: return [(.size,CGPoint(x:bounds.maxX,y:bounds.maxY))]
  default:
   let rect = editArea
   return [true,false].flatMap { left in
    [true,false].map { top in
     (.corner(left:left,top:top),CGPoint(x:left ? rect.minX : rect.maxX,y:top ? rect.minY : rect.maxY))
    }
   }
  }
 }

 func moved(by delta: CGSize) -> Mark {
  func move(_ point: CGPoint) -> CGPoint {
   CGPoint(x:point.x+delta.width/image.width,y:point.y+delta.height/image.height)
  }
  var result = mark
  result.start = move(mark.start); result.end = move(mark.end); result.points = mark.points.map(move)
  return result
 }

 func resized(_ handle: Handle, by delta: CGSize) -> Mark {
  func shifted(_ point: CGPoint) -> CGPoint { CGPoint(x:point.x+delta.width,y:point.y+delta.height) }
  var result = mark
  switch handle {
  case .start: result.start = normalized(clamped(shifted(start)))
  case .end: result.end = normalized(clamped(shifted(end)))
  case .size:
   let rect = mark.tool == "pencil" ? bounds : contentBounds
   let isText = mark.tool == "textformat"
   let w = isText ? rect.width : rect.width/2, h = isText ? -rect.height : rect.height/2
   guard w*w+h*h > 0 else { return mark }
   let factor = 1+(delta.width*w+delta.height*h)/(w*w+h*h)
   switch mark.tool {
   case "textformat": result.width = min(18,max(14.0/5,max(14.0/5,mark.width)*factor))
   case "pencil": result.width = min(18,max(2,mark.width*factor))
   default: result.counterDiameter = max(8,mark.badgeDiameter*factor)
   }
  case let .corner(left,top):
   let rect = editArea
   let fixed = CGPoint(x:left ? rect.maxX : rect.minX,y:top ? rect.maxY : rect.minY)
   let corner = CGPoint(x:left ? rect.minX : rect.maxX,y:top ? rect.minY : rect.maxY)
   let target = clamped(shifted(corner))
   if mark.tool == "pencil" {
    // Keep an axis that already has length from collapsing into a flat stroke.
    func scale(_ position: CGFloat, from origin: CGFloat, to target: CGFloat) -> CGFloat {
     let span = position-origin
     return span == 0 ? 1 : max(min(1,1/abs(span)),(target-origin)/span)
    }
    let x = scale(corner.x,from:fixed.x,to:target.x), y = scale(corner.y,from:fixed.y,to:target.y)
    func resize(_ point: CGPoint) -> CGPoint {
     let p = place(point)
     return normalized(CGPoint(x:fixed.x+(p.x-fixed.x)*x,y:fixed.y+(p.y-fixed.y)*y))
    }
    result.start = resize(mark.start); result.end = resize(mark.end); result.points = mark.points.map(resize)
   } else {
    result.start = normalized(fixed); result.end = normalized(target)
   }
  }
  return result
 }
}

extension Array where Element == Mark {
 func replacingMark(with mark: Mark) -> [Mark] {
  var result = self
  if let i = firstIndex(where: { $0.id == mark.id }) { result[i] = mark }
  else { result.append(mark) }
  return result
 }

 @MainActor func mark(at point: CGPoint, in image: CGSize, tolerance: CGFloat) -> Mark? {
  let frontToBack = reversed()
  // Badges render above magnifiers and their source regions regardless of creation order.
  if let badge = frontToBack.first(where: { $0.tool == "number.circle" && MarkGeometry(mark:$0,image:image).contains(point,tolerance:tolerance) }) { return badge }
  if let hit = frontToBack.first(where: { $0.tool != "flashlight.on.fill" && MarkGeometry(mark:$0,image:image).contains(point,tolerance:tolerance) }) { return hit }
  // Spotlights render below all marks. The interior of an empty outline is also draggable.
  return frontToBack.first { mark in
   let area = MarkGeometry(mark:mark,image:image).area
   switch mark.tool {
   case "flashlight.on.fill": return area.insetBy(dx:-tolerance,dy:-tolerance).contains(point)
   case "rectangle": return area.contains(point)
   case "circle": return CGPath(ellipseIn:area,transform:nil).contains(point)
   default: return false
   }
  }
 }
}
