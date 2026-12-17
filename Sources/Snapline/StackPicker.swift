import SwiftUI

// Recent is a visual picker. Stack shows the same selection in paste order.
@MainActor struct StackPicker: View {
 @ObservedObject var s: Studio
 @ObservedObject var stack: CaptureStack
 @State private var recent: Bool
 let submit: () -> Void
 let close: () -> Void
 let actionTitle: String

 init(s: Studio, stack: CaptureStack, recent: Bool, submit: @escaping () -> Void, close: @escaping () -> Void, actionTitle: String = "Paste") {
  self.s = s
  self.stack = stack
  _recent = State(initialValue: recent || stack.ids.isEmpty)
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
    Picker("View",selection:$recent) {
     Text("Recent").tag(true)
     Text("Stack (\(stack.ids.count))").tag(false)
    }.labelsHidden().pickerStyle(.segmented).frame(width:210)
    Spacer()
    HStack(spacing:14) {
     Button("Clear") { stack.clear(); recent = true }
      .disabled(stack.ids.isEmpty).help("Remove all items from the stack and keep them in history")
     Button(action:close) { Image(systemName:"xmark.circle.fill").font(.system(size:18)).symbolRenderingMode(.hierarchical) }
      .keyboardShortcut(.cancelAction).accessibilityLabel("Close")
    }.buttonStyle(.plain).foregroundStyle(.secondary).frame(width:144,alignment:.trailing)
   }.padding(.horizontal,20).frame(height:58)
   Divider()
   Group {
    if s.shots.isEmpty || (!recent && stack.ids.isEmpty) {
     VStack(spacing:10) {
      Image(systemName:"photo.on.rectangle").font(.system(size:32)).foregroundStyle(.secondary)
      Text(s.shots.isEmpty ? "No Captures Yet" : "Your Stack Is Empty").font(.headline)
      if s.shots.isEmpty {
       Text("Take a screenshot to add it here.").foregroundStyle(.secondary)
      } else {
       Button("Choose Recent Captures") { recent = true }
      }
     }
    } else if recent {
     recentGrid
    } else {
     orderedList
    }
   }.frame(maxWidth:.infinity,maxHeight:.infinity).background(.black.opacity(0.23))
   Divider()
   HStack(spacing:14) {
    Menu {
     ForEach(StackFormat.allCases,id:\.self) { format in
      Button { stack.format = format } label: {
       if stack.format == format { Label(format.rawValue,systemImage:"checkmark") }
       else { Text(format.rawValue) }
      }
     }
    } label: {
     Label(stack.format.rawValue,systemImage:formatIcon)
    }.fixedSize().controlSize(.large).help("Choose how to share the stack")
    Spacer(minLength:0)
    if recent && stack.format == .feedback && !stack.ids.isEmpty {
     Button("Edit Instructions") { recent = false }.buttonStyle(.link)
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
  if stack.format == .feedback { return "Includes numbered notes" }
  return recent ? "Open Stack to reorder" : "Use the arrows to reorder"
 }
 private var actionLabel: String {
  if stack.ids.isEmpty { return actionTitle }
  if stack.format == .combined { return "\(actionTitle) Sheet" }
  return "\(actionTitle) \(stack.ids.count) " + (stack.ids.count == 1 ? "Image" : "Images")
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
       VStack(alignment:.leading,spacing:6) {
        Text(verbatim:shot.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
        if stack.format == .feedback {
         TextField("Instructions for image \(index + 1)",text:Binding(get:{ stack.notes[id] ?? "" },set:{ stack.notes[id] = $0 }))
          .textFieldStyle(.roundedBorder).onSubmit(submit)
        } else {
         Text(shot.date,format:.dateTime.month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
        }
       }.frame(maxWidth:.infinity,alignment:.leading)
       HStack(spacing:0) {
        DockButton(icon:"chevron.up",title:"Move Up") { stack.move(id,by:-1) }.disabled(index == 0)
        DockButton(icon:"chevron.down",title:"Move Down") { stack.move(id,by:1) }.disabled(index + 1 == stack.ids.count)
        DockButton(icon:"minus.circle",title:"Remove from Stack") { stack.toggle(id) }
       }
      }.padding(.vertical,10)
      if index + 1 < stack.ids.count { Divider() }
     }
    }
   }.padding(.horizontal,16)
  }
 }
}

// History thumbnails contain only the original. Paint marks at preview resolution
// so a redaction stays covered without opening every full-size capture.
@MainActor private struct StackThumbnail: View {
 let s: Studio
 let shot: Shot
 @State private var image: NSImage?

 var body: some View {
  ZStack {
   RoundedRectangle(cornerRadius:8).fill(Color.black.opacity(0.26))
   if let image { Image(nsImage:image).resizable().scaledToFit() }
  }
  .clipShape(RoundedRectangle(cornerRadius:8))
  .task(id:shot.marks) { image = s.stackThumbnail(shot) }
 }
}
