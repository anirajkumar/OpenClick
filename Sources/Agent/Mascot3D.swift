import AppKit
import SwiftUI
import WebKit

/// Finds where the mouse is relative to a view, so the mascot can look at it.
final class GazeProbe {
    weak var view: NSView?

    func direction() -> CGPoint {
        guard let view, let window = view.window, window.isVisible else { return .zero }
        let center = window.convertPoint(toScreen: view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil))
        return MascotGaze.direction(from: center, to: NSEvent.mouseLocation)
    }
}

struct GazeAnchor: NSViewRepresentable {
    let probe: GazeProbe
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        probe.view = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// The 3D Clicky in a see-through web view. Loads only the built-in script; nothing from the internet.
struct Mascot3DView: NSViewRepresentable {
    var mood: String
    var points: CGFloat

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var mood = "idle"
        let probe = GazeProbe()
        var timer: Timer?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            Task { @MainActor in Speaker.shared.sayNoNo() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let coordinator = context.coordinator
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(coordinator, name: "no")
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.setValue(false, forKey: "drawsBackground")
        let side = Int(points)
        web.loadHTMLString("""
        <body style="margin:0;background:transparent;overflow:hidden"><canvas id="c" style="width:\(side)px;height:\(side)px;cursor:pointer"></canvas>
        <script>\(MascotScript.js)
        window.clicky=makeClicky(document.getElementById('c'),\(side),()=>webkit.messageHandlers.no.postMessage(''));</script></body>
        """, baseURL: nil)
        coordinator.probe.view = web
        coordinator.timer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak web, weak coordinator] _ in
            guard let web, let coordinator, web.window?.isVisible == true else { return }
            let look = coordinator.probe.direction()
            web.evaluateJavaScript("window.clicky&&clicky.state(\(look.x),\(look.y),'\(coordinator.mood)')", completionHandler: nil)
        }
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) { context.coordinator.mood = mood }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.timer?.invalidate()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "no")
    }
}
