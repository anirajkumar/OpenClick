import AppKit
import SceneKit
import SwiftUI

/// Draws a `Diagram` in a see-through window over your work, or floating on the screen with no
/// background at all. Drag to turn it any way, click a part to read about it.
@MainActor
final class DiagramWindow {
    static let shared = DiagramWindow()
    private var window: NSPanel?

    /// A borderless panel can't take keys (or Esc) unless it says so.
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { close() }
    }

    func show(_ diagram: Diagram, floating: Bool = false) {
        let screen = (window?.isVisible == true ? window?.screen : NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        window?.close()   // after reading which screen it was on
        let size = floating ? NSSize(width: screen.width * 0.65, height: screen.height * 0.85) : NSSize(width: 760, height: 680)
        let frame = NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height)
        // With no background, clicks on empty space go through to whatever is underneath.
        let panel = Panel(contentRect: frame,
                          styleMask: floating ? [.borderless] : [.titled, .closable, .resizable, .fullSizeContentView, .hudWindow],
                          backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.isOpaque = false
        panel.hasShadow = !floating
        panel.backgroundColor = floating ? .clear : NSColor(calibratedRed: 0.08, green: 0.07, blue: 0.13, alpha: 0.82)
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.title = diagram.title
        panel.contentView = NSHostingView(rootView: DiagramPanel(
            diagram: diagram, floating: floating,
            toggle: { [weak self] in self?.show(diagram, floating: !floating) },
            close: { [weak panel] in panel?.close() }))
        window = panel
        panel.makeKeyAndOrderFront(nil)
    }
}

struct DiagramPanel: View {
    let diagram: Diagram
    let floating: Bool
    let toggle: () -> Void
    let close: () -> Void
    @State private var chosen: Int?

    static let ink = Color(red: 0.08, green: 0.07, blue: 0.13)

