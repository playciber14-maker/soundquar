import SwiftUI

/// "Update available X.Y.Z" in the top bar: shown only when a newer version is offered (or while it installs).
/// A click opens a small panel with the release notes, the button, the progress and errors.
struct UpdatePill: View {
    @ObservedObject var updates: UpdateController
    let accent: Color
    @State private var open = false
    @State private var hover = false

    var body: some View {
        if let offer = updates.offer {
            Button { open.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: symbol).font(.sq(13, .semibold))
                    Text(title(offer)).font(.sq(12.5, .semibold)).lineLimit(1).fixedSize()
                }
                .foregroundStyle(failed ? Palette.textPrimary : Palette.onAccent)
                .padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(failed ? Palette.blood.opacity(0.75) : accent.opacity(hover ? 1 : 0.88)))
                .overlay(Capsule().stroke(Palette.ink.opacity(0.12), lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help("Новая версия SoundQuar: нажми, чтобы посмотреть, что нового, и обновить")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                UpdatePanel(updates: updates, offer: offer, accent: accent)
            }
            .accessibilityLabel(title(offer))
        }
    }

    private var failed: Bool { if case .failed = updates.phase { return true }; return false }

    private var symbol: String {
        switch updates.phase {
        case .failed: return "exclamationmark.triangle.fill"
        case .downloading, .verifying, .installing: return "arrow.down.circle"
        case .idle: return "arrow.down.circle.fill"
        }
    }

    private func title(_ o: UpdateOffer) -> String {
        switch updates.phase {
        case .idle: return "Доступно обновление \(o.version)"
        case .downloading(let p): return "Загрузка \(Int((p * 100).rounded()))%"
        case .verifying: return "Проверка подписи…"
        case .installing: return "Установка…"
        case .failed: return "Обновление не удалось"
        }
    }
}

struct UpdatePanel: View {
    @ObservedObject var updates: UpdateController
    let offer: UpdateOffer
    let accent: Color
    @State private var confirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SoundQuar \(offer.version.description)").font(.system(size: 15, weight: .semibold))
            if let cur = updates.current { Text("Сейчас установлена \(cur.description)").font(.system(size: 12)).foregroundStyle(.secondary) }
            if !offer.notes.isEmpty {
                ScrollView {
                    Text(offer.notes).font(.system(size: 12.5)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                .frame(maxHeight: 200)
            }
            switch updates.phase {
            case .downloading(let p):
                ProgressView(value: p).tint(accent)
                Text("Загрузка \(Int((p * 100).rounded()))%").font(.system(size: 12)).foregroundStyle(.secondary)
            case .verifying:
                ProgressView().controlSize(.small)
                Text("Проверяю подпись и архив…").font(.system(size: 12)).foregroundStyle(.secondary)
            case .installing:
                ProgressView().controlSize(.small)
                Text("Устанавливаю, приложение сейчас перезапустится…").font(.system(size: 12)).foregroundStyle(.secondary)
            case .failed(let msg):
                Text(msg).font(.system(size: 12.5)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                buttons(retry: true)
            case .idle:
                if confirm {
                    Text("Музыка остановится, приложение перезапустится.").font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Отмена") { confirm = false }
                        Spacer()
                        Button("Обновить и перезапустить") { confirm = false; updates.install() }.keyboardShortcut(.defaultAction)
                    }
                } else {
                    buttons(retry: false)
                }
            }
            Text("Файл скачивается с GitHub и ставится, только если его подпись совпала с ключом, встроенным в SoundQuar.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 340)
    }

    private func buttons(retry: Bool) -> some View {
        HStack {
            Spacer()
            Button(retry ? "Повторить" : "Обновить") {
                if updates.isPlaying() { confirm = true } else { updates.install() }
            }
            .keyboardShortcut(.defaultAction)
        }
    }
}
