import SwiftUI

struct LinkDraft: Identifiable {
 let id = UUID()
 let reference: String
 let image: NSImage
}

extension Studio {
 var canShareLink: Bool {
  linkReference != nil && !isPrivate && privateDraft == nil && section == "Workspace" && selected != nil
 }

 func reviewLink() {
  guard canShareLink, linkDraft == nil, !capturing, !stack.delivering, feedbackTarget == nil,
        reviewPair == nil, let reference = linkReference, let image = flattened() else { return }
  linkDraft = LinkDraft(reference:reference,image:image)
 }

 // A later copy, including one in a different application, always wins.
 func copyLink(_ link: URL, request: UUID, stamp: Int, to board: NSPasteboard) -> Bool {
  guard canShareLink, clipboardRequest == request, board.changeCount == stamp else { return false }
  board.clearContents()
  return board.setString(link.absoluteString,forType:.string)
 }
}

extension View {
 @MainActor func linkSharing(_ studio: Studio, quick: Bool = false) -> some View {
  sheet(item:Binding(get:{ (studio.markup != nil) == quick ? studio.linkDraft : nil },set:{
   if (studio.markup != nil) == quick { studio.linkDraft = $0 }
  })) { draft in
   LinkReview(s:studio,draft:draft)
  }
 }
}

struct LinkReview: View {
 @ObservedObject var s: Studio
 let draft: LinkDraft
 @State private var png: Data?
 @State private var preview: NSImage?
 @State private var problem: String?
 @State private var uploading = false
 @State private var link: URL?
 @State private var copied = false

