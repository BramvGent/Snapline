import SwiftUI

struct Proposal: Codable, Equatable, Sendable {
 enum Kind: String, Codable, CaseIterable {
  case comment = "Comment", move = "Move", resize = "Resize", remove = "Remove", replace = "Replace Text"
 }
 var kind: Kind = .comment
 var x = 0, y = 0
 var replacement = ""

 static func direction(_ x: Int, _ y: Int) -> String {
  var parts: [String] = []
  if x != 0 { parts.append("\(x.magnitude) pt " + (x < 0 ? "left" : "right")) }
  if y != 0 { parts.append("\(y.magnitude) pt " + (y < 0 ? "up" : "down")) }
  return parts.joined(separator:" and ")
 }
 var instruction: String {
  switch kind {
  case .comment: return ""
  case .move: return "Move the selected element \(Self.direction(x,y)). Keep its size."
  case .resize: return "Resize to \(x) × \(y) pt. Keep the top-left corner fixed."
  case .remove: return "Remove the selected element."
  case .replace: return "Replace the selected text with “\(replacement)”."
  }
 }
 func destination(_ source: CGRect) -> CGRect {
  switch kind {
  case .move: return source.offsetBy(dx:CGFloat(x),dy:CGFloat(y))
  case .resize: return CGRect(origin:source.origin,size:CGSize(width:x,height:y))
  default: return source
  }
 }
 func valid(_ source: CGRect, in size: CGSize) -> Bool {
  let bounds = CGRect(origin:.zero,size:size)
  guard !source.isEmpty, bounds.contains(source), bounds.contains(destination(source)) else { return false }
  switch kind {
  case .move: return x != 0 || y != 0
  case .resize: return x > 0 && y > 0
  case .replace: return !replacement.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
  case .remove: return true
  case .comment: return false
  }
 }
}

@MainActor struct ProposalBase {
 let image: NSImage
 let source: CGRect
 let masks: [CGRect]
 let fill: NSColor?

 init?(_ studio: Studio, target: FeedbackTarget) {
  guard !studio.isPrivate, studio.privateDraft == nil, studio.selected == target.capture,
        let original = studio.image, original.size == target.size,
        let region = AgentFeedback.region(for:target.mark,size:target.size) else { return nil }
  let size = target.size
  let scale = CGAffineTransform(scaleX:size.width,y:size.height)
  let box = region.applying(scale)
  let privacy = studio.marks.filter { ["drop.halffull","aqi.medium","squareshape.split.3x3","rectangle.fill"].contains($0.tool) }
  masks = privacy.map { MarkGeometry(mark:$0,image:size).area }
  source = box
  let clean = studio.render(original,marks:privacy)
  image = clean
  guard let bitmap = clean.representations.first as? NSBitmapImageRep else { return nil }
  fill = Self.border(bitmap,box:box)
 }

 // Sample outside all four edges. Reject textured or transparent surrounds.
 static func border(_ rep: NSBitmapImageRep, box: CGRect) -> NSColor? {
  let sx = CGFloat(rep.pixelsWide)/rep.size.width, sy = CGFloat(rep.pixelsHigh)/rep.size.height
  let r = box.applying(CGAffineTransform(scaleX:sx,y:sy)).integral
  var first: NSColor?
  for i in 0...16 {
   let x = r.minX + r.width * CGFloat(i)/16, y = r.minY + r.height * CGFloat(i)/16
   for (u,v) in [(x,r.minY-1),(x,r.maxY),(r.minX-1,y),(r.maxX,y)] {
    guard u >= 0, v >= 0, u < CGFloat(rep.pixelsWide), v < CGFloat(rep.pixelsHigh),
          let c = rep.colorAt(x:Int(u),y:Int(v))?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.99 else { return nil }
    if let a = first {
     if abs(a.redComponent-c.redComponent) > 0.025 || abs(a.greenComponent-c.greenComponent) > 0.025 ||
        abs(a.blueComponent-c.blueComponent) > 0.025 { return nil }
    } else { first = c }
   }
  }
  return first
 }

 func allowed(_ edit: Proposal) -> Bool {
  edit.valid(source,in:image.size) && !masks.contains { $0.intersects(source) || $0.intersects(edit.destination(source)) }
 }

