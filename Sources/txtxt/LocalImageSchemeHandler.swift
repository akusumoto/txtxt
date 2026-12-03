import UniformTypeIdentifiers
import WebKit

/// Serves images that sit next to the Markdown file. `WKWebView` refuses
/// `file://` loads from a page given to `loadHTMLString`, so the preview
/// uses `txtxt-local://doc/<relative path>` and this handler reads the file.
final class LocalImageSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "txtxt-local"
    static let baseURL = URL(string: "\(scheme)://doc/")!

    /// The folder of the document being previewed.
    var directory: URL?

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let directory, let url = urlSchemeTask.request.url,
              case let file = directory.appendingPathComponent(url.path).standardizedFileURL,
              let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .image),
              let data = try? Data(contentsOf: file)
        else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let response = URLResponse(url: url, mimeType: type.preferredMIMEType, expectedContentLength: data.count, textEncodingName: nil)
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
