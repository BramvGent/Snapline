import AppKit

enum Magnifier {
 // Work in the same point space as Studio.paint. Keep both the source and the
 // inset inside the image, even when a taller notes column lifts the image.
 // One layout for the renderer and hit testing, in bottom-left image coordinates.
 static func layout(_ marks: [Mark], in bounds: CGRect) -> [UUID:CGRect] {
  func flipped(_ r: CGRect) -> CGRect {
   CGRect(x:r.minX,y:bounds.maxY-r.maxY,width:r.width,height:r.height)
  }
  var obstacles = marks.filter { $0.tool != "number.circle" }.map { flipped(MarkGeometry(mark:$0,image:bounds.size).bounds) }
  var boxes: [UUID:CGRect] = [:]
  for mark in marks where mark.tool == "plus.magnifyingglass" {
   let region = flipped(MarkGeometry(mark:mark,image:bounds.size).area)
   if let box = inset(for:region,bounds:bounds,avoiding:obstacles,center:mark.calloutCenter,zoom:mark.calloutZoom) {
    obstacles.append(box); boxes[mark.id] = box
   }
  }
  return boxes
 }

 static func inset(for region: CGRect, bounds: CGRect, avoiding: [CGRect] = [], center: CGPoint? = nil, zoom requested: CGFloat? = nil) -> CGRect? {
  let target = region.intersection(bounds)
  guard target.width >= 1, target.height >= 1, bounds.width > 12, bounds.height > 12 else { return nil }
  let safe = bounds.insetBy(dx:6,dy:6)
  let obstacles = avoiding.filter { !$0.isEmpty }.map { $0.insetBy(dx:-5,dy:-5) }
  var best: CGRect?
  var bestCost = CGFloat.infinity
  let maximum = min(4,max(1.25,requested ?? 2))
  for zoom in ([4,3,2,1.75,1.5,1.25] as [CGFloat]) where zoom <= maximum {
   let w = target.width*zoom, h = target.height*zoom
   guard w <= safe.width, h <= safe.height else { continue }
   if let center {
    let box = CGRect(x:min(max(bounds.minX+center.x*bounds.width-w/2,safe.minX),safe.maxX-w),
                     y:min(max(bounds.maxY-center.y*bounds.height-h/2,safe.minY),safe.maxY-h),
                     width:w,height:h)
    if !box.intersects(target.insetBy(dx:-8,dy:-8)) { return box }
   }
   let gap = min(36,max(14,min(w,h)*0.45))
   let x = target.midX-w/2, y = target.midY-h/2
   // Try the closest positions first, then slide toward the image edges.
   let xs = [x,target.maxX+gap,target.minX-gap-w,safe.minX,safe.maxX-w]
   let ys = [y,target.maxY+gap,target.minY-gap-h,safe.minY,safe.maxY-h]
   for px in xs {
    for py in ys {
     let box = CGRect(x:min(max(px,safe.minX),safe.maxX-w),
                      y:min(max(py,safe.minY),safe.maxY-h),width:w,height:h)
     guard !box.intersects(target.insetBy(dx:-8,dy:-8)) else { continue }
     var cost = (maximum-zoom) * 2 + hypot(box.midX-target.midX,box.midY-target.midY)/hypot(bounds.width,bounds.height)
     // Wide controls tend to sit in repeated rows. Prefer a horizontal
     // leader so the enlargement cannot impersonate the next row's value.
     if target.width >= 1.4*target.height && abs(box.midY-target.midY) > target.height/2 {
      cost += 0.35
     }
     for obstacle in obstacles where obstacle.intersects(box) {
      let overlap = obstacle.intersection(box)
      // Covering an entire tiny badge matters even on a large callout.
      cost += 3 + overlap.width*overlap.height/min(w*h,obstacle.width*obstacle.height)
     }
     if cost < bestCost { best = box; bestCost = cost }
    }
   }
   if bestCost < 1 { break }
  }
  return best
 }

 // Keep new badges on the image and away from the magnified detail. A
 // corner or an edge may leave room on only one side of the selection.
 static func noteAnchor(for target: CGRect, inset: CGRect, bounds: CGRect) -> CGPoint {
  let gap: CGFloat = 24
  let candidates = [
   CGPoint(x:target.maxX+gap,y:target.midY),
   CGPoint(x:target.minX-gap,y:target.midY),
   CGPoint(x:target.midX,y:target.maxY+gap),
   CGPoint(x:target.midX,y:target.minY-gap)
  ]
  let dx = min(18,bounds.width/2), dy = min(18,bounds.height/2)
  let possible = candidates.map {
   CGPoint(x:min(bounds.maxX-dx,max(bounds.minX+dx,$0.x)),
           y:min(bounds.maxY-dy,max(bounds.minY+dy,$0.y)))
  }
  func cost(_ point: CGPoint) -> CGFloat {
   let badge = CGRect(x:point.x-18,y:point.y-18,width:36,height:36)
   let a = badge.intersection(inset), b = badge.intersection(target)
   return a.width*a.height + b.width*b.height
  }
  return possible.min { cost($0) < cost($1) } ?? CGPoint(x:target.midX,y:target.midY)
 }

