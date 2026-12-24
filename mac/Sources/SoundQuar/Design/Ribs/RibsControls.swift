import SwiftUI

// Controls of "На рёбрах": index-card dividers for tabs, a bone in a capsule of film for a switch, a long bone for a slider.

/// Tabs as the dividers of a card index: the open one runs into the page below, the rest stand behind it.
struct DividerTabs<Tab: Hashable, Trailing: View>: View {
    let tabs: [(tab: Tab, title: String, count: Int?)]
    @Binding var selection: Tab
    /// Where the page's content starts: the tabs line up with it, the line runs from edge to edge.
    var inset: CGFloat = 18
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Rectangle().fill(Color(hex: RibsColor.railEdge)).frame(height: 1.5).zIndex(50)
            HStack(spacing: -6) {
                ForEach(Array(tabs.enumerated()), id: \.element.tab) { i, t in
                    Divider_(title: t.title, count: t.count, active: t.tab == selection) { selection = t.tab }
                        .zIndex(t.tab == selection ? 100 : Double(40 - i))
                }
            }
            .padding(.leading, inset).zIndex(60)
            HStack { Spacer(); trailing }.padding(.trailing, inset).frame(height: 44).zIndex(55)
        }
        .frame(height: 43)
    }

    private struct Divider_: View {
        let title: String
        let count: Int?
        let active: Bool
        let action: () -> Void
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 7) {
                    Text(title).font(.fira(17, bold: true))
                    if let count { Text("\(count)").font(.fira(15)).opacity(0.85) }
                }
                .foregroundStyle(active || hover ? Palette.textPrimary : Palette.textSecondary)
                .fixedSize().padding(.horizontal, 22).frame(height: 43)
                .background {
                    ZStack {
                        DividerShape(closed: true).fill(Color(hex: active ? RibsColor.lamp : hover ? 0xd6dfe2 : RibsColor.rail))
                        DividerShape(closed: false).stroke(Color(hex: RibsColor.railEdge), lineWidth: active ? 1.5 : 1.2)
                    }
                    .padding(.horizontal, -8).padding(.bottom, active ? 0 : 1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .accessibilityAddTraits(active ? [.isSelected] : [])
        }
    }
}

struct DividerShape: Shape {
    let closed: Bool
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX + 16, y: r.minY + 3))
        p.addQuadCurve(to: CGPoint(x: r.minX + 21, y: r.minY), control: CGPoint(x: r.minX + 17, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - 21, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - 16, y: r.minY + 3), control: CGPoint(x: r.maxX - 17, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        if closed { p.closeSubpath() }
        return p
    }
}

/// On: the bone is lit red and its head is on the right. Off: blue, on the left.
struct BoneToggleStyle: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            ZStack {
                FilmPicture(["off"]).opacity(c.isOn ? 0 : 1)
                FilmPicture(["on"], tint: .red).opacity(c.isOn ? 1 : 0)
            }
            .frame(width: 68, height: 32).clipShape(Capsule()).contentShape(Capsule())
            .animation(.easeOut(duration: 0.16), value: c.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

/// A long bone in film with a pencil mark at the value.
struct BoneSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var width: CGFloat = 130
    let label: String

    var body: some View {
        let x = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)) * (width - 14) + 7
        ZStack(alignment: .leading) {
            BoneStrip(height: 18).frame(width: width)
            Wax.curve(CGPoint(x: 5, y: 0), CGPoint(x: 5, y: 38), bend: 1.5, width: 4, seed: 4).fill(Palette.defaultAccent).frame(width: 10, height: 38).offset(x: x - 5)
        }
        .frame(width: width, height: 38).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in set(Double((g.location.x - 7) / (width - 14))) })
        .focusable()
        .onMoveCommand { d in
            if d == .left || d == .down { value = max(range.lowerBound, value - step) } else { value = min(range.upperBound, value + step) }
        }
        .accessibilityRepresentation { Slider(value: $value, in: range, step: step) { Text(label) } }
    }
    private func set(_ f: Double) {
        let v = range.lowerBound + min(1, max(0, f)) * (range.upperBound - range.lowerBound)
        value = (v / step).rounded() * step
    }
}