    var body: some View {
        VStack(spacing: 10) {
            header
            DiagramScene(diagram: diagram, picked: pick)
            if !floating { chips }
            if !floating || chosen != nil { card }
            if !floating {
                Text("Drag to turn · scroll to zoom · click a part for more · ⌥ drag to move · Esc to close")
                    .font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .padding(16)
        .frame(minWidth: 520, minHeight: 440)
    }

    /// The title is the handle: drag it to carry the object anywhere, another screen included.
    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right").foregroundStyle(PanelStyle.gradient)
                Text(diagram.title).font(.system(size: 16, weight: .bold, design: .rounded)).lineLimit(1)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(glass(Capsule()))
            .overlay(WindowDragHandle())
            .help("Drag to move, to another screen too")
            Spacer()
            pill(floating ? "Show panel" : "Float on screen", floating ? "macwindow" : "sparkles", filled: true, action: toggle)
            if floating { pill("Close", "xmark", action: close) }
        }
        .padding(.top, floating ? 0 : 14)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(diagram.parts.indices, id: \.self) { i in
                    pill(diagram.parts[i].name, nil, filled: chosen == i) { pick(i) }
                }
            }
        }
    }

    /// The explanation: the chosen part, or the summary before anything is chosen.
    private var card: some View {
        let part = chosen.map { diagram.parts[$0] }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(chosen.map { "\($0 + 1)" } ?? "✦")
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .frame(width: 24, height: 24).background(Circle().fill(PanelStyle.gradient))
                Text(part?.name ?? "About this").font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer()
                if let index = chosen {
                    icon("speaker.wave.2.fill", "Read aloud") { Speaker.shared.say(diagram.parts[index].explanation + " " + diagram.parts[index].details, force: true) }
                    icon("chevron.left", "Previous part") { pick((index + diagram.parts.count - 1) % diagram.parts.count) }
                    icon("chevron.right", "Next part") { pick((index + 1) % diagram.parts.count) }
                    icon("xmark", "Close explanation") { chosen = nil; Speaker.shared.stop() }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(part?.explanation ?? diagram.summary)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                    if let details = part?.details, !details.isEmpty {
                        Text(details).font(.system(size: 13, design: .rounded)).opacity(0.78)
                    }
                }
                .lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            .frame(height: part == nil ? 40 : 150)
            .id(chosen)   // each part starts at the top
        }
        .padding(16)
        .frame(maxWidth: 560)
        .background(glass(RoundedRectangle(cornerRadius: 18)))
    }

    private func glass<S: InsettableShape>(_ shape: S) -> some View {
        shape.fill(Self.ink.opacity(0.94))
            .overlay(shape.strokeBorder(PanelStyle.gradient, lineWidth: 1).opacity(0.65))
            .shadow(color: PanelStyle.pink.opacity(0.25), radius: 10)
    }

    private func pill(_ title: String, _ symbol: String?, filled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(filled ? AnyShapeStyle(PanelStyle.gradient) : AnyShapeStyle(Self.ink.opacity(0.94)), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                .frame(width: 26, height: 26).background(Circle().fill(Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private func pick(_ index: Int) {
        chosen = index
        Speaker.shared.say(diagram.parts[index].explanation)
    }
}

/// Dragging here moves the window, across screens as well.
private struct WindowDragHandle: NSViewRepresentable {
    private final class Handle: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// ⌥ drag on the object carries it; a plain drag turns it.
private final class DiagramSCNView: SCNView {
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option) { window?.performDrag(with: event) } else { super.mouseDown(with: event) }
    }
}

struct DiagramScene: NSViewRepresentable {
    let diagram: Diagram
    let picked: (Int) -> Void

    final class Coordinator: NSObject {
        var picked: (Int) -> Void = { _ in }
        @objc func click(_ gesture: NSClickGestureRecognizer) {
            guard let view = gesture.view as? SCNView else { return }
            var node = view.hitTest(gesture.location(in: view), options: nil).first?.node
            while let current = node {
                if let name = current.name, let index = Int(name) { picked(index); return }
                node = current.parent
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let view = DiagramSCNView()
        view.scene = Self.scene(diagram)
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitArcball   // turn it any way round, top and bottom too
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        context.coordinator.picked = picked
        view.addGestureRecognizer(NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.click)))
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) { context.coordinator.picked = picked }

    private static let tags: [NSColor] = [.systemYellow, .systemPink, .systemGreen, .systemBlue, .systemOrange, .systemTeal]

    static func scene(_ diagram: Diagram) -> SCNScene {
        let scene = SCNScene()
        var bounds = 3.0
        for part in diagram.parts {
            for shape in part.shapes {
                bounds = max(bounds, abs(shape.position[0]) + shape.size[0] / 2, abs(shape.position[1]) + shape.size[1] / 2)
            }
        }
        for (index, part) in diagram.parts.enumerated() {
            let group = SCNNode()
            group.name = "\(index)"
            for shape in part.shapes { group.addChildNode(node(shape)) }
            scene.rootNode.addChildNode(group)

            // A tag outside the item, joined to its part by a thin line.
            let count = Double(part.shapes.count)
            let centre = (0..<3).map { axis in part.shapes.reduce(0) { $0 + $1.position[axis] } / count }
            let side = index % 2 == 0 ? 1.0 : -1.0
            let row = Double(index / 2), rows = Double((diagram.parts.count + 1) / 2)
            let end = [side * (bounds + 1.6), bounds * 0.8 - row * (bounds * 1.6 / max(1, rows - 1)), centre[2]]
            let image = tag(part.name, tags[index % tags.count])
            let height = bounds * 0.17
            let width = height * image.size.width / image.size.height
            let to = SCNVector3(end[0], end[1], end[2])
            // The line stops at the tag's near edge so it never crosses the words.
            let from = SCNVector3(centre[0], centre[1], centre[2]), edge = SCNVector3(end[0] - side * width / 2, end[1], end[2])
            let line = SCNGeometry(sources: [SCNGeometrySource(vertices: [from, edge])],
                                   elements: [SCNGeometryElement(indices: [Int32(0), 1], primitiveType: .line)])
            line.firstMaterial?.diffuse.contents = NSColor.white.withAlphaComponent(0.7)
            line.firstMaterial?.lightingModel = .constant
            group.addChildNode(SCNNode(geometry: line))

            let plane = SCNPlane(width: width, height: height)
            plane.firstMaterial?.diffuse.contents = image
            plane.firstMaterial?.lightingModel = .constant
            plane.firstMaterial?.isDoubleSided = true
            let label = SCNNode(geometry: plane)
            label.position = to
            label.constraints = [SCNBillboardConstraint()]
            group.addChildNode(label)
        }
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.position = SCNVector3(bounds * 0.9, bounds * 0.8, bounds * 2.9)
        camera.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(camera)
        return scene
    }

    private static func node(_ shape: Diagram.Shape) -> SCNNode {
        let (w, h, d) = (shape.size[0], shape.size[1], shape.size[2])
        let geometry: SCNGeometry
        var scale = SCNVector3(1, 1, d / w)   // round shapes are squashed to the asked depth
        switch shape.kind {
        case "box": geometry = SCNBox(width: w, height: h, length: d, chamferRadius: min(w, h, d) * 0.08); scale = SCNVector3(1, 1, 1)
        case "pyramid": geometry = SCNPyramid(width: w, height: h, length: d); scale = SCNVector3(1, 1, 1)
        case "sphere": geometry = SCNSphere(radius: w / 2); scale = SCNVector3(1, h / w, d / w)
        case "cylinder": geometry = SCNCylinder(radius: w / 2, height: h)
        case "cone": geometry = SCNCone(topRadius: 0, bottomRadius: w / 2, height: h)
        case "capsule": geometry = SCNCapsule(capRadius: min(w, h) / 2, height: max(h, w))
        case "torus": geometry = SCNTorus(ringRadius: w / 2, pipeRadius: max(0.02, h / 2))
        default: geometry = SCNTube(innerRadius: w * 0.35, outerRadius: w / 2, height: h)
        }
        let material = SCNMaterial()
        material.diffuse.contents = color(shape.color)
        material.specular.contents = NSColor.white.withAlphaComponent(0.3)
        material.transparency = shape.opacity
        if shape.opacity < 1 { material.writesToDepthBuffer = false }
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.scale = scale
        // A pyramid's origin is its base; every other shape's is its centre.
        node.pivot = shape.kind == "pyramid" ? SCNMatrix4MakeTranslation(0, h / 2, 0) : SCNMatrix4Identity
        node.position = SCNVector3(shape.position[0], shape.position[1], shape.position[2])
        node.eulerAngles = SCNVector3(shape.rotation[0] * .pi / 180, shape.rotation[1] * .pi / 180, shape.rotation[2] * .pi / 180)
        return node
    }

    private static func color(_ hex: String) -> NSColor {
        guard hex.hasPrefix("#"), let value = Int(hex.dropFirst(), radix: 16) else { return .systemGray }
        return NSColor(calibratedRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255,
                       blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    private static func tag(_ text: String, _ tint: NSColor) -> NSImage {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 40, weight: .semibold),
                                                         .foregroundColor: NSColor(white: 0.12, alpha: 1)]
        let written = NSAttributedString(string: text, attributes: attributes)
        let size = NSSize(width: ceil(written.size().width) + 52, height: 68)
        return NSImage(size: size, flipped: false) { rect in
            (tint.blended(withFraction: 0.7, of: .white) ?? .white).setFill()
            rect.fill()
            tint.setFill()
            NSRect(x: 0, y: 0, width: 12, height: rect.height).fill()
            written.draw(at: NSPoint(x: 30, y: (rect.height - written.size().height) / 2))
            return true
        }
    }
}

/// Retro computer chirps and data blips while a diagram is being worked out. Made here, so there is no sound file to ship.
@MainActor
enum ThinkingSound {
    private static var player: NSSound?

    static func start() {
        guard UserDefaults.standard.object(forKey: Speaker.enabledKey) as? Bool ?? true else { return }
        player = NSSound(data: wav())
        player?.loops = true
        player?.play()
    }

    static func stop() {
        player?.stop()
        player = nil
    }

    static func wav(rate: Int = 22_050) -> Data {
        // Twenty quick blips: a pitch, and how far it slides while it sounds. 0 is a rest.
        let blips: [(Double, Double)] = [(1568, 1), (2093, 1), (0, 1), (1047, 2), (2637, 1), (1760, 1), (0, 1), (3136, 0.5),
                                         (1319, 1), (1319, 1), (2349, 1), (0, 1), (880, 3), (2093, 1), (2794, 1), (1175, 1),
                                         (0, 1), (1976, 1.5), (2637, 1), (0, 1)]
        let step = rate * 7 / 100, sounding = rate * 5 / 100, length = step * blips.count
        var samples = [Double](repeating: 0, count: length)
        for (index, blip) in blips.enumerated() where blip.0 > 0 {
            var phase = 0.0
            for i in 0..<sounding {
                let progress = Double(i) / Double(sounding)
                phase += blip.0 * (1 + (blip.1 - 1) * progress) / Double(rate)
                let square = phase.truncatingRemainder(dividingBy: 1) < 0.5 ? 1.0 : -1.0   // 8-bit flavour
                samples[index * step + i] = square * min(1, progress * 20, (1 - progress) * 5) * 0.05
            }
        }
        var data = Data()
        func word(_ text: String) { data.append(contentsOf: text.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        word("RIFF"); number(UInt32(36 + length * 2)); word("WAVEfmt ")
        number(UInt32(16)); number(UInt16(1)); number(UInt16(1))
        number(UInt32(rate)); number(UInt32(rate * 2)); number(UInt16(2)); number(UInt16(16))
        word("data"); number(UInt32(length * 2))
        for sample in samples { number(Int16(max(-1, min(1, sample)) * 32_767)) }
        return data
    }
}
