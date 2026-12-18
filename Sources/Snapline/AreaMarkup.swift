import SwiftUI
import AppKit

// The full display is held only during Quick Markup. History receives just the crop.
@MainActor struct AreaCrop {
 let source: CGImage
 let bounds: CGRect
 let edges: [CGRect]
 var rect: CGRect

 func image(in box: CGRect) -> NSImage? {
  let pixels = AreaSelection.pixelRect(box,in:bounds.size,pixels:CGSize(width:source.width,height:source.height))
  guard let crop = source.cropping(to:pixels) else { return nil }
  let rep = NSBitmapImageRep(cgImage:crop)
  rep.size = box.size
  let image = NSImage(size:box.size); image.addRepresentation(rep)
  return image
 }

 // Marks are normalized relative to the top left of each crop. Don't clamp
 // offscreen marks: growing the crop again should bring them back intact.
 func project(_ marks: [Mark], into box: CGRect) -> [Mark] {
  func convert(_ point: CGPoint) -> CGPoint {
   CGPoint(x:(rect.minX - box.minX + point.x * rect.width) / box.width,
           y:(box.maxY - rect.maxY + point.y * rect.height) / box.height)
  }
  return marks.map { mark in
   var result = mark
   result.start = convert(mark.start); result.end = convert(mark.end)
   result.points = mark.points.map(convert)
   result.calloutCenter = mark.calloutCenter.map(convert)
   return result
  }
 }
}

extension Studio {
 // Interleave crop changes with mark edits by undo depth. Only rectangles
 // survive between gestures. Never retain another copy of a frozen display.
 func resizeMarkupArea(_ box: CGRect, recording: Bool = true) {
  guard var area = markupArea, area.rect != box, area.bounds.contains(box), box.width >= 2, box.height >= 2,
        let i = shots.firstIndex(where:{ $0.id == selected }), let image = area.image(in:box) else { return }
  finishNote()
  if recording {
   cropUndo.append((undoStates.count,area.rect))
   cropRedo.removeAll()
  }
  let updated = area.project(marks,into:box)
  undoStates = undoStates.map { area.project($0,into:box) }
  redoMarks = redoMarks.map { area.project($0,into:box) }
  area.rect = box; markupArea = area
  shots[i].original = image; shots[i].size = box.size
  lastStyleEdit = nil; marks = updated
  invalidateCropPreview(shots[i].id)
  historyChanged(shots[i])
 }
}

@MainActor struct AreaMarkupCanvas: View {
 @ObservedObject var s: Studio
 let area: AreaCrop
 let canvas: CGSize
 @State private var draft: CGRect?
 @State private var marked: NSImage?
 @State private var hover: Int?

 var body: some View {
  GeometryReader { proxy in
   let zoom = min(1,proxy.size.width/max(1,canvas.width),proxy.size.height/max(1,canvas.height))
   let size = CGSize(width:canvas.width*zoom,height:canvas.height*zoom)
   let r = area.rect
   let box = draft ?? r
   let frame = CGRect(x:(box.minX-r.minX)*zoom,y:(r.maxY-box.maxY)*zoom,width:box.width*zoom,height:box.height*zoom)
   ZStack(alignment:.topLeading) {
    MarkupCanvas(s:s).frame(width:size.width,height:size.height).opacity(draft == nil ? 1 : 0)
    if draft != nil {
     // Reuse the annotated bitmap over newly revealed pixels while dragging.
     // Only commit a new bitmap at mouse-up, regardless of display resolution.
     ZStack(alignment:.topLeading) {
      Image(decorative:area.source,scale:1).resizable()
       .frame(width:area.bounds.width*zoom,height:area.bounds.height*zoom)
       .offset(x:-box.minX*zoom,y:(box.maxY-area.bounds.maxY)*zoom)
      if let marked {
       Image(nsImage:marked).resizable().frame(width:size.width,height:size.height)
        .frame(width:r.width*zoom,height:r.height*zoom,alignment:.topLeading).clipped()
        .offset(x:-frame.minX,y:-frame.minY)
      }
     }.frame(width:frame.width,height:frame.height,alignment:.topLeading).clipped()
      .shadow(radius:12).offset(x:frame.minX,y:frame.minY).allowsHitTesting(false)
    }
    ForEach(0..<9,id:\.self) { i in
     let x = i%3-1, y = i/3-1
     if i != 4 && (x != 0 || r.width*zoom > 36) && (y != 0 || r.height*zoom > 36) {
      grip(i,x:x,y:y,frame:frame,zoom:zoom)
     }
    }
    if draft != nil {
     Text("\(Int(box.width)) × \(Int(box.height))").monospacedDigit().font(.system(size:12,weight:.medium))
      .padding(.horizontal,10).padding(.vertical,5).background(.black.opacity(0.8),in:Capsule())
      .fixedSize().position(x:frame.midX,y:frame.midY).allowsHitTesting(false)
    }
   }.frame(width:size.width,height:size.height,alignment:.topLeading)
    .position(x:proxy.size.width/2,y:proxy.size.height/2)
  }
 }

 private func adjusted(x: Int, y: Int, zoom: CGFloat, delta: CGSize) -> CGRect {
  let r = area.rect
  let start = CGPoint(x:r.midX+CGFloat(x)*r.width/2,y:r.midY-CGFloat(y)*r.height/2)
  guard zoom > 0, let grab = AreaAdjustment(r,at:start) else { return r }
  let p = CGPoint(x:start.x+delta.width/zoom,y:start.y-delta.height/zoom)
  return grab.updated(at:p,in:area.bounds,edges:NSEvent.modifierFlags.contains(.command) ? [] : area.edges).0
 }

 private func grip(_ index: Int, x: Int, y: Int, frame: CGRect, zoom: CGFloat) -> some View {
  let corner = x != 0 && y != 0
  let width = x == 0 ? max(16,frame.width-12) : 16
  let height = y == 0 ? max(16,frame.height-12) : 16
  let point = CGPoint(x:frame.midX+CGFloat(x)*(frame.width/2+8),y:frame.midY+CGFloat(y)*(frame.height/2+8))
  return Capsule().fill(hover == index ? Color.accentColor : Color.white)
   .frame(width:corner ? 8 : x == 0 ? 26 : 4,height:corner ? 8 : y == 0 ? 26 : 4)
   .shadow(color:.black.opacity(0.65),radius:2,y:1)
   .frame(width:width,height:height).contentShape(Rectangle())
   .onHover { inside in
    if inside {
     hover = index
     (corner ? NSCursor.crosshair : x == 0 ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set()
    } else if hover == index { hover = nil; NSCursor.arrow.set() }
   }
   .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged { event in
    if draft == nil {
     s.finishNote()
     // The frozen display already contains the unmarked crop. Only composite
     // an overlay when there is actual ink or a privacy effect to preserve.
     if !s.marks.isEmpty, let image = s.image {
      marked = s.render(image,marks:s.canvasMarks,cache:s.resources(image))
     }
    }
    draft = adjusted(x:x,y:y,zoom:zoom,delta:event.translation)
   }.onEnded { event in
    s.resizeMarkupArea(adjusted(x:x,y:y,zoom:zoom,delta:event.translation))
    draft = nil; marked = nil; hover = nil; NSCursor.arrow.set()
   })
   .position(point)
   .help("Drag to resize the capture. Hold Command to ignore snapping.")
 }
}
