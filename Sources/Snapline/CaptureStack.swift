import AppKit
import SwiftUI

enum StackFormat: String, CaseIterable {
 case separate = "Separate Images", combined = "Combined Image", feedback = "Agent Feedback"
}

// A stack holds references, never another copy of a capture. Edits made after adding
// a shot (especially redactions) must be reflected in the next paste.
@MainActor final class CaptureStack: NSObject, ObservableObject, NSWindowDelegate {
 @Published var ids: [UUID] = []
 @Published var format: StackFormat = .separate
 @Published var notes: [UUID:String] = [:]
 private(set) var panel: NSPanel?
 private var notice: NSPanel?
 var delivering = false
 var pendingInstructions: String?
 func pasted(_ sent: [UUID], instructions: String?) {
  let sentIDs = Set(sent)
  ids.removeAll { sentIDs.contains($0) }
  notes = notes.filter { !sentIDs.contains($0.key) }
  pendingInstructions = instructions
  dismissNotice()
 }

 func add(_ id: UUID) { if !ids.contains(id) { ids.append(id) } }
 func remove(_ id: UUID) {
  guard let index = ids.firstIndex(of:id) else { return }
  ids.remove(at:index); notes[id] = nil
  dismissNotice()
 }
 func toggle(_ id: UUID) { if ids.contains(id) { remove(id) } else { add(id) } }
 func move(_ id: UUID, by delta: Int) {
  guard let index = ids.firstIndex(of:id), ids.indices.contains(index + delta) else { return }
  ids.insert(ids.remove(at:index),at:index + delta)
 }
 func clear() { ids = []; notes = [:]; pendingInstructions = nil; dismissNotice() }

 private var screen: NSRect {
  let point = NSEvent.mouseLocation
  return (NSScreen.screens.first { NSMouseInRect(point,$0.frame,false) } ?? NSScreen.main)?.visibleFrame ?? NSRect(x:0,y:0,width:1200,height:800)
 }
 func close() { panel?.delegate = nil; panel?.orderOut(nil); panel = nil }
 func windowDidResignKey(_ notification: Notification) {
  if !CommandLine.arguments.contains("--screenshot") { close() }
 }
 func show(_ studio: Studio, recent: Bool, target: NSRunningApplication?) {
  close(); dismissNotice()
  let size = CGSize(width:700,height:studio.shots.count <= 3 ? 354 : 542)
  let frame = NSRect(x:screen.midX-size.width/2,y:screen.midY-size.height/2,width:size.width,height:size.height)
  let picker = MarkupPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
  picker.title = "Snapline Capture Stack"
  picker.isReleasedWhenClosed = false; picker.level = .floating; picker.hidesOnDeactivate = false
  picker.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
  picker.backgroundColor = .clear; picker.isOpaque = false; picker.hasShadow = true
  picker.contentView = NSHostingView(rootView:StackPicker(s:studio,stack:self,recent:recent,submit:{ [weak studio] in
   studio?.stack.close()
   studio?.deliverStack(to:target)
  },close:{ [weak self] in self?.close() },actionTitle:target != nil && AXIsProcessTrusted() ? "Paste" : "Copy"))
  picker.delegate = self; panel = picker
  picker.makeKeyAndOrderFront(nil)
 }

 func dismissNotice() { notice?.orderOut(nil); notice = nil }
 func notify(_ message: String, studio: Studio, showStack: Bool = false) {
  dismissNotice()
  studio.status = message
  let toast = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
  toast.isReleasedWhenClosed = false; toast.level = .floating; toast.hidesOnDeactivate = false
  toast.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
  toast.backgroundColor = .clear; toast.isOpaque = false; toast.hasShadow = true
  let captures = showStack ? ids.suffix(3).compactMap { id in studio.shots.first { $0.id == id } } : []
  let view = NSHostingView(rootView:Button { [weak studio] in
   studio?.openStack(recent:false)
  } label: {
   HStack(spacing:10) {
    if !captures.isEmpty {
     HStack(spacing:-22) {
      ForEach(captures) { shot in
       Image(nsImage:studio.stackThumbnail(shot)).resizable().scaledToFit().frame(width:44,height:32)
        .background(.black,in:RoundedRectangle(cornerRadius:4)).clipShape(RoundedRectangle(cornerRadius:4))
        .overlay(RoundedRectangle(cornerRadius:4).stroke(.white.opacity(0.5)))
      }
     }
    } else { Image(systemName:"square.stack") }
    Text(message).font(.system(size:13,weight:.medium)).frame(maxWidth:310,alignment:.leading).fixedSize(horizontal:false,vertical:true)
   }.padding(14).background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))
  }.buttonStyle(.plain).preferredColorScheme(.dark))
  toast.contentView = view; toast.setContentSize(view.fittingSize)
  toast.setFrameOrigin(NSPoint(x:screen.maxX-toast.frame.width-18,y:screen.minY+18))
  notice = toast; toast.orderFrontRegardless()
  DispatchQueue.main.asyncAfter(deadline:.now()+4) { [weak self,weak toast] in
   if self?.notice === toast { self?.dismissNotice() }
  }
 }
}

