import SwiftUI

/// The equalizer's button in the player bar: lit while the equalizer is on.
struct EqualizerButton: View {
    @ObservedObject var eq: EqualizerModel
    @ObservedObject var presence: PlayerPresence
    let accent: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let on = eq.settings.on, colour = SQDesign.look == .classic ? accent : Palette.defaultAccent
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: "slider.vertical.3").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(on ? colour : hover || presence.equalizerOpen ? Palette.textPrimary : Palette.textMuted)
                Circle().fill(on ? colour : .clear).frame(width: 4, height: 4)
            }
            .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(on ? "Эквалайзер: \(eq.title) (⇧⌘E)" : "Эквалайзер (⇧⌘E)")
        .accessibilityLabel("Эквалайзер").accessibilityValue(on ? eq.title : "выключен")
    }
}

extension EqualizerModel {
    /// What is set, in words.
    var title: String {
        if let o = settings.chosenOwn { return settings.changed ? "\(o.name), изменён" : o.name }
        return Equalizer.ready.first { $0.key == settings.chosen }?.name ?? "Свой звук"
    }
}

/// The equalizer (0.16.0): presets on the left, ten sliders on the right with the sound's real curve through them.
struct EqualizerPanel: View {
    @ObservedObject var eq: EqualizerModel
    let accent: Color
    let close: () -> Void

    static let width: CGFloat = 664
    static let height: CGFloat = 404

    private enum Naming: Equatable { case new, own(String) }
    @State private var naming: Naming?
    @State private var name = ""
    @State private var asking: String?              // the own preset that is about to be deleted
    @FocusState private var typing: Bool

    private var film: Bool { EqualizerInk.film }
    private var gothic: Bool { SQDesign.look == .gothic }

