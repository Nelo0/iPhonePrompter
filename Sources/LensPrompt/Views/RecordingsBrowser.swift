import SwiftUI
import AVKit
import LensPromptCore

struct RecordingsBrowser: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var libraryFocused: Bool
    @State private var search = ""
    @State private var oldestFirst = false
    @State private var selection: UUID?
    @State private var player = AVPlayer()
    @State private var isPlaying = false
    @State private var previewError: String?
    @State private var loadingPreview = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var trashCandidate: TakeRecord?
    @State private var confirmTrash = false

    private func computeRecordings() -> [TakeRecord] {
        model.recordings.takes
            .filter { search.isEmpty || $0.fileName.localizedCaseInsensitiveContains(search) }
            .sorted { oldestFirst ? $0.createdAt < $1.createdAt : $0.createdAt > $1.createdAt }
    }

    var body: some View {
        let list = computeRecordings()
        let selected = model.recordings.takes.first { $0.id == selection }
        let total = model.recordings.takes.count

        VStack(spacing: 0) {
            HStack {
                Text("Recordings").font(.system(size: 18, weight: .semibold))
                Text("\(total) \(total == 1 ? "recording" : "recordings")").font(.system(size: 11)).foregroundStyle(StudioTheme.secondary)
                Spacer()
                if model.recordings.refreshing { ProgressView().controlSize(.small) }
                Button("Refresh", systemImage: "arrow.clockwise") { model.refreshRecordings() }.disabled(model.recordings.refreshing)
                Button("Open Folder", systemImage: "folder") { NSWorkspace.shared.open(model.outputFolder) }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(20).background(StudioTheme.bar)

            if let error = model.recordings.error {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(StudioTheme.warning)
                    Spacer()
                    Button("Dismiss") { model.recordings.error = nil }
                }.font(.callout).padding(10).background(.orange.opacity(0.1))
            }

            Divider().overlay(StudioTheme.border)
            HSplitView {
                VStack(spacing: 0) {
                    HStack {
                        TextField("Search recordings", text: $search).textFieldStyle(.roundedBorder)
                        Toggle("Oldest first", isOn: $oldestFirst).toggleStyle(.checkbox).font(.caption)
                    }.padding(10)

                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(list) { take in
                                let ok = model.recordings.exists(take)
                                Button { selection = take.id; libraryFocused = true } label: {
                                    HStack(spacing: 10) {
                                        RecordingThumbnail(url: take.fileURL, fileExists: ok)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(take.fileName).font(.system(size: 12, weight: .medium)).lineLimit(2)
                                            Text("\(formatDuration(take.duration)) · \(take.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                                .font(.caption).foregroundStyle(.secondary)
                                            if !ok { Text("File missing").font(.caption).foregroundStyle(StudioTheme.warning) }
                                            else if take.status != .complete {
                                                Text(take.status == .interrupted ? "Interrupted take" : "May be incomplete").font(.caption).foregroundStyle(StudioTheme.warning)
                                            }
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                                    .background(selection == take.id ? StudioTheme.raised : .clear, in: RoundedRectangle(cornerRadius: 7))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([take.fileURL]) }.disabled(!ok)
                                    Button("Rename…") { beginRename(take) }.disabled(model.inputsLocked || !ok)
                                    Button("Move to Trash…", role: .destructive) { trashCandidate = take; confirmTrash = true }.disabled(model.inputsLocked || !ok)
                                }
                            }
                        }.padding(10)
                    }
                    .focusable().focusEffectDisabled().focused($libraryFocused)
                    .onKeyPress(.space) { togglePlayback(); return .handled }
                    .onMoveCommand { dir in
                        guard !list.isEmpty, dir == .up || dir == .down else { return }
                        let cur = list.firstIndex { $0.id == selection } ?? 0
                        selection = list[min(list.count - 1, max(0, cur + (dir == .down ? 1 : -1)))].id
                    }
                    .overlay {
                        if list.isEmpty {
                            ContentUnavailableView(search.isEmpty ? "No recordings yet" : "No matching recordings",
                                systemImage: "film", description: Text(search.isEmpty ? "Saved videos appear here." : "Try a different file name."))
                        }
                    }
                    .scrollContentBackground(.hidden).background(StudioTheme.margin)
                    .onDeleteCommand { if let t = selected, model.recordings.exists(t), !model.inputsLocked { trashCandidate = t; confirmTrash = true } }
                }.frame(minWidth: 300, idealWidth: 350)

                VStack(alignment: .leading, spacing: 12) {
                    if let take = selected {
                        let ok = model.recordings.exists(take)
                        ZStack {
                            Color.black
                            VideoPlayer(player: player)
                            if loadingPreview {
                                ProgressView("Loading preview…")
                                    .foregroundStyle(.white)
                                    .padding().background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                                    .environment(\.colorScheme, .dark)
                            }
                            if let error = previewError {
                                ContentUnavailableView("Preview unavailable", systemImage: "video.slash", description: Text(error))
                                    .foregroundStyle(.white)
                                    .environment(\.colorScheme, .dark)
                            }
                        }.frame(minHeight: 200).clipShape(RoundedRectangle(cornerRadius: 10))

                        Text(take.fileName).font(.system(size: 14, weight: .medium)).textSelection(.enabled)
                        Text("\(formatDuration(take.duration)) · \(fileSize(take)) · \(statusText(take))").font(.caption).foregroundStyle(.secondary)
                        Label(take.fileURL.deletingLastPathComponent().lastPathComponent, systemImage: "folder")
                            .font(.caption).foregroundStyle(StudioTheme.secondary).help(take.fileURL.path)
                        if let format = take.videoFormat { Text(format).font(.caption).foregroundStyle(.secondary) }
                        HStack {
                            Button(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill") { togglePlayback() }
                                .disabled(!ok || previewError != nil || loadingPreview)
                            Button("Reveal", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([take.fileURL]) }.disabled(!ok)
                            Button("Rename…", systemImage: "pencil") { beginRename(take) }.disabled(model.inputsLocked || !ok)
                            Spacer()
                            if ok { Button("Trash…", systemImage: "trash", role: .destructive) { trashCandidate = take; confirmTrash = true }.disabled(model.inputsLocked) }
                            else { Button("Remove Missing Entry") { model.removeTakeFromList(take) } }
                        }
                        Text("Trashed videos can be recovered from the Mac’s Trash.").font(.caption2).foregroundStyle(.secondary)
                    } else {
                        ContentUnavailableView("Select a recording", systemImage: "play.rectangle",
                            description: Text("Select a take and press Play or Space to preview."))
                    }
                }.padding(20).frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 820, idealWidth: 980, minHeight: 500, idealHeight: 600)
        .font(.system(size: 12)).foregroundStyle(StudioTheme.text).background(StudioTheme.paper)
        .tint(StudioTheme.accent).buttonStyle(StudioButtonStyle()).controlSize(.small).preferredColorScheme(.dark)
        .onChange(of: list.map(\.id), initial: true) { _, ids in if selection == nil || !ids.contains(selection!) { selection = ids.first } }
        .onChange(of: model.takes.state.isBusy) { _, busy in if busy { pausePlayback() } }
        .task(id: selected?.fileURL) { await loadPreview(for: selected) }
        .onAppear { libraryFocused = true }
        .onDisappear { pausePlayback(); player.replaceCurrentItem(with: nil) }
        .alert("Rename recording", isPresented: $renaming) {
            TextField("File name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let take = selected { pausePlayback(); model.renameRecording(take, to: newName) } }
        } message: { Text("The video extension is kept. Existing files will not be overwritten.") }
        .confirmationDialog("Move recording to Trash?", isPresented: $confirmTrash, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) {
                if let take = trashCandidate {
                    let wasSelected = selected?.id == take.id
                    if wasSelected { pausePlayback(); player.replaceCurrentItem(with: nil) }
                    if !model.trashRecording(take), wasSelected { Task { await loadPreview(for: take) } }
                }
                trashCandidate = nil
            }
            Button("Cancel", role: .cancel) { trashCandidate = nil }
        } message: { Text("\(trashCandidate?.fileName ?? "This recording") will move to the Mac’s Trash.") }
    }

    private func togglePlayback() {
        guard player.currentItem != nil else { return }
        if player.timeControlStatus == .playing { pausePlayback() } else { player.play(); isPlaying = true }
    }
    private func pausePlayback() { player.pause(); isPlaying = false }
    private func fileSize(_ take: TakeRecord) -> String {
        model.recordings.size(of: take).map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Size unavailable"
    }
    private func beginRename(_ take: TakeRecord) {
        selection = take.id; newName = take.fileURL.deletingPathExtension().lastPathComponent; renaming = true
    }

    @MainActor private func loadPreview(for take: TakeRecord?) async {
        pausePlayback(); player.replaceCurrentItem(with: nil); previewError = nil
        guard let take else { loadingPreview = false; return }
        guard model.recordings.exists(take) else { previewError = "The file was moved or deleted outside the app."; loadingPreview = false; return }
        loadingPreview = true
        let asset = AVURLAsset(url: take.fileURL)
        do {
            let playable = try await asset.load(.isPlayable)
            guard !Task.isCancelled, selection == take.id else { return }
            loadingPreview = false
            guard playable else { previewError = "This file may be incomplete or use an unsupported format."; return }
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset)) // Stays paused until Play or Space.
        } catch {
            guard !Task.isCancelled, selection == take.id else { return }
            loadingPreview = false; previewError = error.localizedDescription
        }
    }
}

@MainActor
private enum ThumbnailCache {
    static let shared: NSCache<NSURL, NSImage> = { let c = NSCache<NSURL, NSImage>(); c.countLimit = 200; return c }()
}

private struct RecordingThumbnail: View {
    let url: URL, fileExists: Bool
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            Color(white: 0.15)
            if let image { Image(nsImage: image).resizable().scaledToFit() } else { Image(systemName: "film").foregroundStyle(.white.opacity(0.55)) }
        }
        .frame(width: 90, height: 54).clipShape(RoundedRectangle(cornerRadius: 5)).accessibilityHidden(true)
        .task(id: url) {
            if let cached = ThumbnailCache.shared.object(forKey: url as NSURL) { image = cached; return }
            image = nil
            guard fileExists else { return }
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width: 180, height: 108)
            if let result = try? await gen.image(at: .zero), !Task.isCancelled {
                let ns = NSImage(cgImage: result.image, size: .zero)
                ThumbnailCache.shared.setObject(ns, forKey: url as NSURL); image = ns
            }
        }
    }
}
