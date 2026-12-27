import AppKit
import SwiftUI

/// Settings shown inside the main window, styled like the rest of the app.
struct SettingsPage: View {
    @ObservedObject var theme: ThemeManager
    // Not observed: pages only call it. Observing it re-drew every kept page on each page switch (2026-11-27).
    let nav: NavigationModel
    @ObservedObject var mini: MiniPlayer
    @ObservedObject var updates: UpdateController
    @ObservedObject var access: SiteAccess
    // not private: the page of "На рёбрах" is an extension in its own file
    @EnvironmentObject var motion: MotionGate
    @AppStorage(Season.key) var outfit = Season.Mode.season.rawValue
    @AppStorage(SkullSection.key) var open = SkullSection.look.rawValue
    let api: SCApi
    let eq: EqualizerModel
    let openEqualizer: () -> Void
    @State var cacheCleared = false
    var bottomInset: CGFloat = 0
    var onDiscordChange: () -> Void
    var onDebugChange: () -> Void

    @State var discordEnabled = Prefs.discordEnabled
    @State var debugApi = ApiDebugLog.enabled
    @State var continueAfterList = Prefs.continueAfterList
    @State var crossfade = Prefs.crossfadeSeconds
    @State var miniOnTop = Prefs.miniOnTop
    @State var miniHotKey = Prefs.miniHotKey
    @State var updateChecks = Prefs.updateChecks
    @State var lyrics = Prefs.lyrics ?? false
    @State var dataCheck = ""
    @State var checking = false

    private var accent: Color { theme.effectiveAccent }
    private static let swatches: [UInt32] = [0xb44cf0, 0xff5500, 0x3b82f6, 0x22c55e, 0xef4444, 0xf59e0b, 0xec4899]

    var body: some View {
        if SQDesign.look == .ribs { ribs } else { plain }
    }

