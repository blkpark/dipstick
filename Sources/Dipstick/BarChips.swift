import SwiftUI

/// What the menu bar shows and in which order, as picked in the panel. A picture
/// for the README ignores the picks of whoever takes it.
enum BarPrefs {
    static let fixed = CommandLine.arguments.contains("--snapshot")
    static func list(_ key: String) -> [String]? { fixed ? nil : UserDefaults.standard.stringArray(forKey: key) }
    static func save(_ key: String, _ value: [String]) { UserDefaults.standard.set(value, forKey: key) }

    static var hidden: Set<String> { Set(list("aiHidden") ?? []) }

    /// Items the user has placed come first, in that order; new ones follow.
    static func arranged<T>(_ items: [T], by key: String, id: (T) -> String) -> [T] {
        guard let order = list(key) else { return items }
        let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return items.enumerated().sorted {
            (place[id($0.element)] ?? order.count, $0.offset) < (place[id($1.element)] ?? order.count, $1.offset)
        }.map(\.element)
    }
}

struct Chip: Identifiable, Equatable {
    let id: String
    let title: String
    var icon: NSImage? = nil
    let on: Bool
}

/// Chips that switch a menu bar item on or off with a click and move it with a
/// drag. The held chip lifts off and follows the pointer, a dashed slot shows
/// where it would land, the others slide aside, and the menu bar follows along.
/// The same moves are in the context menu, for the keyboard and VoiceOver.
struct ChipRow: View {
    /// Rebuilding the panel under a held chip would drop it.
    static var held = false
    let chips: [Chip]
    let left: String, right: String
    let onToggle: (String) -> Void
    let onOrder: ([String]) -> Void
    @State private var order: [String] = []
    @State private var dragging: String?
    @State private var at = CGPoint.zero            // centre of the lifted chip
    @State private var grip = CGSize.zero           // pointer to that centre
    @State private var landing = false
    @State private var hovered: String?
    @State private var frames: [String: CGRect] = [:]
    @Environment(\.accessibilityReduceMotion) private var still

    private var sorted: [Chip] {
        guard dragging != nil else { return chips }
        return order.compactMap { id in chips.first { $0.id == id } }
    }

