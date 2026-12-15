import AppKit
import Foundation
import LensPromptCore
import UniformTypeIdentifiers

struct ScriptParagraph: Identifiable, Equatable {
    let id: Int, utf16Start: Int, preview: String
}

/// Isolated cue/paragraph progress so word advances never re-render `ScriptEditorPane` or `TextEditor`.
@MainActor
@Observable
final class PromptProgressState {
    var paragraphs: [ScriptParagraph] = []
    var activeParagraph = 0
    var isAtStart = true

    func rebuildParagraphs(from text: String) {
        var result: [ScriptParagraph] = []
        let ns = text as NSString
        var offset = 0, index = 1
        while offset < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: offset, length: 0))
            let trimmed = ns.substring(with: lineRange).trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let preview = trimmed.count > 44 ? String(trimmed.prefix(44)) + "…" : trimmed
                result.append(ScriptParagraph(id: index, utf16Start: lineRange.location, preview: preview))
                index += 1
            }
            offset = NSMaxRange(lineRange)
        }
        if paragraphs != result { paragraphs = result }
    }

    func update(position: Int, document: ScriptDocument) {
        let atStart = position <= 0
        if isAtStart != atStart { isAtStart = atStart }
        let nextPara: Int
        if paragraphs.isEmpty {
            nextPara = 0
        } else if document.tokens.isEmpty {
            nextPara = 1
        } else {
            let loc = document.tokens[min(document.tokens.count - 1, max(0, position))].range.location
            nextPara = paragraphs.last(where: { $0.utf16Start <= loc })?.id ?? 1
        }
        if activeParagraph != nextPara { activeParagraph = nextPara }
    }
}

enum ScriptSaveState: Equatable {
    case saved
    case saving
    case failed(String)
}

extension AppModel {
    // MARK: Script

