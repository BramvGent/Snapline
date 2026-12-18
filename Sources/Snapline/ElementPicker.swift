import SwiftUI

// Transient geometry only. Marks are committed through the normal undo/history path.
@MainActor final class ElementPicker: ObservableObject {
 static let tool = "viewfinder"
 @Published private(set) var boxes: [CGRect] = []
 @Published var preview: CGRect?
 @Published var locked = false
 @Published var scanning = false
 @Published var message = ""
 private var pointer: CGPoint?
 private var job: Task<Void,Never>?
 private var generation = UUID()
 private(set) var pixels = CGSize.zero

 func reset() {
  generation = UUID()
  job?.cancel(); job = nil
  boxes = []; pointer = nil; preview = nil; locked = false; scanning = false; message = ""
 }
 func start(_ image: CGImage) {
  reset()
  let token = generation
  pixels = CGSize(width:image.width,height:image.height)
  scanning = true
  job = Task { [weak self] in
   guard !Task.isCancelled else { return }
   let detection = Task.detached(priority:.userInitiated) { ElementDetection.candidates(in:image) }
   let found = await withTaskCancellationHandler(operation:{ await detection.value },onCancel:{ detection.cancel() })
   guard !Task.isCancelled, let self, self.generation == token else { return }
   self.scanning = false
   self.install(found, size:self.pixels)
  }
 }
 func install(_ found: [CGRect], size: CGSize) {
  pixels = size
  let scale = CGAffineTransform(scaleX:1/size.width,y:1/size.height)
  boxes = found.compactMap { rect in
   let clipped = rect.intersection(CGRect(origin:.zero,size:size))
   return clipped.isEmpty ? nil : clipped.applying(scale)
  }.sorted { $0.width*$0.height < $1.width*$1.height }
  if !locked, let pointer { hover(pointer) }
 }
 func hover(_ point: CGPoint?) {
  guard !locked else { return }
  pointer = point
  let next = point.flatMap { p in boxes.first { $0.contains(p) } }
  if preview != next { preview = next }
 }
 func lock(_ rect: CGRect) {
  let clipped = rect.intersection(CGRect(x:0,y:0,width:1,height:1))
  guard !clipped.isEmpty else { return }
  preview = clipped; locked = true; message = ""
  if pointer.map({ !clipped.contains($0) }) ?? true { pointer = CGPoint(x:clipped.midX,y:clipped.midY) }
 }
 // Resolve each resize from the original corner rather than accumulating pointer
 // deltas. Keep the opposite corner fixed, even when dragged past the edge.
 func adjusted(_ rect: CGRect, left: Bool, top: Bool, delta: CGSize) -> CGRect {
  let dx = min(rect.width,1/max(1,pixels.width)), dy = min(rect.height,1/max(1,pixels.height))
  let x0 = left ? min(rect.maxX-dx,max(0,rect.minX+delta.width)) : rect.minX
  let y0 = top ? min(rect.maxY-dy,max(0,rect.minY+delta.height)) : rect.minY
  let x1 = left ? rect.maxX : max(rect.minX+dx,min(1,rect.maxX+delta.width))
  let y1 = top ? rect.maxY : max(rect.minY+dy,min(1,rect.maxY+delta.height))
  return CGRect(x:x0,y:y0,width:x1-x0,height:y1-y0)
 }
 var canCycle: Bool {
  guard let preview else { return false }
  let point = pointer ?? CGPoint(x:preview.midX,y:preview.midY)
  return boxes.contains { $0 != preview && $0.contains(point) }
 }
 func unlock() {
  locked = false; preview = nil; pointer = nil; message = ""
 }
 func cycle(_ delta: Int) {
  guard let preview else { self.preview = boxes.first; return }
  if pointer == nil { pointer = CGPoint(x:preview.midX,y:preview.midY) }
  let nested = boxes.filter { $0.contains(pointer ?? .zero) }
  guard let i = nested.firstIndex(of:preview) else {
   // A manually corrected box need not match a detected box exactly.
   if let hit = delta > 0 ? nested.first : nested.last { self.preview = hit; message = "" }
   return
  }
  self.preview = nested[(i+delta+nested.count)%nested.count]; message = ""
 }
 func step(_ code: UInt16) {
  guard let preview else { self.preview = boxes.first; return }
  func score(_ r: CGRect) -> CGFloat {
   let x = r.midX-preview.midX, y = r.midY-preview.midY
   let forward = code == 123 ? -x : code == 124 ? x : code == 125 ? y : -y
   return forward > 0 ? forward + 2*abs(code <= 124 ? y : x) : .infinity
  }
  if let next = boxes.min(by:{score($0)<score($1)}), score(next).isFinite {
   pointer = nil; self.preview = next; message = ""
  }
 }
}

