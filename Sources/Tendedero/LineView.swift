import SwiftUI

enum Layout {
    /// How big the photos hang, from Size in the menu bar. The clip, the rope
    /// and the glass frame keep their size; the photos and the room they take
    /// grow or shrink. Medium is the original size.
    enum Size: String, CaseIterable {
        case small, medium, large

        var scale: CGFloat {
            switch self {
            case .small: 0.8
            case .medium: 1
            case .large: 1.35
            }
        }
    }

    static var size: Size {
        get { Size(rawValue: UserDefaults.standard.string(forKey: "lineSize") ?? "") ?? .medium }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "lineSize") }
    }

    static var photoMaxHeight: CGFloat { (104 * size.scale).rounded() }
    static var cardWidth: CGFloat { (150 * size.scale).rounded() }
    static var spacing: CGFloat { cardWidth + 24 }
    static let ropeTop: CGFloat = 10
    static let pinAbove: CGFloat = 9.5

    /// How the photos share the line. Up to about eight hang at their own
    /// size. More make room by shrinking, and once they are as small as they
    /// can get and still be told apart, another line comes in below.
    struct Fit: Equatable {
        /// 1 is their own size, from Size in the menu bar.
        var scale: CGFloat
        var perRow: Int
        var rows: Int
    }

    /// The closest two photos hang, middle to middle: 25 on one line of a
    /// MacBook's screen, and 100 on four.
    private static let closest: CGFloat = 51
    /// From the edge of the screen to the middle of the first photo.
    private static let margin: CGFloat = 110

    static func fit(count: Int, width: CGFloat) -> Fit {
        let room = width - 2 * margin
        guard count > 1, room > 0 else { return Fit(scale: 1, perRow: max(count, 1), rows: 1) }
        let most = max(2, Int(room / closest) + 1)
        let rows = (count + most - 1) / most
        // Never bigger again with more of them: from the second line on they
        // stay as small as on a full first one.
        let scale = min(1, room / (CGFloat((rows > 1 ? most : count) - 1) * spacing))
        return Fit(scale: scale, perRow: (count + rows - 1) / rows, rows: rows)
    }

    /// From one line to the next below it.
    static func rowHeight(_ scale: CGFloat) -> CGFloat { (photoMaxHeight + 44) * scale + 8 }

    static func panelHeight(_ fit: Fit) -> CGFloat {
        photoMaxHeight + 106 + CGFloat(fit.rows - 1) * rowHeight(fit.scale)
    }

    /// Where the photo with this index is clipped to its line, from the top
    /// left. They hang evenly spaced and centred, the oldest at the top left
    /// and the newest last.
    static func place(index: Int, count: Int, width: CGFloat, fit: Fit) -> CGPoint {
        let row = index / fit.perRow
        let inRow = min(fit.perRow, count - row * fit.perRow)
        let step = spacing * fit.scale
        let x = width / 2 + (CGFloat(index - row * fit.perRow) - CGFloat(inRow - 1) / 2) * step
        return CGPoint(x: x, y: ropeY(x: x, width: width) + CGFloat(row) * rowHeight(fit.scale))
    }

    /// The rope hangs as a parabola from edge to edge of the screen.
    static func sag(width: CGFloat) -> CGFloat { min(30, width * 0.018) }

    static func ropeY(x: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return ropeTop }
        let f = x / width
        return ropeTop + 4 * sag(width: width) * f * (1 - f)
    }
}

struct LineView: View {
    @ObservedObject var line: Line

