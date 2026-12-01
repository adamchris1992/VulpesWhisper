import AVFoundation
import Foundation
import Observation

/// Controls local audio playback and segment seeking in the History detail view.
@MainActor
@Observable
final class AudioPlaybackController: NSObject, AVAudioPlayerDelegate {
    private(set) var isPlaying = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var isLoaded = false
    private(set) var errorMessage: String?

    private var player: AVAudioPlayer?
    private var progressTask: Task<Void, Never>?
    private let sessionManager = AudioSessionManager()

    func load(url: URL) {
        stop()
        errorMessage = nil
        do {
            try sessionManager.configureForPlayback()
            let audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer.delegate = self
            audioPlayer.prepareToPlay()
            player = audioPlayer
            duration = audioPlayer.duration
            currentTime = 0
            isLoaded = true
        } catch {
            errorMessage = "Unable to load audio: \(error.localizedDescription)"
            isLoaded = false
        }
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.isPlaying {
            pause()
        } else {
            play()
        }
    }

    func play() {
        guard let player else { return }
        try? sessionManager.configureForPlayback()
        if player.play() {
            isPlaying = true
            startProgressPolling()
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        stopProgressPolling()
    }

    func seek(to time: TimeInterval, autoPlay: Bool = true) {
        guard let player else { return }
        let clamped = max(0, min(time, player.duration))
        player.currentTime = clamped
        currentTime = clamped
        if autoPlay && !player.isPlaying {
            play()
        }
    }

    func stop() {
        stopProgressPolling()
        player?.stop()
        player = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        isLoaded = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.isPlaying = false
            self?.currentTime = 0
            self?.stopProgressPolling()
        }
    }

    private func startProgressPolling() {
        stopProgressPolling()
        progressTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let player = self.player else { break }
                self.currentTime = player.currentTime
                if !player.isPlaying {
                    self.isPlaying = false
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func stopProgressPolling() {
        progressTask?.cancel()
        progressTask = nil
    }
}
