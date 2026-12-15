import AVFoundation
import CoreMedia
import Foundation
import LensPromptCore
import Observation

/// Manages the take library and caches file existence & sizes asynchronously off the main thread
/// so SwiftUI views never call synchronous FileManager I/O during body evaluation.
@MainActor
@Observable
final class RecordingsStore {
    private(set) var takes: [TakeRecord]
    private(set) var fileExists: [UUID: Bool] = [:]
    private(set) var fileSizes: [UUID: Int64] = [:]
    private(set) var refreshing = false
    var error: String?

    @ObservationIgnored private let store: LocalStore
    @ObservationIgnored private let ioQueue: DispatchQueue

    init(store: LocalStore, ioQueue: DispatchQueue, initialTakes: [TakeRecord]) {
        self.store = store
        self.ioQueue = ioQueue
        self.takes = initialTakes
        probeMetadata(for: initialTakes)
    }

    func exists(_ take: TakeRecord) -> Bool { fileExists[take.id] ?? true }
    func size(of take: TakeRecord) -> Int64? { fileSizes[take.id] }

    func recordCompletedTake(_ take: TakeRecord, allTakes: [TakeRecord]) {
        takes = allTakes
        fileExists[take.id] = true
        persist(allTakes)
        probeMetadata(for: [take])
    }

    func refresh(
        folder: URL,
        activeURL: @escaping @MainActor () -> URL?,
        sync: @escaping @MainActor ([TakeRecord]) -> Void
    ) {
        guard !refreshing else { return }
        refreshing = true
        error = nil
        let excluded = activeURL()
        let currentTakes = takes
        Task {
            defer { refreshing = false }
            do {
                let (files, probed) = try await Task.detached(priority: .utility) { () -> ([RecordingFile], [(UUID, Bool, Int64?)]) in
                    let discovered = try RecordingLibrary.discover(in: folder, excluding: excluded)
                    let metadata: [(UUID, Bool, Int64?)] = currentTakes.map { take in
                        let exists = FileManager.default.fileExists(atPath: take.fileURL.path)
                        let bytes = exists ? (try? take.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) : nil
                        return (take.id, exists, bytes)
                    }
                    return (discovered, metadata)
                }.value

                for (id, exists, bytes) in probed {
                    fileExists[id] = exists
                    if let bytes { fileSizes[id] = bytes } else if !exists { fileSizes.removeValue(forKey: id) }
                }

                let byPath = Dictionary(takes.map { ($0.fileURL.resolvingSymlinksInPath().standardizedFileURL, $0.id) },
                                        uniquingKeysWith: { first, _ in first })
                var discovered: [TakeRecord] = []
                var discoveredSizes: [UUID: Int64] = [:]
                for file in files {
                    let std = file.url.resolvingSymlinksInPath().standardizedFileURL
                    if let existingID = byPath[std] {
                        fileExists[existingID] = true
                        fileSizes[existingID] = file.bytes
                        continue
                    }
                    let asset = AVURLAsset(url: file.url)
                    let duration = try? await asset.load(.duration)
                    let playable = (try? await asset.load(.isPlayable)) ?? false
                    let seconds = duration.map(CMTimeGetSeconds) ?? 0
                    let record = TakeRecord(
                        fileURL: file.url, createdAt: file.createdAt,
                        duration: seconds.isFinite ? max(0, seconds) : 0,
                        status: playable ? .complete : .incomplete,
                        note: playable ? nil : "Recovered file could not be previewed. Reveal it in Finder to inspect it."
                    )
                    discovered.append(record)
                    discoveredSizes[record.id] = file.bytes
                }

                let currentActive = activeURL()?.resolvingSymlinksInPath().standardizedFileURL
                let safeDiscovered = discovered.filter {
                    $0.fileURL.resolvingSymlinksInPath().standardizedFileURL != currentActive
                }
                for rec in safeDiscovered {
                    fileExists[rec.id] = true
                    if let bytes = discoveredSizes[rec.id] { fileSizes[rec.id] = bytes }
                }
                let merged = RecordingLibrary.merging(safeDiscovered, into: takes)
                takes = merged
                sync(merged)
                persist(merged)
            } catch {
                self.error = "Could not read the recordings folder: \(error.localizedDescription)"
            }
        }
    }

    @discardableResult
    func rename(_ take: TakeRecord, to name: String, inputsLocked: Bool, sync: ([TakeRecord]) -> Void) -> Bool {
        guard !inputsLocked else { error = "Finish the current recording before renaming files."; return false }
        do {
            let renamed = try RecordingLibrary.rename(take, to: name)
            takes = takes.map { $0.id == take.id ? renamed : $0 }
            fileExists[renamed.id] = true
            sync(takes)
            persist(takes)
            error = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func trash(_ take: TakeRecord, inputsLocked: Bool, sync: ([TakeRecord]) -> Void) -> Bool {
        guard !inputsLocked else { error = "Finish the current recording before moving files to Trash."; return false }
        do {
            try RecordingLibrary.moveToTrash(take)
            removeMissing(take, sync: sync)
            error = nil
            return true
        } catch {
            self.error = "Could not move the recording to Trash: \(error.localizedDescription)"
            return false
        }
    }

    func removeMissing(_ take: TakeRecord, sync: ([TakeRecord]) -> Void) {
        takes.removeAll { $0.id == take.id }
        fileExists.removeValue(forKey: take.id)
        fileSizes.removeValue(forKey: take.id)
        sync(takes)
        persist(takes)
    }

    private func probeMetadata(for records: [TakeRecord]) {
        guard !records.isEmpty else { return }
        let items = records.map { ($0.id, $0.fileURL) }
        Task { [weak self] in
            let results = await Task.detached(priority: .utility) { () -> [(UUID, Bool, Int64?)] in
                items.map { id, url in
                    let exists = FileManager.default.fileExists(atPath: url.path)
                    let bytes = exists ? (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) : nil
                    return (id, exists, bytes)
                }
            }.value
            guard let self else { return }
            for (id, exists, bytes) in results {
                self.fileExists[id] = exists
                if let bytes { self.fileSizes[id] = bytes }
            }
        }
    }

    private func persist(_ list: [TakeRecord]) {
        ioQueue.async { [store] in try? store.saveTakes(list) }
    }
}
