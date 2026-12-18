import SwiftUI
import UniformTypeIdentifiers

// Dragging a row is an internal reorder operation. No file, PNG, or capture
// identifier is offered to other apps.
private struct StackRow: Codable, Transferable {
 let id: UUID
 static var transferRepresentation: some TransferRepresentation {
  CodableRepresentation(for:Self.self,contentType:UTType(exportedAs:"app.snapline.stack-row"))
   .visibility(.ownProcess)
 }
}

// Recent is a visual picker. Stack shows the same selection in paste order.
@MainActor struct StackPicker: View {
 @ObservedObject var s: Studio
 @ObservedObject var stack: CaptureStack
 private enum Page { case recent, stack, preview }
 @State private var page: Page
 @State private var dropTarget: UUID?
 let submit: () -> Void
 let close: () -> Void
 let actionTitle: String

 init(s: Studio, stack: CaptureStack, recent: Bool, preview: Bool = false, submit: @escaping () -> Void, close: @escaping () -> Void, actionTitle: String = "Paste") {
  self.s = s
  self.stack = stack
  _page = State(initialValue: preview ? .preview : (recent || stack.ids.isEmpty ? .recent : .stack))
  self.submit = submit
  self.close = close
  self.actionTitle = actionTitle
 }

 var body: some View {
  VStack(spacing: 0) {
   HStack(spacing:10) {
    Image(systemName:"square.stack.3d.up.fill").font(.system(size:18)).foregroundStyle(.secondary)
    Text("Capture Stack").font(.system(size:16,weight:.semibold))
    Spacer()
    Picker("View",selection:$page) {
     Text("Recent").tag(Page.recent)
     Text("Stack (\(stack.ids.count))").tag(Page.stack)
     Text("Preview").tag(Page.preview)
    }.labelsHidden().pickerStyle(.segmented).frame(width:264)
    Spacer()
    HStack(spacing:14) {
     Button("Clear") { stack.clear(); page = .recent }
      .disabled(stack.ids.isEmpty && !stack.hasRecovery).help("Clear the current and last pasted stacks. Captures stay in history.")
     Button(action:close) { Image(systemName:"xmark.circle.fill").font(.system(size:18)).symbolRenderingMode(.hierarchical) }
      .keyboardShortcut(.cancelAction).accessibilityLabel("Close")
    }.buttonStyle(.plain).foregroundStyle(.secondary).frame(width:144,alignment:.trailing)
   }.padding(.horizontal,20).frame(height:58)
   Divider()
   Group {
    if s.shots.isEmpty || (page != .recent && stack.ids.isEmpty) {
     VStack(spacing:10) {
      Image(systemName:"photo.on.rectangle").font(.system(size:32)).foregroundStyle(.secondary)
      Text(s.shots.isEmpty ? "No Captures Yet" : "Your Stack Is Empty").font(.headline)
      if s.shots.isEmpty {
       Text("Take a screenshot to add it here.").foregroundStyle(.secondary)
      } else {
       Button("Choose Recent Captures") { page = .recent }
      }
     }
    } else if page == .recent {
     recentGrid
    } else if page == .preview {
     preview
    } else {
     orderedList
    }
   }.frame(maxWidth:.infinity,maxHeight:.infinity).background(.black.opacity(0.23))
   Divider()
   HStack(spacing:14) {
    Menu {
     ForEach(StackFormat.allCases,id:\.self) { format in
      Button { stack.format = format; if format != .feedback { stack.includeDetails = false } } label: {
       if stack.format == format { Label(format.rawValue,systemImage:"checkmark") }
       else { Text(format.rawValue) }
      }
     }
    } label: {
     Label(stack.format.rawValue,systemImage:formatIcon)
    }.fixedSize().controlSize(.large).help("Choose how to share the stack")
    Spacer(minLength:0)
    if stack.canRestore {
     Button("Restore Last Stack") {
      if stack.restore() { page = .stack }
     }.buttonStyle(.link).help("Restore the last paste order, format and instructions for review")
    } else if page != .stack && stack.format == .feedback && !stack.ids.isEmpty {
     Button("Edit Instructions") { page = .stack }.buttonStyle(.link)
    } else {
     Text(footer).font(.system(size:12)).foregroundStyle(.secondary).lineLimit(2)
    }
    Button(action:submit) {
     HStack(spacing:9) {
      Text(actionLabel).fontWeight(.semibold)
      Image(systemName:"return").font(.system(size:11,weight:.semibold)).opacity(0.8)
     }.padding(.horizontal,4)
    }.buttonStyle(.borderedProminent).controlSize(.large)
     .keyboardShortcut(.defaultAction).disabled(stack.ids.isEmpty)
   }.padding(.horizontal,20).frame(height:70)
  }
  .background(.regularMaterial)
  .clipShape(RoundedRectangle(cornerRadius:18,style:.continuous))
  .overlay(RoundedRectangle(cornerRadius:18,style:.continuous).strokeBorder(.white.opacity(0.16),lineWidth:1))
  .preferredColorScheme(.dark)
 }