 func preview(_ edit: Proposal) -> NSImage? {
  guard allowed(edit), let rep = image.representations.first as? NSBitmapImageRep,
        let out = rep.copy() as? NSBitmapImageRep, let context = NSGraphicsContext(bitmapImageRep:out) else { return nil }
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  NSGraphicsContext.current = context
  func flip(_ rect: CGRect) -> CGRect { CGRect(x:rect.minX,y:image.size.height-rect.maxY,width:rect.width,height:rect.height) }
  let from = flip(source), to = flip(edit.destination(source))
  if let fill {
   fill.setFill(); from.fill()
   switch edit.kind {
   case .move,.resize: image.draw(in:to,from:from,operation:.copy,fraction:1)
   case .replace:
    let color: NSColor = fill.brightnessComponent > 0.6 ? .black : .white
    var font = NSFont.systemFont(ofSize:max(1,to.height*0.75))
    let label = edit.replacement as NSString
    let width = label.size(withAttributes:[.font:font]).width
    if width > to.width { font = .systemFont(ofSize:font.pointSize*to.width/width) }
    NSBezierPath(rect:to).addClip()
    label.draw(at:CGPoint(x:to.minX,y:to.midY-label.size(withAttributes:[.font:font]).height/2),withAttributes:[.font:font,.foregroundColor:color])
   default: break
   }
  } else {
   NSColor.systemOrange.setStroke()
   let path = NSBezierPath(rect:to); path.lineWidth = 2; path.stroke()
   if edit.kind == .remove { path.move(to:to.origin); path.line(to:CGPoint(x:to.maxX,y:to.maxY)); path.stroke() }
  }
  let result = NSImage(size:image.size); result.addRepresentation(out)
  return result
 }
}

