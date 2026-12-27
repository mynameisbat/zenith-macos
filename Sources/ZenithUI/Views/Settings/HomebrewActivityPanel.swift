import SwiftUI
import AppKit
import ZenithCore

// MARK: - Activity and log

struct HomebrewActivityPanel: View {
    let model: HomebrewManagerModel
    let state: HomebrewViewState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            status
            logToggle
            if state.showsLog {
                HomebrewLogView(model: model)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var status: some View {
        if let job = model.currentJob {
            HomebrewRunningLine(model: model, job: job)
        } else if let last = model.jobs.last(where: \.isFinished) {
            if let failure = last.failure {
                HomebrewFailureView(job: last, failure: failure)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(ZenithTheme.success)
                    Text(verbatim: last.operation.title)
                        .font(.system(size: 12, weight: .medium))
                    Text("Done")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var logToggle: some View {
        HStack {
            Button {
                state.showsLog.toggle()
            } label: {
                Label(state.showsLog ? "Hide Log" : "Show Log", systemImage: state.showsLog ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            Spacer()
            if state.showsLog && !model.log.text.isEmpty {
                Button("Clear") { model.clearLog() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .disabled(model.isBusy)
            }
        }
    }
}

private struct HomebrewRunningLine: View {
    let model: HomebrewManagerModel
    let job: HomebrewJob

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(verbatim: job.operation.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            let waiting = model.pendingJobs.count
            if waiting > 0 {
                Text(waiting == 1 ? "1 more waiting" : "\(waiting) more waiting")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") {
                model.cancel(job.id)
            }
            .controlSize(.small)
            .help("Stop this command")
        }
    }
}

private struct HomebrewFailureView: View {
    let job: HomebrewJob
    let failure: HomebrewFailure

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: failure == .cancelled ? "stop.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(failure == .cancelled ? Color.secondary : ZenithTheme.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: job.operation.title)
                        .font(.system(size: 12, weight: .medium))
                    Text(verbatim: failure.message)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let command = failure.terminalCommand {
                HomebrewTerminalCommand(command: command)
            }
        }
    }
}

/// The command to run in Terminal, where sudo can ask for the password.
private struct HomebrewTerminalCommand: View {
    let command: String

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: command)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
            Spacer(minLength: 4)
            Button("Copy Command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
            Button("Open Terminal") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
            }
        }
        .controlSize(.small)
    }
}

private struct HomebrewLogView: View {
    let model: HomebrewManagerModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: model.log.text.isEmpty ? " " : model.log.text)
                        .font(.system(size: 10.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(height: 1).id("logEnd")
                }
                .padding(8)
            }
            .frame(height: 150)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.05)))
            .onAppear { proxy.scrollTo("logEnd", anchor: .bottom) }
            .onChange(of: model.log.text.count) { _, _ in
                proxy.scrollTo("logEnd", anchor: .bottom)
            }
        }
    }
}
