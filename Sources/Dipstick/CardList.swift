import SwiftUI

/// The subscription cards, which can be dragged into another order. While one is
/// held the list folds to one line per card: the cards are tall and the list
/// scrolls, so most places to drop it would otherwise be out of sight. The full
/// list stays underneath, or the drag would lose the view it started on.
struct CardList<Card: View, Tail: View>: View {
    let subs: [Subscription]            // the main one, if any, leads and stays put
    let up: String, down: String
    let onOrder: ([String]) -> Void
    @ViewBuilder let card: (Subscription, Bool) -> Card
    @ViewBuilder let tail: () -> Tail
    @State private var order: [Subscription] = []
    @State private var dragging: String?
    @State private var y: CGFloat = 0
    @State private var landing = false
    @Environment(\.accessibilityReduceMotion) private var still

    private let row: CGFloat = 44, gap: CGFloat = 6
    private var fixed: Int { subs.prefix { $0.isMain }.count }
    private var movable: Bool { subs.count - fixed > 1 }

    var body: some View {
        // Fits the content when it is short and scrolls only when it is not: a
        // greedy ScrollView pads the panel to its cap with empty space.
        ViewThatFits(in: .vertical) {
            list
            ScrollView(.vertical) { list }
        }
        .opacity(dragging == nil ? 1 : 0)
        .overlay(alignment: .top) { if dragging != nil { folded.transition(.opacity) } }
        .animation(still ? nil : .easeOut(duration: 0.15), value: dragging == nil)
        .coordinateSpace(name: "cards")
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(subs, id: \.key) { sub in
                    if movable, !sub.isMain { handle(sub) } else { card(sub, false) }
                }
            }
            .animation(still ? nil : .spring(response: 0.35, dampingFraction: 0.86), value: subs.map(\.key))
            tail()
        }
    }

    private func handle(_ sub: Subscription) -> some View {
        card(sub, true)
            .contentShape(Rectangle())
            .onHover { inside in
                if dragging == nil { (inside ? NSCursor.openHand : NSCursor.arrow).set() }
            }
            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("cards"))
                .onChanged { drag(sub.key, $0.location.y) }
                .onEnded { _ in drop() })
            .contextMenu {
                Button(up) { step(sub.key, -1) }.disabled(sub.key == subs[fixed].key)
                Button(down) { step(sub.key, 1) }.disabled(sub.key == subs.last?.key)
            }
            .accessibilityAction(named: up) { step(sub.key, -1) }
            .accessibilityAction(named: down) { step(sub.key, 1) }
    }

    private var folded: some View {
        ZStack(alignment: .top) {
            ForEach(Array(order.enumerated()), id: \.element.key) { i, sub in
                Group {
                    if sub.key == dragging {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.primary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    } else {
                        line(sub)
                    }
                }
                .frame(height: row)
                .offset(y: CGFloat(i) * (row + gap))
            }
            if let sub = order.first(where: { $0.key == dragging }) {
                line(sub)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .frame(height: row)
                    .shadow(color: .black.opacity(landing ? 0 : 0.4), radius: 8, y: 4)
                    .scaleEffect(landing ? 1 : 1.03)
                    .offset(y: y)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func line(_ sub: Subscription) -> some View {
        HStack(spacing: 8) {
            VendorBadge(sub: sub.sub)
            Text(sub.sub).font(.dsTitle)
            Spacer()
            Image(systemName: sub.isMain ? "star.fill" : "line.3.horizontal")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, minHeight: row)
        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
    }

    private func drag(_ key: String, _ at: CGFloat) {
        guard !landing else { return }
        if dragging == nil {
            order = subs
            ChipRow.held = true
            dragging = key
            NSCursor.closedHand.set()
        }
        let last = CGFloat(order.count - 1) * (row + gap)
        y = min(max(at - row / 2, 0), last)
        let to = min(max(Int((at / (row + gap)).rounded(.down)), fixed), order.count - 1)
        guard let from = order.firstIndex(where: { $0.key == key }), from != to else { return }
        withAnimation(still ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
            order.insert(order.remove(at: from), at: to)
        }
    }

    private func drop() {
        guard let i = order.firstIndex(where: { $0.key == dragging }), !landing else { return }
        NSCursor.arrow.set()
        withAnimation(still ? nil : .easeOut(duration: 0.16)) {
            landing = true
            y = CGFloat(i) * (row + gap)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (still ? 0 : 0.2)) {
            dragging = nil
            landing = false
            ChipRow.held = false
            onOrder(order.map(\.key))
        }
    }

    private func step(_ key: String, _ by: Int) {
        var keys = subs.map(\.key)
        guard let i = keys.firstIndex(of: key), i + by >= fixed, i + by < keys.count else { return }
        keys.swapAt(i, i + by)
        onOrder(keys)
    }
}