struct ProposalEditor: View {
 @ObservedObject var s: Studio
 let target: FeedbackTarget
 @Binding var draft: String
 @State private var edit: Proposal
 @State private var base: ProposalBase?
 @State private var preview: NSImage?
 @State private var mode = 0
 @State private var split = 0.5
 @State private var origin: Proposal?
 @State private var status = ""
 @State private var peek = false
 @State private var prepared: Data?
 @State private var preparing = false
 private struct PreviewKey: Equatable { let edit: Proposal; let note: String; let preview: ObjectIdentifier? }
 @State private var monitor: Any?
 init(s: Studio,target: FeedbackTarget,draft: Binding<String>) {
  self.s = s; self.target = target; _draft = draft
  _edit = State(initialValue:target.mark.proposal ?? Proposal())
 }
 private var comment: String { draft.trimmingCharacters(in:.whitespacesAndNewlines) }
 private var valid: Bool { edit.kind == .comment ? !comment.isEmpty : base?.allowed(edit) == true }
 var body: some View {
  VStack(alignment:.leading,spacing:12) {
   Picker("Change",selection:$edit.kind) {
    ForEach(Proposal.Kind.allCases,id:\.self) { Text($0.rawValue).tag($0) }
   }.pickerStyle(.segmented).labelsHidden()
   if edit.kind != .comment {
    if let base {
     controls(base)
     stage(base)
     if mode == 1 { Slider(value:$split,in:0...1).accessibilityLabel("Comparison divider") }
     if !valid {
      Text("Choose a nonempty change inside the capture, clear of privacy masks.").foregroundStyle(.secondary)
     } else if base.fill == nil {
      Text("Uneven background. The proposal shows an outline only.").foregroundStyle(.secondary)
     } else {
      Text(edit.kind == .move ? "Drag the preview to move. Hold Space to see the original." : "Approximate preview. Hold Space to see the original.").foregroundStyle(.secondary)
     }
    } else { Text("Preview unavailable for this selection.") }
   }
   TextField(edit.kind == .comment ? "Describe the change" : "Optional note",text:$draft,axis:.vertical)
    .lineLimit(2...4).textFieldStyle(.roundedBorder)
   if !status.isEmpty { Text(status).font(.callout) }
   HStack {
    if target.mark.feedback != nil { Button("Remove Instruction",role:.destructive) { s.saveFeedback(target,text:nil) } }
    if edit.kind != .comment {
     Button(preparing ? "Preparing…" : "Copy Comparison") { copyComparison() }.disabled(!valid || prepared == nil)
    }
    Spacer()
    Button("Cancel") { s.feedbackTarget = nil }.keyboardShortcut(.cancelAction)
    Button("Save Instruction") { s.saveFeedback(target,text:comment,proposal:edit.kind == .comment ? nil : edit) }
     .keyboardShortcut(.defaultAction).disabled(!valid)
   }
  }
  .onAppear {
   base = ProposalBase(s,target:target)
   refresh()
   monitor = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp]) { event in
    guard event.keyCode == 49, !(NSApp.keyWindow?.firstResponder is NSTextView),
          event.modifierFlags.intersection([.command,.option,.control]).isEmpty else { return event }
    peek = event.type == .keyDown
    return nil
   }
  }
  .onReceive(NotificationCenter.default.publisher(for:NSWindow.didResignKeyNotification)) { _ in peek = false }
  .onDisappear { if let monitor { NSEvent.removeMonitor(monitor) } }
  .onChange(of:edit.kind) { kind in
   if kind == .resize, let base { edit.x = Int(base.source.width.rounded()); edit.y = Int(base.source.height.rounded()) }
   else { edit.x = 0; edit.y = 0 }
  }
  .onChange(of:edit) { _ in refresh() }
  .onChange(of:draft) { _ in status = ""; prepared = nil }
  .task(id:PreviewKey(edit:edit,note:comment,preview:preview.map(ObjectIdentifier.init))) {
   prepared = nil
   preparing = false
   guard let base, let preview, valid else { return }
   preparing = true
   do { try await Task.sleep(nanoseconds:140_000_000) } catch { return }
   guard !Task.isCancelled, self.preview === preview else { return }
   guard let pair = StackOutput.combined([base.image,preview],labels:["Original",base.fill == nil ? "Proposed outline" : "Proposed"],
                                         caption:instruction),
         let cg = (pair.representations.first as? NSBitmapImageRep)?.cgImage else {
    preparing = false; status = "Comparison unavailable. Try a shorter note."; return
   }
   let data = await Task.detached(priority:.userInitiated) {
    NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])
   }.value
   guard !Task.isCancelled else { return }
   preparing = false; prepared = data
   if data == nil { status = "Could not encode comparison." }
  }
  .onChange(of:s.marks) { _ in s.feedbackTarget = nil }
 }
 private func refresh() { status = ""; prepared = nil; preview = base?.preview(edit) }
 @ViewBuilder private func controls(_ base: ProposalBase) -> some View {
  HStack {
   if edit.kind == .move || edit.kind == .resize {
    Text(edit.kind == .move ? "ΔX" : "Width")
    TextField("Horizontal",value:$edit.x,format:.number).frame(width:64)
    Text(edit.kind == .move ? "ΔY" : "Height")
    TextField("Vertical",value:$edit.y,format:.number).frame(width:64)
    Text("pt")
   } else if edit.kind == .replace {
    TextField("Replacement text",text:$edit.replacement)
   }
   Spacer()
   Picker("Preview",selection:$mode) {
    Text("After").tag(0); Text("Slider").tag(1); Text("Pair").tag(2); Text("Changes").tag(3)
   }.labelsHidden().pickerStyle(.segmented).frame(width:260)
  }
 }
 private func stage(_ base: ProposalBase) -> some View {
  GeometryReader { proxy in
   let size = base.image.size
   let scale = min(proxy.size.width / size.width / (mode == 2 ? 2 : 1),proxy.size.height / size.height)
   let w = size.width*scale, h = size.height*scale
   HStack(spacing:0) {
    if mode == 2 { Image(nsImage:base.image).resizable().frame(width:w,height:h) }
    ZStack(alignment:.leading) {
     Image(nsImage:peek ? base.image : preview ?? base.image).resizable()
     if mode == 1 {
      Image(nsImage:base.image).resizable().mask(alignment:.leading) { Rectangle().frame(width:w*split) }
      Rectangle().fill(.white).frame(width:2).offset(x:w*split)
     }
     if !peek && (mode == 3 || preview == nil) {
      let r = base.source, d = edit.destination(r)
      Rectangle().stroke(.orange,style:StrokeStyle(lineWidth:2,dash:[4,3])).frame(width:r.width*scale,height:r.height*scale).offset(x:r.minX*scale)
       .offset(y:(r.midY-size.height/2)*scale)
      if preview != nil {
       Rectangle().stroke(.blue,lineWidth:2).frame(width:d.width*scale,height:d.height*scale).offset(x:d.minX*scale,y:(d.midY-size.height/2)*scale)
      }
     }
    }.frame(width:w,height:h).clipped().contentShape(Rectangle())
     .gesture(DragGesture().onChanged { value in
      guard edit.kind == .move, scale > 0 else { return }
      let start = origin ?? edit
      origin = start
      edit.x = Int(min(size.width-base.source.maxX,max(-base.source.minX,CGFloat(start.x)+value.translation.width/scale)).rounded())
      edit.y = Int(min(size.height-base.source.maxY,max(-base.source.minY,CGFloat(start.y)+value.translation.height/scale)).rounded())
     }.onEnded { _ in origin = nil })
   }.frame(maxWidth:.infinity,maxHeight:.infinity)
  }.frame(height:245).background(Color.secondary.opacity(0.08))
 }
 private var instruction: String { edit.instruction + (comment.isEmpty ? "" : " " + comment) }
 private func copyComparison() {
  guard s.feedbackTarget?.id == target.id, s.selected == target.capture, !s.isPrivate, s.privateDraft == nil,
        let png = prepared else { return }
  let item = NSPasteboardItem()
  guard item.setData(png,forType:.png) else { status = "Could not prepare comparison."; return }
  s.clipboardRequest = UUID()
  NSPasteboard.general.clearContents()
  if NSPasteboard.general.writeObjects([item]) {
   s.markupAutoCopy = false
   status = "Copied comparison and instruction."
  } else { status = "Could not copy comparison." }
 }
}