    private var plain: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                appearanceCard
                accessCard
                cssCard
                soundCard
                miniCard
                discordCard
                updatesCard
                advancedCard
            }
            .padding(.horizontal, 36)
            .padding(.top, 28)
            .padding(.bottom, 28 + bottomInset)
            .frame(maxWidth: 940, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    /// How soundcloud.com looks in a preset (Settings caption).
    static func siteBlurb(_ p: DesignPreset) -> String {
        switch p {
        case .gothic: return "чёрно-белые с точечным растром"
        case .cute: return "светлые розовые с точками, картинки в своих цветах"
        case .y2k: return "светлые небесно-голубые с синими рамками"
        case .glitch: return "тёмные, кислотно-зелёные и фиолетовые"
        case .ribs: return "светлые, обложки негативом, под курсором в цвете"
        case .classic: return "фиолетовые"
        case .black: return "чёрные, обложки в своих цветах"
        case .white: return "белые, обложки в своих цветах"
        case .gray: return "серые, обложки в своих цветах"
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                switch SQDesign.look {
                case .gothic:
                    Text("+ SETUP · ПРИЛОЖЕНИЕ").font(.custom("Menlo", size: 11)).tracking(2).foregroundStyle(Palette.textMuted)
                    Text("Settings").font(.sqTitle(42)).foregroundStyle(Palette.textPrimary)
                case .cute:
                    Text("подкрути под себя ^_^").font(.sqLabel(13)).foregroundStyle(Palette.accent2)
                    Text("настройки").font(.sqTitle(40)).foregroundStyle(Palette.textPrimary)
                case .y2k, .glitch:
                    PresetKicker("Приложение")
                    PageTitle(text: "Настройки", size: 42)
                case .ribs:
                    PageTitle(text: "Настройки", size: 42)
                case .classic:
                    Text("ПРИЛОЖЕНИЕ").font(.sq(11, .semibold)).tracking(1.8).foregroundStyle(Palette.textMuted)
                    Text("Настройки").font(.sqTitle(42)).foregroundStyle(Palette.textPrimary)
                }
            }
            Spacer()
            PillButton(title: "К музыке", symbol: "arrow.uturn.backward", accent: accent, filled: true) {
                nav.closeSettings()
            }
        }
        .padding(.bottom, 4)
    }

    // MARK: Appearance

    private var appearanceCard: some View {
        SettingsCard(title: "ВНЕШНИЙ ВИД", symbol: "paintbrush", accent: accent) {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 12) {
                    fieldLabel("Стиль приложения")
                    // the presets do not fit in one row: rows of three, built at once (a lazy grid made the
                    // cards while scrolling and dropped frames, stage 20)
                    let all = DesignPreset.allCases
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(stride(from: 0, to: all.count, by: 3)), id: \.self) { start in
                            HStack(alignment: .top, spacing: 16) {
                                ForEach(all[start..<min(start + 3, all.count)]) { p in
                                    PresetCard(preset: p, selected: theme.preset == p, accent: accent) {
                                        withAnimation(.easeInOut(duration: 0.25)) { theme.preset = p }
                                    }
                                }
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    fieldLabel("Эффекты на фоне")
                    PresetTabs(tabs: EffectsLevel.allCases.map { ($0, $0.title, nil) }, selection: $motion.level, accent: accent)
                    if theme.preset == .ribs {
                        fieldLabel("Новогодний наряд").padding(.top, 8)
                        PresetTabs(tabs: Season.Mode.allCases.map { ($0.rawValue, $0.title, nil) }, selection: $outfit, accent: accent)
                        Text("Ёлка из рёбер, гирлянда, игрушки и счёт дней. По сезону: с 1 декабря по 14 января.")
                            .font(.sq(12)).foregroundStyle(Palette.textMuted)
                    }
                    if motion.reduceMotion {
                        Text("В системе включено «Уменьшить движение», поэтому фон не двигается.")
                            .font(.sq(12)).foregroundStyle(Palette.textMuted)
                    }
                }
                if theme.preset != .classic {
                    Text("Страницы soundcloud.com перекрашены под этот стиль: \(Self.siteBlurb(theme.preset)).")
                        .font(.sq(12.5)).foregroundStyle(Palette.textMuted)
                } else {
                VStack(alignment: .leading, spacing: 12) {
                    fieldLabel("Тема сайта")
                    HStack(spacing: 14) {
                        ForEach(ThemeManager.themes, id: \.id) { t in
                            ThemeChip(id: t.id, name: t.name, selected: theme.theme == t.id, accent: accent) {
                                theme.theme = t.id
                            }
                        }
                    }
                }
                }

                if theme.preset != .classic {
                    Text("Свой акцентный цвет действует только в «Классике»: у этого стиля свои цвета.")
                        .font(.sq(12.5)).foregroundStyle(Palette.textMuted)
                } else {
                VStack(alignment: .leading, spacing: 12) {
                    fieldLabel("Акцентный цвет")
                    HStack(spacing: 12) {
                        Swatch(color: nil, selected: !theme.useAccent, accent: accent) { theme.useAccent = false }
                            .help("Цвет темы")
                        ForEach(Self.swatches, id: \.self) { hex in
                            let c = Color(hex: hex)
                            Swatch(color: c,
                                   selected: theme.useAccent && ThemeManager.hex(theme.accent) == ThemeManager.hex(c),
                                   accent: accent) {
                                theme.accent = c
                                theme.useAccent = true
                            }
                        }
                        // Round "custom colour" button; the real system picker sits invisibly on top.
                        ZStack {
                            Circle().fill(AngularGradient(
                                colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red],
                                center: .center))
                            Image(systemName: "plus")
                                .font(.sq(12, .bold)).foregroundStyle(.white)
                            ColorPicker("", selection: Binding(get: { theme.accent },
                                                               set: { theme.accent = $0; theme.useAccent = true }),
                                        supportsOpacity: false)
                                .labelsHidden()
                                .opacity(0.02)
                        }
                        .frame(width: 30, height: 30)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(Palette.ink.opacity(0.18), lineWidth: 1))
                        .padding(3)
                        .help("Свой цвет")
                    }
                }

                }

                SettingRow(title: "Скрыть шапку сайта",
                           detail: "У приложения есть своя верхняя панель, шапка сайта её дублирует.",
                           accent: accent) {
                    Toggle("", isOn: $theme.hideHeader)
                }
            }
        }
    }

    // MARK: CSS

    private var cssCard: some View {
        SettingsCard(title: "СВОЙ CSS", symbol: "chevron.left.forwardslash.chevron.right", accent: accent) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Этот CSS накладывается поверх soundcloud.com. Изменения применяются сразу. Акцентный цвет доступен как var(--cumulus-accent).")
                    .font(.sq(13)).foregroundStyle(Palette.textSecondary)

                TextEditor(text: $theme.customCSS)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(Palette.textPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .frame(height: 220)
                    .background(RoundedRectangle(cornerRadius: SQDesign.look == .ribs ? 3 : 16, style: .continuous).fill(SQDesign.look == .ribs ? Color(hex: RibsColor.well) : Color.black.opacity(0.32)))
                    .overlay(RoundedRectangle(cornerRadius: SQDesign.look == .ribs ? 3 : 16, style: .continuous)
                        .stroke(Palette.ink.opacity(0.08), lineWidth: 1))

                HStack(spacing: 10) {
                    PillButton(title: "Показать в Finder", symbol: "folder", accent: accent, filled: false) {
                        NSWorkspace.shared.activateFileViewerSelecting([ThemeManager.customCSSURL])
                    }
                    PillButton(title: "Открыть во внешнем редакторе", symbol: "square.and.pencil", accent: accent, filled: false) {
                        NSWorkspace.shared.open(ThemeManager.customCSSURL)
                    }
                }
            }
        }
    }

    // MARK: Access to SoundCloud

    /// The choice; it works at once.
    var accessMode: Binding<SiteAccess.Mode> { Binding(get: { access.report.mode }, set: { access.setMode($0) }) }

    private var accessCard: some View {
        SettingsCard(title: "ДОСТУП К SOUNDCLOUD", symbol: "network", accent: accent) {
            VStack(alignment: .leading, spacing: 14) {
                PresetTabs(tabs: SiteAccess.Mode.allCases.map { ($0, $0.title, nil) }, selection: accessMode, accent: accent)
                    .accessibilityElement(children: .contain).accessibilityLabel("Доступ к SoundCloud")
                Text(access.report.text).font(.sq(14)).foregroundStyle(Palette.textPrimary).fixedSize(horizontal: false, vertical: true)
                Text(SiteAccess.Report.about).font(.sq(12.5)).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Mini player

    private var soundCard: some View {
        SettingsCard(title: "ЭКВАЛАЙЗЕР", symbol: "slider.vertical.3", accent: accent) {
            EqualizerWatch(eq: eq) {
                VStack(alignment: .leading, spacing: 18) {
                    SettingRow(title: "Включить эквалайзер", detail: EqualizerWatch<EmptyView>.detail(eq), accent: accent) {
                        Toggle("", isOn: Binding(get: { eq.settings.on }, set: { v in eq.change { $0.on = v } }))
                    }
                    PillButton(title: "Открыть ползунки", symbol: "slider.vertical.3", accent: accent, filled: false, action: openEqualizer)
                }
            }
        }
    }

    private var miniCard: some View {
        SettingsCard(title: "МИНИ-ПЛЕЕР", symbol: "pip", accent: accent) {
            VStack(alignment: .leading, spacing: 18) {
                SettingRow(title: "Поверх всех окон",
                           detail: "Отдельное окошко с плеером остаётся над окнами других программ.",
                           accent: accent) {
                    Toggle("", isOn: $miniOnTop)
                        .onChange(of: miniOnTop) { _, v in Prefs.miniOnTop = v; mini.applyLevel() }
                }
                SettingRow(title: "Открывать по ⌃⌥⌘M из любой программы",
                           detail: mini.hotKeyWorks ? "Сочетание открывает и закрывает окошко, даже когда SoundQuar не впереди."
                                                    : "Не работает: macOS не отдала это сочетание, возможно, его заняла другая программа.",
                           accent: accent) {
                    Toggle("", isOn: $miniHotKey)
                        .onChange(of: miniHotKey) { _, v in Prefs.miniHotKey = v; mini.applyHotKey() }
                }
                PillButton(title: "Открыть окошко", symbol: "pip.enter", accent: accent, filled: false) { mini.openWindow() }
            }
        }
    }

    // MARK: Discord

    private var discordCard: some View {
        SettingsCard(title: "DISCORD", symbol: "bubble.left.and.bubble.right", accent: accent) {
            SettingRow(title: "Показывать в Discord",
                       detail: "Название, автор, обложка и таймер трека в вашей активности Discord: «Слушает SoundQuar». Нужно, чтобы приложение Discord было запущено на этом Mac и показ активности был включён в настройках самого Discord. На паузе статус пропадает, после выключения убирается сразу. Данные уходят только в Discord на этом Mac.",
                       accent: accent) {
                Toggle("", isOn: $discordEnabled)
                    .onChange(of: discordEnabled) { _, v in
                        Prefs.discordEnabled = v
                        onDiscordChange()
                    }
            }
        }
    }

    func setCrossfade(_ seconds: Int) {
        Prefs.crossfadeSeconds = seconds
        crossfade = Prefs.crossfadeSeconds
    }

    // MARK: Advanced

    private var updatesCard: some View {
        SettingsCard(title: "ОБНОВЛЕНИЯ", symbol: "arrow.down.circle", accent: accent) {
            VStack(alignment: .leading, spacing: 18) {
                SettingRow(title: "Проверять обновления",
                           detail: "При запуске и раз в 6 часов SoundQuar смотрит на GitHub, вышла ли новая версия. Тогда в окне появится карточка, а если окна не видно, придёт уведомление. Ставится только по нажатию и только с проверенной подписью. О тебе ничего не отправляется.",
                           accent: accent) {
                    Toggle("", isOn: $updateChecks)
                        .onChange(of: updateChecks) { _, v in updates.setEnabled(v) }
                }
                SettingRow(title: "Версия \(updates.current?.description ?? "неизвестна")",
                           detail: updates.checking ? "Проверяю…" : (updates.manualResult ?? (updates.offer.map { "Доступно обновление \($0.version)." } ?? "Проверить, вышла ли новая версия.")),
                           accent: accent) {
                    PillButton(title: "Проверить сейчас", symbol: "arrow.clockwise", accent: accent, filled: false) {
                        Task { await updates.check(manual: true) }
                    }
                    .disabled(updates.checking || updates.busy)
                }
            }
        }
    }

    private var advancedCard: some View {
        SettingsCard(title: "ДОПОЛНИТЕЛЬНО", symbol: "wrench.and.screwdriver", accent: accent) {
            VStack(alignment: .leading, spacing: 18) {
                SettingRow(title: "Продолжать после конца списка",
                           detail: "Когда список закончился, приложение ставит похожие треки (как это делает сайт). Если выключить, воспроизведение остановится на последнем треке.",
                           accent: accent) {
                    Toggle("", isOn: $continueAfterList)
                        .onChange(of: continueAfterList) { _, v in Prefs.continueAfterList = v }
                }
                if SQDesign.plain {                       // the big screen is there only in the plain themes
                    SettingRow(title: "Искать тексты песен",
                               detail: "Для большого экрана «Сейчас играет». Название, исполнитель и длина играющего трека уходят на lrclib.net, открытую базу текстов. Ничего другого туда не отправляется.",
                               accent: accent) {
                        Toggle("", isOn: $lyrics)
                            .onChange(of: lyrics) { _, v in if v != (Prefs.lyrics ?? false) { Prefs.lyrics = v } }
                            .onReceive(NotificationCenter.default.publisher(for: Prefs.lyricsChanged)) { _ in lyrics = Prefs.lyrics ?? false }
                    }
                }
                SettingRow(title: "Плавный переход между треками",
                           detail: "Конец одного трека плавно сменяется началом следующего. Не применяется, если трек короткий, он последний в очереди, вы перемотали его к самому концу или адрес следующего ещё не получен: тогда трек просто заканчивается.",
                           accent: accent) {
                    HStack(spacing: 10) {
                        if crossfade > 0 {
                            Slider(value: Binding(get: { Double(crossfade) }, set: { setCrossfade(Int($0.rounded())) }),
                                   in: Double(Crossfade.minSeconds)...Double(Crossfade.maxSeconds), step: 1)
                                .frame(width: 120)
                                .accessibilityLabel("Длительность перехода, секунд")
                            Text("\(crossfade) с")
                                .font(.sq(12.5)).monospacedDigit()
                                .foregroundStyle(Palette.textSecondary)
                                .frame(width: 34, alignment: .trailing)
                        }
                        Toggle("", isOn: Binding(get: { crossfade > 0 }, set: { setCrossfade($0 ? Crossfade.defaultSeconds : 0) }))
                            .accessibilityLabel("Плавный переход между треками")
                    }
                }
                SettingRow(title: "Журнал запросов API",
                           detail: "Для отладки. Записываются только пути запросов, названия параметров и полей ответа самого сайта. Значения, токены, cookies и заголовки не пишутся. Страница перезагрузится.",
                           accent: accent) {
                    Toggle("", isOn: $debugApi)
                        .onChange(of: debugApi) { _, v in
                            ApiDebugLog.enabled = v
                            onDebugChange()
                        }
                }
                PillButton(title: "Показать журнал в Finder", symbol: "doc.text.magnifyingglass", accent: accent, filled: false) {
                    NSWorkspace.shared.activateFileViewerSelecting([ApiDebugLog.logURL])
                }

                VStack(alignment: .leading, spacing: 10) {
                    PillButton(title: checking ? "Загружаю…" : "Проверить загрузку данных", symbol: "arrow.triangle.2.circlepath",
                               accent: accent, filled: false) { runDataCheck() }
                        .disabled(checking)
                    if !dataCheck.isEmpty {
                        Text(dataCheck).font(.sq(12.5)).foregroundStyle(Palette.textSecondary)
                    }
                    Text("Читает ваши лайки и историю прослушиваний через вашу сессию SoundCloud и показывает только количество.")
                        .font(.sq(12)).foregroundStyle(Palette.textMuted)
                }

                VStack(alignment: .leading, spacing: 10) {
                    PillButton(title: cacheCleared ? "Очищено" : "Очистить сохранённые данные", symbol: "trash",
                               accent: accent, filled: false) {
                        DiskCache.clear()
                        cacheCleared = true
                    }
                    .disabled(cacheCleared)
                    Text("Библиотека и Каталог сохраняются на этом Mac, чтобы открываться сразу. Очистка удаляет только эти копии, в аккаунте SoundCloud ничего не меняется; при следующем запуске страницы загрузятся заново.")
                        .font(.sq(12)).foregroundStyle(Palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider().overlay(Palette.divider.opacity(0.6))
                HStack {
                    Text("SoundQuar \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                        .font(.sq(12.5)).foregroundStyle(Palette.textMuted)
                    Spacer()
                    Text("Неофициальный клиент, не связан с SoundCloud")
                        .font(.sq(12.5)).foregroundStyle(Palette.textMuted)
                }
            }
        }
    }

    func runDataCheck() {
        checking = true
        dataCheck = ""
        Task {
            do {
                let likes = try await api.likedTracks(maxItems: 300)
                let history = try await api.playHistory(maxItems: 300)
                let withGenre = (likes.map(\.track) + history.map(\.track)).filter { $0.genre != nil }.count
                dataCheck = "Лайков загружено: \(likes.count). Записей истории: \(history.count). С указанным жанром: \(withGenre) из \(likes.count + history.count)."
            } catch {
                dataCheck = error.localizedDescription
            }
            checking = false
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(SQDesign.look == .cute ? text.lowercased() : SQDesign.look == .ribs ? text.prefix(1) + text.dropFirst().lowercased() : text.uppercased())
            .font(SQDesign.look == .gothic ? .custom("Menlo", size: 11) : (SQDesign.look == .cute ? .sqLabel(13) : SQDesign.look == .ribs ? .sq(14, .semibold) : .sq(11, .semibold)))
            .tracking(SQDesign.look == .cute || SQDesign.look == .ribs ? 0 : 1.5)
            .foregroundStyle(SQDesign.look == .cute ? Palette.accent2 : Palette.textMuted)
    }
}

// MARK: - Building blocks

struct SettingsCard<Content: View>: View {
    let title: String
    let symbol: String
    let accent: Color
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                switch SQDesign.look {
                case .gothic:
                    Text("+ " + title).font(.custom("Menlo", size: 13).weight(.bold)).tracking(2).foregroundStyle(Palette.textPrimary)
                case .cute:
                    PixelSprite(sprite: .heart, pixel: 2.6)
                    Text(title.lowercased()).font(.sqTitle(20)).foregroundStyle(Palette.textPrimary)
                case .y2k:
                    Sparkle().fill(Palette.ornament).frame(width: 16, height: 20)
                    Text(title).font(.sqDisplay(17)).italic().foregroundStyle(Palette.ornament)
                case .glitch:
                    Text(">> " + title).font(.sqLabel(13, .bold)).tracking(1.5).foregroundStyle(Palette.defaultAccent)
                case .ribs:
                    Text(title.prefix(1) + title.dropFirst().lowercased().replacingOccurrences(of: "css", with: "CSS")).font(.sqDisplay(20, .semibold)).foregroundStyle(Palette.textPrimary)
                case .classic:
                    Image(systemName: symbol)
                        .font(.sq(14, .semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .frame(width: 34, height: 34)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(accent.opacity(0.28)))
                    Text(title)
                        .font(.sq(12, .semibold)).tracking(1.8)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            content
        }
        .padding(26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .presetPanel(radius: 28, opacity: SQDesign.look == .classic ? 0.45 : 0.9)
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    let detail: String
    let accent: Color
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.sq(15, .semibold)).foregroundStyle(Palette.textPrimary)
                Text(detail).font(.sq(12.5)).foregroundStyle(Palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            control
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(accent)
        }
    }
}

struct PillButton: View {
    let title: String
    let symbol: String
    let accent: Color
    let filled: Bool
    let action: () -> Void

    var body: some View {
        // The same look as the other page buttons of the current preset.
        ActionButton(title: title, symbol: symbol, filled: filled, accent: accent, action: action)
    }
}

struct ThemeChip: View {
    let id: String
    let name: String
    let selected: Bool
    let accent: Color
    let action: () -> Void

    private var preview: AnyShapeStyle {
        switch id {
        case "violet": return AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x3a1a52), Color(hex: 0x1a0d26)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing))
        case "amoled": return AnyShapeStyle(Color.black)
        default: return AnyShapeStyle(Color(hex: 0x121212))
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(preview)
                    .frame(width: 148, height: 88)
                    .overlay(alignment: .bottom) {
                        Capsule().fill(Palette.ink.opacity(0.16)).frame(width: 96, height: 12).padding(.bottom, 12)
                    }
                    .overlay(alignment: .topLeading) {
                        Capsule().fill(accent).frame(width: 34, height: 6).padding(12)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(selected ? accent : Palette.ink.opacity(0.10), lineWidth: selected ? 2.5 : 1))
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.sq(18)).foregroundStyle(accent, .white).padding(8)
                        }
                    }
                Text(name)
                    .font(.sq(13, selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Palette.textPrimary : Palette.textSecondary)
            }
        }
        .buttonStyle(.plain)
    }
}

