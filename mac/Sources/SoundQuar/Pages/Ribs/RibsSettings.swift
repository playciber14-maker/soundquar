import AppKit
import SwiftUI

/// The sections of Settings, each in its place of the skull.
enum SkullSection: String, CaseIterable, Identifiable {
    case css, look, updates, mini, discord, extra
    var id: String { rawValue }
    var title: String {
        switch self {
        case .css: return "Свой CSS"
        case .look: return "Внешний вид"
        case .updates: return "Обновления"
        case .mini: return "Мини-плеер"
        case .discord: return "Discord"
        case .extra: return "Дополнительно"
        }
    }
    /// Where its line starts, on the film.
    var bone: CGPoint {
        switch self {
        case .css: return CGPoint(x: 178, y: 250)
        case .look: return CGPoint(x: 222, y: 366)
        case .updates: return CGPoint(x: 263, y: 428)
        case .mini: return CGPoint(x: 190, y: 460)
        case .discord: return CGPoint(x: 238, y: 556)
        case .extra: return CGPoint(x: 178, y: 634)
        }
    }
    static let key = "ribsSettingsSection"
}

/// The skull with its jaw apart, so that it can click.
struct SkullFilm: View {
    static let film = CGSize(width: 330, height: 712)
    let k: CGFloat
    let dressed: Bool
    /// The open section: the jaw clicks when it changes.
    let section: SkullSection
    @EnvironmentObject private var motion: MotionGate
    @State private var clicks = 0
    var body: some View {
        let j = RibsFilm.place("skull-jaw")
        ZStack(alignment: .topLeading) {
            FilmPicture(["skull"] + (dressed ? ["skull-horns"] : []))
            FilmPicture(["skull-jaw"], look: .light).frame(width: j.width * k, height: j.height * k).offset(x: j.minX * k, y: j.minY * k)
                .keyframeAnimator(initialValue: 0.0, trigger: clicks) { v, y in v.offset(y: y * k) } keyframes: { _ in
                    CubicKeyframe(13, duration: 0.1); CubicKeyframe(0, duration: 0.08); CubicKeyframe(8, duration: 0.09); CubicKeyframe(0, duration: 0.07)
                }
        }
        .onChange(of: section) { _, _ in if motion.running { clicks += 1 } }
        .frame(width: Self.film.width * k, height: Self.film.height * k, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// Settings of "На рёбрах": the skull on the left, its parts are the sections, one section at a time on the right.
extension SettingsPage {
    var ribs: some View {
        GeometryReader { g in
            let w = min(g.size.width, RibsScroll<EmptyView>.most), h = g.size.height - bottomInset + 22
            Group {
                if w >= 1130 { wide(w, h) } else { compact(w, h) }
            }
            .frame(width: w, height: g.size.height, alignment: .topLeading).frame(maxWidth: .infinity)
        }
    }

    private var dressed: Bool { Season.dressed(outfit) }
    private var section: SkullSection { SkullSection(rawValue: open) ?? .look }

    private func wide(_ w: CGFloat, _ h: CGFloat) -> some View {
        let k = min(1, max(0.62, (h - 9 - 14) / SkullFilm.film.height)), step = min(92, (h - 100) / 6.4), top: CGFloat = 66 * min(1, step / 92)
        func y(_ i: Int) -> CGFloat { top + CGFloat(i) * step }
        let lines: [Leaders.Line] = SkullSection.allCases.enumerated().map { i, s in
            Leaders.Line(from: CGPoint(x: 36 + s.bone.x * k, y: 9 + s.bone.y * k), to: CGPoint(x: 404, y: y(i) + 18), bend: i % 2 == 0 ? 8 : -8, red: s == section)
        }
        return HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .topLeading) {
                HangingFilm(size: CGSize(width: 330 * k, height: 712 * k), clips: [83 * k, 253 * k]) { SkullFilm(k: k, dressed: dressed, section: section) }.offset(x: 36, y: 9)
                Leaders(lines: lines)
                ForEach(Array(SkullSection.allCases.enumerated()), id: \.element) { i, s in name(s, 30).offset(x: 412, y: y(i) - 2) }
            }
            .frame(width: 644, height: h, alignment: .topLeading)
            page(w - 644 - 36)
        }
    }

    private func compact(_ w: CGFloat, _ h: CGFloat) -> some View {
        let k: CGFloat = 188 / 330, names: CGFloat = 6 * 36, film = min(712 * k, max(0, h - names - 40))
        return HStack(alignment: .top, spacing: 34) {
            VStack(alignment: .leading, spacing: 0) {
                if film > 70 {
                    HangingFilm(size: CGSize(width: 188, height: film), clips: [94]) {
                        // a low window shows only the face
                        SkullFilm(k: k, dressed: dressed, section: section).offset(y: -max(0, min(712 * k - film, 372 * k - film / 2))).frame(width: 188, height: film, alignment: .top).clipped()
                    }
                    .padding(.top, 9).padding(.bottom, 14)
                } else { Color.clear.frame(height: 14) }
                ForEach(SkullSection.allCases) { name($0, 26, tall: 1.4).frame(height: 36) }
            }
            .frame(width: 194, alignment: .leading).padding(.leading, 36)
            page(w - 36 - 194 - 34 - 36)
        }
    }

    private func name(_ s: SkullSection, _ size: CGFloat, tall: CGFloat = 1.62) -> some View {
        let on = s == section, tw = PencilTitle.measure(s.title, "Marck Script", size)
        return Button { open = s.rawValue } label: { HandText(s.title, size).frame(height: size * 1.34).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .fixedSize()
            .background { if on { DrawnRing(width: 2.6, seed: 9).frame(width: tw + 20, height: size * tall) } }
            .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    // MARK: The open section

    private func page(_ w: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    HandText("Настройки", w > 560 ? 64 : 52).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    RibsBack(title: "К музыке") { nav.closeSettings() }.padding(.trailing, -12)
                }
                .frame(height: 80).padding(.top, 14).padding(.bottom, 26)
                switch section {
                case .look: look(w)
                case .css: css
                case .updates: updatesRows
                case .mini: miniRows
                case .discord: discordRows
                case .extra: extra
                }
            }
            .frame(width: w, alignment: .leading).padding(.bottom, 30 + bottomInset).padding(.trailing, 36)
        }
        .id(section)
        .frame(width: w + 36)
    }

