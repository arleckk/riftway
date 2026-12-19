import AppKit
import RiftwayCore
import SwiftUI
import UniformTypeIdentifiers

/// How a game's last session ended, when it looks like it did not work.
struct SessionTrouble: Equatable {
    /// What its log says; empty when it says nothing, or there is no log.
    var problems: [SessionProblem]
    /// Whether the session left a log (diagnostic mode, or opened to diagnose).
    var hasLog: Bool
}

/// On the game's page after a session that closed at once (PRD-04 R3.3): why,
/// or how to find out.
struct TroubleNotice: View {
    let entry: LibraryEntry
    let trouble: SessionTrouble
    @Bindable var library: LibraryModel
    let report: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("¿No abrió bien?", systemImage: "exclamationmark.triangle.fill").font(.headline)
                Spacer()
                Button { library.dismissTrouble(entry) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Descartar")
            }
            if trouble.problems.isEmpty {
                Text(trouble.hasLog ? "El log no muestra una causa conocida. Un reporte ayuda a encontrarla."
                                    : "La última sesión se cerró muy pronto. Ábrelo con diagnóstico y, cuando se cierre, Riftway te dice lo que encontró.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(trouble.problems, id: \.self) { problem in
                VStack(alignment: .leading, spacing: 2) {
                    Text(problem.summary).font(.callout.weight(.medium))
                    if let advice = problem.advice { Text(advice).font(.callout).foregroundStyle(.secondary) }
                }
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if !trouble.hasLog {
                    Button("Abrir con diagnóstico") { library.play(entry, diagnosing: true) }.disabled(!entry.canPlay)
                }
                Button("Reportar un problema…", action: report)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.playable.opacity(0.12)))
    }
}

/// The report, to read before it goes anywhere (PRD-04 R3.2), about a game
/// or, from the Help menu, about Riftway itself or any game. Besides the
/// issue, it saves a package with the whole logs for a chat or an issue.
struct ProblemReportView: View {
    /// The game's page: the report is about it alone.
    private let entry: LibraryEntry?
    /// From the Help menu: the games it can be about, besides Riftway.
    private let choices: [LibraryEntry]
    @Environment(\.dismiss) private var dismiss
    /// The game it is about, by id; nil for Riftway itself.
    @State private var subject: String?
    /// Which subject `report` was made for, once made.
    @State private var made: String??
    @State private var report: ProblemReport?
    @State private var note = ""
    @State private var copied = false
    @State private var saving = false
    @State private var saveProblem: String?
    /// Opens a game with diagnostics, when it has no log to send yet.
    private let diagnose: ((LibraryEntry) -> Void)?

    /// `report` is given only to draw the sheet; otherwise it is made when it opens.
    init(entry: LibraryEntry, report: ProblemReport? = nil, diagnose: ((LibraryEntry) -> Void)? = nil) {
        self.entry = entry
        choices = []
        self.diagnose = diagnose
        _subject = State(initialValue: entry.id)
        _report = State(initialValue: report)
        _made = State(initialValue: report == nil ? nil : .some(entry.id))
    }

    init(choices: [LibraryEntry], report: ProblemReport? = nil, diagnose: ((LibraryEntry) -> Void)? = nil) {
        entry = nil
        self.choices = choices
        self.diagnose = diagnose
        _report = State(initialValue: report)
        _made = State(initialValue: report == nil ? nil : .some(nil))
    }

    private var games: [LibraryEntry] { entry.map { [$0] } ?? choices }

