import JoyCore
import SwiftUI

/// The disk map: boxes or rings, with the same folders as a list beside it.
struct MapView: View {
    @ObservedObject var tools: Tools
    @AppStorage("mapIsRound") private var isRound = false
    /// The part under the pointer, in the map or in the list.
    @State private var pointed: Place?

    struct Place: Equatable {
        /// Names from the opened folder down.
        let path: [String]
        let node: DiskScan.Node
    }

    var body: some View {
        if let folder = tools.opened.last {
            VStack(spacing: 10) {
                HStack {
                    path
                    Spacer()
                    Picker("Shape", selection: $isRound) {
                        Image(systemName: "square.grid.2x2").accessibilityLabel("Boxes").tag(false)
                        Image(systemName: "circle.circle").accessibilityLabel("Rings").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                HStack(alignment: .top, spacing: 14) {
                    Group {
                        if isRound { Rings(folder: folder, pointed: $pointed, open: open, up: up) }
                        else { Boxes(folder: folder, pointed: $pointed, open: open) }
                    }
                    .contextMenu { Button("Show in Finder") { show(pointed?.node) } }
                    .accessibilityHidden(true) // the list says the same
                    list(folder).frame(width: 250)
                }
                status(folder)
            }
            .padding(16)
            .onChange(of: folder) { pointed = nil }
        }
    }

    private var path: some View {
        HStack(spacing: 4) {
            Button(action: up) { Image(systemName: "chevron.up") }
                .disabled(tools.opened.count < 2)
                .help("Up one folder")
                .accessibilityLabel("Up one folder")
            ForEach(Array(tools.opened.enumerated()), id: \.offset) { i, node in
                if i > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary).accessibilityHidden(true) }
                Button(i == 0 ? tools.root.lastPathComponent : node.name) { tools.opened = Array(tools.opened.prefix(i + 1)) }
                    .buttonStyle(.borderless)
                    .lineLimit(1)
                    .foregroundStyle(i == tools.opened.count - 1 ? .primary : .secondary)
            }
        }
    }

    private func list(_ folder: DiskScan.Node) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if folder.children.isEmpty { Text("Nothing big inside").font(.callout).foregroundStyle(.secondary).padding(.vertical, 8) }
                ForEach(folder.children) { node in
                    let isPointed = pointed?.path.first == node.id
                    HStack(spacing: 6) {
                        Image(systemName: node.kind == .folder ? "folder.fill" : node.kind == .file ? "doc" : "ellipsis")
                            .foregroundStyle(node.kind == .folder ? Color.accentColor : .secondary).frame(width: 16).accessibilityHidden(true)
                        Text(node.title).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(node.size.asSize).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .padding(.horizontal, 6)
                    .frame(height: 26)
                    .background(.quaternary.opacity(isPointed ? 1 : 0), in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
                    .onHover { pointed = $0 ? Place(path: [node.id], node: node) : nil }
                    .onTapGesture { open(node) }
                    .contextMenu { if node.kind != .rest { Button("Show in Finder") { show(node) } } }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(node.children.isEmpty ? [] : .isButton)
                    .accessibilityAction { open(node) }
                }
            }
        }
    }

    private func status(_ folder: DiskScan.Node) -> some View {
        HStack(spacing: 6) {
            if let pointed {
                Text(pointed.path.dropLast().joined(separator: "/") + (pointed.path.count > 1 ? "/" : "") + pointed.node.title).lineLimit(1).truncationMode(.middle)
                Text(pointed.node.size.asSize).monospacedDigit().foregroundStyle(.secondary)
                Text((Double(pointed.node.size) / Double(max(folder.size, 1))).formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().foregroundStyle(.secondary)
            } else {
                Text(folder.size.asSize).monospacedDigit()
                Text("Click a folder to open it, right-click to find it in Finder.").foregroundStyle(.secondary)
            }
            Spacer()
            Text("Joy only shows these.").foregroundStyle(.secondary)
        }
        .font(.callout)
        .frame(height: 18)
    }

    private func open(_ node: DiskScan.Node) {
        if !node.children.isEmpty { tools.opened.append(node) } else if node.kind != .rest { show(node) }
    }

    private func up() { if tools.opened.count > 1 { tools.opened.removeLast() } }

    private func show(_ node: DiskScan.Node?) {
        // A deeper part is found by its path; the opened folder itself when nothing is pointed at.
        let url = (pointed.map { $0.node == node ? $0.path : [node?.name ?? ""] } ?? []).filter { $0 != "…" }.reduce(tools.url()) { $0.appending(path: $1) }
        NSWorkspace.shared.activateFileViewerSelecting([node == nil ? tools.url() : pointed == nil ? tools.url(of: node) : url])
    }
}