    @ViewBuilder private func look(_ w: CGFloat) -> some View {
        let all = DesignPreset.allCases, n = w > 430 ? 3 : 2, tile = min(220, (w - 14 * CGFloat(n - 1)) / CGFloat(n))
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(stride(from: 0, to: all.count, by: n)), id: \.self) { start in
                HStack(alignment: .top, spacing: 14) {
                    ForEach(all[start..<min(start + n, all.count)]) { p in
                        PresetTile(preset: p, width: tile, selected: theme.preset == p) { withAnimation(.easeInOut(duration: 0.25)) { theme.preset = p } }
                    }
                }
            }
        }
        FlowRow(gap: 52, down: 22) {
            VStack(alignment: .leading, spacing: 10) {
                FilmTitle(title: "Эффекты на фоне")
                RibsSeg(tabs: EffectsLevel.allCases.map { ($0, $0.title) }, selection: $motion.level)
            }
            VStack(alignment: .leading, spacing: 10) {
                FilmTitle(title: "Новогодний наряд")
                RibsSeg(tabs: Season.Mode.allCases.map { ($0.rawValue, $0.title) }, selection: $outfit)
            }
        }
        .padding(.top, 26)
        VStack(alignment: .leading, spacing: 4) {
            Text("Ёлка из рёбер, гирлянда, игрушки и счёт дней. По сезону: с 1 декабря по 14 января.")
            if motion.reduceMotion { Text("В системе включено «Уменьшить движение», поэтому фон не двигается.") }
        }
        .font(.fira(15.5)).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true).padding(.top, 14).padding(.bottom, 20)
        row("Скрыть шапку сайта", "У приложения есть своя верхняя панель, шапка сайта её дублирует.") { bone("Скрыть шапку сайта", $theme.hideHeader) }
        row("Сайт в этом стиле", "Страницы soundcloud.com \(Self.siteBlurb(theme.preset)). Свой акцентный цвет действует только в «Классике».") { EmptyView() }
    }

    @ViewBuilder private var css: some View {
        Text("Этот CSS накладывается поверх soundcloud.com. Изменения применяются сразу. Акцентный цвет доступен как var(--cumulus-accent).")
            .font(.fira(16)).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
        TextEditor(text: $theme.customCSS)
            .font(.system(size: 13, design: .monospaced)).foregroundStyle(Palette.textPrimary).scrollContentBackground(.hidden)
            .padding(12).frame(height: 300)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color(hex: RibsColor.well)))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(hex: RibsColor.railEdge), lineWidth: 1))
            .accessibilityLabel("Свой CSS").padding(.top, 16)
        FlowRow(gap: 4) {
            plainButton("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([ThemeManager.customCSSURL]) }
            plainButton("Открыть во внешнем редакторе") { NSWorkspace.shared.open(ThemeManager.customCSSURL) }
        }
        .padding(.leading, -22).padding(.top, 10)
    }

    @ViewBuilder private var miniRows: some View {
        row("Поверх всех окон", "Отдельное окошко с плеером остаётся над окнами других программ.") {
            bone("Поверх всех окон", $miniOnTop).onChange(of: miniOnTop) { _, v in Prefs.miniOnTop = v; mini.applyLevel() }
        }
        row("Открывать по ⌃⌥⌘M из любой программы",
            mini.hotKeyWorks ? "Сочетание открывает и закрывает окошко, даже когда SoundQuar не впереди." : "Не работает: macOS не отдала это сочетание, возможно, его заняла другая программа.") {
            bone("Открывать по сочетанию клавиш", $miniHotKey).onChange(of: miniHotKey) { _, v in Prefs.miniHotKey = v; mini.applyHotKey() }
        }
        plainButton("Открыть окошко") { mini.openWindow() }.padding(.leading, -22)
    }

    private var discordRows: some View {
        row("Показывать в Discord",
            "Название, автор, обложка и таймер трека в вашей активности Discord: «Слушает SoundQuar». Нужно, чтобы приложение Discord было запущено на этом Mac и показ активности был включён в настройках самого Discord. На паузе статус пропадает, после выключения убирается сразу. Данные уходят только в Discord на этом Mac.") {
            bone("Показывать в Discord", $discordEnabled).onChange(of: discordEnabled) { _, v in Prefs.discordEnabled = v; onDiscordChange() }
        }
    }

    @ViewBuilder private var updatesRows: some View {
        row("Проверять обновления",
            "При запуске и раз в 6 часов SoundQuar смотрит на GitHub, вышла ли новая версия. Тогда в окне появится карточка, а если окна не видно, придёт уведомление. Ставится только по нажатию и только с проверенной подписью. О тебе ничего не отправляется.") {
            bone("Проверять обновления", $updateChecks).onChange(of: updateChecks) { _, v in updates.setEnabled(v) }
        }
        row("Версия \(updates.current?.description ?? "неизвестна")",
            updates.checking ? "Проверяю…" : (updates.manualResult ?? (updates.offer.map { "Доступно обновление \($0.version)." } ?? "Проверить, вышла ли новая версия."))) {
            plainButton("Проверить сейчас") { Task { await updates.check(manual: true) } }.disabled(updates.checking || updates.busy)
        }
    }

    @ViewBuilder private var extra: some View {
        VStack(alignment: .leading, spacing: 10) {
            FilmTitle(title: "Доступ к SoundCloud")
            RibsSeg(tabs: SiteAccess.Mode.allCases.map { ($0, $0.title) }, selection: accessMode)
                .accessibilityElement(children: .contain).accessibilityLabel("Доступ к SoundCloud")
            Text(access.report.text).font(.fira(16)).foregroundStyle(Palette.textPrimary).padding(.top, 4)
            Text(SiteAccess.Report.about).font(.fira(15.5)).foregroundStyle(Palette.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 520, alignment: .leading).padding(.bottom, 24)
        EqualizerWatch(eq: eq) {
            row("Эквалайзер", EqualizerWatch<EmptyView>.detail(eq)) {
                HStack(spacing: 6) {
                    plainButton("Открыть", action: openEqualizer)
                    bone("Включить эквалайзер", Binding(get: { eq.settings.on }, set: { v in eq.change { $0.on = v } }))
                }
            }
        }
        row("Продолжать после конца списка", "Когда список закончился, приложение ставит похожие треки (как это делает сайт). Если выключить, музыка остановится на последнем треке.") {
            bone("Продолжать после конца списка", $continueAfterList).onChange(of: continueAfterList) { _, v in Prefs.continueAfterList = v }
        }
        row("Плавный переход между треками", "Конец одного трека плавно сменяется началом следующего. Короткий, последний в очереди или перемотанный к концу трек просто заканчивается.") {
            HStack(spacing: 14) {
                if crossfade > 0 {
                    BoneSlider(value: Binding(get: { Double(crossfade) }, set: { setCrossfade(Int($0.rounded())) }), range: Double(Crossfade.minSeconds)...Double(Crossfade.maxSeconds), label: "Длительность перехода, секунд")
                    Text("\(crossfade) с").font(.fira(16)).monospacedDigit().foregroundStyle(Palette.textPrimary).frame(width: 34, alignment: .leading)
                }
                bone("Плавный переход между треками", Binding(get: { crossfade > 0 }, set: { setCrossfade($0 ? Crossfade.defaultSeconds : 0) }))
            }
        }
        row("Журнал запросов API", "Для отладки. Записываются только пути запросов, названия параметров и полей ответа. Значения, токены, cookies и заголовки не пишутся. Страница перезагрузится.", below: true) {
            bone("Журнал запросов API", $debugApi).onChange(of: debugApi) { _, v in ApiDebugLog.enabled = v; onDebugChange() }
        }
        plainButton("Показать журнал в Finder") { NSWorkspace.shared.activateFileViewerSelecting([ApiDebugLog.logURL]) }.padding(.leading, -22).padding(.bottom, 12)
        row("Проверить загрузку данных", dataCheck.isEmpty ? "Читает ваши лайки и историю прослушиваний через вашу сессию SoundCloud и показывает только количество." : dataCheck) {
            plainButton(checking ? "Загружаю…" : "Проверить") { runDataCheck() }.disabled(checking)
        }
        row("Очистить сохранённые данные", "Удаляет только копии Библиотеки и Каталога на этом Mac, в аккаунте SoundCloud ничего не меняется. При следующем запуске страницы загрузятся заново.") {
            plainButton(cacheCleared ? "Очищено" : "Очистить") { DiskCache.clear(); cacheCleared = true }.disabled(cacheCleared)
        }
        Rectangle().fill(Color(hex: RibsColor.railEdge)).frame(height: 1)
        Text("SoundQuar \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""). Неофициальный клиент, не связан с SoundCloud.")
            .font(.fira(15)).foregroundStyle(Palette.textSecondary).padding(.top, 14)
    }

    // MARK: Parts

    private func bone(_ label: String, _ on: Binding<Bool>) -> some View { Toggle(label, isOn: on).toggleStyle(BoneToggleStyle()) }
    private func plainButton(_ title: String, action: @escaping () -> Void) -> some View {
        ActionButton(title: title, filled: false, accent: Palette.defaultAccent, action: action)
    }
    private func row<C: View>(_ title: String, _ detail: String, below: Bool = false, @ViewBuilder control: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color(hex: RibsColor.railEdge)).frame(height: 1)
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.fira(17.5, bold: true)).foregroundStyle(Palette.textPrimary)
                    Text(detail).font(.fira(15.5)).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 440, alignment: .leading)
                Spacer(minLength: 0)
                control().padding(.top, 4)
            }
            .padding(.top, 15).padding(.bottom, below ? 6 : 20)
        }
    }
}