    /// The game the report is about, when its package would go without the
    /// game's log: Riftway writes one only in diagnostic mode.
    private var withoutLog: LibraryEntry? {
        guard let report, report.gameName != nil, report.sessionLog == nil else { return nil }
        return games.first { $0.id == subject }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let entry {
                Text("Reportar un problema con \(entry.game.name)").font(.title3.weight(.semibold))
            } else {
                Text("Reportar un problema").font(.title3.weight(.semibold))
                Picker("Sobre", selection: $subject) {
                    Text("Riftway en general (runtime, instalación, actualizaciones)").tag(String?.none)
                    ForEach(choices) { game in Text(game.game.name).tag(Optional(game.id)) }
                }
            }
            Text("¿Qué pasó, y qué esperabas?").font(.callout.weight(.medium))
            TextEditor(text: $note)
                .font(.body).scrollContentBackground(.hidden).padding(6)
                .frame(height: 76)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.card))
                .accessibilityLabel("¿Qué pasó, y qué esperabas?")
            Text("Esto es lo que se comparte").font(.callout.weight(.medium))
            ScrollView {
                Group {
                    if let report {
                        Text(report.markdown(note: note)).font(.caption.monospaced()).textSelection(.enabled)
                    } else {
                        HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Leyendo el último log…") }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading).padding(10)
            }
            .frame(height: 250)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.card))
            if let game = withoutLog {
                NoLogNotice(entry: game) { diagnose?(game); dismiss() }
            }
            Text(subject == nil || withoutLog != nil ? "El paquete de logs lleva este reporte y el log de Riftway. Adjúntalo al issue o arrástralo al chat donde nos escribes."
                                : "El paquete de logs lleva este reporte, el log de Riftway y el último log completo del juego. Adjúntalo al issue o arrástralo al chat donde nos escribes.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Riftway quita tu nombre, rutas, correos, enlaces y claves del reporte y de los logs, pero revísalos antes de compartirlos: los issues de GitHub son públicos. Nada se envía solo; GitHub te pide una cuenta y nada se publica hasta que tú lo confirmes ahí.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let saveProblem {
                Label(saveProblem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button(copied ? "Copiado" : "Copiar reporte", action: copy)
                Button(action: save) {
                    if saving {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Preparando…") }
                    } else {
                        Text("Guardar paquete de logs…")
                    }
                }
                .disabled(saving)
                Spacer()
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Continuar en GitHub…") {
                    guard let report else { return }
                    // The whole report too: the address has room for only part of a long log.
                    copy()
                    NSWorkspace.shared.open(report.issueURL(note: note))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .disabled(report == nil)
        }
        .padding(22)
        .frame(width: 620)
        .task(id: subject) {
            guard made != .some(subject) else { return }
            report = nil
            let chosen = games.first { $0.id == subject }, count = choices.count
            let made = await Task.detached { chosen.map { ProblemReport(entry: $0) } ?? ProblemReport(games: count) }.value
            // Another choice may have come meanwhile.
            guard chosen?.id == subject else { return }
            report = made
            self.made = .some(subject)
            copied = false
        }
        .onChange(of: note) { copied = false }
    }

    private func copy() {
        guard let report else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report.markdown(note: note), forType: .string)
        copied = true
    }

    private func save() {
        guard let report else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ReportBundle.suggestedName()
        panel.allowedContentTypes = [.zip]
        panel.message = tr("Guarda el paquete de logs para adjuntarlo a un issue o mandarlo por chat.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        saving = true
        saveProblem = nil
        let note = note
        Task {
            do {
                try await Task.detached { try ReportBundle.write(report: report, note: note, to: url) }.value
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                saveProblem = tr("No se pudo guardar el paquete: \(String(describing: error))")
            }
            saving = false
        }
    }
}

/// In the report sheet, when the game has no session log: without it the
/// package says little, so it offers to open the game with diagnostics first.
private struct NoLogNotice: View {
    let entry: LibraryEntry
    let open: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 8) {
                Text("Todavía no hay un log de \(entry.game.name)").font(.callout.weight(.medium))
                Text("Riftway solo guarda lo que dice Wine cuando el juego se abre con diagnóstico. Ábrelo así, llega a donde falla, ciérralo y vuelve a Reportar un problema: el paquete lo llevará.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Abrir con diagnóstico", action: open).disabled(!entry.canPlay)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.1)))
    }
}
