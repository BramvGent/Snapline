import AppKit
import SwiftUI

enum StackFormat: String, CaseIterable {
 case separate = "Separate Images", combined = "Combined Image", feedback = "Agent Feedback"
}

// Keep only small rendered thumbnails. A new source or a change to any mark
// invalidates the preview, including when a crop is replaced at the same size.
private final class MarkedPreview {
 weak var source: NSImage?
 let size: CGSize
 let marks: [Mark]
 let image: NSImage
 init(_ source: NSImage, _ shot: Shot, _ image: NSImage) {
  self.source = source; size = shot.size; marks = shot.marks; self.image = image
 }
}

// A stack holds references, never another copy of a capture. Edits made after adding
// a shot (especially redactions) must be reflected in the next paste.
@MainActor final class CaptureStack: NSObject, ObservableObject, NSWindowDelegate {
 @Published var ids: [UUID] = []
 @Published var format: StackFormat = .separate
 @Published var includeDetails = false
 @Published var notes: [UUID:String] = [:]
 private(set) var panel: NSPanel?
 private var notice: NSPanel?
 var delivering = false
 fileprivate let previews: NSCache<NSUUID,MarkedPreview> = {
  let cache = NSCache<NSUUID,MarkedPreview>()
  cache.countLimit = 48; cache.totalCostLimit = 24 * 1024 * 1024
  return cache
 }()

 // A paste request can succeed even when a destination accepts just one item.
 // Keep references and user-authored instructions in memory, never old pixels
 // or generated OCR/annotation text. Consume on restore or expire after 10 min.
 private struct Recovery {
  let token = UUID()
  let expires = Date().addingTimeInterval(600)
  let ids: [UUID]
  let notes: [UUID:String]
  let format: StackFormat
  let includeDetails: Bool
 }
 @Published private var recovery: Recovery?
 var hasRecovery: Bool { recovery.map { $0.expires > Date() } ?? false }
 var canRestore: Bool { ids.isEmpty && hasRecovery && !delivering }
 var hasPendingInstructions: Bool { hasRecovery && recovery?.format == .feedback }
 fileprivate var lastIncludesDetails: Bool { hasRecovery && recovery?.includeDetails == true }
 fileprivate var lastIDs: [UUID] { hasRecovery ? recovery?.ids ?? [] : [] }
 fileprivate var lastNotes: [UUID:String] { hasRecovery ? recovery?.notes ?? [:] : [:] }
 @discardableResult func restore() -> Bool {
  guard canRestore, let saved = recovery else { return false }
  recovery = nil
  ids = saved.ids; notes = saved.notes; format = saved.format; includeDetails = saved.includeDetails
  dismissNotice()
  return true
 }
 func pasted(_ sent: [UUID], instructions: String?) {
  guard !sent.isEmpty else { return }
  let sentIDs = Set(sent)
  let saved = Recovery(ids:sent,notes:notes.filter { sentIDs.contains($0.key) },
                       format:instructions == nil ? format : .feedback,includeDetails:includeDetails)
  recovery = saved
  // Capture the token only so clearing history releases the content immediately.
  DispatchQueue.main.asyncAfter(deadline:.now()+600) { [weak self, token = saved.token] in
   if self?.recovery?.token == token { self?.recovery = nil }
  }
  ids.removeAll { sentIDs.contains($0) }
  if ids.isEmpty { includeDetails = false }
  notes = notes.filter { !sentIDs.contains($0.key) }
  dismissNotice()
 }

 func add(_ id: UUID) { if !ids.contains(id) { ids.append(id) } }
 func remove(_ id: UUID) {
  // A deleted capture can invalidate references in every instruction.
  previews.removeObject(forKey:id as NSUUID)
  if recovery?.ids.contains(id) == true { recovery = nil; dismissNotice() }
  deselect(id)
 }
 private func deselect(_ id: UUID) {
  guard let index = ids.firstIndex(of:id) else { return }
  ids.remove(at:index); notes[id] = nil
  if ids.isEmpty { includeDetails = false }
  dismissNotice()
 }
 func toggle(_ id: UUID) { if ids.contains(id) { deselect(id) } else { add(id) } }
 func move(_ id: UUID, by delta: Int) {
  guard let index = ids.firstIndex(of:id), ids.indices.contains(index + delta) else { return }
  ids.insert(ids.remove(at:index),at:index + delta)
 }
 func move(_ id: UUID, to target: UUID) {
  guard let from = ids.firstIndex(of:id), let to = ids.firstIndex(of:target), from != to else { return }
  move(id,by:to-from)
 }
 func clear() { ids = []; notes = [:]; includeDetails = false; recovery = nil; previews.removeAllObjects(); dismissNotice() }