extension Studio {
 // The source is always the finished, flattened bitmap. The screenshot sits
 // at its top left, even when long notes make the exported canvas taller.
 func flattenedRegion(_ region: CGRect) -> NSImage? {
  finishNote()
  let rect = region.intersection(CGRect(x:0,y:0,width:1,height:1))
  guard !rect.isEmpty, let image, let output = output(),
        let rep = output.representations.first as? NSBitmapImageRep, let pixels = rep.cgImage,
        output.size.width > 0, output.size.height > 0 else { return nil }
  let sx = CGFloat(pixels.width)/output.size.width, sy = CGFloat(pixels.height)/output.size.height
  let source = CGSize(width:(image.size.width*sx).rounded(), height:(image.size.height*sy).rounded())
  let x = (rect.minX*source.width).rounded(), y = (rect.minY*source.height).rounded()
  let crop = CGRect(x:x,y:y,width:(rect.maxX*source.width).rounded()-x,height:(rect.maxY*source.height).rounded()-y)
  guard !crop.isEmpty, CGRect(origin:.zero,size:source).contains(crop),
        let part = pixels.cropping(to:crop) else { return nil }
  let bitmap = NSBitmapImageRep(cgImage:part)
  bitmap.size = CGSize(width:crop.width/sx,height:crop.height/sy)
  let result = NSImage(size:bitmap.size)
  result.addRepresentation(bitmap)
  return result
 }

 func copyElement(text: Bool) {
  guard !isPrivate, elements.locked, let region = elements.preview else { return }
  let id = selected
  elements.message = text ? "Reading text…" : "Copying region…"
  let done: (Bool) -> Void = { [weak self] success in
   guard let self, self.selected == id, self.elements.locked, self.elements.preview == region else { return }
   self.elements.message = success ? (text ? "Text copied" : "Region copied") : self.status
  }
  if text { ocr(region:region,completion:done) }
  else { copy(region:region,completion:done) }
 }

 func applyElement(_ action: String, withNote: Bool = false) {
  guard let rect = elements.preview, elements.locked, let image else { return }
  var anchor: CGPoint?
  if action == "plus.magnifyingglass" {
   let bounds = CGRect(origin:.zero,size:image.size)
   let region = CGRect(x:rect.minX*bounds.width,y:(1-rect.maxY)*bounds.height,width:rect.width*bounds.width,height:rect.height*bounds.height)
   guard let inset = Magnifier.inset(for:region,bounds:bounds) else {
    elements.message = "Select a smaller detail to magnify"; return
   }
   if withNote {
    // Anchor the note beside the source, keeping the detail and its leader clear.
    let p = Magnifier.noteAnchor(for:region,inset:inset,bounds:bounds)
    anchor = CGPoint(x:p.x/bounds.width,y:1-p.y/bounds.height)
   }
  }
  let note = action == "number.circle"
  let start = note ? CGPoint(x:rect.midX,y:rect.midY) : rect.origin
  let end = note ? start : CGPoint(x:rect.maxX,y:rect.maxY)
  let number = marks.filter { $0.tool == "number.circle" }.count+1
  let mark = Mark(tool:action,start:start,end:end,text:note ? String(number) : "",tint:NSColor(color),width:lineWidth)
  chooseTool("cursorarrow")
  if let anchor {
   let badge = Mark(tool:"number.circle",start:anchor,end:anchor,text:String(number),tint:mark.tint,width:mark.width)
   commit(marks+[mark,badge])
   beginNote(badge)
  } else {
   commit(marks+[mark]); selectedMark = mark.id
   if note { beginNote(mark) }
  }
 }
 func elementKey(_ event: NSEvent) -> Bool {
  switch event.keyCode {
  case 53:
   if elements.locked { elements.unlock() } else { chooseTool("cursorarrow") }
  case 48: elements.cycle(event.modifierFlags.contains(.shift) ? -1 : 1)
  case 123...126: elements.step(event.keyCode)
  case 36,76:
   if !elements.locked, let rect = elements.preview { elements.lock(rect) }
   else if elements.locked { applyElement("rectangle") }
  default:
   guard elements.locked, let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
   if key == "c", !isPrivate { copyElement(text:false); return true }
   if key == "y", !isPrivate { copyElement(text:true); return true }
   if key == "g" { applyElement("plus.magnifyingglass",withNote:true); return true }
   guard let action = ElementOverlay.actions.first(where: { $0.key == key }) else { return false }
   applyElement(action.icon)
  }
  return true
 }
}

