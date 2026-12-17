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
   let found = await Task.detached(priority:.userInitiated) { ElementDetection.candidates(in:image) }.value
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
  preview = rect; locked = true; message = ""
 }
 func unlock() {
  locked = false; preview = nil; pointer = nil; message = ""
 }
 func cycle(_ delta: Int) {
  guard let preview else { self.preview = boxes.first; return }
  if pointer == nil { pointer = CGPoint(x:preview.midX,y:preview.midY) }
  let nested = boxes.filter { $0.contains(pointer ?? .zero) }
  guard let i = nested.firstIndex(of:preview) else { return }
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
 func applyElement(_ action: String) {
  guard let rect = elements.preview, elements.locked, let image else { return }
  if action == "plus.magnifyingglass" {
   let bounds = CGRect(origin:.zero,size:image.size)
   let region = CGRect(x:rect.minX*bounds.width,y:(1-rect.maxY)*bounds.height,width:rect.width*bounds.width,height:rect.height*bounds.height)
   guard Magnifier.inset(for:region,bounds:bounds) != nil else {
    elements.message = "Select a smaller detail to magnify"; return
   }
  }
  let note = action == "number.circle"
  let start = note ? CGPoint(x:rect.midX,y:rect.midY) : rect.origin
  let end = note ? start : CGPoint(x:rect.maxX,y:rect.maxY)
  let number = marks.filter { $0.tool == "number.circle" }.count+1
  let mark = Mark(tool:action,start:start,end:end,text:note ? String(number) : "",tint:NSColor(color),width:lineWidth)
  chooseTool("cursorarrow")
  commit(marks+[mark]); selectedMark = mark.id
  if note { beginNote(mark) }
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
   guard elements.locked, let key = event.charactersIgnoringModifiers?.lowercased(),
         let action = ElementOverlay.actions.first(where: { $0.key == key }) else { return false }
   applyElement(action.icon)
  }
  return true
 }
}

struct ElementOverlay: View {
 let studio: Studio
 @ObservedObject var picker: ElementPicker
 let size: CGSize
 @State private var manual: CGRect?
 static let actions = [("rectangle","Outline","r"),("number.circle","Note","n"),("plus.magnifyingglass","Magnify","m"),("flashlight.on.fill","Spotlight","s"),("drop.halffull","Redact","x")] as [(icon:String,title:String,key:String)]
 private func unit(_ p: CGPoint) -> CGPoint {
  CGPoint(x:min(1,max(0,p.x/size.width)),y:min(1,max(0,p.y/size.height)))
 }
 private var drag: some Gesture {
  DragGesture(minimumDistance:0).onChanged { value in
   let a = unit(value.startLocation), b = unit(value.location)
   if abs(value.translation.width) >= 3 && abs(value.translation.height) >= 3 {
    manual = CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
   } else { manual = nil }
  }.onEnded { value in
   defer { manual = nil }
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
 private func controls(_ rect: CGRect) -> some View {
  VStack(spacing:3) {
   HStack(spacing:2) {
    ForEach(Self.actions,id:\.icon) { action in
     DockButton(icon:action.icon,title:"\(action.title) (\(action.key.uppercased()))") { studio.applyElement(action.icon) }
    }
    DockButton(icon:"square.stack",title:"Cycle nested elements (Tab)") { picker.cycle(1) }
    DockButton(icon:"xmark",title:"Clear selection (Esc)") { picker.unlock() }
   }
   Text(picker.message.isEmpty ? "\(Int((rect.width*picker.pixels.width).rounded())) × \(Int((rect.height*picker.pixels.height).rounded())) px" : picker.message)
    .font(.caption).monospacedDigit()
  }.padding(5).background(.regularMaterial,in:RoundedRectangle(cornerRadius:10)).shadow(radius:4).fixedSize()
 }
 var body: some View {
  ZStack(alignment:.topLeading) {
   Color.clear.contentShape(Rectangle()).gesture(drag).onContinuousHover { phase in
    if case .active(let point) = phase { picker.hover(unit(point)) }
    else { picker.hover(nil) }
   }
   if let box = manual ?? picker.preview {
    let r = box.applying(CGAffineTransform(scaleX:size.width,y:size.height))
    Rectangle().fill(Color.accentColor.opacity(0.10))
     .overlay(Rectangle().stroke(.white,lineWidth:3)).overlay(Rectangle().stroke(Color.accentColor,lineWidth:2))
     .frame(width:r.width,height:r.height).position(x:r.midX,y:r.midY).allowsHitTesting(false)
    if picker.locked && manual == nil {
     controls(box).position(x:max(min(126,size.width/2),min(size.width-126,r.midX)),
                            y:r.maxY+70 <= size.height ? r.maxY+38 : max(32,r.minY-38))
    }
   } else {
    Text(picker.scanning ? "Finding elements…  Drag to select manually" : picker.boxes.isEmpty ? "Drag to select a region" : "Point at an element or drag a region")
     .font(.caption).padding(6).background(.regularMaterial,in:Capsule()).padding(6).allowsHitTesting(false)
   }
  }.frame(width:size.width,height:size.height)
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
 picker.cycle(1)
 guard picker.preview?.width == 0.4 else { return false }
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
 return studio.marks.count == 1
}

// A stable, entirely local target for editor and Quick Markup screenshot checks.
@MainActor func elementDemo(_ studio: Studio, magnified: Bool) {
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
  NSBezierPath(roundedRect:CGRect(x:628,y:y,width:54,height:30),xRadius:15,yRadius:15).fill()
  NSColor.white.setFill(); NSBezierPath(ovalIn:CGRect(x:i == 1 ? 654 : 630,y:y+2,width:26,height:26)).fill()
 }
 label("Send a sample to alex@example.test",54,52,16)
 image.unlockFocus()
 studio.add(image,name:"Capture preferences")
 studio.chooseTool(ElementPicker.tool)
 studio.elements.lock(CGRect(x:626.0/760,y:192.0/410,width:58.0/760,height:34.0/410))
 if magnified { studio.applyElement("plus.magnifyingglass"); studio.selectedMark = nil }
}
