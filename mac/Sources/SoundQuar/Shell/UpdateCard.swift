import SwiftUI

/// The card's place in the window. It waits while the big screen is open.
struct UpdateSlot: View {
    @ObservedObject var updates: UpdateController
    let hidden: Bool
    let accent: Color
    @EnvironmentObject private var motion: MotionGate

    var body: some View {
        let shown = updates.card && !hidden
        ZStack(alignment: .bottomLeading) {
            if shown, let o = updates.offer {
                UpdateCard(updates: updates, offer: o, accent: accent)
                    .transition(motion.reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.82), value: shown)
    }
}

/// "Вышла версия X.Y.Z" over any page, by the menu above the player. It leaves only when asked to (0.16.0).
struct UpdateCard: View {
    @ObservedObject var updates: UpdateController
    let offer: UpdateOffer
    let accent: Color
    @State private var confirm = false

    static let width: CGFloat = 372
    private var film: Bool { SQDesign.look == .ribs }
    private var gothic: Bool { SQDesign.look == .gothic }

    /// What is new, without its own heading: the card has one.
    static func news(_ notes: String) -> String {
        var lines = notes.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        if let first = lines.first, first.lowercased().hasPrefix("что нового"), lines.count > 1 { lines.removeFirst() }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let inside = VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                BrandMark(size: 40, accent: accent)
                VStack(alignment: .leading, spacing: film ? -2 : 2) {
                    if film { HandText("Вышла версия \(offer.version)", 30, color: Color(hex: RibsColor.litTitle)) }
                    else { Text(gothic ? "ВЫШЛА ВЕРСИЯ \(offer.version)" : "Вышла версия \(offer.version)").font(.sqDisplay(gothic ? 16 : 18, .semibold)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.8) }
                    if let c = updates.current { Text("Сейчас стоит \(c)").font(small).foregroundStyle(soft) }
                }
            }
            let news = Self.news(offer.notes)
            if !news.isEmpty {
                ViewThatFits(in: .vertical) {
                    text(news)
                    ScrollView { text(news).padding(.bottom, 10) }.scrollIndicators(.automatic)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.88), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                }
                .frame(maxHeight: 148)
            }
            state
        }
        .padding(film ? 20 : 18).frame(width: Self.width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        Group {
            if film {
                inside
                    .background(LinearGradient(stops: [.init(color: Color(hex: 0x071220), location: 0), .init(color: Color(hex: 0x0c1d2e), location: 0.4), .init(color: Color(hex: 0x0a1826), location: 1)], startPoint: .leading, endPoint: .trailing))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .background { FilmShadow(radius: 6) }
                    .overlay(alignment: .topLeading) { FilmClip().offset(x: Self.width / 2 - 13, y: -7) }
                    .environment(\.colorScheme, .dark)
            } else {
                inside.presetPanel(radius: 22, opacity: 1, corners: false).background { shadow }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Вышла версия \(offer.version)")
        .onAppear { AccessibilityNotification.Announcement("Вышла новая версия SoundQuar, \(offer.version)").post() }
        .onChange(of: updates.phase) { _, _ in confirm = false }
    }

    private var ink: Color { film ? Color(hex: RibsColor.onFilm) : Palette.textPrimary }
    private var soft: Color { film ? Color(hex: RibsColor.onFilmSoft) : Palette.textSecondary }
    private var small: Font { film ? .fira(15.5) : .sq(12.5) }

    private func text(_ s: String) -> some View {
        Text(s).font(film ? .fira(16) : .sq(13)).foregroundStyle(film ? ink : Palette.textSecondary).lineSpacing(2).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var shadow: some View {
        switch SQDesign.look {
        case .gothic: PanelShadow(shape: Rectangle(), fill: .black, color: .black.opacity(0.7), radius: 20, y: 8)
        case .cute: PanelShadow(shape: PixelRect(step: 4), fill: Palette.surface, color: Palette.shade(0.3), radius: 18, y: 8)
        case .classic: PanelShadow(shape: SoftRect(radius: 22), fill: Palette.surface, color: Palette.shade(0.5), radius: 20, y: 8)
        case .y2k, .glitch, .ribs: EmptyView()
        }
    }

    // MARK: The lower part: buttons, a question, how far it is, what went wrong

    @ViewBuilder private var state: some View {
        switch updates.phase {
        case .idle:
            if confirm {
                say("Музыка остановится, приложение перезапустится.")
                buttons("Обновить", { updates.install() }, "Отмена") { confirm = false }
            } else {
                buttons("Обновить", go, "Позже") { updates.later() }
            }
        case .failed(let why):
            Text(why).font(small).foregroundStyle(film ? Color(hex: RibsColor.litTitle) : Palette.alarm).fixedSize(horizontal: false, vertical: true)
            buttons("Повторить", go, "Позже") { updates.later() }
        case .downloading(let p): progress("Загрузка \(Int((p * 100).rounded()))%", p)
        case .verifying: progress("Проверяю подпись…", 1)
        case .installing: progress("Устанавливаю, приложение сейчас перезапустится…", 1)
        }
    }

    private func go() { if updates.isPlaying() { confirm = true } else { updates.install() } }

    private func say(_ s: String) -> some View { Text(s).font(small).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true) }

    private func progress(_ s: String, _ p: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            say(s)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(film ? Color.white.opacity(0.14) : Palette.ink.opacity(0.12))
                    Rectangle().fill(film ? Color(hex: 0xe2483a) : accent).frame(width: g.size.width * min(1, max(0, p)))
                }
                .clipShape(RoundedRectangle(cornerRadius: SQDesign.look == .classic || SQDesign.look == .y2k ? 2 : 0))
            }
            .frame(height: 4).accessibilityHidden(true)
        }
        .padding(.bottom, 4)
    }

    private func buttons(_ yes: String, _ does: @escaping () -> Void, _ no: String, _ leaves: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            if film {
                Button(action: does) {
                    Text(yes).font(.fira(18, bold: true)).foregroundStyle(.white).padding(.horizontal, 20).frame(height: 42)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color(hex: RibsColor.pencil))).contentShape(Rectangle())
                }
                .buttonStyle(NowPress())
                FilmButton(title: no, action: leaves)
            } else {
                ActionButton(title: yes, accent: accent, action: does)
                ActionButton(title: no, filled: false, accent: accent, action: leaves)
            }
        }
        .fixedSize()
    }
}
