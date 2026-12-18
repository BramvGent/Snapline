import SwiftUI
import AppKit
import Combine

final class NoteHover: ObservableObject {
 @Published var id: UUID?
}

struct NumberHighlight: View {
 @ObservedObject var hover: NoteHover
 let editing: UUID?
 let marks: [Mark]
 let size: CGSize
 let scale: CGFloat
 var body: some View {
  if let id = hover.id ?? editing, let mark = marks.first(where:{ $0.id == id && $0.tool == "number.circle" }) {
   let diameter = mark.badgeDiameter*scale+7
   Circle().stroke(Color.accentColor,lineWidth:2).frame(width:diameter,height:diameter)
    .position(x:mark.start.x*size.width,y:mark.start.y*size.height).allowsHitTesting(false)
  }
 }
}

extension Mark {
 var withoutNote: Mark {
  var copy = self
  copy.note = ""
  return copy
 }
}

extension Studio {
 // The export renderer still draws the complete column at source resolution.
 var canvasMarks: [Mark] { marks.map(\.withoutNote) }
 var numbers: [Mark] {
  marks.filter { $0.tool == "number.circle" }.sorted { (Int($0.text) ?? 0) < (Int($1.text) ?? 0) }
 }
 func stepNumber(_ delta: Int) {
  let rows = numbers
  guard let index = rows.firstIndex(where:{ $0.id == editingNote }) else { return }
  beginNote(rows[(index+delta+rows.count)%rows.count])
 }
}

// Keep the canvas mounted when the first marker appears, including during a drag.
struct NotesStage<Content: View>: View {
 @ObservedObject var s: Studio
 @ViewBuilder let content: () -> Content
 var body: some View {
  GeometryReader { proxy in
   let rows = s.numbers
   HStack(spacing:12) {
    content().frame(maxWidth:.infinity,maxHeight:.infinity)
    if !rows.isEmpty {
     ScrollView {
       VStack(spacing:4) {
        ForEach(rows) { mark in
         NumberRow(s:s,mark:mark,active:s.editingNote == mark.id,
                   hover:s.noteHover,draft:s.editingNote == mark.id ? s.numberDraft : NumberRow.idle).id(mark.id)
        }
       }.padding(7)

     }
     .frame(width:min(320,max(176,proxy.size.width*0.31),proxy.size.width*0.48))
     .background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:12))
     .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(.primary.opacity(0.12)))
     .onDisappear { s.hoveredNumber = nil }
    }
   }.frame(width:proxy.size.width,height:proxy.size.height)
  }
 }
}

private struct NoteRowHighlight: View {
 @ObservedObject var hover: NoteHover
 let id: UUID
 let active: Bool
 var body: some View {
  let hovered = hover.id == id
  RoundedRectangle(cornerRadius:8).fill(Color.accentColor.opacity(active ? 0.1 : hovered ? 0.06 : 0))
   .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(Color.accentColor.opacity(active ? 0.7 : hovered ? 0.3 : 0)))
 }
}

private struct NumberRow: View {
 static let idle = Studio.NumberDraft()
 let s: Studio
 let mark: Mark
 let active: Bool
 let hover: NoteHover
 @ObservedObject var draft: Studio.NumberDraft
 var body: some View {
  let text = active ? draft.text : mark.note
  HStack(alignment:.top,spacing:7) {
   Button { s.beginNote(mark) } label: {
    Text(mark.text).font(.system(size:13,weight:.bold)).foregroundStyle(.white)
     .frame(width:24,height:24).background(Color(nsColor:mark.tint),in:Circle())
   }.buttonStyle(.plain).accessibilityLabel("Edit note \(mark.text)")
   NoteText(s:s,mark:mark,text:text,active:active)
    .frame(maxWidth:.infinity,minHeight:24)
    .overlay(alignment:.topLeading) {
     if text.isEmpty {
      Text("Add a note…").font(.system(size:14)).foregroundStyle(.secondary)
       .padding(.top,3).allowsHitTesting(false).accessibilityHidden(true)
     }
    }
   Button { s.deleteEditingNote() } label: {
    Image(systemName:"trash").font(.system(size:12)).frame(width:18,height:24)
   }.buttonStyle(.plain).foregroundStyle(.secondary).help("Delete number and note")
    .opacity(active ? 1 : 0).disabled(!active).accessibilityHidden(!active)
  }.padding(7)
   .background(NoteRowHighlight(hover:hover,id:mark.id,active:active))
   .onHover { inside in
    if inside { s.hoveredNumber = mark.id }
    else if s.hoveredNumber == mark.id { s.hoveredNumber = nil }
   }
 }
}

private struct NoteText: NSViewRepresentable {
 let s: Studio
 let mark: Mark
 let text: String
 let active: Bool

 final class Field: NSTextView {
  var activate: (() -> Void)?
  var focusRequest: AnyCancellable?
  private var activating = false
  func focus() {
   guard !activating, let window, window.isKeyWindow, window.firstResponder !== self,
         window.makeFirstResponder(self) else { return }
   setSelectedRange(NSRange(location:string.utf16.count,length:0))
   if !visibleRect.contains(bounds) { scrollRangeToVisible(selectedRange()) }
  }
  override func becomeFirstResponder() -> Bool {
   guard super.becomeFirstResponder() else { return false }
   activating = true
   activate?()
   activating = false
   return true
  }
  override func mouseDown(with event: NSEvent) {
   activating = true
   activate?()
   activating = false
   super.mouseDown(with:event)
  }
 }

