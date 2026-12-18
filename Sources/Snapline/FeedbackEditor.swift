import SwiftUI

struct FeedbackTarget: Identifiable {
 let capture: UUID
 let mark: Mark
 let size: CGSize
 let newRegion: Bool
 var id: UUID { mark.id }
}

extension Mark {
 var supportsFeedback: Bool {
  !["drop.halffull","aqi.medium","squareshape.split.3x3","number.circle"].contains(tool)
 }
}

extension Studio {
 func editFeedback(_ mark: Mark, newRegion: Bool = false) {
  guard !isPrivate, privateDraft == nil, let id = selected, let size = image?.size,
        mark.supportsFeedback, AgentFeedback.region(for:mark,size:size) != nil else { return }
  finishNote()
  feedbackTarget = FeedbackTarget(capture:id,mark:mark,size:size,newRegion:newRegion)
 }
 func suggestElementChange() {
  guard elements.locked, let r = elements.preview else { return }
  editFeedback(Mark(tool:"rectangle",start:r.origin,end:CGPoint(x:r.maxX,y:r.maxY),
                    tint:NSColor(color),width:lineWidth),newRegion:true)
 }
 func saveFeedback(_ target: FeedbackTarget, text: String?, proposal: Proposal? = nil) {
  guard !isPrivate, selected == target.capture, target.newRegion || marks.contains(target.mark) else { return }
  var mark = target.mark
  mark.feedback = text
  mark.proposal = proposal
  chooseTool("cursorarrow")
  let next = target.newRegion ? marks + [mark] : marks.replacingMark(with:mark)
  if marks != next { commit(next) }
  selectedMark = mark.id
  feedbackTarget = nil
 }

 // Derive every close-up from one composited bitmap. Use source coordinates
 // so neither the notes margin nor a Retina backing scale shifts the crop.
 func feedbackImages(_ shot: Shot) -> [NSImage] {
  guard !isPrivate, privateDraft == nil else { return [] }
  let regions = shot.marks.compactMap { mark -> CGRect? in
   guard AgentFeedback.instruction(for:mark,size:shot.size) != nil else { return nil }
   return AgentFeedback.region(for:mark,size:shot.size)
  }
  guard !regions.isEmpty, regions.count <= AgentFeedback.maxDetails,
        let output = renderCapture(shot), let bitmap = output.representations.first as? NSBitmapImageRep,
        let pixels = bitmap.cgImage else { return [] }
  let width = (CGFloat(pixels.width) * shot.size.width / output.size.width).rounded()
  let height = (CGFloat(pixels.height) * shot.size.height / output.size.height).rounded()
  let bounds = CGRect(x:0,y:0,width:width,height:height)
  var results: [NSImage] = []
  for region in regions {
   let box = region.applying(CGAffineTransform(scaleX:width,y:height))
   let pad = max(40 * width / shot.size.width,0.3 * max(box.width,box.height))
   let crop = box.insetBy(dx:-max(pad,(144-box.width)/2),dy:-max(pad,(96-box.height)/2)).integral.intersection(bounds)
   guard !crop.isEmpty, let part = pixels.cropping(to:crop) else { return [] }
   let factor = min(1,512/max(crop.width,crop.height))
   let w = max(1,Int((crop.width*factor).rounded())), h = max(1,Int((crop.height*factor).rounded()))
   guard let context = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                  space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
   context.interpolationQuality = .high
   context.draw(part,in:CGRect(x:0,y:0,width:w,height:h))
   guard let detail = context.makeImage() else { return [] }
   let image = NSImage(size:NSSize(width:w,height:h))
   image.addRepresentation(NSBitmapImageRep(cgImage:detail))
   results.append(image)
  }
  return results
 }
}

extension View {
 @MainActor func feedbackEditor(_ studio: Studio, quick: Bool = false) -> some View {
  sheet(item:Binding(get:{ (studio.markup != nil) == quick ? studio.feedbackTarget : nil },set:{
   if (studio.markup != nil) == quick { studio.feedbackTarget = $0 }
  })) { target in
   FeedbackForm(s:studio,target:target)
  }
 }
}

struct FeedbackForm: View {
 @ObservedObject var s: Studio
 let target: FeedbackTarget
 @State private var draft: String
 @State private var useArrow: Bool
 @FocusState private var editing: Bool
 private let suggestion: String

 init(s: Studio, target: FeedbackTarget) {
  self.s = s; self.target = target
  let text = AgentFeedback.suggestion(for:target.mark,size:target.size)
  suggestion = text
  _draft = State(initialValue:target.mark.feedback ?? "")
  _useArrow = State(initialValue:!text.isEmpty && (target.mark.feedback ?? "").isEmpty)
 }

 var body: some View {
  VStack(alignment:.leading,spacing:14) {
   Text("Suggest Change").font(.title2.weight(.semibold))
   if target.mark.tool == "rectangle" {
    ProposalEditor(s:s,target:target,draft:$draft)
   } else {
   if !suggestion.isEmpty {
    Toggle("Use the arrow’s direction and distance",isOn:$useArrow)
     .onChange(of:useArrow) { on in
      if !on { if draft.isEmpty { draft = suggestion }; editing = true }
     }
   }
   if useArrow {
    Text(suggestion).fixedSize(horizontal:false,vertical:true)
   } else {
    TextField("Describe what should change here",text:$draft,axis:.vertical)
     .lineLimit(3...7).textFieldStyle(.roundedBorder).focused($editing)
   }
   Text("Agent Feedback includes this instruction and the marked location. A regular PNG contains only the visible marks.")
    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
   HStack {
    if target.mark.feedback != nil {
     Button("Remove",role:.destructive) { s.saveFeedback(target,text:nil) }
    }
    Spacer()
    Button("Cancel") { s.feedbackTarget = nil }.keyboardShortcut(.cancelAction)
    Button("Save Instruction") {
     s.saveFeedback(target,text:useArrow ? "" : draft.trimmingCharacters(in:.whitespacesAndNewlines))
    }.keyboardShortcut(.defaultAction).disabled(!useArrow && draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
   }
   }
  }.padding(22).frame(width:target.mark.tool == "rectangle" ? 640 : 430).onAppear { editing = !useArrow }
 }
}
