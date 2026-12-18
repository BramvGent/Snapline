import AppKit
import SwiftUI

// Render synthetic fixtures without ordering windows, registering shortcuts,
// touching capture history or taking focus from another app.
@MainActor func renderInterfaceChecks(to folder: URL) throws {
 try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
 func snapshot<V: View>(_ view: V, _ name: String, _ width: CGFloat, _ height: CGFloat) throws {
  let host = NSHostingView(rootView:view.frame(width:width,height:height))
  let frame = CGRect(x:0,y:0,width:width,height:height)
  let window = NSWindow(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:false)
  window.isReleasedWhenClosed = false
  window.contentView = host
  host.layoutSubtreeIfNeeded()
  RunLoop.current.run(until: Date().addingTimeInterval(0.08))
  host.layoutSubtreeIfNeeded()
  guard let bitmap = host.bitmapImageRepForCachingDisplay(in:frame) else { throw CocoaError(.fileWriteUnknown) }
  host.cacheDisplay(in:frame,to:bitmap)
  guard let png = bitmap.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
  try png.write(to:folder.appendingPathComponent(name + ".png"),options:.withoutOverwriting)
  window.contentView = nil
 }
 let s = Studio()
 elementDemo(s,magnified:false)
 try snapshot(QuickMarkupView(s:s),"element",1100,680)
 s.applyElement("plus.magnifyingglass")
 s.selectedMark = nil
 try snapshot(ContentView(s:s).workspace,"workspace",900,640)
 try snapshot(SettingsPane(tab:.sharing,s:s),"sharing-setup",560,480)
 s.linkReference = "abcdefghijklmnopqrst"
 try snapshot(SettingsPane(tab:.sharing,s:s),"sharing-connected",560,250)
 if let image = s.flattened(), let reference = s.linkReference {
  try snapshot(LinkReview(s:s,draft:LinkDraft(reference:reference,image:image)).background(windowBackground),"upload",480,440)
 }
 s.linkReference = nil
 let privateStudio = Studio(isPrivate:true)
 privateStudio.add(s.image!,name:"Private")
 privateStudio.chooseTool("drop.halffull")
 try snapshot(QuickMarkupView(s:privateStudio),"private",960,600)
 s.stack.add(s.shots[0].id)
 try snapshot(StackPicker(s:s,stack:s.stack,recent:true,submit:{},close:{}),"stack",700,354)
 let base = s.image!
 var movement = Mark(tool:"arrow.up.right",start:CGPoint(x:0.86,y:0.344),end:CGPoint(x:0.76,y:0.344))
 movement.feedback = ""
 s.commit([movement]); s.selectedMark = movement.id
 s.stack.format = .feedback; s.stack.includeDetails = true
 try snapshot(StackPicker(s:s,stack:s.stack,recent:false,preview:true,submit:{},close:{},actionTitle:"Copy"),"feedback",700,542)
 try snapshot(FeedbackForm(s:s,target:FeedbackTarget(capture:s.selected!,mark:movement,size:base.size,newRegion:false)),"instruction",430,250)
 var proposal = Mark(tool:"rectangle",start:CGPoint(x:624.0/760,y:122.0/410),end:CGPoint(x:686.0/760,y:160.0/410))
 proposal.feedback = "Align the toggle with the reference."
 proposal.proposal = Proposal(kind:.move,x:-76)
 s.commit([proposal])
 try snapshot(FeedbackForm(s:s,target:FeedbackTarget(capture:s.selected!,mark:proposal,size:base.size,newRegion:false)),"proposal",640,560)
 s.toggleFavorite(s.selected!)
 elementDemo(s,magnified:false,revised:true)
 try snapshot(ContentView(s:s).history,"gallery",900,560)
 let library = Studio()
 let now = Date()
 library.shots = (0..<240).map { index in
  var shot = Shot(image:base,name:"Capture \(index+1)",date:now.addingTimeInterval(-Double(index)*1800))
  if index.isMultiple(of:2) {
   shot.marks = [Mark(tool:"drop.halffull",start:CGPoint(x:0.1,y:0.24),end:CGPoint(x:0.55,y:0.34))]
  }
  return shot
 }
 library.section = "History"
 try snapshot(ContentView(s:library).history,"gallery-large",900,560)
 if let pair = ReviewPair(s.shots) {
  try snapshot(RevisionReview(s:s,pair:pair),"compare",880,550)
 }
}
