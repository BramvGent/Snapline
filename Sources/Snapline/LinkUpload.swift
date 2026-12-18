import Foundation
import Security
import CryptoKit

// Each project gets its own random upload credential in this Mac’s Keychain.
// Never accept Supabase API keys, arbitrary endpoints or redirected requests.
struct LinkProject {
 static let maxBytes = 6_000_000
 let reference: String
 private let token: String
 private var host: String { reference + ".supabase.co" }

 init?(code: String) {
  let code = code.trimmingCharacters(in:.whitespacesAndNewlines)
  guard code.wholeMatch(of:#/[a-z0-9]{20}\.[0-9a-f]{64}/#) != nil else { return nil }
  reference = String(code.prefix(20))
  token = String(code.suffix(64))
 }

 static func projectID(_ input: String) -> String? {
  let text = input.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
  if text.wholeMatch(of:#/[a-z0-9]{20}/#) != nil { return text }
  // Extract only the ID. Never forward the dashboard path or query to the function.
  if let match = text.wholeMatch(of:#/https:\/\/supabase\.com\/dashboard\/project\/([a-z0-9]{20})(?:[\/?#].*)?/#) {
   return String(match.1)
  }
  guard let match = text.wholeMatch(of:#/https:\/\/([a-z0-9]{20})\.supabase\.co\/?/#) else { return nil }
  return String(match.1)
 }

 private static func generate(for reference: String) throws -> LinkProject {
  let bytes = SymmetricKey(size:.bits256).withUnsafeBytes { $0.map { String(format:"%02x",$0) }.joined() }
  guard let project = LinkProject(code:reference + "." + bytes) else { throw UploadError.keychain }
  return project
 }

 // The dashboard gets only a verifier. The upload credential stays in Keychain.
 func functionSource() throws -> String {
  let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
  let source = bundle.url(forResource:"snapline-upload",withExtension:"ts")
  guard let source else { throw CocoaError(.fileNoSuchFile) }
  let hash = SHA256.hash(data:Data(token.utf8)).map { String(format:"%02x",$0) }.joined()
  return try String(contentsOf:source,encoding:.utf8) + "\nDeno.serve(req => upload(req, \"\(hash)\"));\n"
 }

 func request(for png: Data?) throws -> URLRequest {
  if let png, png.count > Self.maxBytes { throw UploadError.tooLarge }
  let endpoint = URL(string:"https://\(host)/functions/v1/snapline-upload")!
  var request = URLRequest(url:endpoint,timeoutInterval:45)
  request.setValue("Bearer " + token,forHTTPHeaderField:"Authorization")
  if let png {
   request.httpMethod = "POST"
   request.setValue("image/png",forHTTPHeaderField:"Content-Type")
   request.httpBody = png
  }
  return request
 }

 private func validate(status: Int) throws {
  switch status {
  case 200: break
  case 401,403: throw UploadError.unauthorized
  case 404: throw UploadError.missingFunction
  case 413: throw UploadError.tooLarge
  case 429,507: throw UploadError.limit
  default: throw UploadError.unavailable
  }
 }

 func link(from data: Data, status: Int) throws -> URL {
  try validate(status:status)
  struct Reply: Decodable { let url: URL }
  guard let link = try? JSONDecoder().decode(Reply.self,from:data).url,
        link.scheme == "https", link.host == host, link.port == nil,
        link.user == nil, link.password == nil, link.fragment == nil,
        link.path == "/storage/v1/object/sign/snapline-links/v1/" + link.lastPathComponent,
        link.pathExtension == "png", UUID(uuidString:link.deletingPathExtension().lastPathComponent) != nil,
        let query = URLComponents(url:link,resolvingAgainstBaseURL:false)?.queryItems,
        query.contains(where:{ $0.name == "token" && $0.value?.isEmpty == false })
  else { throw UploadError.invalidLink }
  return link
 }

 func verify() async throws {
  let (data, status) = try await send(nil)
  try validate(status:status)
  struct Check: Decodable { let snapline: Int }
  guard (try? JSONDecoder().decode(Check.self,from:data).snapline) == 1 else { throw UploadError.missingFunction }
 }

 func upload(_ png: Data) async throws -> URL {
  let (data, status) = try await send(png)
  return try link(from:data,status:status)
 }

 private func send(_ png: Data?) async throws -> (Data,Int) {
  let request = try request(for:png)
  let config = URLSessionConfiguration.ephemeral
  config.urlCache = nil
  config.timeoutIntervalForResource = 60
  let session = URLSession(configuration:config,delegate:NoRedirects(),delegateQueue:nil)
  defer { session.finishTasksAndInvalidate() }
  let (data, response) = try await session.data(for:request)
  guard let http = response as? HTTPURLResponse else { throw UploadError.invalidLink }
  return (data,http.statusCode)
 }

 private final class NoRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
   completionHandler(nil)
  }
 }

 private static func query(_ reference: String) -> [String:Any] {
  [kSecClass as String:kSecClassGenericPassword,
   kSecAttrService as String:"com.bramvgent.snapline.upload",
   kSecAttrAccount as String:reference]
 }

 static func load(_ reference: String) throws -> LinkProject? {
  var options = query(reference)
  options[kSecReturnData as String] = true
  var result: CFTypeRef?
  let status = SecItemCopyMatching(options as CFDictionary,&result)
  if status == errSecItemNotFound { return nil }
  guard status == errSecSuccess, let data = result as? Data,
        let project = LinkProject(code:String(decoding:data,as:UTF8.self)), project.reference == reference else { throw UploadError.keychain }
  return project
 }

 static func forSetup(_ reference: String) throws -> LinkProject {
  if let saved = try load(reference) { return saved }
  let project = try generate(for:reference)
  var item = query(reference)
  item[kSecValueData as String] = Data((reference + "." + project.token).utf8)
  guard SecItemAdd(item as CFDictionary,nil) == errSecSuccess else { throw UploadError.keychain }
  return project
 }
}

enum UploadError: LocalizedError {
 case keychain, unauthorized, missingFunction, tooLarge, limit, unavailable, invalidLink
 var errorDescription: String? {
  switch self {
  case .keychain: return "Couldn’t access the upload key in Keychain. Check your Keychain permissions."
  case .unauthorized: return "Check that you deployed this Mac’s function code and turned off Verify JWT."
  case .missingFunction: return "Couldn’t find the Snapline upload function. Check the project and deployment."
  case .tooLarge: return "This PNG exceeds 6 MB. Crop the capture and try again."
  case .limit: return "Upload limit reached. Try later or remove old PNGs in Supabase Storage."
  case .unavailable: return "Couldn’t upload the PNG. Check your connection and Supabase project, then retry."
  case .invalidLink: return "Supabase didn’t return a valid link. Check Storage before retrying."
  }
 }
}