    var body: some View {
        let inside = VStack(spacing: 0) {
            header
            HStack(alignment: .top, spacing: 0) {
                list.frame(width: (SQDesign.look == .ribs ? 228 : 212))
                VStack(spacing: 8) {
                    EqualizerBoard(gains: eq.settings.gains, on: eq.settings.on, accent: accent) { i, v, done in eq.change(done: done) { if let v { $0.move(i, to: v) } } }
                    foot
                }
                .padding(.leading, 12).padding(.trailing, 18).padding(.bottom, 14)
            }
        }
        .frame(width: Self.width).frame(minHeight: 280, maxHeight: Self.height)
        Group {
            if film {
                inside
                    .background(LinearGradient(stops: [.init(color: Color(hex: 0x071220), location: 0), .init(color: Color(hex: 0x0c1d2e), location: 0.3), .init(color: Color(hex: 0x0a1826), location: 1)], startPoint: .leading, endPoint: .trailing))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .background { FilmShadow(radius: 6) }
                    .overlay(alignment: .topLeading) { ForEach([96.0, 520.0], id: \.self) { x in FilmClip().offset(x: x, y: -7) } }
                    .padding(.top, 9)
            } else {
                inside
                    .presetPanel(radius: 24, opacity: 1, corners: false)
                    .background { shadow }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Эквалайзер")
        .onChange(of: eq.settings.own.map(\.id)) { _, ids in
            if let a = asking, !ids.contains(a) { asking = nil }
            if case .own(let id) = naming, !ids.contains(id) { naming = nil }
        }
    }

    /// Drawn once behind the panel: a shadow of the panel itself would be worked out again at every step of a slider.
    @ViewBuilder private var shadow: some View {
        switch SQDesign.look {
        case .gothic: PanelShadow(shape: Rectangle(), fill: .black, color: .black.opacity(0.6), radius: 20, y: 8)
        case .cute: PanelShadow(shape: PixelRect(step: 4), fill: Palette.surface, color: Palette.shade(0.25), radius: 18, y: 8)
        case .classic: PanelShadow(shape: SoftRect(radius: 24), fill: Palette.surface, color: Palette.shade(0.4), radius: 20, y: 8)
        case .y2k, .glitch, .ribs: EmptyView()            // their panels have their own
        }
    }

    // MARK: The head

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(gothic ? "ЭКВАЛАЙЗЕР" : "Эквалайзер").font(film ? .fira(24, bold: true) : .sqDisplay(17, .semibold)).foregroundStyle(EqualizerInk.text).accessibilityAddTraits(.isHeader)
            }
            Text(eq.settings.on ? eq.title : "Выключен").font(film ? .fira(16) : .sq(12.5)).foregroundStyle(EqualizerInk.soft).lineLimit(1)
                .padding(.top, film ? 5 : 3)
            Spacer(minLength: 6)
            let on = Binding(get: { eq.settings.on }, set: { v in eq.change { $0.on = v } })
            if film { Toggle("Эквалайзер", isOn: on).toggleStyle(BoneToggleStyle()) }
            else { Toggle("Эквалайзер", isOn: on).labelsHidden().toggleStyle(.switch).tint(accent).controlSize(.small) }
            Group {
                if film { FilmButton(symbol: "xmark", action: leave) } else { IconControl(symbol: "xmark", size: 12, action: leave) }
            }
            .keyboardShortcut(.cancelAction).help("Закрыть (Esc)").accessibilityLabel("Закрыть эквалайзер")
        }
        .padding(.leading, film ? 24 : 18).padding(.trailing, 10).frame(height: film ? 58 : 52)
    }

    /// Esc first leaves what is being typed or asked.
    private func leave() { if naming != nil { naming = nil } else if asking != nil { asking = nil } else { close() } }

    // MARK: The presets

    private var list: some View {
        ScrollViewReader { roll in
            ScrollView {
                VStack(alignment: .leading, spacing: film ? 0 : 1) {
                    ForEach(Equalizer.ready, id: \.key) { p in
                        PresetLine(title: p.name, gains: p.gains, active: eq.settings.chosen == p.key, dim: !eq.settings.on, accent: accent) { eq.change { $0.choose(p.key) } }
                    }
                    if !eq.settings.own.isEmpty {
                        Text(gothic ? "МОИ" : "Мои").font(film ? .fira(15) : gothic ? .custom("Menlo", size: 10.5) : .sq(11.5, .semibold)).foregroundStyle(EqualizerInk.faint)
                            .padding(.leading, 10).padding(.top, 10).padding(.bottom, 3)
                        ForEach(eq.settings.own) { own($0).id($0.id) }
                    }
                }
                .padding(.leading, film ? 14 : 10).padding(.trailing, 8).padding(.top, 5).padding(.bottom, 24)
            }
            .scrollIndicators(.never)
            .onAppear { if let o = eq.settings.chosenOwn { roll.scrollTo(o.id, anchor: .center) } }
            .onChange(of: eq.settings.own.count) { was, n in if n > was, let o = eq.settings.chosenOwn { withAnimation(.easeOut(duration: 0.25)) { roll.scrollTo(o.id, anchor: .center) } } }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.03), .init(color: .black, location: 0.94), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }

    @ViewBuilder private func own(_ o: EqualizerSettings.Own) -> some View {
        if naming == .own(o.id) {
            field("Название") { let n = name; eq.change { $0.rename(o.id, to: n) }; naming = nil }.padding(.vertical, 1)
        } else if asking == o.id {
            HStack(spacing: 2) {
                Text("Удалить?").font(film ? .fira(16) : .sq(12.5)).foregroundStyle(EqualizerInk.text).lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                small("Да", help: "Удалить набор «\(o.name)»") { asking = nil; eq.change { $0.delete(o.id) } }
                small("Нет", help: "Оставить") { asking = nil }
            }
            .padding(.leading, 10).frame(height: PresetLine.height)
        } else {
            PresetLine(title: o.name, gains: o.gains, active: eq.settings.chosen == o.id, dim: !eq.settings.on, accent: accent,
                       rename: { asking = nil; name = o.name; naming = .own(o.id) }, delete: { naming = nil; asking = o.id }) { eq.change { $0.choose(o.id) } }
        }
    }

    // MARK: Under the sliders

    private var note: String? {
        if eq.beyond, eq.settings.on { return "Этот трек играет как есть: он приходит в виде, который эквалайзер не берёт." }
        if !eq.settings.on { return "Музыка играет как есть." }
        return EqualizerModel.note(quieter: eq.quieter)
    }

    private var foot: some View {
        HStack(spacing: 8) {
            if naming == .new {
                field("Название набора") { save() }
                small("Сохранить", help: "Сохранить набор") { save() }
                small("Отмена", help: "Не сохранять") { naming = nil }
            } else {
                Text(note ?? "").font(film ? .fira(15) : .sq(11.5)).foregroundStyle(EqualizerInk.soft).lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                if eq.settings.changed {
                    small("Сохранить", help: "Запомнить изменения в наборе «\(eq.settings.chosenOwn?.name ?? "")»") { eq.change { $0.overwrite() } }
                }
                if eq.settings.unsaved {
                    small(eq.settings.changed ? "Как новый" : "Сохранить набор", help: eq.settings.full ? "Уже \(Equalizer.ownMost) своих наборов: удалите лишний" : "Сохранить ползунки под своим названием") {
                        asking = nil; name = ""; naming = .new
                    }
                    .disabled(eq.settings.full).opacity(eq.settings.full ? 0.45 : 1)
                }
            }
        }
        .frame(height: 32)
    }

    private func save() { let n = name; eq.change { _ = $0.save(as: n) }; naming = nil }

    private func small(_ title: String, help: String, _ action: @escaping () -> Void) -> some View {
        Group { if film { FilmButton(title: title, action: action) } else { QueueTextButton(title: title, action: action) } }.fixedSize().help(help)
    }

    private func field(_ prompt: String, _ done: @escaping () -> Void) -> some View {
        let plate: CGFloat = SQDesign.look == .classic || SQDesign.look == .y2k ? 8 : film ? 3 : 0
        return TextField("", text: $name, prompt: Text(prompt).foregroundColor(EqualizerInk.faint))
            .textFieldStyle(.plain).focused($typing).font(film ? .fira(16) : gothic ? .custom("Menlo", size: 12) : .sq(13)).foregroundStyle(EqualizerInk.text)
            .onSubmit(done)
            .onChange(of: name) { _, n in if n.count > Equalizer.nameLength { name = String(n.prefix(Equalizer.nameLength)) } }
            .padding(.horizontal, 9).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: plate, style: .continuous).fill(film ? Color.white.opacity(0.08) : Palette.ink.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: plate, style: .continuous).stroke(film ? Color(hex: RibsColor.onFilmSoft) : accent, lineWidth: 1.5))
            .accessibilityLabel(prompt)
            // only once the field is there: asked earlier, the keyboard went to the search field of the window
            .onAppear { DispatchQueue.main.async { typing = true } }
    }
}

