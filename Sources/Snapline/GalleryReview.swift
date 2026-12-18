import SwiftUI

enum GalleryFilter: String, CaseIterable {
 case all = "All", favorites = "Favorites", annotated = "Annotated"
 func accepts(_ shot: Shot) -> Bool {
  switch self {
  case .all: return true
  case .favorites: return shot.favorite
  case .annotated: return !shot.marks.isEmpty
  }
 }
}

struct GalleryFilters: View {
 @ObservedObject var s: Studio
 let listing: GalleryListing
 var body: some View {
  let apps = listing.apps
  HStack(spacing:16) {
   Picker("Show",selection:$s.galleryFilter) {
    ForEach(GalleryFilter.allCases,id:\.self) { Text($0.rawValue).tag($0) }
   }.labelsHidden().pickerStyle(.segmented).fixedSize()
   if !apps.isEmpty || s.appFilter != nil {
    Menu {
     Button("All Apps") { s.appFilter = nil }
     Divider()
     ForEach(apps,id:\.self) { name in Button(name) { s.appFilter = name } }
    } label: { Text(s.appFilter ?? "All Apps").lineLimit(1) }
    .frame(maxWidth:175).help("Filter by the app that was active when capture started")
   }
   Spacer()
   Text("\(listing.captures.count) of \(s.shots.count)").monospacedDigit().foregroundStyle(.secondary)
   if s.captureSelection.isEmpty && s.shots.count > 1 {
    Text("Select two to compare").foregroundStyle(.secondary)
   }
  }.controlSize(.small).padding(.horizontal,22).padding(.vertical,10).background(windowBackground)
 }
}

struct FavoriteButton: View {
 let s: Studio
 let shot: Shot
 var body: some View {
  Button { s.toggleFavorite(shot.id) } label: {
   Image(systemName:shot.favorite ? "star.fill" : "star").foregroundStyle(shot.favorite ? Color.orange : Color.secondary)
  }.buttonStyle(.plain)
   .accessibilityLabel(shot.favorite ? "Remove from Favorites" : "Add to Favorites")
   .help("Favorites follow your usual history retention period.")
 }
}