 private var formatIcon: String {
  switch stack.format {
  case .separate: return "photo.on.rectangle"
  case .combined: return "rectangle.grid.2x2"
  case .feedback: return "text.bubble"
  }
 }
 private var footer: String {
  if stack.ids.isEmpty { return "Choose captures in paste order" }
  if stack.format == .combined { return "One numbered contact sheet" }
  if stack.format == .feedback { return actionTitle == "Copy" ? "Copy instructions separately" : "Images first, then instructions" }
  if stack.ids.count == 1 { return "One image" }
  return page == .stack ? "Drag images to reorder" : "Some apps accept only one image"
 }

 @ViewBuilder private var preview: some View {
  let captures = s.stackShots
  if stack.format == .combined {
   SheetPreview(s:s,captures:captures)
  } else if stack.format == .feedback {
   FeedbackPreview(s:s,stack:stack,captures:captures,automatic:actionTitle == "Paste")
  } else {
   VStack(alignment:.leading,spacing:10) {
    ScrollView(.horizontal) {
     LazyHStack(spacing:12) {
      ForEach(Array(captures.enumerated()),id:\.element.id) { index,shot in
       StackThumbnail(s:s,shot:shot).aspectRatio(1.45,contentMode:.fit)
        .overlay(alignment:.topLeading) { badge(index).padding(6) }
        .accessibilityLabel("Image \(index+1), \(shot.name)")
      }
     }
    }.frame(maxHeight:246)
   }.padding(16)
  }
 }
 private var actionLabel: String {
  if stack.ids.isEmpty { return actionTitle }
  if stack.format == .combined { return "\(actionTitle) Sheet" }
  let details = stack.format == .feedback && stack.includeDetails ? s.stackShots.reduce(0) { $0 + AgentFeedback.changes(in:$1).count } : 0
  let count = stack.ids.count + details
  return "\(actionTitle) \(count) " + (count == 1 ? "Image" : "Images")
 }