    /// While searching, only what matches hangs, from the left as on any
    /// line: no knot, no pinned end.
    private var shown: [Pegged] { line.shown }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let shown = shown
            let fit = Layout.fit(count: shown.count, width: width)
            let height = Layout.panelHeight(fit)
            ZStack(alignment: .topLeading) {
                ForEach(0..<fit.rows, id: \.self) { row in
                    Rope(width: width)
                        .offset(y: CGFloat(row) * Layout.rowHeight(fit.scale))
                        .transition(.opacity)
                }

                if line.items.isEmpty {
                    Hint()
                        .position(x: width / 2, y: Layout.ropeY(x: width / 2, width: width) + 34)
                        .transition(.opacity)
                }

                if !line.isSearching, let knot = knot(width: width, fit: fit) {
                    Knot()
                        .scaleEffect(max(0.6, fit.scale))
                        .position(x: knot.x, y: knot.y + 0.5)
                        .transition(.opacity)
                }

                ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                    let place = Layout.place(index: index, count: shown.count, width: width, fit: fit)
                    PeggedView(item: item, line: line, scale: fit.scale)
                        .frame(width: Layout.cardWidth * fit.scale, height: height - place.y, alignment: .top)
                        // One that grows under the pointer covers its neighbours.
                        .zIndex(line.hoveredID == item.id || line.keyboardID == item.id ? 1 : 0)
                        // Left out of a search, a photo rises out of sight
                        // instead of falling: it is still on the line.
                        .transition(.opacity.combined(with: .offset(y: -40)))
                        .position(x: place.x, y: place.y - Layout.pinAbove * fit.scale + (height - place.y) / 2)
                }
            }
            .animation(.spring(response: 0.55, dampingFraction: 0.78), value: shown.map(\.id))
            .animation(.easeInOut(duration: 0.3), value: line.items.isEmpty)
            .animation(.spring(response: 0.55, dampingFraction: 0.78), value: line.items.map(\.kept))
            // Tucked away, the whole line waits above the top edge and slides
            // out from under the menu bar, the way an auto-hiding Dock does.
            .offset(y: line.revealed ? 0 : -(height + 12))
            .animation(line.revealed ? .spring(response: 0.42, dampingFraction: 0.82)
                                     : .easeIn(duration: 0.22), value: line.revealed)
        }
        .onPreferenceChange(HitRectsKey.self) { rects in
            line.hitRects = rects
        }
    }

    /// Half a step past the last pinned photo. The empty place a pinned
    /// photo leaves still counts, so the knot stays put until the gaps close.
    private func knot(width: CGFloat, fit: Layout.Fit) -> CGPoint? {
        guard let last = line.items.lastIndex(where: \.kept) else { return nil }
        let place = Layout.place(index: last, count: line.items.count, width: width, fit: fit)
        let row = last / fit.perRow
        let x = place.x + Layout.spacing * fit.scale / 2
        return CGPoint(x: x, y: Layout.ropeY(x: x, width: width) + CGFloat(row) * Layout.rowHeight(fit.scale))
    }
}

/// Where the line is tied: what hangs left of it is pinned and stays.
private struct Knot: View {
    var body: some View {
        ZStack {
            Ellipse()
                .fill(Color(white: 0.5))
                .frame(width: 7, height: 5.5)
                .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            // Two short loose ends hanging from it.
            Path { p in
                p.move(to: CGPoint(x: 3.5, y: 3))
                p.addQuadCurve(to: CGPoint(x: 1.5, y: 11), control: CGPoint(x: 3.8, y: 7))
                p.move(to: CGPoint(x: 4, y: 3))
                p.addQuadCurve(to: CGPoint(x: 6.5, y: 10), control: CGPoint(x: 4.5, y: 7))
            }
            .stroke(Color(white: 0.55), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            .frame(width: 8, height: 12)
            .offset(y: 5)
        }
        .allowsHitTesting(false)
    }
}

private struct Hint: View {
    var body: some View {
        Text(L("Take a screenshot and it will hang here"))
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
    }
}

/// A thin, neutral line: a mid gray core with a faint highlight and a soft
/// shadow, so it reads on light and dark backgrounds alike. It fades out at
/// both ends so it seems to come from beyond the screen.
struct Rope: View {
    let width: CGFloat

    private var path: Path {
        Path { p in
            let top = Layout.ropeTop
            p.move(to: CGPoint(x: -20, y: top))
            p.addQuadCurve(
                to: CGPoint(x: width + 20, y: top),
                control: CGPoint(x: width / 2, y: top + 2 * Layout.sag(width: width)))
        }
    }

    var body: some View {
        ZStack {
            path.stroke(Color.black.opacity(0.22), lineWidth: 1.4).offset(y: 1.2).blur(radius: 1.2)
            path.stroke(Color(white: 0.55), lineWidth: 1.2)
            path.stroke(Color.white.opacity(0.45), lineWidth: 0.4).offset(y: -0.35)
        }
        .mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.08),
                .init(color: .black, location: 0.92),
                .init(color: .clear, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
        )
        .allowsHitTesting(false)
    }
}

struct HitRectsKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}