 // The caller supplies a privacy-filtered base image, never the composite with
 // notes or other magnifiers. Return the inset so later calls can avoid it.
 @discardableResult
 static func draw(source: NSImage, region: CGRect, bounds: CGRect, avoiding: [CGRect],
                  tint: NSColor = .systemRed, position: CGRect? = nil) -> CGRect? {
  let target = region.intersection(bounds)
  guard target.width >= 1, target.height >= 1, let context = NSGraphicsContext.current else { return nil }
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  NSBezierPath(rect:bounds).addClip()
  func frame(_ box: CGRect) -> NSBezierPath {
   let radius = min(7,min(box.width,box.height)/5)
   return NSBezierPath(roundedRect:box,xRadius:radius,yRadius:radius)
  }
  func stroke(_ path: NSBezierPath) {
   path.lineWidth = 4
   NSColor.white.setStroke()
   path.stroke()
   path.lineWidth = 2
   tint.setStroke()
   path.stroke()
  }
  let outline = frame(target.insetBy(dx:-2,dy:-2))
  guard let box = position ?? inset(for:target,bounds:bounds,avoiding:avoiding) else {
   stroke(outline)
   return nil
  }
  // Start at the edge facing the inset, keeping the detail itself clear.
  let dx = box.midX-target.midX, dy = box.midY-target.midY
  let t = 0.5/max(abs(dx)/(target.width+4),abs(dy)/(target.height+4))
  let leader = NSBezierPath()
  leader.move(to:CGPoint(x:target.midX+t*dx,y:target.midY+t*dy))
  leader.line(to:CGPoint(x:box.midX,y:box.midY))
  stroke(leader)
  stroke(outline)

  let bezel = frame(box)
  // A neutral raised edge distinguishes the close-up from a second control
  // in the original UI. Keep the leader and the source outline in the mark tint.
  NSGraphicsContext.saveGraphicsState()
  let shadow = NSShadow()
  shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
  shadow.shadowBlurRadius = 5
  shadow.shadowOffset = CGSize(width:0,height:-1)
  shadow.set()
  NSColor.white.setFill()
  bezel.fill()
  NSGraphicsContext.restoreGraphicsState()
  var crop = target.offsetBy(dx:-bounds.minX,dy:-bounds.minY)
  if context.isFlipped { crop.origin.y = bounds.height-crop.maxY }
  let sx = source.size.width/bounds.width, sy = source.size.height/bounds.height
  crop = crop.applying(CGAffineTransform(scaleX:sx,y:sy))
  NSGraphicsContext.saveGraphicsState()
  bezel.addClip()
  NSColor.white.setFill()
  box.fill()
  source.draw(in:box,from:crop,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
  NSGraphicsContext.restoreGraphicsState()
  NSColor.white.setStroke()
  bezel.lineWidth = 3
  bezel.stroke()
  NSColor.black.withAlphaComponent(0.42).setStroke()
  bezel.lineWidth = 1
  bezel.stroke()
  return box
 }

 static func selfTest() -> Bool {
  let bounds = CGRect(x:0,y:48,width:400,height:240)
  let target = CGRect(x:24,y:70,width:52,height:24)
  guard let box = inset(for:target,bounds:bounds),
        box.size == CGSize(width:104,height:48), bounds.contains(box), !box.intersects(target),
        let alternate = inset(for:target,bounds:bounds,avoiding:[box]), !alternate.intersects(box),
        inset(for:bounds,bounds:bounds) == nil, inset(for:.zero,bounds:bounds) == nil else { return false }

  let toggle = CGRect(x:626,y:184,width:58,height:34)
  guard let detail = inset(for:toggle,bounds:CGRect(x:0,y:0,width:760,height:410)),
        detail.maxX < toggle.minX, detail.midY == toggle.midY else { return false }

  let anchor = noteAnchor(for:toggle,inset:detail,bounds:CGRect(x:0,y:0,width:760,height:410))
  guard !detail.insetBy(dx:-16,dy:-16).contains(anchor),
        !toggle.insetBy(dx:-16,dy:-16).contains(anchor) else { return false }

  // Verify that the note column's vertical offset never shifts sampled pixels.
  let image = NSImage(size:bounds.size,flipped:false) { rect in
   NSColor.blue.setFill(); rect.fill()
   NSColor.red.setFill(); target.offsetBy(dx:0,dy:-bounds.minY).fill()
   return true
  }
  guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:400,pixelsHigh:288,
    bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
    bytesPerRow:0,bitsPerPixel:0), let graphics = NSGraphicsContext(bitmapImageRep:bitmap) else { return false }
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  NSGraphicsContext.current = graphics
  guard draw(source:image,region:target,bounds:bounds,avoiding:[]) == box,
        let color = bitmap.colorAt(x:Int(box.midX),y:bitmap.pixelsHigh-1-Int(box.midY))?.usingColorSpace(.deviceRGB) else { return false }
  return color.redComponent > 0.9 && color.blueComponent < 0.1
 }
}