 private var recentGrid: some View {
  ScrollView {
   LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:14),count:3),spacing:16) {
    ForEach(s.shots) { shot in
     let index = stack.ids.firstIndex(of:shot.id)
     Button { stack.toggle(shot.id) } label: {
      VStack(alignment:.leading,spacing:9) {
       StackThumbnail(s:s,shot:shot).frame(height:128)
        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(index == nil ? Color.white.opacity(0.12) : Color.accentColor,lineWidth:index == nil ? 1 : 2.5))
        .overlay(alignment:.topTrailing) {
         if let index { badge(index).padding(7) }
        }
       HStack(spacing:6) {
        Text(verbatim:shot.name).font(.system(size:13,weight:.medium)).lineLimit(1).truncationMode(.middle)
        Spacer(minLength:0)
        Text(shot.date,style:.time).foregroundStyle(.secondary).fixedSize()
       }.font(.caption)
       Text("\(Int(shot.size.width)) × \(Int(shot.size.height))").font(.system(size:11)).monospacedDigit().foregroundStyle(.secondary).padding(.top,-6)
      }.contentShape(Rectangle())
     }.buttonStyle(.plain)
      .accessibilityValue(index.map { "Image \($0 + 1)" } ?? "Unselected")
      .accessibilityAddTraits(index == nil ? [] : .isSelected)
      .help(index == nil ? "Add to Stack" : "Remove from Stack")
    }
   }.padding(20)
  }
 }

 private func badge(_ index: Int) -> some View {
  Text("\(index + 1)").font(.system(size:12,weight:.semibold)).monospacedDigit()
   .foregroundStyle(.white).padding(.horizontal,6).frame(minWidth:23,minHeight:23)
   .background(Color.accentColor,in:Capsule()).overlay(Capsule().strokeBorder(.white.opacity(0.75),lineWidth:1)).shadow(color:.black.opacity(0.35),radius:2,y:1)
 }

 private var orderedList: some View {
  let shots = Dictionary(uniqueKeysWithValues:s.shots.map { ($0.id,$0) })
  return ScrollView {
   LazyVStack(spacing:0) {
    ForEach(Array(stack.ids.enumerated()),id:\.element) { index,id in
     if let shot = shots[id] {
      HStack(spacing:12) {
       badge(index)
       StackThumbnail(s:s,shot:shot).frame(width:105,height:68)
        .draggable(StackRow(id:id)).help("Drag to reorder")
       VStack(alignment:.leading,spacing:6) {
        Text(verbatim:shot.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
        if stack.format == .feedback {
         TextField("Instructions for image \(index + 1)",text:Binding(get:{ stack.notes[id] ?? "" },set:{ stack.notes[id] = $0 }))
          .textFieldStyle(.roundedBorder).onSubmit { page = .preview }
         let count = AgentFeedback.changes(in:shot).count
         if count > 0 {
          Text(count == 1 ? "1 marked change" : "\(count) marked changes")
           .font(.caption).foregroundStyle(.secondary)
         }
        } else {
         Text(shot.date,format:.dateTime.month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
        }
       }.frame(maxWidth:.infinity,alignment:.leading)
       HStack(spacing:0) {
        DockButton(icon:"chevron.up",title:"Move Up") { stack.move(id,by:-1) }.disabled(index == 0)
        DockButton(icon:"chevron.down",title:"Move Down") { stack.move(id,by:1) }.disabled(index + 1 == stack.ids.count)
        DockButton(icon:"minus.circle",title:"Remove from Stack") { stack.toggle(id) }
       }
      }.padding(.vertical,10).contentShape(Rectangle())
       .background(dropTarget == id ? Color.accentColor.opacity(0.20) : .clear,in:RoundedRectangle(cornerRadius:8))
       .dropDestination(for:StackRow.self) { rows,_ in
        guard let source = rows.first?.id, source != id, stack.ids.contains(source) else { return false }
        stack.move(source,to:id)
        return true
       } isTargeted: { hovering in
        if hovering { dropTarget = id } else if dropTarget == id { dropTarget = nil }
       }
      if index + 1 < stack.ids.count { Divider() }
     }
    }
   }.padding(.horizontal,16)
  }
 }
}

@MainActor private struct SheetPreview: View {
 let s: Studio
 let captures: [Shot]
 @State private var sheet: NSImage?
 @State private var failed = false
 private struct Input: Equatable {
  let id: UUID
  let marks: [Mark]
  let size: CGSize
 }
 var body: some View {
  VStack(spacing:8) {
   if let sheet {
    Image(nsImage:sheet).resizable().scaledToFit().accessibilityLabel("Combined image preview")
    Text("\(Int(sheet.size.width)) × \(Int(sheet.size.height)) px").font(.caption).monospacedDigit()
   } else if failed {
    Text("Couldn’t preview the sheet. Try fewer images or choose Separate Images.")
   } else { ProgressView() }
  }.padding(12)
   .task(id:captures.map { Input(id:$0.id,marks:$0.marks,size:$0.size) }) {
    sheet = StackOutput.preview(captures,studio:s)
    failed = sheet == nil
   }
 }
}

@MainActor private struct StackThumbnail: View {
 let s: Studio
 let shot: Shot

 var body: some View {
  ZStack {
   RoundedRectangle(cornerRadius:8).fill(Color.black.opacity(0.26))
   Image(nsImage:s.stackThumbnail(shot)).resizable().scaledToFit()
  }
  .clipShape(RoundedRectangle(cornerRadius:8))
 }
}

// Keep the attachment order and exact text visible together, even in the
// compact picker. Details are rendered only while explicitly previewing them.
@MainActor private struct FeedbackPreview: View {
 @ObservedObject var s: Studio
 @ObservedObject var stack: CaptureStack
 let captures: [Shot]
 let automatic: Bool
 private var count: Int { captures.reduce(0) { $0 + AgentFeedback.changes(in:$1).count } }
 var body: some View {
  HStack(spacing:16) {
   ScrollView {
    LazyVStack(alignment:.leading,spacing:10) {
     ForEach(Array(captures.enumerated()),id:\.element.id) { index,shot in
      VStack(alignment:.leading,spacing:4) {
       StackThumbnail(s:s,shot:shot).frame(height:86)
       Text("Image \(index+1)").font(.caption).foregroundStyle(.secondary)
      }
     }
     if stack.includeDetails && count > 0 && count <= AgentFeedback.maxDetails {
      FeedbackDetails(s:s,captures:captures)
     }
    }
   }.frame(width:144)
   Divider()
   VStack(alignment:.leading,spacing:10) {
    HStack {
     if count > 0 || stack.includeDetails {
      Toggle("Include Close-ups (\(count))",isOn:$stack.includeDetails)
       .disabled(count > AgentFeedback.maxDetails && !stack.includeDetails)
       .help("Attach a detail for each marked change, after the main screenshots")
     } else { Text("Instructions").fontWeight(.semibold) }
     Spacer()
     Button("Copy Instructions") { s.copyStackInstructions() }
      .disabled(stack.includeDetails && count > AgentFeedback.maxDetails)
    }
    if count > AgentFeedback.maxDetails {
     Text("Close-ups are available for up to \(AgentFeedback.maxDetails) marked changes.").font(.caption)
    }
    ScrollView {
     Text(verbatim:s.stackPrompt(captures)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
    }
    Text(automatic ? "Instructions follow the images if the same field stays focused." :
          "Paste the images first. Then choose Copy Stack Instructions in the menu bar.")
     .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
   }
  }.padding(16)
 }
}

@MainActor private struct FeedbackDetails: View {
 let s: Studio
 let captures: [Shot]
 private struct Input: Equatable {
  let id: UUID
  let size: CGSize
  let marks: [Mark]
 }
 private var inputs: [Input] { captures.map { Input(id:$0.id,size:$0.size,marks:$0.marks) } }
 @State private var rendered: [Input] = []
 @State private var details: [NSImage] = []
 @State private var failed = false
 var body: some View {
  VStack(alignment:.leading,spacing:10) {
   if rendered != inputs {
    ProgressView().controlSize(.small)
   } else if failed {
    Text("Couldn’t load the close-ups. Uncheck Include Close-ups to continue.").font(.caption)
   } else if details.isEmpty {
    ProgressView().controlSize(.small)
   } else {
    ForEach(details.indices,id:\.self) { i in
     VStack(alignment:.leading,spacing:4) {
      Image(nsImage:details[i]).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:100)
      Text("Image \(captures.count+i+1) · Close-up").font(.caption).foregroundStyle(.secondary)
     }
    }
   }
  }.task(id:inputs) {
   let snapshot = inputs
   var images: [NSImage] = []
   for shot in captures {
    let count = AgentFeedback.changes(in:shot).count
    guard count > 0 else { continue }
    await Task.yield()
    guard !Task.isCancelled else { return }
    let parts = autoreleasepool { s.feedbackImages(shot) }
    guard parts.count == count else { failed = true; rendered = snapshot; details = []; return }
    images.append(contentsOf:parts)
   }
   details = images; failed = false; rendered = snapshot
  }
 }
}
