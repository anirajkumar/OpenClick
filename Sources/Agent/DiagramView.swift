import AppKit
import ModelIO
import SceneKit
import SceneKit.ModelIO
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

    func show(_ diagram: Diagram, floating: Bool = true, file: URL? = nil) {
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
            diagram: diagram, floating: floating, file: file,
            toggle: { [weak self] in self?.show(diagram, floating: !floating, file: file) },
            close: { [weak panel] in panel?.close() }))
        window = panel
        panel.makeKeyAndOrderFront(nil)
    }
}

struct DiagramPanel: View {
    let diagram: Diagram
    let floating: Bool
    var file: URL? = nil
    let toggle: () -> Void
    let close: () -> Void
    @State private var chosen: Int?
    @State private var spinning = false
    @AppStorage("OpenClickDiagramBackground") private var backdrop = "studio"

    static let ink = Color(red: 0.08, green: 0.07, blue: 0.13)

    var body: some View {
        VStack(spacing: 10) {
            header
            DiagramScene(diagram: diagram, file: file, focus: chosen, spinning: spinning, picked: pick)
            if !floating || file != nil { chips }   // your own model has no labels: these are its parts
            if !floating || chosen != nil { card }
            if !floating {
                Text("Drag to turn · scroll to zoom · click a part to zoom in · ⌥ drag to move · Esc to close")
                    .font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .padding(16)
        .frame(minWidth: 520, minHeight: 440)
        .background { if !floating { background.ignoresSafeArea() } }
    }

    @ViewBuilder private var background: some View {
        switch backdrop {
        case "studio": RadialGradient(colors: [Color(white: 0.45), Color(white: 0.08)], center: .center, startRadius: 20, endRadius: 520)
        case "space":
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.02, green: 0.02, blue: 0.09)))
                for i in 0..<220 {   // the same stars every time
                    let x = Double((i * 7919) % 997) / 997 * size.width, y = Double((i * 104_729) % 991) / 991 * size.height
                    let dot = Double(i % 3) * 0.7 + 0.8
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: dot, height: dot)), with: .color(.white.opacity(0.7)))
                }
            }
        case "sunset": LinearGradient(colors: [Color(red: 0.16, green: 0.1, blue: 0.35), Color(red: 0.75, green: 0.3, blue: 0.4),
                                               Color(red: 0.95, green: 0.6, blue: 0.3)], startPoint: .top, endPoint: .bottom)
        default:
            if let picture = NSImage(contentsOfFile: backdrop) {
                Color.clear.overlay(Image(nsImage: picture).resizable().scaledToFill()).clipped()
            }
        }
    }

    private var backgroundMenu: some View {
        Menu {
            Button("None (float on screen)") { if !floating { toggle() } }
            Button("Studio") { use("studio") }
            Button("Space") { use("space") }
            Button("Sunset") { use("sunset") }
            Button("My picture…") {
                let picker = NSOpenPanel()
                picker.allowedContentTypes = [.image]
                NSApp.activate(ignoringOtherApps: true)
                if picker.runModal() == .OK, let url = picker.url { use(url.path) }
            }
            Divider()
            Button("My 3D models folder…") {
                try? FileManager.default.createDirectory(at: DiagramLibrary.modelsFolder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(DiagramLibrary.modelsFolder)
            }
        } label: { Label("Background", systemImage: "photo") }
        .menuStyle(.borderlessButton).fixedSize()
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(PanelStyle.gradient, in: Capsule())
    }

    private func use(_ name: String) {
        backdrop = name
        if floating { toggle() }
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
            pill(spinning ? "Stop turning" : "360° view", spinning ? "pause.fill" : "rotate.3d", filled: spinning) { spinning.toggle() }
            backgroundMenu
            if !floating { pill("Float on screen", "sparkles", action: toggle) }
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
        let part = diagram.parts[index]
        Speaker.shared.say(part.explanation + " " + part.details)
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
    var file: URL? = nil
    var focus: Int? = nil
    var spinning = false
    let picked: (Int) -> Void

    final class Coordinator: NSObject {
        var picked: (Int) -> Void = { _ in }
        var focus: Int?
        var spinning = false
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
        view.scene = Self.scene(diagram, file: file)
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitArcball   // turn it any way round, top and bottom too
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        context.coordinator.picked = picked
        view.addGestureRecognizer(NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.click)))
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        let state = context.coordinator
        state.picked = picked
        if state.focus != focus {
            state.focus = focus
            Self.zoom(view, to: focus)
        }
        if state.spinning != spinning || state.focus != nil {
            state.spinning = spinning
            Self.turn(view.scene, spinning)
        }
        Self.tags(view.scene, visible: focus == nil && !spinning)   // names would swim or block the close-up
    }

    private static func turntable(_ scene: SCNScene?) -> SCNNode? { scene?.rootNode.childNode(withName: "turntable", recursively: false) }

    /// A slow full turn, round whatever is in the middle of the view; stopping puts it back.
    static func turn(_ scene: SCNScene?, _ on: Bool) {
        guard let table = turntable(scene) else { return }
        if on {
            if table.action(forKey: "spin") == nil {
                table.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 14)), forKey: "spin")
            }
        } else if table.action(forKey: "spin") != nil {
            table.removeAction(forKey: "spin")
            table.eulerAngles = table.presentation.eulerAngles
            SCNTransaction.begin(); SCNTransaction.animationDuration = 0.5
            table.eulerAngles = SCNVector3Zero
            SCNTransaction.commit()
        }
    }

    static func tags(_ scene: SCNScene?, visible: Bool) {
        turntable(scene)?.enumerateChildNodes { node, _ in if node.name == "tag" { node.isHidden = !visible } }
    }

    /// Flies in to one part and fades the rest; nil flies back out.
    static func zoom(_ view: SCNView, to index: Int?) {
        guard let scene = view.scene, let table = turntable(scene),
              let camera = scene.rootNode.childNode(withName: "camera", recursively: false) else { return }
        // Start from wherever you had dragged the view to.
        if let seen = view.pointOfView, seen !== camera { camera.transform = seen.presentation.worldTransform }
        view.pointOfView = camera

        let part = index.flatMap { table.childNode(withName: "\($0)", recursively: false) }
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for node in part?.childNodes ?? [] where node.name != "tag" {
            let (a, b) = node.boundingBox
            for x in [a.x, b.x] { for y in [a.y, b.y] { for z in [a.z, b.z] {
                // In the turntable's own space, so it doesn't matter how far round it has turned.
                let point = table.simdConvertPosition(SIMD3<Float>(Float(x), Float(y), Float(z)), from: node)
                low = simd_min(low, point); high = simd_max(high, point)
            } } }
        }
        let found = part != nil && low.x.isFinite
        let centre = found ? (low + high) / 2 : .zero
        let whole = Float((view.scene?.rootNode.value(forKey: "bounds") as? Double) ?? 3)
        let home = SIMD3<Float>(0.9, 0.8, 2.9) * whole
        let radius = max(simd_length(high - low) / 2, whole * 0.12)
        let distance = found ? min(simd_length(home), radius / sin(Float(camera.camera?.fieldOfView ?? 60) * .pi / 360) * 1.25) : simd_length(home)

        // Turning now goes round this part; moving the pivot and the position together shows nothing.
        table.removeAction(forKey: "spin")
        table.eulerAngles = SCNVector3Zero
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        table.simdPivot = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(centre.x, centre.y, centre.z, 1))
        table.simdPosition = centre
        SCNTransaction.commit()

        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.9
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        for node in table.childNodes where Int(node.name ?? "") != nil { node.opacity = !found || node === part ? 1 : 0.15 }
        camera.simdPosition = centre + simd_normalize(home) * distance
        camera.simdLook(at: centre)
        SCNTransaction.commit()
        view.defaultCameraController.target = SCNVector3(centre.x, centre.y, centre.z)
    }

    private static let tags: [NSColor] = [.systemYellow, .systemPink, .systemGreen, .systemBlue, .systemOrange, .systemTeal]

    static func scene(_ diagram: Diagram, file: URL? = nil) -> SCNScene {
        let scene = SCNScene()
        light(scene)
        let table = SCNNode()   // everything you look at; the camera and lights stay put
        table.name = "turntable"
        scene.rootNode.addChildNode(table)
        var bounds = 3.0
        if let file { bounds = load(file, into: table) }
        for part in diagram.parts where file == nil {
            for shape in part.shapes {
                for point in shape.points ?? [] where shape.kind != "box" {
                    let lathe = shape.kind == "lathe"
                    bounds = max(bounds, abs(shape.position[0] + point[0] * (lathe ? shape.size[0] : 1)),
                                 abs(shape.position[1] + point[1] * (lathe ? shape.size[1] : 1)))
                }
                if shape.points == nil {
                    bounds = max(bounds, abs(shape.position[0]) + shape.size[0] / 2, abs(shape.position[1]) + shape.size[1] / 2)
                }
            }
        }
        // Your own model is one real object: the drawn stand-in shapes and tags would sit on top of it.
        for (index, part) in diagram.parts.enumerated() where file == nil {
            let group = SCNNode()
            group.name = "\(index)"
            for shape in part.shapes { group.addChildNode(node(shape)) }
            table.addChildNode(group)

            // A tag outside the item, joined to its part by a thin line.
            let count = Double(part.shapes.count)
            let centre = (0..<3).map { axis in part.shapes.reduce(0) { $0 + $1.centre[axis] } / count }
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
            let thread = SCNNode(geometry: line)
            thread.name = "tag"
            group.addChildNode(thread)

            let plane = SCNPlane(width: width, height: height)
            plane.firstMaterial?.diffuse.contents = image
            plane.firstMaterial?.lightingModel = .constant
            plane.firstMaterial?.isDoubleSided = true
            let label = SCNNode(geometry: plane)
            label.position = to
            label.constraints = [SCNBillboardConstraint()]
            label.name = "tag"
            group.addChildNode(label)
        }
        scene.rootNode.setValue(bounds, forKey: "bounds")
        let camera = SCNNode()
        camera.name = "camera"
        camera.camera = SCNCamera()
        camera.position = SCNVector3(bounds * 0.9, bounds * 0.8, bounds * 2.9)
        camera.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(camera)
        return scene
    }

    /// Soft studio lighting: key, fill and rim, so surfaces read as solid.
    private static func light(_ scene: SCNScene) {
        for (type, strength, angles) in [(SCNLight.LightType.directional, 900.0, SCNVector3(-0.7, 0.5, 0)),
                                         (.directional, 350, SCNVector3(-0.2, -1.1, 0)),
                                         (.directional, 500, SCNVector3(-0.3, 2.6, 0)), (.ambient, 350, SCNVector3Zero)] {
            let node = SCNNode()
            node.light = SCNLight()
            node.light?.type = type
            node.light?.intensity = strength
            node.eulerAngles = angles
            scene.rootNode.addChildNode(node)
        }
    }

    /// A real model file, centred and scaled to fit. Returns the camera's bounds.
    private static func load(_ file: URL, into table: SCNNode) -> Double {
        let loaded: SCNScene? = ["stl", "ply", "obj"].contains(file.pathExtension.lowercased())
            ? SCNScene(mdlAsset: MDLAsset(url: file)) : try? SCNScene(url: file)
        guard let loaded else { return 3 }
        let model = SCNNode()
        loaded.rootNode.childNodes.forEach { model.addChildNode($0) }
        let (low, high) = model.boundingBox
        let largest = max(high.x - low.x, high.y - low.y, high.z - low.z)
        guard largest > 0 else { return 3 }
        model.pivot = SCNMatrix4MakeTranslation((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
        model.scale = SCNVector3(9 / largest, 9 / largest, 9 / largest)
        table.addChildNode(model)
        return 4.5
    }

    /// A smooth line through the points (Catmull-Rom).
    private static func curve(_ p: [SIMD3<Double>]) -> [SIMD3<Double>] {
        var path: [SIMD3<Double>] = []
        for i in 0..<(p.count - 1) {
            let (a, b, c, d) = (p[max(0, i - 1)], p[i], p[i + 1], p[min(p.count - 1, i + 2)])
            for step in 0..<10 {
                let t = Double(step) / 10, t2 = t * t, t3 = t2 * t
                let linear = (c - a) * t
                let square = (2 * a - 5 * b + 4 * c - d) * t2
                let cube = (3 * b - a - 3 * c + d) * t3
                path.append(0.5 * (2 * b + linear + square + cube))
            }
        }
        path.append(p[p.count - 1])
        return path
    }

    /// A tube along a smooth curve through the points.
    private static func pipe(_ points: [[Double]], radius: Double) -> SCNGeometry {
        let path = curve(points.map { SIMD3<Double>($0[0], $0[1], $0[2]) })
        var normal = SIMD3<Double>(0, 0, 1)
        let rings = path.indices.map { i -> [(SIMD3<Double>, SIMD3<Double>)] in
            var along = path[min(path.count - 1, i + 1)] - path[max(0, i - 1)]
            along = simd_length(along) > 0 ? simd_normalize(along) : SIMD3(0, 1, 0)
            var side = normal - along * simd_dot(normal, along)
            if simd_length(side) < 0.001 { side = simd_cross(along, abs(along.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)) }
            normal = simd_normalize(side)
            let other = simd_cross(along, normal)
            return (0...24).map { k in
                let angle = Double(k) / 24 * 2 * .pi
                let out = normal * cos(angle) + other * sin(angle)
                return (path[i] + out * radius, out)
            }
        }
        return surface(rings)
    }

    /// An outline of [radius, height] pairs spun round the y axis.
    private static func lathe(_ outline: [[Double]], size: [Double]) -> SCNGeometry {
        let points = curve(outline.map { SIMD3<Double>($0[0], $0[1], 0) }).map { [max(0, $0.x), $0.y] }
        let rings = points.indices.map { i -> [(SIMD3<Double>, SIMD3<Double>)] in
            let (before, after) = (points[max(0, i - 1)], points[min(points.count - 1, i + 1)])
            let slope = SIMD2(after[1] - before[1], before[0] - after[0])   // outward normal of the outline
            let out = simd_length(slope) > 0 ? simd_normalize(slope) : SIMD2(1, 0)
            return (0...40).map { k in
                let angle = Double(k) / 40 * 2 * .pi
                let spot = SIMD3(abs(points[i][0]) * cos(angle) * size[0], points[i][1] * size[1], -abs(points[i][0]) * sin(angle) * size[2])
                return (spot, SIMD3(out.x * cos(angle), out.y, -out.x * sin(angle)))
            }
        }
        return surface(rings)
    }

    /// Joins rings of (point, normal) into one skin.
    private static func surface(_ rings: [[(SIMD3<Double>, SIMD3<Double>)]]) -> SCNGeometry {
        let width = rings[0].count
        var indices: [Int32] = []
        for i in 0..<(rings.count - 1) {
            for k in 0..<(width - 1) {
                let a = Int32(i * width + k), b = a + Int32(width)
                indices += [a, a + 1, b, a + 1, b + 1, b]
            }
        }
        func vector(_ v: SIMD3<Double>) -> SCNVector3 { SCNVector3(v.x, v.y, v.z) }
        let flat = rings.flatMap { $0 }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: flat.map { vector($0.0) }),
                                             SCNGeometrySource(normals: flat.map { vector($0.1) })],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        return geometry
    }

    private static func node(_ shape: Diagram.Shape) -> SCNNode {
        let (w, h, d) = (shape.size[0], shape.size[1], shape.size[2])
        let geometry: SCNGeometry
        var scale = SCNVector3(1, 1, d / w)   // round shapes are squashed to the asked depth
        switch shape.kind {
        case "pipe": geometry = pipe(shape.points ?? [], radius: w / 2); scale = SCNVector3(1, 1, 1)
        case "lathe": geometry = lathe(shape.points ?? [], size: shape.size); scale = SCNVector3(1, 1, 1)
        case "slab":
            let outline = NSBezierPath(roundedRect: NSRect(x: -w / 2, y: -h / 2, width: w, height: h),
                                       xRadius: min(shape.corner ?? 0.2, w / 2), yRadius: min(shape.corner ?? 0.2, h / 2))
            outline.flatness = 0.01
            let slab = SCNShape(path: outline, extrusionDepth: d)
            slab.chamferRadius = min(0.06, d / 4)
            geometry = slab; scale = SCNVector3(1, 1, 1)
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
        material.lightingModel = .blinn
        material.specular.contents = NSColor.white.withAlphaComponent(0.35)
        material.shininess = 0.35
        material.isDoubleSided = shape.kind == "lathe" || shape.kind == "pipe"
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
        guard TalkMode.current() != .silent else { return }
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