struct ElementOverlay: View {
 let studio: Studio
 @ObservedObject var picker: ElementPicker
 @ObservedObject var hover: NoteHover
 let size: CGSize
 @State private var manual: CGRect?
 @State private var resizing: CGRect?
 static let actions = [("rectangle","Outline","r"),("number.circle","Note","n"),("plus.magnifyingglass","Magnify","m"),("flashlight.on.fill","Spotlight","s"),("drop.halffull","Redact","x")] as [(icon:String,title:String,key:String)]
 private func unit(_ p: CGPoint) -> CGPoint {
  CGPoint(x:min(1,max(0,p.x/size.width)),y:min(1,max(0,p.y/size.height)))
 }
 // The picker sits above the canvas. Use the same screen-space hit target
 // as Select so the preview and click always agree at different zoom levels.
 func badge(at point: CGPoint) -> Mark? {
  guard let image = studio.image, size.width > 0 else { return nil }
  let p = unit(point)
  return studio.badge(at:CGPoint(x:p.x*image.size.width,y:p.y*image.size.height),
                      tolerance:5*image.size.width/size.width)
 }
 func hover(at point: CGPoint) {
  let id = badge(at:point)?.id
  if studio.hoveredNumber != id { studio.hoveredNumber = id }
  picker.hover(id == nil ? unit(point) : nil)
 }
 private var drag: some Gesture {
  DragGesture(minimumDistance:0).onChanged { value in
   if let number = badge(at:value.startLocation) {
    studio.beginNote(number)
    return
   }
   let a = unit(value.startLocation), b = unit(value.location)
   if abs(value.translation.width) >= 3 && abs(value.translation.height) >= 3 {
    manual = CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
   } else { manual = nil }
  }.onEnded { value in
   defer { manual = nil }
   guard studio.tool == ElementPicker.tool else { return }
   if let manual { picker.lock(manual); return }
   let p = unit(value.startLocation)
   if let image = studio.image, let mark = studio.marks.mark(
    at:CGPoint(x:p.x*image.size.width,y:p.y*image.size.height),in:image.size,tolerance:2) {
    studio.chooseTool("cursorarrow"); studio.selectedMark = mark.id; return
   }
   if picker.locked { picker.unlock() }
   if picker.preview?.contains(p) != true { picker.hover(p) }
   if let hit = picker.preview { picker.lock(hit) }
  }
 }
 private func corner(_ index: Int, rect: CGRect) -> some View {
  let left = index % 2 == 0, top = index < 2
  return Circle().fill(Color.white).frame(width:8,height:8)
   .overlay(Circle().strokeBorder(Color.accentColor,lineWidth:1.5))
   .frame(width:16,height:16).contentShape(Rectangle())
   .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged { event in
    if resizing == nil { resizing = picker.preview }
    guard let start = resizing else { return }
    let delta = CGSize(width:event.translation.width/max(1,size.width),height:event.translation.height/max(1,size.height))
    picker.lock(picker.adjusted(start,left:left,top:top,delta:delta))
   }.onEnded { _ in resizing = nil })
   .position(x:left ? rect.minX : rect.maxX,y:top ? rect.minY : rect.maxY)
   .help("Drag to adjust the selection")
 }
 private func actionButton(_ action: (icon:String,title:String,key:String)) -> some View {
  Button(action.title) { studio.applyElement(action.icon) }
   .help("\(action.title) (\(action.key.uppercased()))")
 }
 private func controls(_ rect: CGRect) -> some View {
  VStack(spacing:4) {
   HStack(spacing:5) {
    if size.width >= 290 {
     ForEach(Array(Self.actions.prefix(3)),id:\.icon) { action in actionButton(action) }
    }
    Menu {
     if size.width < 290 {
      ForEach(Array(Self.actions.prefix(3)),id:\.icon) { action in actionButton(action) }
     }
     Button("Magnify with Note (G)") { studio.applyElement("plus.magnifyingglass",withNote:true) }
     ForEach(Array(Self.actions.dropFirst(3)),id:\.icon) { action in actionButton(action) }
     if !studio.isPrivate {
      Divider()
      Button("Suggest Change…") { studio.suggestElementChange() }
      Button("Copy Region (C)") { studio.copyElement(text:false) }
      Button("Copy Text in Region (Y)") { studio.copyElement(text:true) }
     }
     Divider()
     Button("Cycle Nested Elements") { picker.cycle(1) }.disabled(!picker.canCycle)
     Button("Clear Selection") { picker.unlock() }
    } label: { Text(size.width >= 290 ? "More" : "Actions") }
     .fixedSize().help("More actions for this selection")
   }.controlSize(.small)
   HStack(spacing:8) {
    if picker.canCycle {
     Button { picker.cycle(1) } label: { Label("Cycle",systemImage:"square.stack") }
      .buttonStyle(.plain).help("Cycle nested elements (Tab)")
    }
    Text(picker.message.isEmpty ? "\(Int((rect.width*picker.pixels.width).rounded())) × \(Int((rect.height*picker.pixels.height).rounded())) px" : picker.message)
     .monospacedDigit().lineLimit(1).frame(maxWidth:175)
    Button { picker.unlock() } label: { Image(systemName:"xmark.circle.fill") }
     .buttonStyle(.plain).accessibilityLabel("Clear selection").help("Clear selection (Esc)")
   }.font(.caption)
  }.padding(7).background(.regularMaterial,in:RoundedRectangle(cornerRadius:10)).shadow(radius:4).fixedSize()
 }
 var body: some View {
  ZStack(alignment:.topLeading) {
   Color.clear.contentShape(Rectangle()).gesture(drag).onContinuousHover { phase in
    if case .active(let point) = phase { hover(at:point) }
    else {
     picker.hover(nil)
     if studio.hoveredNumber != nil { studio.hoveredNumber = nil }
    }
   }
   if let box = manual ?? picker.preview {
    let r = box.applying(CGAffineTransform(scaleX:size.width,y:size.height))
    Rectangle().fill(Color.accentColor.opacity(0.10))
     .overlay(Rectangle().stroke(.white,lineWidth:3)).overlay(Rectangle().stroke(Color.accentColor,lineWidth:2))
     .frame(width:r.width,height:r.height).position(x:r.midX,y:r.midY).allowsHitTesting(false)
    if picker.locked && manual == nil {
     ForEach(0..<4,id:\.self) { i in corner(i,rect:r) }
     if resizing == nil {
      let x = max(min(148,size.width/2),min(size.width-148,r.midX))
      let below = r.maxY+74 <= size.height || r.minY < 74 && size.height-r.maxY >= r.minY
      let y = below ? r.maxY+43 : r.minY-43
      controls(box).position(x:x,y:size.height < 130 ? y : max(33,min(size.height-33,y)))
     }
    }
   } else if hover.id == nil {
    Text(picker.scanning ? "Finding elements…  Drag to select manually" : picker.boxes.isEmpty ? "Drag to select a region" : "Point at an element or drag a region")
     .font(.caption).padding(6).background(.regularMaterial,in:Capsule()).padding(6).allowsHitTesting(false)
   }
  }.frame(width:size.width,height:size.height)
   .onChange(of:picker.locked) { locked in if !locked { resizing = nil } }
 }
}

