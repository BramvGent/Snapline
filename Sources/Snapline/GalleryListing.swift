import AppKit
import Combine

// Keep the day groups and filtered order together so selection and OCR progress
// do not have to regroup a large library or scan it again for every cell.
final class GalleryListing {
 let captures: [Shot]
 let groups: [Date:[Shot]]
 let days: [Date]
 let apps: [String]
 let searchRevision: Int
 private let offsets: [UUID:Int]

 init(captures: [Shot], all: [Shot], searchRevision: Int) {
  self.captures = captures
  self.searchRevision = searchRevision
  let calendar = Calendar.current
  groups = Dictionary(grouping:captures) { calendar.startOfDay(for:$0.date) }
  days = groups.keys.sorted(by:>)
  apps = Set(all.compactMap(\.activeApp)).sorted()
  offsets = Dictionary(uniqueKeysWithValues:captures.enumerated().map { ($1.id,$0) })
 }

 func nearby(_ id: UUID) -> [Shot] {
  guard let index = offsets[id] else { return [] }
  return captures.neighbors(of:index)
 }
}

extension Array where Element == Shot {
 func neighbors(of index: Int) -> [Shot] {
  // Closest first, in both directions. The loader skips in-memory neighbors.
  [1,-1,2,-2,3,-3,4,-4].compactMap { indices.contains(index+$0) ? self[index+$0] : nil }
 }
}

// The sidebar needs only the list and selection, never global tool, hover,
// drag, status or keyboard changes. Unmount its rows while collapsed.
@MainActor final class SidebarUpdates: ObservableObject {
 @Published var collapsed = true
 private var changes: AnyCancellable?

 init(_ studio: Studio) {
  changes = Publishers.Merge3(
   studio.$shots.dropFirst().map { _ in () },
   studio.$selected.removeDuplicates().dropFirst().map { _ in () },
   studio.$section.removeDuplicates().dropFirst().map { _ in () }
  ).sink { [weak self] in
   guard let self, !self.collapsed else { return }
   self.objectWillChange.send()
  }
 }
}

@MainActor func galleryListingTest() -> Bool {
 let studio = Studio()
 let sidebar = SidebarUpdates(studio)
 var updates = 0
 let observer = sidebar.objectWillChange.sink { updates += 1 }
 defer { observer.cancel() }
 let now = Date()
 studio.shots = (0..<240).map { index in
  var shot = Shot(image:nil,name:"Shot \(index)",date:now.addingTimeInterval(-(Double(index)+0.5)*3600))
  shot.activeApp = index.isMultiple(of:2) ? "First" : "Second"
  return shot
 }
 studio.section = "History"
 guard updates == 0 else { return false }
 sidebar.collapsed = false
 updates = 0
 let listing = studio.galleryListing
 let middle = studio.shots[55].id
 let around = listing.nearby(middle)
 guard listing.captures.count == 240, listing.apps == ["First","Second"],
       around.count == 8, around.first?.id == studio.shots[56].id,
       listing.nearby(studio.shots[0].id).count == 4 else { return false }
 studio.chooseTool("rectangle")
 studio.hoveredNumber = UUID()
 studio.toggleCaptureSelection(middle)
 studio.searchProgress = "Working"
 guard updates == 0, studio.galleryListing === listing else { return false }
 studio.appFilter = "First"
 guard studio.galleryListing.captures.count == 120,
       studio.galleryListing.nearby(middle).isEmpty, studio.captureSelection.isEmpty else { return false }
 studio.search = "Shot 238"
 guard studio.galleryListing.captures.map(\.id) == [studio.shots[238].id] else { return false }
 studio.shots[238].name = "Renamed"
 guard updates == 1, studio.galleryListing.captures.isEmpty else { return false }
 studio.section = "Workspace"
 guard updates == 2 else { return false }
 studio.search = ""
 studio.appFilter = nil
 studio.select(studio.shots[0].id)
 let badge = Mark(tool:"number.circle",start:.zero,end:.zero,text:"1")
 studio.commit([badge]); studio.beginNote(badge)
 studio.numberDraft.text = "Still editing"
 studio.stack.add(middle)
 studio.historyRetention = .day
 updates = 0
 studio.pruneHistory()
 return updates == 1 && studio.shots.count == 24 && studio.stack.ids.isEmpty &&
        studio.editingNote == badge.id && studio.numberDraft.text == "Still editing" && studio.marks == [badge]
}
