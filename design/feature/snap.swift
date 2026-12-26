// snap <page.html> <out.png> <width> <height>: a picture of a web page, at twice the size.
import AppKit
import WebKit
final class Snap: NSObject, WKNavigationDelegate {
    let out: String, w: CGFloat; init(_ out: String, _ w: CGFloat) { self.out = out; self.w = w }
    func webView(_ v: WKWebView, didFinish n: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let c = WKSnapshotConfiguration(); c.snapshotWidth = NSNumber(value: Double(self.w * 2))
            v.takeSnapshot(with: c) { image, error in
                guard let t = image?.tiffRepresentation, let png = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) else { print(error as Any); exit(1) }
                try! png.write(to: URL(fileURLWithPath: self.out)); exit(0)
            }
        }
    }
}
let a = CommandLine.arguments, w = Double(a[3])!, h = Double(a[4])!, page = URL(fileURLWithPath: a[1])
NSApplication.shared.setActivationPolicy(.prohibited)
let view = WKWebView(frame: NSRect(x: 0, y: 0, width: w, height: h)), snap = Snap(a[2], w); view.navigationDelegate = snap
view.loadFileURL(page, allowingReadAccessTo: URL(fileURLWithPath: "/")); NSApplication.shared.run()