/// One preset of the list: its name and a small drawing of what it does.
private struct PresetLine: View {
    let title: String
    let gains: [Double]
    let active: Bool
    /// The equalizer is off: the chosen one is not heard.
    let dim: Bool
    let accent: Color
    var rename: (() -> Void)?
    var delete: (() -> Void)?
    let action: () -> Void
    @State private var hover = false

    static var height: CGFloat { SQDesign.look == .ribs ? 31 : 29 }

    var body: some View {
        let look = SQDesign.look, film = look == .ribs, ink = film ? EqualizerInk.text : PresetHighlight.foreground(active: active && !dim, hover: hover)
        HStack(spacing: 6) {
            Text(look == .gothic ? title.uppercased() : title)
                .font(film ? .fira(16, bold: active) : look == .gothic ? .custom("Menlo", size: 10.5).weight(active ? .bold : .regular) : .sq(13, active ? .semibold : .regular))
                .foregroundStyle(ink).lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.88)
            Spacer(minLength: 2)
            if hover, let rename, let delete {
                icon("pencil", "Переименовать", ink, rename)
                icon("trash", "Удалить", ink, delete)
            } else {
                PresetSketch(gains: gains).stroke(ink.opacity(active ? 0.95 : 0.5), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)).frame(width: 27, height: 13)
            }
        }
        .padding(.horizontal, 10).frame(height: Self.height)
        .background {
            if film {
                RibsQueue.soft.opacity(hover ? 0.1 : 0)
                if active { DrawnRing(width: 2.4, seed: 23).padding(.horizontal, -3).padding(.vertical, -1).opacity(dim ? 0.45 : 1) }
            } else { PresetHighlight(active: active && !dim, hover: hover || active, accent: accent) }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { hover = $0 }
        .contextMenu {
            if let rename { Button("Переименовать", action: rename) }
            if let delete { Button("Удалить", action: delete) }
        }
        .help(title)
        .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, action)
        .accessibilityActions {
            if let rename { Button("Переименовать", action: rename) }
            if let delete { Button("Удалить", action: delete) }
        }
    }

    private func icon(_ symbol: String, _ help: String, _ ink: Color, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(ink).frame(width: 20, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).help(help)
    }
}

/// Rows of Settings that show the equalizer are redrawn with it, the page around them is not.
struct EqualizerWatch<Content: View>: View {
    @ObservedObject var eq: EqualizerModel
    @ViewBuilder let content: () -> Content
    var body: some View { content() }

    static func detail(_ eq: EqualizerModel) -> String {
        (eq.settings.on ? "Сейчас: \(eq.title). " : "") + "Десять ползунков, готовые наборы и свои. Открывается кнопкой у громкости или по ⇧⌘E."
    }
}

private struct PresetSketch: Shape {
    let gains: [Double]
    func path(in r: CGRect) -> Path {
        Path { p in p.addLines(gains.enumerated().map { CGPoint(x: r.minX + r.width * CGFloat($0) / CGFloat(max(1, gains.count - 1)), y: r.midY - CGFloat($1 / 7) * r.height / 2) }) }
    }
}