@MainActor func proposalSelfTest() -> Bool {
 for scale in [1,2] {
  let size = CGSize(width:320,height:180)
  func fixture(_ delta: Int, duplicate: Bool = false) -> NSImage {
   let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:320*scale,pixelsHigh:180*scale,bitsPerSample:8,
    samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
   bitmap.size = size
   NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
   NSColor.white.setFill(); CGRect(origin:.zero,size:size).fill()
   NSColor.black.setFill()
   for x in duplicate ? [100+delta,210] : [100+delta] {
    CGRect(x:x,y:110,width:40,height:20).fill()
    NSColor.white.setFill(); CGRect(x:x+5,y:115,width:6,height:8).fill(); NSColor.black.setFill()
   }
   NSGraphicsContext.restoreGraphicsState()
   let image = NSImage(size:size); image.addRepresentation(bitmap); return image
  }
  let s = Studio()
  s.add(fixture(0),name:"Test")
  let mark = Mark(tool:"rectangle",start:CGPoint(x:96.0/320,y:45.0/180),end:CGPoint(x:144.0/320,y:75.0/180))
  s.editFeedback(mark,newRegion:true)
  let move = Proposal(kind:.move,x:-24)
  guard let target = s.feedbackTarget, let base = ProposalBase(s,target:target), base.fill != nil,
        let preview = base.preview(move), let rep = preview.representations.first as? NSBitmapImageRep,
        let original = base.image.representations.first as? NSBitmapImageRep,
        let a = original.cgImage, let b = rep.cgImage,
        let pair = StackOutput.combined([base.image,preview],labels:["Original","Proposed"],caption:move.instruction),
        Studio.pngData(pair) != nil,
        rep.colorAt(x:80*scale,y:60*scale)?.usingColorSpace(.deviceRGB)?.redComponent ?? 1 < 0.1,
        original.colorAt(x:80*scale,y:60*scale)?.usingColorSpace(.deviceRGB)?.redComponent ?? 0 > 0.9,
        MoveReview.measure(a,b,size:size,source:base.source,edit:move)?.contains("Matches request") == true,
        let revision = fixture(-16).cgImage(forProposedRect:nil,context:nil,hints:nil),
        MoveReview.measure(a,revision,size:size,source:base.source,edit:move)?.contains("8 pt left") == true,
        let duplicate = fixture(-16,duplicate:true).cgImage(forProposedRect:nil,context:nil,hints:nil),
        MoveReview.measure(a,duplicate,size:size,source:base.source,edit:move) == nil,
        base.preview(Proposal(kind:.move,x:-200)) == nil,
        base.preview(Proposal(kind:.remove)) != nil, base.preview(Proposal(kind:.replace,replacement:"Save")) != nil,
        base.preview(Proposal(kind:.resize,x:55,y:20)) != nil else { print("Proposal pixels failed at",scale); return false }
  s.saveFeedback(target,text:"Align.",proposal:move)
  guard let saved = s.marks.first, let data = try? JSONEncoder().encode(HistoryMark(saved)),
        let restored = try? JSONDecoder().decode(HistoryMark.self,from:data),
        restored.mark?.proposal == move, ReviewItem.outstanding(s.shots[0]).contains("24 pt left") else { return false }
  let revisionID = UUID()
  s.review(mark.id,on:target.capture,revision:revisionID,state:.resolved)
  guard ReviewItem.list(s.shots[0],revision:revisionID).first?.state == .resolved,
        ReviewItem.list(s.shots[0],revision:UUID()).first?.state == .open else { return false }
  s.undo(); guard s.marks.isEmpty else { return false }; s.redo()
  guard s.marks.first?.proposal == move else { return false }
  s.commit(s.marks + [Mark(tool:"drop.halffull",start:CGPoint(x:0.23,y:0.26),end:CGPoint(x:0.28,y:0.4))])
  guard let masked = ProposalBase(s,target:target), masked.preview(move) == nil else { return false }
 }
 return true
}