    func scriptEdited() {
        scriptSaveState = .saving
        scriptWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.flushPendingScriptEdits() }
        }
        scriptWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func flushPendingScriptEdits() {
        guard scriptWork != nil else { return }
        scriptWork?.cancel()
        scriptWork = nil
        applyScript(position: prompt.position)
        saveScriptAsync()
    }

    func applyScript(position: Int) {
        document = ScriptDocument(text: scriptText)
        let p = min(max(0, position), document.tokens.count)
        prompt.load(document: document, position: p)
        aligner.replace(document: document, position: p)
        documentVersion += 1
        promptProgress.rebuildParagraphs(from: scriptText)
        promptProgress.update(position: prompt.position, document: document)
        if promptRunning && promptMode == .speech { aligner.beginListening() }
        panels?.wakePromptDisplay()
    }

    func openScript() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.plainText, .text, UTType(filenameExtension: "md"), UTType(filenameExtension: "markdown")].compactMap { $0 }
        panel.allowsOtherFileTypes = true
        panel.message = "Choose a UTF-8 text or Markdown script."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let text = try LocalStore.readScriptFile(url)
            scriptWork?.cancel(); scriptWork = nil
            scriptFileName = url.lastPathComponent
            suppressScriptEdit = true
            scriptText = text
            suppressScriptEdit = false
            applyScript(position: 0)
            resetToStart()
            saveScriptAsync()
        } catch {
            banner = Banner(message: error.localizedDescription, isError: true)
        }
    }

    // MARK: Prompt control

    func setPromptMode(_ mode: PromptMode) {
        let wasRunning = promptRunning
        pauseTracking()
        promptMode = mode; prompt.mode = mode; settings.promptMode = mode
        if mode != .speech { Task { await speech.stop(capture: capture) } }
        if wasRunning && mode != .manual { startTracking() }
        panels?.wakePromptDisplay()
    }

    func setScrollSpeed(_ points: Double) {
        let clamped = min(150, max(5, points))
        prompt.pointsPerSecond = clamped; scrollPointsPerSecond = clamped; settings.scrollPointsPerSecond = clamped
    }

    func adjustSpeed(_ delta: Double) { setScrollSpeed(scrollPointsPerSecond + delta) }
    func toggleTracking() { promptRunning ? pauseTracking() : startTracking() }

    func startTracking() {
        flushPendingScriptEdits()
        switch promptMode {
        case .manual: promptRunning = false
        case .fixedSpeed: prompt.isRunning = true; promptRunning = true; panels?.wakePromptDisplay()
        case .speech:
            guard speech.availability == .ready else {
                banner = Banner(message: speech.availability.label + " Fixed-speed and manual scrolling work without it.", isError: true,
                                actions: speech.availability == .needsDownload ? [.downloadSpeech] : [])
                return
            }
            aligner.reset(to: prompt.position)
            speech.lastHeardText = ""
            aligner.beginListening()
            prompt.isRunning = true; promptRunning = true
            speech.trackingStatus = aligner.status
            panels?.wakePromptDisplay()
            if !speech.running { Task { await startSpeech() } }
        }
    }

    func pauseTracking() {
        promptRunning = false; prompt.isRunning = false
        aligner.stopListening()
        speech.trackingStatus = .idle
        settings.scriptPosition = prompt.position
    }

    func resetToStart() {
        prompt.jump(to: 0, animated: false)
        aligner.reset(to: 0)
        if promptRunning && promptMode == .speech { aligner.beginListening() }
        settings.scriptPosition = 0
        promptProgress.update(position: 0, document: document)
        panels?.wakePromptDisplay()
    }

    func resume(fromCharacter offset: Int) { move(to: document.tokenIndex(atCharacter: offset)) }
    func jumpToCharacterOffset(_ utf16Offset: Int) {
        flushPendingScriptEdits()
        move(to: document.tokenIndex(atCharacter: utf16Offset))
    }
    func nextLine() { prompt.nextLine(); resyncAfterManualMove() }
    func previousLine() { prompt.previousLine(); resyncAfterManualMove() }
    func stepWord(_ delta: Int) { move(to: prompt.position + delta) }

    private func move(to idx: Int) { prompt.jump(to: Double(idx)); resyncAfterManualMove() }
    private func resyncAfterManualMove() {
        promptProgress.update(position: prompt.position, document: document)
        aligner.reset(to: prompt.position)
        if promptRunning && promptMode == .speech { aligner.beginListening(); speech.trackingStatus = .listening }
        panels?.wakePromptDisplay()
    }

    func tickPrompt(dt: Double) -> Bool {
        let before = prompt.display, beforeY = prompt.renderedY
        prompt.tick(dt: dt)
        promptProgress.update(position: prompt.position, document: document)
        if promptMode == .fixedSpeed && promptRunning && prompt.isAtEnd { promptRunning = false; prompt.isRunning = false }
        return prompt.display != before || prompt.renderedY != beforeY
    }

    // MARK: Speech wiring

    func downloadSpeechModel() {
        speech.downloadModel { [weak self] in self?.banner = nil }
    }

    func startSpeech() async {
        await speech.start(
            capture: capture,
            onEvent: { [weak self] event in self?.handleSpeech(event) },
            onStartFailure: { [weak self] msg in
                self?.banner = Banner(message: msg, isError: true)
                self?.pauseTracking()
            }
        )
    }

    private func handleSpeech(_ event: SpeechEvent) {
        switch event {
        case .hypothesis(let h, let latency):
            speech.updateLatency(latency)
            guard promptRunning, promptMode == .speech else { return }
            let heard = h.text.split(whereSeparator: \.isWhitespace).suffix(12).joined(separator: " ")
            if speech.lastHeardText != heard { speech.lastHeardText = heard }
            let outcome = aligner.ingest(h)
            prompt.follow(alignedPosition: outcome.position)
            if speech.trackingStatus != outcome.status { speech.trackingStatus = outcome.status }
            panels?.wakePromptDisplay()
        case .failed(let msg):
            banner = Banner(message: msg, isError: true)
            Task { await speech.stop(capture: capture) }
            pauseTracking()
        }
    }

    func restartSpeechForNewMicrophone() {
        Task {
            await speech.stop(capture: capture)
            try? await Task.sleep(nanoseconds: 600_000_000)
            if promptRunning && promptMode == .speech { await startSpeech() }
        }
    }
}
