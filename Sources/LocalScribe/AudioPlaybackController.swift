import AVFoundation
import Foundation

@MainActor
final class AudioPlaybackController: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    @Published var currentTime: Double = 0
    @Published var playbackRate: Float = 1.0

    private var player: AVPlayer?
    private var currentURL: URL?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var isSeeking = false
    private var seekGeneration = 0
    private var loadGeneration = 0

    var hasAudio: Bool {
        currentURL != nil
    }

    func load(path: String?) {
        guard let path, !path.isEmpty else {
            reset()
            return
        }

        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            reset()
            return
        }

        if currentURL == url {
            return
        }

        reset()
        loadGeneration += 1
        let currentLoadGeneration = loadGeneration
        currentURL = url

        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        self.player = player
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isPlaying = false
                self?.currentTime = self?.duration ?? 0
            }
        }

        Task {
            do {
                let loadedDuration = try await item.asset.load(.duration)
                let seconds = loadedDuration.seconds
                guard currentLoadGeneration == loadGeneration else { return }
                if seconds.isFinite && seconds > 0 {
                    duration = seconds
                }
            } catch {
                guard currentLoadGeneration == loadGeneration else { return }
                duration = 0
            }
        }

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self, !self.isSeeking else { return }
                let seconds = time.seconds
                guard seconds.isFinite else { return }
                if self.duration > 0 {
                    self.currentTime = min(max(0, seconds), self.duration)
                } else {
                    self.currentTime = max(0, seconds)
                }
            }
        }
    }

    func togglePlayPause() {
        guard let player else { return }

        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if duration > 0 && currentTime >= duration {
                seek(to: 0)
            }
            player.rate = playbackRate
            isPlaying = true
        }
    }

    func rewind15() {
        seek(to: max(0, currentTime - 15))
    }

    func seek(to seconds: Double) {
        guard let player else { return }

        let upperBound = duration > 0 ? duration : seconds
        let clamped = min(max(seconds, 0), max(upperBound, 0))
        seekGeneration += 1
        let currentSeekGeneration = seekGeneration
        isSeeking = true
        currentTime = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard currentSeekGeneration == self.seekGeneration else { return }
                self.isSeeking = false
                if self.isPlaying {
                    self.player?.rate = self.playbackRate
                }
            }
        }
    }

    func setRate(_ rate: Float) {
        playbackRate = rate
        if isPlaying {
            player?.rate = rate
        }
    }

    private func reset() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        player?.pause()
        player = nil
        currentURL = nil
        timeObserver = nil
        endObserver = nil
        isPlaying = false
        duration = 0
        currentTime = 0
        isSeeking = false
        seekGeneration += 1
    }

    deinit {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
    }
}