 final class Coordinator: NSObject, NSTextViewDelegate {
  var row: NoteText
  init(_ row: NoteText) { self.row = row }
  func textDidChange(_ notification: Notification) {
   guard let field = notification.object as? Field, row.s.editingNote == row.mark.id else { return }
   row.s.numberDraft.text = field.string
   field.invalidateIntrinsicContentSize()
   DispatchQueue.main.async { [weak field] in
    guard let field, field.window?.firstResponder === field else { return }
    field.scrollRangeToVisible(field.selectedRange())
   }
  }
  func textView(_ field: NSTextView, doCommandBy command: Selector) -> Bool {
   guard !field.hasMarkedText(), row.s.editingNote == row.mark.id else { return false }
   switch command {
   case #selector(NSResponder.insertNewline(_:)):
    if NSEvent.modifierFlags.contains(.shift) { field.insertNewlineIgnoringFieldEditor(nil) }
    else { row.s.finishNote() }
   case #selector(NSResponder.cancelOperation(_:)): row.s.finishNote(save:false)
   case #selector(NSResponder.insertTab(_:)): row.s.stepNumber(1)
   case #selector(NSResponder.insertBacktab(_:)): row.s.stepNumber(-1)
   default: return false
   }
   return true
  }
 }
 func makeCoordinator() -> Coordinator { Coordinator(self) }
 func makeNSView(context: Context) -> Field {
  let field = Field(frame:.zero)
  field.isRichText = false
  field.drawsBackground = false
  field.font = .systemFont(ofSize:14)
  field.textColor = .labelColor
  field.textContainerInset = NSSize(width:0,height:3)
  field.textContainer?.lineFragmentPadding = 0
  field.textContainer?.widthTracksTextView = true
  field.isHorizontallyResizable = false
  field.isVerticallyResizable = false
  field.textContainer?.heightTracksTextView = false
  field.textContainer?.containerSize = CGSize(width:200,height:CGFloat.greatestFiniteMagnitude)
  field.delegate = context.coordinator
  // Existing rows can accept the next keystroke before SwiftUI relayout.
  field.focusRequest = s.focusNumber.sink { [weak field, id = mark.id] target in
   if id == target { field?.focus() }
  }
  field.activate = { [weak coordinator = context.coordinator] in
   guard let row = coordinator?.row else { return }
   row.s.beginNote(row.mark)
  }
  return field
 }
 func sizeThatFits(_ proposal: ProposedViewSize, nsView field: Field, context: Context) -> CGSize? {
  guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
  let string = (text.isEmpty || text.hasSuffix("\n") ? text + " " : text) as NSString
  let rect = string.boundingRect(with:CGSize(width:width,height:.greatestFiniteMagnitude),
    options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:NSFont.systemFont(ofSize:14)])
  return CGSize(width:width,height:max(24,ceil(rect.height)+8))
 }
 func updateNSView(_ field: Field, context: Context) {
  context.coordinator.row = self
  field.setAccessibilityLabel("Note \(mark.text)")
  if field.string != text { field.string = text }
  if active {
   guard field.window?.firstResponder !== field else { return }
   DispatchQueue.main.async { [weak field, weak s, id = mark.id] in
    if s?.editingNote == id { field?.focus() }
   }
  } else if let window = field.window, window.firstResponder === field {
   window.makeFirstResponder(nil)
  }
 }
}

// Exercise the actual AppKit fields without presenting a window or taking keyboard focus.
@MainActor func numberColumnTest(_ studio: Studio) -> Bool {
 let host = NSHostingView(rootView:NotesStage(s:studio) { MarkupCanvas(s:studio) }.frame(width:900,height:500))
 host.frame = CGRect(x:0,y:0,width:900,height:500)
 func fields(_ view: NSView) -> [NSTextView] {
  if let field = view as? NSTextView { return [field] }
  return view.subviews.flatMap(fields)
 }
 studio.numberDraft.text = String(repeating:"A wrapped line of text in a numbered note. ",count:6) + "\nLast line"
 host.layoutSubtreeIfNeeded()
 let editors = fields(host)
 guard editors.count == 2, let first = editors.first(where:{ $0.string == studio.numberDraft.text }),
       let manager = first.layoutManager, let container = first.textContainer else { return false }
 manager.ensureLayout(for:container)
 let used = manager.usedRect(for:container)
 guard first.frame.width > 100, used.height > 60, first.frame.height >= used.height else { return false }
 let originalHeight = first.frame.height
 first.insertText("\nOne more line",replacementRange:NSRange(location:first.string.utf16.count,length:0))
 host.layoutSubtreeIfNeeded()
 guard first.frame.height > originalHeight, studio.numberDraft.text.hasSuffix("One more line") else { return false }
 first.doCommand(by:#selector(NSResponder.insertTab(_:)))
 host.layoutSubtreeIfNeeded()
 guard studio.editingNote == studio.numbers.last?.id && fields(host).contains(where:{ $0 === first }) else { return false }
 var updates = 0
 let observer = studio.objectWillChange.sink { updates += 1 }
 let start = CFAbsoluteTimeGetCurrent()
 for i in 0..<40 {
  studio.hoveredNumber = studio.numbers[i % 2].id
  host.layoutSubtreeIfNeeded()
  studio.stepNumber(1)
  host.layoutSubtreeIfNeeded()
 }
 observer.cancel()
 print("Switch benchmark", (CFAbsoluteTimeGetCurrent()-start)*25, "ms per switch", updates, "updates")
 return updates == 40 && fields(host).map(ObjectIdentifier.init) == editors.map(ObjectIdentifier.init)
}