@MainActor func elementWorkflowTest(_ studio: Studio) -> Bool {
 let picker = studio.elements
 let size = CGSize(width:400,height:240)
 let image = NSImage(size:size)
 image.lockFocus()
 NSColor.white.setFill(); CGRect(origin:.zero,size:size).fill()
 NSColor.green.setFill(); CGRect(x:40,y:180,width:40,height:20).fill()
 image.unlockFocus()
 studio.add(image,name:"Element test")
 guard let id = studio.selected else { return false }
 defer { picker.reset(); studio.remove(id) }
 picker.install([CGRect(x:20,y:20,width:160,height:80),CGRect(x:40,y:40,width:40,height:20)],size:size)
 picker.hover(CGPoint(x:0.15,y:0.2))
 guard let box = picker.preview, box.width == 0.1 else { return false }
 guard picker.canCycle else { return false }
 picker.cycle(1)
 guard picker.preview?.width == 0.4 else { return false }
 let expanded = picker.adjusted(box,left:true,top:true,delta:CGSize(width:-1,height:-1))
 let collapsed = picker.adjusted(box,left:false,top:false,delta:CGSize(width:-1,height:-1))
 guard expanded.origin == .zero, expanded.maxX == box.maxX, expanded.maxY == box.maxY,
       collapsed.width > 0, collapsed.height > 0, collapsed.origin == box.origin else { return false }
 picker.lock(box)
 studio.applyElement("plus.magnifyingglass",withNote:true)
 guard studio.marks.count == 2, studio.marks.last?.id == studio.editingNote else { return false }
 studio.finishNote(save:false)
 guard let number = studio.marks.last else { return false }
 studio.chooseTool(ElementPicker.tool)
 picker.install([CGRect(origin:.zero,size:size)],size:size)
 let overlay = ElementOverlay(studio:studio,picker:picker,hover:studio.noteHover,size:size)
 let position = CGPoint(x:number.start.x*size.width,y:number.start.y*size.height)
 overlay.hover(at:CGPoint(x:1,y:1))
 guard picker.preview != nil else { return false }
 overlay.hover(at:position)
 guard picker.preview == nil, studio.hoveredNumber == number.id, let hit = overlay.badge(at:position), hit.id == number.id else { return false }
 overlay.hover(at:CGPoint(x:1,y:1))
 guard studio.hoveredNumber == nil, picker.preview != nil else { return false }
 picker.lock(box)
 studio.beginNote(hit)
 guard studio.tool == "cursorarrow", studio.editingNote == number.id, !picker.locked,
       picker.preview == nil, !picker.scanning else { return false }
 studio.finishNote(save:false)
 studio.undo()
 guard studio.marks.isEmpty else { return false }
 picker.lock(box)
 studio.applyElement("plus.magnifyingglass")
 guard studio.activeMark?.tool == "plus.magnifyingglass" else { return false }
 studio.undo()
 guard studio.marks.isEmpty else { return false }
 studio.redo()
 // Drag an older badge onto the inset. The green detail must stay put and the
 // blue badge must remain visible and selectable above the magnifier.
 guard let zoom = studio.marks.first,
       let inset = Magnifier.inset(for:CGRect(x:40,y:180,width:40,height:20),bounds:CGRect(origin:.zero,size:size)) else { return false }
 let center = CGPoint(x:inset.midX,y:size.height-inset.midY)
 let badge = Mark(tool:"number.circle",start:.zero,end:.zero,text:"1",tint:.blue)
 let moved = MarkGeometry(mark:badge,image:size).moved(by:CGSize(width:center.x,height:center.y))
 let layered = [moved,zoom]
 guard layered.mark(at:CGPoint(x:60,y:50),in:size,tolerance:1)?.id == zoom.id,
       [MarkGeometry(mark:badge,image:size).moved(by:CGSize(width:60,height:50)),zoom]
        .mark(at:CGPoint(x:60,y:50),in:size,tolerance:1)?.id == badge.id else { return false }
 let preview = studio.paint(image,marks:layered,cache:nil)
 func sample(_ dx: CGFloat) -> NSColor? {
  preview.colorAt(x:Int((center.x+dx)*CGFloat(preview.pixelsWide)/size.width),
                  y:Int(center.y*CGFloat(preview.pixelsHigh)/size.height))?.usingColorSpace(.deviceRGB)
 }
 guard let detail = sample(26), detail.greenComponent > 0.8, detail.redComponent < 0.2,
       let number = sample(10), number.blueComponent > 0.8, number.greenComponent < 0.2 else { return false }
 let mask = Mark(tool:"drop.halffull",start:CGPoint(x:0.09,y:0.15),end:CGPoint(x:0.21,y:0.27))
 let output = studio.paint(image,marks:studio.marks+[mask],cache:nil)
 guard let data = output.bitmapData else { return false }
 for row in 0..<output.pixelsHigh {
  let bytes = data + row*output.bytesPerRow
  for x in stride(from:0,to:output.pixelsWide*4,by:4) {
   if bytes[x+1] > 170 && bytes[x] < 80 && bytes[x+2] < 80 { return false }
  }
 }
 // Region export must read through the final mask and exclude the notes
 // margin, even when a note makes the canvas taller than the source.
 var longNote = badge
 longNote.start = CGPoint(x:0.7,y:0.7)
 longNote.note = String(repeating:"Detail\n",count:24)
 studio.commit([longNote])
 func sampleRegion() -> NSColor? {
  guard let crop = studio.flattenedRegion(box), abs(crop.size.width-40) < 1, abs(crop.size.height-20) < 1,
        let bitmap = crop.representations.first as? NSBitmapImageRep else { return nil }
  return bitmap.colorAt(x:bitmap.pixelsWide/2,y:bitmap.pixelsHigh/2)?.usingColorSpace(.deviceRGB)
 }
 guard let original = sampleRegion(), original.greenComponent > 0.8, original.redComponent < 0.2 else { return false }
 studio.commit([longNote,mask])
 guard let masked = sampleRegion(), masked.greenComponent < 0.1, masked.redComponent < 0.1 else { return false }
 return studio.flattenedRegion(CGRect(x:2,y:2,width:1,height:1)) == nil
}