struct Swatch: View {
    let color: Color?      // nil = "theme default"
    let selected: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if let color {
                    Circle().fill(color)
                } else {
                    Circle().fill(Palette.surface)
                    Image(systemName: "slash.circle").font(.sq(14)).foregroundStyle(Palette.textSecondary)
                }
            }
            .frame(width: 30, height: 30)
            .overlay(Circle().stroke(Palette.ink.opacity(0.18), lineWidth: 1))
            .padding(3)
            .overlay(Circle().stroke(selected ? Palette.textPrimary : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }
}

/// A preset in Settings: a small drawing of how it looks, its name and a short description.
struct PresetCard: View {
    let preset: DesignPreset
    let selected: Bool
    let accent: Color
    let action: () -> Void
    @State private var hover = false

    private var blurb: String {
        switch preset {
        case .gothic: return "чёрно-белое, фрактура, шипы, зерно ксерокса"
        case .cute: return "пиксели, розовое и белое, швы, немного крови"
        case .y2k: return "небо, хром, искорки, глянцевый пластик"
        case .glitch: return "кислотный неон, глитч, биоопасность"
        case .ribs: return "рентген на световом столе, позвоночник вместо волны"
        case .classic: return "фиолетовое стекло, как раньше"
        case .black: return "сплошной чёрный, без узоров и свечения"
        case .white: return "сплошной белый, без узоров и свечения"
        case .gray: return "сплошной серый, без узоров и свечения"
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                miniature
                    .frame(width: 200, height: 124)
                    .clipShape(RoundedRectangle(cornerRadius: preset == .gothic || preset == .glitch ? 2 : preset == .ribs ? 4 : 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: preset == .gothic || preset == .glitch ? 2 : preset == .ribs ? 4 : 16, style: .continuous)
                        .stroke(selected ? accent : (SQDesign.look == .ribs ? Palette.ornament.opacity(hover ? 0.5 : 0.22) : (SQDesign.plain ? Palette.ink : .white).opacity(hover ? 0.3 : 0.12)), lineWidth: selected ? 2.5 : 1))
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark").font(.sq(10, .bold)).foregroundStyle(Palette.onAccent)
                                .frame(width: 20, height: 20).background(Circle().fill(accent)).padding(8)
                        }
                    }
                Text(preset.title).font(.sq(14, .semibold)).foregroundStyle(Palette.textPrimary)
                Text(blurb).font(.sq(11.5)).foregroundStyle(Palette.textMuted).frame(width: 200, alignment: .leading)
            }
            .scaleEffect(hover ? 1.02 : 1)
            .animation(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }

    @ViewBuilder var miniature: some View {
        let t = preset.tokens
        ZStack {
            LinearGradient(colors: [Color(hex: t.contentTop), Color(hex: t.contentBottom)], startPoint: .topLeading, endPoint: .bottomTrailing)
            switch preset {
            case .gothic:
                CornerThorns().fill(Color(white: 0.18)).overlay(CornerThorns().stroke(Color(white: 0.7), lineWidth: 0.6))
                    .frame(width: 60, height: 60).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                CornerThorns().fill(Color(white: 0.18)).overlay(CornerThorns().stroke(Color(white: 0.7), lineWidth: 0.6))
                    .frame(width: 60, height: 60).scaleEffect(x: -1, y: -1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                VStack(spacing: 4) {
                    IronCross().fill(Color.white).frame(width: 26, height: 26)
                    Text("SoundQuar").font(.custom("UnifrakturMaguntia", size: 24)).foregroundStyle(.white)
                    Text("+ · † · +").font(.custom("Menlo", size: 9)).foregroundStyle(Color(white: 0.55))
                }
                AsciiCorners(color: Color(white: 0.5), inset: -2).padding(6)
            case .cute:
                DotGrid(color: Color(hex: 0xff4f9a).opacity(0.18), step: 6)
                PixelSprite(sprite: .eyeHeart, pixel: 2.2).offset(x: 48, y: -36)
                PixelSprite(sprite: .drop, pixel: 2).offset(x: -78, y: -40)
                HStack(spacing: 10) {
                    ZStack(alignment: .top) {
                        PixelSprite(sprite: .bunny, pixel: 3)
                        PixelSprite(sprite: .bow, pixel: 2).offset(y: -2)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SoundQuar").font(.custom("Pixelify Sans", size: 20)).foregroundStyle(Color(hex: 0x1c1418))
                        Text("rawr >_<").font(.custom("Pixelify Sans", size: 11)).foregroundStyle(Color(hex: 0xd81b60))
                    }
                }
                .offset(y: 10)
            case .y2k:
                Circle().fill(Color.white).frame(width: 90).blur(radius: 22).offset(x: 70, y: -50)
                ChromeBlob(tilt: -12).frame(width: 46, height: 24).offset(x: -70, y: -36)
                ChromeBlob(tilt: 10).frame(width: 30, height: 16).offset(x: 72, y: 38)
                Sparkle().fill(Color(hex: 0xff8ad8)).frame(width: 14, height: 17).offset(x: 40, y: -40)
                HStack(spacing: 6) {
                    Sparkle().fill(Color(hex: 0x0b3a9e)).frame(width: 14, height: 18)
                    ZStack {
                        ForEach(0..<8, id: \.self) { i in
                            let a = Double(i) * .pi / 4
                            Text("SoundQuar").font(.custom("Arial Black", size: 18)).foregroundStyle(Color(hex: 0x0b3a9e))
                                .offset(x: cos(a) * 1.6, y: sin(a) * 1.6)
                        }
                        Text("SoundQuar").font(.custom("Arial Black", size: 18)).foregroundStyle(.white)
                    }
                    .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.18, d: 1, tx: 3, ty: 0))
                    Sparkle().fill(Color(hex: 0x0b3a9e)).frame(width: 14, height: 18)
                }
                .offset(y: 8)
            case .glitch:
                Circle().fill(Color(hex: 0xb026ff).opacity(0.55)).frame(width: 150).blur(radius: 30).offset(y: 60)
                TribalCorner().fill(Color(hex: 0x12061a)).overlay(TribalCorner().stroke(Color(hex: 0x39ff6a).opacity(0.7), lineWidth: 0.8))
                    .frame(width: 54, height: 54).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                TribalCorner().fill(Color(hex: 0x12061a)).overlay(TribalCorner().stroke(Color(hex: 0x39ff6a).opacity(0.7), lineWidth: 0.8))
                    .frame(width: 54, height: 54).scaleEffect(x: -1, y: -1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                VStack(spacing: 2) {
                    HoodEyes().frame(width: 30, height: 30)
                    ZStack {
                        Text("SOUNDQUAR").font(.custom("Impact", size: 22)).foregroundStyle(Color(hex: 0xb026ff)).offset(x: -2)
                        Text("SOUNDQUAR").font(.custom("Impact", size: 22)).foregroundStyle(Color(hex: 0x39ff6a)).offset(x: 2)
                        Text("SOUNDQUAR").font(.custom("Impact", size: 22)).foregroundStyle(.white)
                    }
                    .shadow(color: Color(hex: 0xb026ff), radius: 8)
                }
                Rectangle().fill(Color(hex: 0x39ff6a).opacity(0.5)).frame(width: 120, height: 3).offset(x: 30, y: 50)
            case .ribs:
                RibsMiniature()
            case .classic:
                Circle().fill(Color(hex: 0xb44cf0).opacity(0.5)).frame(width: 130).blur(radius: 28).offset(x: -40, y: -20)
                Circle().fill(Color(hex: 0xdb2777).opacity(0.35)).frame(width: 110).blur(radius: 28).offset(x: 60, y: 35)
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(hex: 0xb44cf0)).frame(width: 26, height: 26)
                        .overlay(Image(systemName: "waveform").font(.system(size: 12, weight: .bold)).foregroundStyle(.white))
                    Text("SoundQuar").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                }
            case .black, .white, .gray:
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(hex: t.accent)).frame(width: 26, height: 26)
                            .overlay(Image(systemName: "waveform").font(.system(size: 12, weight: .bold)).foregroundStyle(Color(hex: t.onAccent)))
                        Text("SoundQuar").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color(hex: t.textPrimary))
                    }
                    Capsule().fill(Color(hex: t.surface)).overlay(Capsule().stroke(Color(hex: t.divider), lineWidth: 1)).frame(width: 128, height: 16)
                }
            }
        }
    }
}

/// A grid of small dots (the pink dot screen of creepy cute).
struct DotGrid: View {
    var color: Color
    var step: CGFloat = 6
    var body: some View {
        Canvas { ctx, size in
            var y: CGFloat = step / 2
            while y < size.height {
                var x: CGFloat = step / 2
                while x < size.width {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4)), with: .color(color))
                    x += step
                }
                y += step
            }
        }
        .allowsHitTesting(false)
    }
}