 var body: some View {
  VStack(alignment:.leading,spacing:14) {
   HStack {
    Label(link == nil ? "Upload to Link" : (copied ? "Link Copied" : "Link Ready"),
          systemImage:copied ? "checkmark.circle.fill" : "link").font(.title2.weight(.semibold))
    Spacer()
    if let png { Text("PNG · " + ByteCountFormatter.string(fromByteCount:Int64(png.count),countStyle:.file))
      .foregroundStyle(.secondary).monospacedDigit() }
   }
   ZStack {
    RoundedRectangle(cornerRadius:8).fill(Color.primary.opacity(0.06))
    if let preview { Image(nsImage:preview).resizable().scaledToFit().padding(8) }
    else if problem == nil { ProgressView("Preparing PNG…") }
   }.frame(height:230)
   if link == nil {
    Text("Check the image and redactions. Only this flattened PNG will be sent to \(draft.reference).supabase.co.")
     .fixedSize(horizontal:false,vertical:true)
   } else if !copied {
    Text("The link wasn’t copied. Choose Copy Link when you’re ready.")
   }
   footnote("Anyone with the link can view this image for 24 hours. Clearing local history won’t remove the upload.")
   if let problem { Text(problem).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
   HStack {
    Spacer()
    if let link {
     Button(copied ? "Copy Again" : "Copy Link") {
      let request = UUID()
      s.clipboardRequest = request
      copy(link,request:request,stamp:NSPasteboard.general.changeCount)
     }
     Button("Done") {
      s.linkDraft = nil
      if s.markup != nil { s.finishMarkup() }
     }.keyboardShortcut(.defaultAction)
    } else if uploading {
     ProgressView().controlSize(.small)
     Text("Uploading…").foregroundStyle(.secondary)
    } else {
     Button("Cancel") { s.linkDraft = nil }.keyboardShortcut(.cancelAction)
     Button("Upload & Copy Link",action:upload).buttonStyle(.borderedProminent)
      .disabled(png == nil || !s.canShareLink)
    }
   }
  }.padding(22).frame(width:480).fixedSize(horizontal:false,vertical:true)
   .interactiveDismissDisabled(uploading)
   .onAppear {
    guard png == nil else { return }
    // Show the exact bytes that will be sent. Never fall back to the original.
    s.encode(draft.image,deliver:{ $0 }) { result in
     guard case let .success(data) = result, let image = NSImage(data:data) else {
      problem = "Couldn’t prepare this PNG."; return
     }
     preview = image
     guard data.count <= LinkProject.maxBytes else { problem = UploadError.tooLarge.errorDescription; return }
     png = data
    }
   }
 }

 private func upload() {
  guard let png, !uploading, s.canShareLink, s.linkDraft?.id == draft.id,
        s.linkReference == draft.reference else { return }
  let request = UUID(), stamp = NSPasteboard.general.changeCount
  s.clipboardRequest = request
  uploading = true
  problem = nil
  Task { @MainActor in
   defer { uploading = false }
   do {
    guard let project = try LinkProject.load(draft.reference) else { throw UploadError.keychain }
    guard s.linkDraft?.id == draft.id, s.canShareLink else { return }
    let url = try await project.upload(png)
    guard s.linkDraft?.id == draft.id, s.canShareLink else { return }
    s.markupAutoCopy = false
    link = url
    copy(url,request:request,stamp:stamp)
   } catch {
    problem = (error as? UploadError ?? .unavailable).errorDescription
   }
  }
 }

 private func copy(_ url: URL, request: UUID, stamp: Int) {
  copied = s.copyLink(url,request:request,stamp:stamp,to:.general)
  s.status = copied ? "Link copied · Expires in 24 hours" : "Image uploaded · Link not copied"
 }
}

// Offline, with a synthetic project and an isolated pasteboard. No Keychain access.
@MainActor func linkSharingTest(image: NSImage) -> Bool {
 let reference = "abcdefghijklmnopqrst", token = String(repeating:"a",count:64)
 let origin = "https://\(reference).supabase.co"
 let dashboard = "https://supabase.com/dashboard/project/\(reference)"
 guard LinkProject.projectID(origin + "/") == reference, LinkProject.projectID(reference) == reference,
       LinkProject.projectID(dashboard) == reference,
       LinkProject.projectID(dashboard + "/functions?sort=name#list") == reference,
       LinkProject.projectID(dashboard + "extra") == nil,
       LinkProject.projectID("https://example.org/dashboard/project/" + reference) == nil,
       LinkProject.projectID(origin + ".example.org") == nil, LinkProject.projectID("http://\(reference).supabase.co") == nil,
       LinkProject.projectID(origin + "/anything") == nil, LinkProject(code:reference + ".sb_secret_123") == nil,
       let project = LinkProject(code:reference + "." + token),
       let source = try? project.functionSource(), source.contains("Deno.serve("), !source.contains(token),
       let verify = try? project.request(for:nil), verify.httpBody == nil, verify.httpMethod == "GET" else { return false }
 let s = Studio(), draft = Studio(isPrivate:true)
 s.add(image,name:"No upload by default")
 s.reviewLink()
 guard !s.canShareLink, s.linkDraft == nil else { return false }
 draft.add(image,name:"Private")
 draft.linkReference = reference
 draft.reviewLink()
 s.linkReference = reference
 s.privateDraft = draft
 s.reviewLink()
 guard draft.linkDraft == nil, s.linkDraft == nil else { return false }
 s.privateDraft = nil
 s.commit([Mark(tool:"drop.halffull",start:.zero,end:CGPoint(x:1,y:1))])
 s.reviewLink()
 guard let review = s.linkDraft, let png = Studio.pngData(review.image),
       png == Studio.pngData(s.render(image,marks:s.marks)), png != Studio.pngData(image),
       let post = try? project.request(for:png), post.httpMethod == "POST", post.httpBody == png,
       post.url?.absoluteString == origin + "/functions/v1/snapline-upload",
       post.value(forHTTPHeaderField:"Content-Type") == "image/png",
       post.value(forHTTPHeaderField:"Authorization") == "Bearer " + token,
       (try? project.request(for:Data(count:LinkProject.maxBytes+1))) == nil else { return false }
 func parse(_ address: String, status: Int = 200) -> URL? {
  guard let json = try? JSONEncoder().encode(["url":address]) else { return nil }
  return try? project.link(from:json,status:status)
 }
 let path = "/storage/v1/object/sign/snapline-links/v1/\(UUID()).png"
 let address = origin + path + "?token=sample"
 guard let url = parse(address), parse(origin + path) == nil,
       parse("https://example.com" + path + "?token=sample") == nil,
       parse(address,status:401) == nil, parse(address,status:507) == nil else { return false }
 let board = NSPasteboard.withUniqueName()
 defer { board.releaseGlobally() }
 let request = s.clipboardRequest, stamp = board.changeCount
 board.clearContents()
 board.setString("Newer copy",forType:.string)
 guard !s.copyLink(url,request:request,stamp:stamp,to:board),
       !s.copyLink(url,request:UUID(),stamp:board.changeCount,to:board),
       board.string(forType:.string) == "Newer copy",
       s.copyLink(url,request:request,stamp:board.changeCount,to:board),
       board.string(forType:.string) == address else { return false }
 s.remove(s.selected!)
 return s.linkDraft == nil && !s.canShareLink
}