extension Studio {
 func stackThumbnail(_ shot: Shot) -> NSImage {
  let preview = thumbnail(shot)
  guard !shot.marks.isEmpty else { return preview }
  guard shot.size.width > 0, shot.size.height > 0,
        let pixels = preview.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return NSImage(size:NSSize(width:40,height:28)) }
  return render(NSImage(cgImage:pixels,size:shot.size),marks:shot.marks)
 }
 func addMarkupToStack() {
  guard markup != nil, let id = selected else { return }
  stack.add(id)
  finishMarkup()
  showStackCount()
 }
 func addSelectionToStack() {
  for shot in visibleCaptures where captureSelection.contains(shot.id) { stack.add(shot.id) }
  clearCaptureSelection()
  showStackCount()
 }
 func showStackCount() {
  let count = stack.ids.count
  let shortcut = shortcuts["PasteStack"].map { " · \($0.label) to paste" } ?? ""
  stack.notify("\(count) in Capture Stack\(shortcut)",studio:self,showStack:true)
 }
 private var externalApp: NSRunningApplication? {
  guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
  return app
 }
 func openStack(recent: Bool) {
  guard !capturing, markup == nil, !stack.delivering else { return }
  if stack.panel != nil { stack.close(); return }
  finishNote(); dismissPreview()
  stack.show(self,recent:recent || stack.ids.isEmpty,target:externalApp)
 }
 func pasteStack() {
  guard !capturing, markup == nil, !stack.delivering else { return }
  if stack.ids.isEmpty { openStack(recent:true); return }
  guard stack.panel == nil else { return }
  deliverStack(to:externalApp)
 }
 var stackShots: [Shot] {
  let lookup = Dictionary(uniqueKeysWithValues:shots.map { ($0.id,$0) })
  return stack.ids.compactMap { lookup[$0] }
 }
 func stackPrompt(_ captures: [Shot]) -> String {
  StackOutput.prompt(captures.map { ($0.name,$0.marks,stack.notes[$0.id] ?? "") })
 }
 func copyStackInstructions() {
  finishNote()
  let captures = stackShots
  let text = captures.isEmpty ? stack.pendingInstructions : stackPrompt(captures)
  guard let text else { return }
  clipboardRequest = UUID()
  NSPasteboard.general.clearContents()
  let copied = NSPasteboard.general.setString(text,forType:.string)
  stack.notify(copied ? "Stack instructions copied" : "Could not copy stack instructions",studio:self)
 }
 func deliverStack(to target: NSRunningApplication?) {
  guard !stack.delivering, !stack.ids.isEmpty else { return }
  finishNote(); dismissPreview(); stack.dismissNotice()
  let captures = stackShots
  guard captures.count == stack.ids.count else { stack.notify("A capture is missing. Review the stack.",studio:self); return }
  // Bound the simultaneously retained RGBA bitmaps before asking the renderer to allocate them.
  var remainingPixels: CGFloat = 128 * 1024 * 1024
  var images: [NSImage] = []
  for shot in captures {
   guard let image = autoreleasepool(invoking:{ () -> NSImage? in
    guard let source = shot.detachedImage, source.size.width > 0 else { return nil }
    let scale = CGFloat(source.representations.first?.pixelsWide ?? 0) / source.size.width
    let size = noteLayout(source.size,marks:shot.marks).canvas
    remainingPixels -= ceil(size.width * scale) * ceil(size.height * scale)
    guard remainingPixels >= 0 else { return nil }
    return render(source,marks:shot.marks)
   }) else {
    if remainingPixels < 0 { stack.notify("Stack too large. Try pasting fewer captures at once.",studio:self); return }
    stack.notify("Could not load \(shot.name). Nothing was pasted.",studio:self); return
   }
   images.append(image)
  }
  if stack.format == .combined {
   guard let sheet = StackOutput.combined(images) else {
    stack.notify("Could not combine these captures.",studio:self); return
   }
   images = [sheet]
  }
  let prompt = stack.format == .feedback ? stackPrompt(captures) : nil
  let token = UUID(); clipboardRequest = token; stack.delivering = true
  let ids = stack.ids
  var sent = false
  StackPaste.deliver(images,prompt:prompt,to:target,isCurrent:{ [weak self] in
   self?.clipboardRequest == token && (sent || self?.stack.ids == ids)
  },didPaste:{ [weak self] in
   sent = true
   self?.stack.pasted(ids,instructions:prompt)
  }) { [weak self] message in
   guard let self else { return }
   self.stack.delivering = false
   if self.clipboardRequest == token { self.stack.notify(message,studio:self) }
  }
 }
}
