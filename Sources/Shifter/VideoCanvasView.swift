import AppKit
import AVFoundation
import AVKit

protocol VideoCanvasViewDelegate: AnyObject {
    func videoCanvasDidDoubleClick(_ view: VideoCanvasView)
    func videoCanvasDidFinishPlayback(_ view: VideoCanvasView)
    func videoCanvas(_ view: VideoCanvasView, didDropURLs urls: [URL])
    func videoCanvasPlaybackStateChanged(_ view: VideoCanvasView, isPlaying: Bool)
}

final class VideoCanvasView: NSView {
    weak var delegate: VideoCanvasViewDelegate?

    private let playerView = AVPlayerView()
    private var player: AVPlayer?
    private var endObserver: Any?
    private var rateObserver: NSKeyValueObservation?
    private var isLooping: Bool = true
    private(set) var isMuted: Bool = false

    var isPlaying: Bool {
        (player?.rate ?? 0) > 0
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    deinit {
        stopAndClear()
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1.0).cgColor

        playerView.translatesAutoresizingMaskIntoConstraints = false
        playerView.controlsStyle = .floating
        playerView.showsFullScreenToggleButton = false
        playerView.videoGravity = .resizeAspect
        addSubview(playerView)

        NSLayoutConstraint.activate([
            playerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            playerView.topAnchor.constraint(equalTo: topAnchor),
            playerView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        registerForDraggedTypes([.fileURL])
    }

    func load(url: URL, loop: Bool) {
        stopAndClear()
        isLooping = loop

        let item = AVPlayerItem(url: url)
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.isMuted = isMuted
        newPlayer.actionAtItemEnd = .none

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            if self.isLooping {
                self.player?.seek(to: .zero)
                self.player?.play()
            } else {
                self.delegate?.videoCanvasDidFinishPlayback(self)
            }
        }

        rateObserver = newPlayer.observe(\.rate, options: [.new]) { [weak self] player, _ in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.delegate?.videoCanvasPlaybackStateChanged(self, isPlaying: player.rate > 0)
            }
        }

        player = newPlayer
        playerView.player = newPlayer
        newPlayer.play()
    }

    func setLooping(_ loop: Bool) {
        isLooping = loop
    }

    func togglePlayPause() {
        guard let player = player else { return }
        if player.rate > 0 {
            player.pause()
        } else {
            if let item = player.currentItem,
               CMTimeCompare(player.currentTime(), item.duration) >= 0 {
                player.seek(to: .zero)
            }
            player.play()
        }
    }

    func toggleMute() {
        isMuted.toggle()
        player?.isMuted = isMuted
    }

    func stopAndClear() {
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
            endObserver = nil
        }
        rateObserver?.invalidate()
        rateObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        playerView.player = nil
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            delegate?.videoCanvasDidDoubleClick(self)
            return
        }
        super.mouseDown(with: event)
    }

    // MARK: - Drag & Drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        return sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else {
            return false
        }
        delegate?.videoCanvas(self, didDropURLs: urls)
        return true
    }
}