 private var screen: NSRect {
  let point = NSEvent.mouseLocation
  return (NSScreen.screens.first { NSMouseInRect(point,$0.frame,false) } ?? NSScreen.main)?.visibleFrame ?? NSRect(x:0,y:0,width:1200,height:800)
 }
 func close() { panel?.delegate = nil; panel?.orderOut(nil); panel = nil }
 func windowDidResignKey(_ notification: Notification) {
  if !CommandLine.arguments.contains("--screenshot") { close() }
 }
 func show(_ studio: Studio, recent: Bool, target: NSRunningApplication?, preview: Bool = false) {
  close(); dismissNotice()
  let size = CGSize(width:700,height:studio.shots.count <= 3 && format != .feedback ? 354 : min(542,screen.height-24))
  let frame = NSRect(x:screen.midX-size.width/2,y:screen.midY-size.height/2,width:size.width,height:size.height)
  let picker = MarkupPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
  picker.title = "Snapline Capture Stack"
  picker.isReleasedWhenClosed = false; picker.level = .floating; picker.hidesOnDeactivate = false
  picker.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
  picker.backgroundColor = .clear; picker.isOpaque = false; picker.hasShadow = true
  picker.contentView = NSHostingView(rootView:StackPicker(s:studio,stack:self,recent:recent,preview:preview,submit:{ [weak studio] in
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
  let offerRestore = canRestore && !showStack
  let view = NSHostingView(rootView:Button { [weak studio] in
   if offerRestore { studio?.restoreStack() } else { studio?.openStack(recent:false) }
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
    VStack(alignment:.leading,spacing:4) {
     Text(message).font(.system(size:13,weight:.medium)).frame(maxWidth:310,alignment:.leading).fixedSize(horizontal:false,vertical:true)
     if offerRestore { Label("Restore Last Stack",systemImage:"arrow.uturn.backward").font(.callout).foregroundStyle(.secondary) }
    }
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
 private var stackAllowed: Bool { !isPrivate && privateDraft == nil }
 func stackThumbnail(_ shot: Shot) -> NSImage {
  let preview = thumbnail(shot)
  let key = shot.id as NSUUID
  guard !shot.marks.isEmpty else { stack.previews.removeObject(forKey:key); return preview }
  if let cached = stack.previews.object(forKey:key), cached.source === preview,
     cached.size == shot.size, cached.marks == shot.marks { return cached.image }
  guard shot.size.width > 0, shot.size.height > 0,
        let pixels = preview.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return NSImage(size:NSSize(width:40,height:28)) }
  let image = render(NSImage(cgImage:pixels,size:shot.size),marks:shot.marks)
  if let rep = image.representations.first {
   stack.previews.setObject(MarkedPreview(preview,shot,image),forKey:key,cost:rep.pixelsWide * rep.pixelsHigh * 4)
  }
  return image
 }
 func addMarkupToStack() {
  guard stackAllowed, markup != nil, let id = selected else { return }
  stack.add(id)
  finishMarkup()
  showStackCount()
 }
 func addSelectionToStack() {
  guard stackAllowed else { return }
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
  guard stackAllowed, !capturing, markup == nil, !stack.delivering else { return }
  if stack.panel != nil { stack.close(); return }
  finishNote(); dismissPreview()
  stack.show(self,recent:recent || stack.ids.isEmpty,target:externalApp)
 }
 // One-shot preview does not request Accessibility or synthesize keystrokes.
 // Keep other collected captures and their order visible for review.
 func previewFeedback() {
  guard stackAllowed, !capturing, !stack.delivering, let id = selected else { return }
  finishNote(); dismissPreview()
  if markup != nil {
   markupAutoCopy = false
   finishMarkup()
  }
  stack.add(id)
  stack.format = .feedback
  stack.show(self,recent:false,target:nil,preview:true)
 }
 func restoreStack() {
  guard stackAllowed, !capturing, markup == nil, stack.restore() else { return }
  if stack.panel == nil { openStack(recent:false) }
 }
 func pasteStack() {
  guard stackAllowed, !capturing, markup == nil, !stack.delivering else { return }
  if stack.ids.isEmpty { openStack(recent:true); return }
  guard stack.panel == nil else { return }
  deliverStack(to:externalApp)
 }
 var stackShots: [Shot] {
  let lookup = Dictionary(uniqueKeysWithValues:shots.map { ($0.id,$0) })
  return stack.ids.compactMap { lookup[$0] }
 }
 func stackPrompt(_ captures: [Shot]) -> String {
  AgentFeedback.prompt(captures,notes:stack.notes,includeDetails:stack.format == .feedback && stack.includeDetails)
 }
 func copyStackInstructions() {
  guard stackAllowed else { return }
  finishNote()
  let captures = stackShots
  let text: String
  if captures.isEmpty {
   guard stack.hasPendingInstructions else { return }
   let lookup = Dictionary(uniqueKeysWithValues:shots.map { ($0.id,$0) })
   let last = stack.lastIDs.compactMap { lookup[$0] }
   guard last.count == stack.lastIDs.count, !last.isEmpty else { return }
   let notes = stack.lastNotes
   text = AgentFeedback.prompt(last,notes:notes,includeDetails:stack.lastIncludesDetails)
  } else { text = stackPrompt(captures) }
  clipboardRequest = UUID()
  NSPasteboard.general.clearContents()
  let copied = NSPasteboard.general.setString(text,forType:.string)
  stack.notify(copied ? "Stack instructions copied" : "Could not copy stack instructions",studio:self)
 }
 func deliverStack(to target: NSRunningApplication?) {
  guard stackAllowed, !stack.delivering, !stack.ids.isEmpty else { return }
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
  if stack.format == .feedback && stack.includeDetails {
   let counts = captures.map { AgentFeedback.changes(in:$0).count }
   guard counts.reduce(0,+) <= AgentFeedback.maxDetails else {
    stack.notify("Too many close-ups. Uncheck Include Close-ups or select fewer images.",studio:self)
    return
   }
   for (shot,count) in zip(captures,counts) where count > 0 {
    let details = autoreleasepool { feedbackImages(shot) }
    guard details.count == count else {
     stack.notify("Couldn’t render a close-up. Uncheck Include Close-ups or adjust the marked region.",studio:self)
     return
    }
    for detail in details {
     guard let rep = detail.representations.first else { stack.notify("A close-up is missing.",studio:self); return }
     remainingPixels -= CGFloat(rep.pixelsWide)*CGFloat(rep.pixelsHigh)
     guard remainingPixels >= 0 else { stack.notify("Stack too large. Try fewer images.",studio:self); return }
     images.append(detail)
    }
   }
  }
  let prompt = stack.format == .feedback ? stackPrompt(captures) : nil
  let token = UUID(); clipboardRequest = token; stack.delivering = true
  let ids = stack.ids
  let marks = Dictionary(uniqueKeysWithValues:captures.map { ($0.id,$0.marks) })
  var sent = false
  StackPaste.deliver(images,prompt:prompt,to:target,isCurrent:{ [weak self] in
   guard let self, self.clipboardRequest == token else { return false }
   guard (sent ? self.stack.lastIDs : self.stack.ids) == ids else { return false }
   return self.shots.allSatisfy { shot in marks[shot.id].map { $0 == shot.marks } ?? true }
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

// Exercise recovery without an actual paste, panel or clipboard.
@MainActor func stackRecoveryTest() -> Bool {
 let stack = CaptureStack(), one = UUID(), two = UUID(), three = UUID()
 stack.add(one); stack.add(two); stack.add(three)
 stack.move(three,to:one)
 guard stack.ids == [three,one,two] else { return false }
 stack.move(three,to:two)
 guard stack.ids == [one,two,three] else { return false }
 stack.format = .feedback; stack.includeDetails = true; stack.notes[two] = "Move this"
 stack.pasted(stack.ids,instructions:"Generated instructions")
 guard stack.canRestore, stack.hasPendingInstructions, !stack.includeDetails, stack.lastIncludesDetails, stack.ids.isEmpty else { return false }
 stack.add(one)
 guard !stack.restore(), stack.ids == [one] else { return false }
 stack.toggle(one)
 stack.format = .combined
 guard stack.restore(), !stack.hasRecovery, stack.ids == [one,two,three],
       stack.format == .feedback, stack.includeDetails, stack.notes == [two:"Move this"] else { return false }
 stack.pasted(stack.ids,instructions:"Generated instructions")
 stack.remove(two)
 guard !stack.restore(), !stack.hasPendingInstructions else { return false }
 stack.add(one); stack.format = .combined
 stack.pasted(stack.ids,instructions:nil)
 guard stack.canRestore, !stack.hasPendingInstructions else { return false }
 stack.clear()
 return !stack.hasRecovery && !stack.restore()
}
