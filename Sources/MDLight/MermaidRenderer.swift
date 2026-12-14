import AppKit
import WebKit

extension Notification.Name {
    static let mdlightMermaidDidRender = Notification.Name("MDLightMermaidDidRender")
}

enum MermaidImageState {
    case ready(NSImage)
    case loading
    case failed(String)
}

/// Renders Mermaid source in an isolated, off-screen web view, then captures
/// the diagram for the native text system as an NSImage. Only the render engine
/// uses WebKit; the reader itself remains an NSTextView.
final class MermaidRenderer: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    static let shared = MermaidRenderer()

    private struct Key: Hashable {
        let source: String
        let appearance: String
    }

    private struct Request {
        let id = UUID()
        let key: Key
        let source: String
        let palette: ReaderPalette
        let dark: Bool
    }

    private enum CachedResult {
        case image(NSImage)
        case failure(String)
    }

    private var cache: [Key: CachedResult] = [:]
    private var cacheOrder: [Key] = []
    private var pending = Set<Key>()
    private var queue: [Request] = []
    private var current: Request?
    private var webView: WKWebView?
    private var pageReady = false
    private var timeout: DispatchWorkItem?

    func image(for source: String, theme: ReaderTheme, palette: ReaderPalette) -> MermaidImageState {
        dispatchPrecondition(condition: .onQueue(.main))

        let dark = resolvedDarkAppearance(for: theme)
        let key = Key(source: source, appearance: dark ? "dark" : "light-\(theme.rawValue)")
        if let cached = cache[key] {
            switch cached {
            case .image(let image): return .ready(image)
            case .failure(let message): return .failed(message)
            }
        }

        if pending.insert(key).inserted {
            queue.append(Request(key: key, source: source, palette: palette, dark: dark))
            if queue.count == 1 && current == nil {
                DispatchQueue.main.async { [weak self] in self?.startNextIfNeeded() }
            }
        }
        return .loading
    }

    private func startNextIfNeeded() {
        guard current == nil, !queue.isEmpty else { return }
        let request = queue.removeFirst()
        current = request

        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.current?.id == request.id else { return }
            self.resetWebView()
            self.finish(.failure("Rendering timed out."))
        }
        self.timeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: timeout)

        if let webView {
            if pageReady { render(request, in: webView) }
        } else {
            loadWebView()
        }
    }

    private func loadWebView() {
        guard let scriptURL = Bundle.main.url(forResource: "mermaid.min.js", withExtension: "lzfse"),
              let packed = try? Data(contentsOf: scriptURL),
              let decoded = try? (packed as NSData).decompressed(using: .lzfse),
              let script = String(data: decoded as Data, encoding: .utf8) else {
            finish(.failure("The bundled Mermaid renderer could not be loaded."))
            return
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.add(self, name: "mermaid")
        configuration.userContentController.addUserScript(WKUserScript(
            source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))

        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1600, height: 1200), configuration: configuration)
        view.underPageBackgroundColor = .clear
        view.navigationDelegate = self
        webView = view

        let html = """
        <!doctype html>
        <html><head><meta charset="utf-8"><style>html,body{margin:0;padding:0;background:transparent;overflow:hidden}</style></head>
        <body><div id="host"></div></body></html>
        """
        view.loadHTMLString(html, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView, let request = current else { return }
        webView.configuration.userContentController.removeAllUserScripts()
        pageReady = true
        render(request, in: webView)
    }

    private func render(_ request: Request, in webView: WKWebView) {
        webView.frame.size = NSSize(width: 1600, height: 1200)
        let source = javascriptLiteral(request.source)
        let id = request.id.uuidString
        let foreground = cssColor(request.palette.foreground)
        let secondary = cssColor(request.palette.secondary)
        let surface = cssColor(request.palette.codeBackground)
        let accent = cssColor(request.palette.link)
        let theme = request.dark ? "dark" : "base"

        let javascript = """
        void (async () => {
          const send = payload => window.webkit.messageHandlers.mermaid.postMessage({ id: '\(id)', ...payload });
          try {
            if (typeof mermaid === 'undefined') throw new Error('Mermaid failed to load.');
            const host = document.getElementById('host');
            host.replaceChildren();
            for (const element of [document.documentElement, document.body]) {
              element.style.removeProperty('width');
              element.style.removeProperty('height');
            }
            document.documentElement.style.background = '\(surface)';
            document.body.style.background = '\(surface)';
            mermaid.initialize({
              startOnLoad: false,
              securityLevel: 'strict',
              theme: '\(theme)',
              htmlLabels: true,
              deterministicIds: true,
              flowchart: { htmlLabels: true, useMaxWidth: false },
              themeVariables: {
                background: 'transparent',
                primaryColor: '\(surface)',
                primaryTextColor: '\(foreground)',
                primaryBorderColor: '\(accent)',
                lineColor: '\(secondary)',
                secondaryColor: '\(surface)',
                secondaryTextColor: '\(foreground)',
                secondaryBorderColor: '\(secondary)',
                tertiaryColor: '\(surface)',
                tertiaryTextColor: '\(foreground)',
                tertiaryBorderColor: '\(secondary)',
                noteBkgColor: '\(surface)',
                noteTextColor: '\(foreground)',
                noteBorderColor: '\(secondary)',
                textColor: '\(foreground)',
                edgeLabelBackground: '\(surface)',
                fontFamily: '-apple-system, BlinkMacSystemFont, sans-serif'
              }
            });
            const result = await mermaid.render('mdlight-diagram', \(source));
            host.innerHTML = result.svg;
            const svg = host.querySelector('svg');
            if (!svg) throw new Error('Mermaid returned no SVG.');
            const viewBox = svg.viewBox && svg.viewBox.baseVal;
            let width = viewBox && viewBox.width ? viewBox.width : svg.getBBox().width;
            let height = viewBox && viewBox.height ? viewBox.height : svg.getBBox().height;
            width = Math.max(1, Math.ceil(width));
            height = Math.max(1, Math.ceil(height));
            svg.setAttribute('width', String(width));
            svg.setAttribute('height', String(height));
            svg.style.maxWidth = 'none';
            document.documentElement.style.width = width + 'px';
            document.documentElement.style.height = height + 'px';
            document.body.style.width = width + 'px';
            document.body.style.height = height + 'px';
            send({ width, height });
          } catch (error) {
            const message = error && error.message ? error.message : String(error);
            send({ error: message });
          }
        })()
        """

        webView.evaluateJavaScript(javascript) { [weak self] _, error in
            guard let self, self.current?.id == request.id else { return }
            if let error {
                self.resetWebView()
                self.finish(.failure(error.localizedDescription))
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "mermaid", message.webView === webView,
              let result = message.body as? [String: Any], let request = current,
              result["id"] as? String == request.id.uuidString else { return }
        if let message = result["error"] as? String {
            finish(.failure(concise(message)))
            return
        }
        guard let width = result["width"] as? NSNumber,
              let height = result["height"] as? NSNumber,
              let webView else {
            finish(.failure("Mermaid returned an unreadable result."))
            return
        }
        let size = NSSize(width: max(1, width.doubleValue), height: max(1, height.doubleValue))
        webView.frame = NSRect(origin: .zero, size: size)
        let snapshot = WKSnapshotConfiguration()
        snapshot.rect = NSRect(origin: .zero, size: size)
        snapshot.afterScreenUpdates = true
        DispatchQueue.main.async { [weak self, weak webView] in
            guard let self, let webView, self.current?.id == request.id else { return }
            webView.takeSnapshot(with: snapshot) { image, error in
                guard self.current?.id == request.id else { return }
                if let image, image.isValid {
                    self.finish(.image(image))
                } else {
                    self.finish(.failure(error?.localizedDescription ?? "The rendered diagram could not be captured."))
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView else { return }
        resetWebView()
        finish(.failure(error.localizedDescription))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    private func finish(_ result: CachedResult) {
        guard let request = current else { return }
        timeout?.cancel()
        timeout = nil
        cache[request.key] = result
        cacheOrder.append(request.key)
        if cacheOrder.count > 64 {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
        pending.remove(request.key)
        current = nil

        startNextIfNeeded()
        if current == nil { resetWebView() }
        NotificationCenter.default.post(name: .mdlightMermaidDidRender, object: request.key.source)
    }

    private func resetWebView() {
        webView?.navigationDelegate = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "mermaid")
        webView?.stopLoading()
        webView = nil
        pageReady = false
    }

    private func resolvedDarkAppearance(for theme: ReaderTheme) -> Bool {
        if theme == .dark { return true }
        if theme == .light || theme == .sepia { return false }
        return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func javascriptLiteral(_ string: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: string, options: .fragmentsAllowed),
              let literal = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return literal
    }

    private func cssColor(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return "#808080" }
        return String(format: "#%02X%02X%02X", Int(rgb.redComponent * 255), Int(rgb.greenComponent * 255), Int(rgb.blueComponent * 255))
    }

    private func concise(_ message: String) -> String {
        let firstLine = message.components(separatedBy: .newlines).first ?? message
        return String(firstLine.prefix(180))
    }
}
