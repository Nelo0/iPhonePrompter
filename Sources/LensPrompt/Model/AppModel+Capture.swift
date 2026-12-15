import AppKit
import AVFoundation
import CoreMedia
import Foundation
import LensPromptCore
import QuartzCore

enum CameraHealth: Equatable {
    case disabled, denied, noneSelected, missing(String), starting, live, stalled, suspended, inUse

    var label: String {
        switch self {
        case .disabled: return "Capture disabled for this launch (--no-capture)"
        case .denied: return "Camera access is denied"
        case .noneSelected: return "No camera selected"
        case .missing(let n): return "\(n) is not available"
        case .starting: return "Starting camera…"
        case .live: return "Live"
        case .stalled: return "No video frames — the camera stopped sending video"
        case .suspended: return "Camera suspended (iPhone moved, locked, or in a call)"
        case .inUse: return "Camera is in use by another app"
        }
    }
    var isLive: Bool { self == .live }
}

extension AppModel {
    // MARK: Permissions

    func refreshPermissions() {
        cameraAuth = AVCaptureDevice.authorizationStatus(for: .video)
        micAuth = AVCaptureDevice.authorizationStatus(for: .audio)
    }

    func requestPermissionsIfNeeded() {
        Task {
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .video) }
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .audio) }
            refreshPermissions()
            updatePermissionBanner()
            refreshDevices()
        }
    }

    private func updatePermissionBanner() {
        var actions: [BannerAction] = [], parts: [String] = []
        if cameraAuth == .denied || cameraAuth == .restricted { parts.append("Camera access is off."); actions.append(.openCameraSettings) }
        if micAuth == .denied || micAuth == .restricted { parts.append("Microphone access is off."); actions.append(.openMicrophoneSettings) }
        if !parts.isEmpty {
            banner = Banner(message: parts.joined(separator: " ") + " Turn it on in System Settings › Privacy & Security, then relaunch iPhonePrompt.",
                            isError: true, actions: actions)
        }
    }

    // MARK: Devices & Capture Health

    var inputsLocked: Bool { takes.state.locksInputs }
    var selectedCameraMissing: Bool { settings.cameraID.map { id in !cameras.contains { $0.id == id } } ?? false }
    var selectedMicrophoneMissing: Bool { settings.microphoneID.map { id in !microphones.contains { $0.id == id } } ?? false }
    var isReadyToRecord: Bool { captureReadinessProblem() == nil }

    func captureReadinessProblem() -> String? {
        if captureDisabled { return "Capture is disabled for this launch (--no-capture)." }
        if cameraAuth != .authorized { return "iPhonePrompt does not have camera access. Allow it in System Settings › Privacy & Security › Camera." }
        if micAuth != .authorized { return "iPhonePrompt does not have microphone access. Allow it in System Settings › Privacy & Security › Microphone." }
        if settings.cameraID == nil { return "Select a camera before recording." }
        if selectedCameraMissing { return "The selected camera (\(settings.cameraName ?? "unknown")) is not available. Reconnect the iPhone or choose another camera." }
        if cameraHealth != .live { return "The camera is not live: \(cameraHealth.label)." }
        if settings.microphoneID == nil { return "Select a microphone before recording." }
        if selectedMicrophoneMissing { return "The selected microphone (\(settings.microphoneName ?? "unknown")) is not connected. Reconnect it or choose another microphone." }
        if audioMeter.micHealth == .noInput { return "Waiting for microphone audio." }
        return nil
    }

    func refreshDevices() {
        guard !captureDisabled else { cameras = []; microphones = []; return }
        cameras = CaptureService.cameras()
        microphones = CaptureService.microphones()
        var next = settings
        if next.cameraID == nil, let first = cameras.first(where: \.isContinuityCamera) ?? cameras.first {
            next.cameraID = first.id; next.cameraName = first.name
        }
        if next.microphoneID == nil, let def = CaptureService.systemDefaultMicrophoneID(),
           let mic = microphones.first(where: { $0.id == def }) {
            next.microphoneID = mic.id; next.microphoneName = mic.name
        }
        if next != settings { settings = next }
        applyDeviceSelection()
    }

    func applyDeviceSelection() {
        guard !captureDisabled, !inputsLocked else { return }
        let camID = (cameraAuth == .authorized) ? settings.cameraID.flatMap { id in cameras.contains { $0.id == id } ? id : nil } : nil
        let micID = (micAuth == .authorized) ? settings.microphoneID.flatMap { id in microphones.contains { $0.id == id } ? id : nil } : nil
        if lastConfiguredCamera != .some(camID) || lastConfiguredMic != .some(micID) {
            lastConfiguredCamera = .some(camID); lastConfiguredMic = .some(micID)
            if camID != nil { cameraHealth = .starting }
            capture.configure(cameraID: camID, microphoneID: micID)
            if speech.running { restartSpeechForNewMicrophone() }
        }
        updateCameraHealth()
    }

    func selectCamera(_ id: String?) {
        guard !inputsLocked else { return }
        var next = settings
        next.cameraID = id; next.cameraName = cameras.first { $0.id == id }?.name
        settings = next
        applyDeviceSelection()
    }

    func selectMicrophone(_ id: String?) {
        guard !inputsLocked else { return }
        var next = settings
        next.microphoneID = id; next.microphoneName = microphones.first { $0.id == id }?.name
        settings = next
        audioMeter.reset()
        applyDeviceSelection()
    }

    func reconnect() {
        guard !inputsLocked, !captureDisabled else { return }
        refreshPermissions()
        cameras = CaptureService.cameras(); microphones = CaptureService.microphones()
        let camID = settings.cameraID.flatMap { id in cameras.contains { $0.id == id } ? id : nil }
        let micID = settings.microphoneID.flatMap { id in microphones.contains { $0.id == id } ? id : nil }
        lastConfiguredCamera = .some(camID); lastConfiguredMic = .some(micID)
        cameraHealth = camID == nil ? .noneSelected : .starting
        stalledSince = nil
        capture.restart(cameraID: cameraAuth == .authorized ? camID : nil, microphoneID: micAuth == .authorized ? micID : nil)
        banner = nil
    }

    func handle(_ e: CaptureEvent) {
        switch e {
        case .devicesChanged:
            cameras = CaptureService.cameras(); microphones = CaptureService.microphones()
            if !inputsLocked { applyDeviceSelection() } else { updateCameraHealth() }
        case .cameraDisconnected(let name):
            if takes.state.isBusy { takes.engineFailed("\(name) disconnected.") }
            lastConfiguredCamera = .none; cameraHealth = .missing(name)
            banner = Banner(message: "\(name) disconnected. Reconnect the iPhone (keep it nearby, on the same Apple Account, Wi-Fi and Bluetooth on) and choose Reconnect.", isError: true, actions: [.reconnect])
        case .microphoneDisconnected(let name):
            if takes.state.isBusy { takes.engineFailed("Microphone \(name) disconnected.") }
            lastConfiguredMic = .none
            banner = Banner(message: "Microphone \(name) disconnected. iPhonePrompt will not switch to another microphone automatically. Reconnect it or choose a replacement.", isError: true)
        case .runtimeError(let msg):
            if takes.state.isBusy { takes.engineFailed("Capture error: \(msg)") }
            banner = Banner(message: "Capture error: \(msg)", isError: true, actions: [.reconnect])
        case .interrupted(let msg):
            banner = Banner(message: msg, isError: true, actions: [.reconnect])
        case .interruptionEnded:
            banner = nil
        case .configured(let format, let note):
            videoFormatText = capture.currentCamera == nil ? "—" : format
            formatNote = note
            syncVideoDimensions(capture.videoDimensions)
            updateCameraHealth()
        case .configurationFailed(let msg):
            banner = Banner(message: msg, isError: true, actions: [.reconnect])
        case .audioDecodingFailed:
            banner = Banner(message: "Audio is arriving, but its format could not be decoded. Reconnect the microphone to retry. This is not a muted-microphone warning.", isError: true, actions: [.reconnect])
        case .cameraStateChanged:
            updateCameraHealth()
        }
    }

    func updateCameraHealth() {
        let next: CameraHealth
        if captureDisabled { next = .disabled }
        else if cameraAuth == .denied || cameraAuth == .restricted { next = .denied }
        else if settings.cameraID == nil { next = .noneSelected }
        else if selectedCameraMissing { next = .missing(settings.cameraName ?? "The selected camera") }
        else if let cam = capture.currentCamera, cam.isSuspended { next = .suspended }
        else if let cam = capture.currentCamera, cam.isInUseByAnotherApplication && cameraHealth != .live { next = .inUse }
        else {
            let snap = capture.stats.snapshot
            if snap.lastVideo == 0 { next = .starting }
            else if CACurrentMediaTime() - snap.lastVideo > 1.5 { next = .stalled }
            else { next = .live }
        }
        if cameraHealth != next { cameraHealth = next }
    }

    func healthTick() {
        let now = CACurrentMediaTime()
        let snap = capture.stats.snapshot
        audioMeter.update(
            lastAudio: snap.lastAudio, rms: snap.rms, peak: snap.peak, format: snap.audioFormat,
            micMissing: settings.microphoneID == nil || selectedMicrophoneMissing, now: now
        )
        if let dims = snap.dims { syncVideoDimensions(dims) }
        updateCameraHealth()
        if takes.state.isRecording && cameraHealth != .live {
            if stalledSince == nil { stalledSince = now }
            if let s = stalledSince, now - s > 3 {
                stalledSince = nil
                takes.engineFailed("The camera stopped sending video for 3 seconds (\(cameraHealth.label)).")
            }
        } else { stalledSince = nil }
    }
}