struct SearchMatch: View {
 let rect: CGRect
 let size: CGSize
 @State private var visible = true
 var body: some View {
  RoundedRectangle(cornerRadius:3).strokeBorder(Color.orange,lineWidth:2)
   .background(Color.yellow.opacity(0.18))
   .frame(width:rect.width*size.width+6,height:rect.height*size.height+6)
   .position(x:rect.midX*size.width,y:rect.midY*size.height)
   .opacity(visible ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
   .task { try? await Task.sleep(nanoseconds:2_500_000_000); visible = false }
 }
}

enum ReviewState: String, Codable, Sendable, CaseIterable {
 case open = "Open", needsWork = "Needs work", resolved = "Resolved"
}
struct ReviewPair: Identifiable {
 let id = UUID()
 let before: UUID
 let after: UUID
 init?(_ shots: [Shot]) {
  guard shots.count == 2, shots[0].id != shots[1].id else { return nil }
  let sorted = shots.sorted { $0.date < $1.date }
  before = sorted[0].id; after = sorted[1].id
 }
}

struct ReviewItem: Identifiable {
 let id: UUID
 let text: String
 let state: ReviewState
 @MainActor static func list(_ shot: Shot, revision: UUID? = nil) -> [ReviewItem] {
  shot.marks.compactMap { mark in
   let text: String
   if mark.tool == "number.circle", !mark.note.isEmpty { text = "\(mark.text). \(mark.note)" }
   else if let instruction = AgentFeedback.instruction(for:mark,size:shot.size) { text = instruction }
   else { return nil }
   return ReviewItem(id:mark.id,text:text,state:(revision.map { shot.revisionReviews[$0] ?? [:] } ?? shot.reviews)[mark.id] ?? .open)
  }
 }
 @MainActor static func outstanding(_ shot: Shot) -> String {
  list(shot).filter { $0.state != .resolved }.map { $0.text }.joined(separator:"\n")
 }
}

extension Studio {
 func review(_ mark: UUID, on id: UUID, revision: UUID? = nil, state: ReviewState) {
  guard !isPrivate, let i = shots.firstIndex(where:{ $0.id == id }),
        shots[i].marks.contains(where:{ $0.id == mark }) else { return }
  if let revision {
   shots[i].revisionReviews[revision,default:[:]][mark] = state == .open ? nil : state
  } else { shots[i].reviews[mark] = state == .open ? nil : state }
  historyChanged(shots[i],imageChanged:false)
 }
}

struct RevisionReview: View {
 @ObservedObject var s: Studio
 let pair: ReviewPair
 @State private var swapped = false
 @State private var copied = false
 @State private var evidence: [UUID:String] = [:]
 var body: some View {
  VStack(alignment:.leading,spacing:12) {
   HStack {
    Text("Compare Captures").font(.title2.weight(.semibold))
    Spacer()
    Button("Swap Sides") { swapped.toggle(); copied = false }
    Button("Done") { s.reviewPair = nil }.keyboardShortcut(.cancelAction)
   }
   if let before = s.shots.first(where:{ $0.id == pair.before }),
      let after = s.shots.first(where:{ $0.id == pair.after }) {
    HStack(spacing:14) {
     ForEach(swapped ? [after,before] : [before,after]) { shot in
      ReviewImage(s:s,shot:shot,role:shot.id == before.id ? "Original" : "Revision")
     }
    }
    .task(id:before.id) {
     evidence = [:]
     let result = await s.movementEvidence(before,after)
     if !Task.isCancelled { evidence = result; copied = false }
    }
    let items = ReviewItem.list(before,revision:after.id)
    if items.isEmpty {
     Text("Add numbered notes or instructions to the original to track changes.").foregroundStyle(.secondary)
    } else {
     Divider()
     HStack {
      let remaining = items.filter { $0.state != .resolved }.count
      Text(items.count == 1 ? (remaining == 0 ? "Request resolved" : "1 outstanding request") : "\(remaining) of \(items.count) requests outstanding").font(.headline)
      Spacer()
      Button(copied ? "Copied" : "Copy Outstanding") {
       let text = items.filter { $0.state != .resolved }.map { item in
        item.text + (evidence[item.id].map { " " + $0 } ?? "")
       }.joined(separator:"\n")
       guard !text.isEmpty, !s.isPrivate, s.privateDraft == nil else { return }
       s.clipboardRequest = UUID()
       NSPasteboard.general.clearContents()
       copied = NSPasteboard.general.setString(text,forType:.string)
      }.disabled(remaining == 0)
     }
     ScrollView {
      VStack(spacing:10) {
       ForEach(items) { item in
        HStack {
         VStack(alignment:.leading,spacing:3) {
          Text(verbatim:item.text).strikethrough(item.state == .resolved)
          if before.marks.contains(where:{ $0.id == item.id && $0.proposal?.kind == .move }) {
           Text(evidence[item.id] ?? "Verify manually · no unique match confirmed").font(.callout).foregroundStyle(.secondary)
          }
         }.frame(maxWidth:.infinity,alignment:.leading)
         Picker("Status",selection:Binding(get:{ item.state },set:{ state in
          s.review(item.id,on:before.id,revision:after.id,state:state); copied = false
         })) {
          ForEach(ReviewState.allCases,id:\.self) { Text($0.rawValue).tag($0) }
         }.labelsHidden().frame(width:125)
        }
       }
      }
     }.frame(height:116)
    }
   } else { Text("One of these captures is no longer in history.") }
  }.padding(20).frame(width:880,height:550)
 }
}

private struct ReviewImage: View {
 @ObservedObject var s: Studio
 let shot: Shot
 let role: String
 @State private var zoom: CGFloat = 1
 @State private var rendered: NSImage?
 var body: some View {
  VStack {
   HStack {
    Text(role).font(.headline)
    Text(shot.name).lineLimit(1).foregroundStyle(.secondary)
    Spacer()
    Picker("Zoom",selection:$zoom) {
     Text("Fit").tag(CGFloat(1))
     Text("2×").tag(CGFloat(2))
     Text("4×").tag(CGFloat(4))
    }.labelsHidden().frame(width:70)
   }
   GeometryReader { proxy in
    let preview = rendered ?? s.stackThumbnail(shot)
    let factor = min(proxy.size.width/preview.size.width,proxy.size.height/preview.size.height)*zoom
    ScrollView([.horizontal,.vertical]) {
     Image(nsImage:preview).resizable().frame(width:preview.size.width*factor,height:preview.size.height*factor)
      .frame(minWidth:proxy.size.width,minHeight:proxy.size.height)
    }.background(stageColor)
   }
  }.task(id:shot.marks) {
   rendered = nil
   if let image = shot.detachedImage, let rep = image.representations.first,
      CGFloat(rep.pixelsWide)*CGFloat(rep.pixelsHigh) <= 16_000_000 {
    rendered = s.render(image,marks:shot.marks)
   }
  }
 }
}

@MainActor func feedbackEditorTest() -> Bool {
 let s = Studio()
 let image = NSImage(size:NSSize(width:320,height:180))
 image.lockFocus(); NSColor.white.setFill(); CGRect(origin:.zero,size:image.size).fill(); image.unlockFocus()
 s.add(image,name:"Original",activeApp:"Demo")
 let id = s.shots[0].id
 s.toggleFavorite(id); s.galleryFilter = .favorites
 s.appFilter = "Other"; guard s.visibleCaptures.isEmpty else { return false }
 s.appFilter = "Demo"; guard s.visibleCaptures.count == 1 else { return false }
 let arrow = Mark(tool:"arrow.up.right",start:CGPoint(x:0.2,y:0.5),end:CGPoint(x:0.4,y:0.5))
 s.commit([arrow]); s.editFeedback(arrow)
 guard let target = s.feedbackTarget else { return false }
 s.saveFeedback(target,text:"")
 guard let mark = s.marks.first, mark.feedback == "",
       let roundTrip = try? JSONDecoder().decode(HistoryMark.self,from:JSONEncoder().encode(HistoryMark(mark))),
       roundTrip.mark?.feedback == "", ReviewItem.outstanding(s.shots[0]).contains("64 pt") else { return false }
 s.review(mark.id,on:id,state:.resolved)
 guard ReviewItem.outstanding(s.shots[0]).isEmpty else { return false }
 s.commit(s.marks + [Mark(tool:"drop.halffull",start:.zero,end:CGPoint(x:1,y:1))])
 let details = s.feedbackImages(s.shots[0])
 guard details.count == 1, let rep = details[0].representations.first as? NSBitmapImageRep,
       rep.pixelsWide <= 512, let pixel = rep.colorAt(x:rep.pixelsWide/2,y:rep.pixelsHigh/2)?.usingColorSpace(.deviceRGB),
       pixel.redComponent < 0.02, Studio(isPrivate:true).feedbackImages(s.shots[0]).isEmpty else { return false }
 s.selectedMark = mark.id; s.nudge(124,step:1)
 return s.shots[0].reviews.isEmpty && !ReviewItem.outstanding(s.shots[0]).isEmpty
}