// A stable, entirely local target for editor and Quick Markup screenshot checks.
@MainActor func elementDemo(_ studio: Studio, magnified: Bool, revised: Bool = false) {
 let image = NSImage(size:CGSize(width:760,height:410))
 image.lockFocus()
 NSColor(white:0.94,alpha:1).setFill(); CGRect(origin:.zero,size:image.size).fill()
 func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, bold: Bool = false) {
  (text as NSString).draw(at:CGPoint(x:x,y:y),withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:bold ? .semibold : .regular),.foregroundColor:NSColor(white:0.18,alpha:1)])
 }
 label("Capture preferences",54,330,26,bold:true)
 NSColor.white.setFill(); NSBezierPath(roundedRect:CGRect(x:48,y:98,width:664,height:204),xRadius:16,yRadius:16).fill()
 for (i,title) in ["Include pointer","Copy automatically","Play capture sound"].enumerated() {
  let y = CGFloat(254-i*68)
  label(title,72,y+3,19)
  (i == 1 ? NSColor.systemGreen : NSColor.lightGray).setFill()
  let offset: CGFloat = revised && i == 0 ? 76 : 0
  NSBezierPath(roundedRect:CGRect(x:628-offset,y:y,width:54,height:30),xRadius:15,yRadius:15).fill()
  NSColor.white.setFill(); NSBezierPath(ovalIn:CGRect(x:(i == 1 ? 654 : 630)-offset,y:y+2,width:26,height:26)).fill()
 }
 label("Send a sample to alex@example.test",54,52,16)
 image.unlockFocus()
 studio.add(image,name:revised ? "Revised preferences" : "Capture preferences",activeApp:revised ? "System Settings" : nil)
 if revised { return }
 studio.chooseTool(ElementPicker.tool)
 studio.elements.lock(CGRect(x:626.0/760,y:192.0/410,width:58.0/760,height:34.0/410))
 if magnified { studio.applyElement("plus.magnifyingglass"); studio.selectedMark = nil }
}