extension DiskScan.Node {
    var title: String { kind == .rest ? String(localized: "Smaller things") : name }
}

/// One hue: deeper folders are a step stronger. Files and leftovers are grey. The names carry the identity.
private enum MapColor {
    static func fill(_ node: DiskScan.Node, depth: Int, dark: Bool) -> Color {
        if node.kind != .folder { return dark ? Color(hex: 0x4a4a47) : Color(hex: 0xd3d2cb) }
        let steps: [UInt32] = dark ? [0x0d366b, 0x1c5cab, 0x2a78d6] : [0xcde2fb, 0x9ec5f4, 0x6da7ec]
        return Color(hex: steps[min(depth, steps.count - 1)])
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

private struct Boxes: View {
    let folder: DiskScan.Node
    @Binding var pointed: MapView.Place?
    let open: (DiskScan.Node) -> Void
    @Environment(\.colorScheme) private var scheme

    private struct Box { let rect: CGRect; let place: MapView.Place; let depth: Int; let header: Bool }

    /// The folder's parts, and inside each big part its own parts.
    private func boxes(_ size: CGSize) -> [Box] {
        func inside(_ node: DiskScan.Node, _ area: CGRect, _ path: [String], _ depth: Int) -> [Box] {
            zip(node.children, Treemap.layout(node.children.map(\.size), in: area)).flatMap { child, box -> [Box] in
                let rect = box.insetBy(dx: 1, dy: 1) // two points between neighbours
                guard rect.width > 2, rect.height > 2 else { return [] }
                let place = MapView.Place(path: path + [child.id], node: child)
                let nests = depth < 2 && !child.children.isEmpty && rect.width > 60 && rect.height > 50
                let own = Box(rect: rect, place: place, depth: depth, header: nests)
                guard nests else { return [own] }
                return [own] + inside(child, CGRect(x: rect.minX + 3, y: rect.minY + 20, width: rect.width - 6, height: rect.height - 23), place.path, depth + 1)
            }
        }
        return inside(folder, CGRect(origin: .zero, size: size), [], 0)
    }

    var body: some View {
        GeometryReader { g in
            let boxes = boxes(g.size)
            Canvas { context, _ in
                for box in boxes {
                    let shape = Path(roundedRect: box.rect, cornerRadius: min(4, box.rect.width / 4))
                    context.fill(shape, with: .color(MapColor.fill(box.place.node, depth: box.depth, dark: scheme == .dark)))
                    if box.place == pointed { context.stroke(shape, with: .color(.primary), lineWidth: 2) }
                    guard box.rect.width > 44, box.rect.height > 18 else { continue }
                    var inner = context
                    inner.clip(to: Path(box.rect.insetBy(dx: 4, dy: 1)))
                    let name = inner.resolve(Text(box.place.node.title).font(.system(size: 11, weight: .medium)).foregroundStyle(.primary))
                    inner.draw(name, at: CGPoint(x: box.rect.minX + 6, y: box.rect.minY + 4), anchor: .topLeading)
                    let size = inner.resolve(Text(box.place.node.size.asSize).font(.system(size: 10)).foregroundStyle(.primary.opacity(0.75)))
                    let nameWidth = name.measure(in: box.rect.size).width, sizeWidth = size.measure(in: box.rect.size).width
                    if box.header {
                        if nameWidth + sizeWidth + 20 < box.rect.width { inner.draw(size, at: CGPoint(x: box.rect.maxX - 6, y: box.rect.minY + 5), anchor: .topTrailing) }
                    } else if box.rect.height > 34 {
                        inner.draw(size, at: CGPoint(x: box.rect.minX + 6, y: box.rect.minY + 18), anchor: .topLeading)
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { set(boxes.last { $0.rect.contains(point) }?.place) } else { set(nil) }
            }
            .onTapGesture { point in
                // Opens the folder at the top level that was clicked, one step at a time.
                guard let first = boxes.first(where: { $0.depth == 0 && $0.rect.contains(point) }) else { return }
                open(first.place.node)
            }
        }
    }

    private func set(_ place: MapView.Place?) { if pointed != place { pointed = place } }
}

private struct Rings: View {
    let folder: DiskScan.Node
    @Binding var pointed: MapView.Place?
    let open: (DiskScan.Node) -> Void
    let up: () -> Void
    @Environment(\.colorScheme) private var scheme

    private static let levels = 3
    private static let middle = 0.3

    private struct Arc { let from: Double; let to: Double; let place: MapView.Place; let depth: Int }

    /// From 0 to 1 around the circle.
    private var arcs: [Arc] {
        func inside(_ node: DiskScan.Node, _ start: Double, _ width: Double, _ path: [String], _ depth: Int) -> [Arc] {
            guard depth < Self.levels, node.size > 0 else { return [] }
            var from = start
            return node.children.flatMap { child -> [Arc] in
                let part = width * Double(child.size) / Double(node.size)
                defer { from += part }
                guard part > 0.002 else { return [] } // thinner than a line
                let place = MapView.Place(path: path + [child.id], node: child)
                return [Arc(from: from, to: from + part, place: place, depth: depth)] + inside(child, from, part, place.path, depth + 1)
            }
        }
        return inside(folder, 0, 1, [], 0)
    }

    var body: some View {
        GeometryReader { g in
            let arcs = arcs, radius = min(g.size.width, g.size.height) / 2 - 2, center = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            let hole = radius * Self.middle, ring = (radius - hole) / Double(Self.levels)
            Canvas { context, _ in
                for arc in arcs {
                    let inner = hole + ring * Double(arc.depth) + 1, outer = hole + ring * Double(arc.depth + 1) - 1
                    // About two points between neighbours, but never more than half of a thin arc.
                    let gap = min(1 / inner / (2 * .pi), (arc.to - arc.from) / 4)
                    let a = Angle(radians: (arc.from + gap) * 2 * .pi - .pi / 2), b = Angle(radians: (arc.to - gap) * 2 * .pi - .pi / 2)
                    var shape = Path()
                    shape.addArc(center: center, radius: outer, startAngle: a, endAngle: b, clockwise: false)
                    shape.addArc(center: center, radius: inner, startAngle: b, endAngle: a, clockwise: true)
                    shape.closeSubpath()
                    context.fill(shape, with: .color(MapColor.fill(arc.place.node, depth: arc.depth, dark: scheme == .dark)))
                    if arc.place == pointed { context.stroke(shape, with: .color(.primary), lineWidth: 2) }
                    // A name only where it fits across the ring.
                    let mid = (arc.from + arc.to) * .pi - .pi / 2, r = (inner + outer) / 2, room = (arc.to - arc.from) * 2 * .pi * r
                    let name = context.resolve(Text(arc.place.node.title).font(.system(size: 10, weight: .medium)).foregroundStyle(.primary))
                    let size = name.measure(in: CGSize(width: 1000, height: 100))
                    // The name is always level, so near the top and bottom its width lies along the ring.
                    let along = abs(sin(mid)) * size.width + abs(cos(mid)) * size.height, across = abs(cos(mid)) * size.width + abs(sin(mid)) * size.height
                    if along < room - 4, across < ring - 4 {
                        context.draw(name, at: CGPoint(x: center.x + cos(mid) * r, y: center.y + sin(mid) * r))
                    }
                }
            }
            .overlay {
                VStack(spacing: 2) {
                    Text(folder.size.asSize).font(.title3.bold()).monospacedDigit()
                    Text(folder.name).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: hole * 1.6)
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { set(find(point, center, hole, ring, arcs)) } else { set(nil) }
            }
            .onTapGesture { point in
                if hypot(point.x - center.x, point.y - center.y) < hole { return up() }
                guard let place = find(point, center, hole, ring, arcs), let first = arcs.first(where: { $0.depth == 0 && $0.place.path[0] == place.path[0] }) else { return }
                open(first.place.node)
            }
        }
    }

    private func find(_ point: CGPoint, _ center: CGPoint, _ hole: Double, _ ring: Double, _ arcs: [Arc]) -> MapView.Place? {
        let distance = hypot(point.x - center.x, point.y - center.y)
        guard distance > hole else { return nil }
        let depth = Int((distance - hole) / ring)
        var turn = (atan2(point.y - center.y, point.x - center.x) + .pi / 2) / (2 * .pi)
        if turn < 0 { turn += 1 }
        return arcs.first { $0.depth == depth && $0.from <= turn && turn < $0.to }?.place
    }

    private func set(_ place: MapView.Place?) { if pointed != place { pointed = place } }
}
