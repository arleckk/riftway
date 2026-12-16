import AppKit
import RiftwayCore
import SwiftUI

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

/// The report, to read before it goes anywhere (PRD-04 R3.2).
struct ProblemReportView: View {
    let entry: LibraryEntry
    @Environment(\.dismiss) private var dismiss
    @State private var report: ProblemReport?
    @State private var note = ""
    @State private var copied = false

    /// `report` is given only to draw the sheet; otherwise it is made when it opens.
    init(entry: LibraryEntry, report: ProblemReport? = nil) {
        self.entry = entry
        _report = State(initialValue: report)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reportar un problema con \(entry.game.name)").font(.title3.weight(.semibold))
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
            Text("Riftway quita tu nombre, rutas, correos, enlaces y claves, pero revísalo antes de continuar: los issues de GitHub son públicos. GitHub te pide una cuenta, y nada se publica hasta que tú lo confirmes ahí.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(copied ? "Copiado" : "Copiar reporte", action: copy)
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
        .frame(width: 560)
        .task {
            guard report == nil else { return }
            let entry = entry
            report = await Task.detached { ProblemReport(entry: entry) }.value
        }
        .onChange(of: note) { copied = false }
    }

    private func copy() {
        guard let report else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report.markdown(note: note), forType: .string)
        copied = true
    }
}
