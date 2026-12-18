import AppKit

// Geometry always refers to the source screenshot, before adding the notes
// margin. In particular a Retina screenshot's logical points are not pixels.
@MainActor enum AgentFeedback {
 static let maxDetails = 24

 static func region(for mark: Mark, size: CGSize) -> CGRect? {
  guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite,
        mark.supportsFeedback else { return nil }
  let geometry = MarkGeometry(mark:mark,image:size)
  var box: CGRect
  switch mark.tool {
  case "textformat","pencil": box = geometry.bounds
  default: box = geometry.area
  }
  guard box.minX.isFinite, box.minY.isFinite, box.maxX.isFinite, box.maxY.isFinite else { return nil }
  // An exactly horizontal arrow still has a visible shaft.
  if box.width < 1 { box = box.insetBy(dx:-(1-box.width)/2,dy:0) }
  if box.height < 1 { box = box.insetBy(dx:0,dy:-(1-box.height)/2) }
  box = box.intersection(CGRect(origin:.zero,size:size))
  guard !box.isEmpty else { return nil }
  return CGRect(x:box.minX/size.width,y:box.minY/size.height,width:box.width/size.width,height:box.height/size.height)
 }

 nonisolated private static func value(_ amount: CGFloat) -> String {
  Double(amount).formatted(.number.locale(Locale(identifier:"en_US_POSIX")).grouping(.never).precision(.fractionLength(0...1)))
 }

 static func suggestion(for mark: Mark, size: CGSize) -> String {
  guard mark.tool == "arrow.up.right", region(for:mark,size:size) != nil else { return "" }
  let dx = ((mark.end.x-mark.start.x)*size.width).rounded()
  let dy = ((mark.end.y-mark.start.y)*size.height).rounded()
  guard dx.isFinite, dy.isFinite else { return "" }
  var moves: [String] = []
  if dx != 0 { moves.append("\(value(abs(dx))) pt " + (dx > 0 ? "right" : "left")) }
  if dy != 0 { moves.append("\(value(abs(dy))) pt " + (dy > 0 ? "down" : "up")) }
  guard !moves.isEmpty else { return "" }
  return "Move the item at the arrow tail " + moves.joined(separator:" and ") + "."
 }

 static func instruction(for mark: Mark, size: CGSize) -> String? {
  // A normal arrow is just an annotation. Only explicit opt-in enables the
  // live suggestion, which updates when the arrow is moved or resized.
  guard let feedback = mark.feedback, region(for:mark,size:size) != nil else { return nil }
  let text = feedback.trimmingCharacters(in:.whitespacesAndNewlines)
  if let edit = mark.proposal { return edit.instruction + (text.isEmpty ? "" : " " + text) }
  if !text.isEmpty { return text }
  let move = suggestion(for:mark,size:size)
  return move.isEmpty ? nil : move
 }

 static func changes(in shot: Shot) -> [String] {
  shot.marks.compactMap { mark in
   guard let text = instruction(for:mark,size:shot.size),
         let rect = region(for:mark,size:shot.size) else { return nil }
   func point(_ p: CGPoint) -> String {
    "(\(value(p.x*shot.size.width)), \(value(p.y*shot.size.height)))"
   }
   let anchor: String
   if mark.tool == "arrow.up.right" {
    anchor = "Arrow \(point(mark.start)) → \(point(mark.end))"
   } else {
    anchor = "Region \(point(rect.origin)) to \(point(CGPoint(x:rect.maxX,y:rect.maxY)))"
   }
   return "\(anchor) — \(text)"
  }
 }

 // Append details after the primary captures so the user's image numbering
 // stays stable whether or not optional close-ups are attached.
 static func prompt(_ captures: [Shot], notes: [UUID:String], includeDetails: Bool) -> String {
  var detailNumber = captures.count
  return captures.enumerated().map { index,shot in
   var lines = StackOutput.lines(index:index,name:shot.name,marks:shot.marks,note:notes[shot.id] ?? "")
   let edits = changes(in:shot)
   if !edits.isEmpty {
    lines.append("Coordinates in points from the top left of the \(value(shot.size.width)) × \(value(shot.size.height)) capture, excluding the notes margin.")
    for edit in edits {
     if includeDetails {
      detailNumber += 1
      lines.append("• \(edit) (Close-up: Image \(detailNumber))")
     } else { lines.append("• " + edit) }
    }
   }
   return lines.joined(separator:"\n")
  }.joined(separator:"\n\n")
 }
}

@MainActor func agentFeedbackTest() -> Bool {
 let size = CGSize(width:400,height:240)
 var arrow = Mark(tool:"arrow.up.right",start:CGPoint(x:0.5,y:0.5),end:CGPoint(x:0.44,y:0.5))
 guard AgentFeedback.instruction(for:arrow,size:size) == nil,
       (AgentFeedback.region(for:arrow,size:size)?.height ?? 0) > 0 else { return false }
 arrow.feedback = ""
 guard AgentFeedback.instruction(for:arrow,size:size) == "Move the item at the arrow tail 24 pt left." else { return false }
 arrow.end = CGPoint(x:0.6,y:0.25)
 guard AgentFeedback.suggestion(for:arrow,size:size) == "Move the item at the arrow tail 40 pt right and 60 pt up." else { return false }
 arrow.feedback = "Move Save beside Cancel."
 var region = Mark(tool:"rectangle",start:CGPoint(x:0.8,y:0.9),end:CGPoint(x:0.4,y:0.5))
 region.feedback = "Align the labels."
 var mask = Mark(tool:"drop.halffull",start:.zero,end:CGPoint(x:1,y:1))
 mask.feedback = "Omit this."
 let one = Shot(image:nil,size:size,name:"Panel",marks:[arrow,mask])
 let two = Shot(image:nil,size:size,name:"Page",marks:[region])
 let text = AgentFeedback.prompt([two,one],notes:[two.id:"Check spacing."],includeDetails:true)
 guard text.contains("Image 1 — Page\nCheck spacing."), text.contains("Region (160, 120) to (320, 216)"),
       text.contains("Align the labels. (Close-up: Image 3)"), text.contains("Move Save beside Cancel. (Close-up: Image 4)"),
       !text.contains("Omit this."), !text.contains("40 pt right"),
       !AgentFeedback.prompt([one],notes:[:],includeDetails:false).contains("Close-up") else { return false }
 region.start = CGPoint(x:-1,y:-1); region.end = CGPoint(x:-0.2,y:-0.5)
 return AgentFeedback.instruction(for:region,size:size) == nil
}