/// Choices side by side; the chosen one is dark.
struct RibsSeg<Tab: Hashable>: View {
    let tabs: [(tab: Tab, title: String)]
    @Binding var selection: Tab
    var body: some View {
        HStack(spacing: 6) {
            ForEach(tabs, id: \.tab) { t in
                let on = t.tab == selection
                Button { selection = t.tab } label: {
                    Text(t.title).font(.fira(16, bold: true)).foregroundStyle(on ? .white : Palette.textPrimary)
                        .padding(.horizontal, 15).frame(height: 40).background(Color(hex: on ? RibsColor.ink : 0xd7e1e5)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .fixedSize()
    }
}

/// A style of the app: its little window and its name; the chosen one is circled.
private struct PresetTile: View {
    let preset: DesignPreset
    let width: CGFloat
    let selected: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        let k = width / 200, r: CGFloat = preset == .gothic || preset == .glitch ? 2 : preset == .ribs ? 4 : 14
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                PresetCard(preset: preset, selected: selected, accent: Palette.defaultAccent, action: {}).miniature
                    .frame(width: 200, height: 124).clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).stroke(selected ? Palette.defaultAccent : Palette.ornament.opacity(hover ? 0.6 : 0.22), lineWidth: selected ? 2.2 : 1))
                    .scaleEffect(k, anchor: .topLeading).frame(width: width, height: 124 * k, alignment: .topLeading)
                    .overlay { if selected { DrawnRing(width: 3.2, seed: 21).padding(.horizontal, -9).padding(.vertical, -8) } }
                Text(preset.title).font(.fira(16.5, bold: true)).foregroundStyle(selected ? Palette.defaultAccent : Palette.textPrimary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.zIndex(selected ? 1 : 0)
        .accessibilityLabel("Стиль: \(preset.title)").accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