    var body: some View {
        Wrap(gap: 3) {
            ForEach(sorted) { chip in
                let lifted = dragging == chip.id
                face(chip)
                    .brightness(hovered == chip.id && dragging == nil ? 0.08 : 0)
                    .opacity(lifted ? 0 : 1)
                    .background {
                        if lifted {
                            RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08))
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(Color.primary.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                        }
                    }
                    .background(GeometryReader { g in
                        Color.clear.preference(key: Frames.self, value: [chip.id: g.frame(in: .named("chips"))])
                    })
                    .contentShape(Rectangle())
                    .onHover { inside in
                        guard dragging == nil else { return }
                        hovered = inside ? chip.id : (hovered == chip.id ? nil : hovered)
                        (inside ? NSCursor.openHand : NSCursor.arrow).set()
                    }
                    .onTapGesture { onToggle(chip.id) }
                    .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("chips"))
                        .onChanged { drag(chip.id, $0) }
                        .onEnded { _ in drop(chip.id) })
                    .contextMenu {
                        Button(left) { step(chip.id, -1) }.disabled(chip.id == chips.first?.id)
                        Button(right) { step(chip.id, 1) }.disabled(chip.id == chips.last?.id)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(chip.title)
                    .accessibilityAddTraits(chip.on ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { onToggle(chip.id) }
                    .accessibilityAction(named: left) { step(chip.id, -1) }
                    .accessibilityAction(named: right) { step(chip.id, 1) }
            }
        }
        .overlay {
            if let chip = chips.first(where: { $0.id == dragging }) {
                face(chip)
                    .shadow(color: .black.opacity(landing ? 0 : 0.45), radius: 5, y: 3)
                    .scaleEffect(landing ? 1 : 1.18)
                    .position(at)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.identity)
            }
        }
        .coordinateSpace(name: "chips")
        .onPreferenceChange(Frames.self) { frames = $0 }
        .zIndex(dragging == nil ? 0 : 1)
    }

    private func face(_ chip: Chip) -> some View {
        HStack(spacing: 3) {
            if let icon = chip.icon { Image(nsImage: icon).resizable().frame(width: 13, height: 13) }
            Text(chip.title).font(.system(size: 9.5, weight: chip.on ? .semibold : .regular)).fixedSize()
        }
        .foregroundStyle(chip.on ? Color.white : Color.secondary)
        .padding(.horizontal, 4).padding(.vertical, 2.5)
        .frame(minHeight: 17)
        .background(chip.on ? Color.accentColor : Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
    }

    private func drag(_ id: String, _ g: DragGesture.Value) {
        guard !landing else { return }
        if dragging == nil {
            let f = frames[id] ?? .zero
            order = chips.map(\.id)
            grip = CGSize(width: f.midX - g.startLocation.x, height: f.midY - g.startLocation.y)
            hovered = nil
            Self.held = true
            dragging = id
            NSCursor.closedHand.set()
        }
        at = CGPoint(x: g.location.x + grip.width, y: g.location.y + grip.height)
        guard let from = order.firstIndex(of: id),
              let over = frames.first(where: { $0.key != id && $0.value.contains(g.location) }),
              let to = order.firstIndex(of: over.key),
              // Past the middle, or chips of unequal width swap back and forth.
              to > from ? g.location.x > over.value.midX : g.location.x < over.value.midX else { return }
        withAnimation(still ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
            order.remove(at: from)
            order.insert(id, at: to)
        }
        onOrder(order)
    }

    /// Glides into the slot; only then may the panel be rebuilt.
    private func drop(_ id: String) {
        guard dragging == id, !landing else { return }
        NSCursor.arrow.set()
        withAnimation(still ? nil : .easeOut(duration: 0.16)) {
            landing = true
            if let f = frames[id] { at = CGPoint(x: f.midX, y: f.midY) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (still ? 0 : 0.17)) {
            dragging = nil
            landing = false
            Self.held = false
            onOrder(order)
        }
    }

    private func step(_ id: String, _ by: Int) {
        var ids = chips.map(\.id)
        guard let i = ids.firstIndex(of: id), ids.indices.contains(i + by) else { return }
        ids.swapAt(i, i + by)
        onOrder(ids)
    }

    private struct Frames: PreferenceKey {
        static var defaultValue: [String: CGRect] = [:]
        static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
    }
}

/// A row that continues on the next line when it is full, set to the right edge.
struct Wrap: Layout {
    let gap: CGFloat

    private func rows(_ width: CGFloat, _ views: Subviews) -> [[(LayoutSubview, CGSize)]] {
        var rows: [[(LayoutSubview, CGSize)]] = [[]], x: CGFloat = 0
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { rows.append([]); x = 0 }
            rows[rows.count - 1].append((v, s))
            x += s.width + gap
        }
        return rows
    }
    private func width(_ row: [(LayoutSubview, CGSize)]) -> CGFloat {
        row.reduce(0) { $0 + $1.1.width } + gap * CGFloat(max(0, row.count - 1))
    }
    private func height(_ row: [(LayoutSubview, CGSize)]) -> CGFloat { row.map(\.1.height).max() ?? 0 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = rows(proposal.width ?? .infinity, subviews)
        return CGSize(width: r.map(width).max() ?? 0, height: r.map(height).reduce(0, +) + gap * CGFloat(r.count - 1))
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = b.minY
        for row in rows(b.width, subviews) {
            var x = b.maxX - width(row)
            for (v, s) in row { v.place(at: CGPoint(x: x, y: y), proposal: .unspecified); x += s.width + gap }
            y += height(row) + gap
        }
    }
}
