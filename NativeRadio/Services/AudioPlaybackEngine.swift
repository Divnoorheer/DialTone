import AVFoundation

/// What the controller needs from an audio backend. The real implementation is `AudioPlaybackEngine`;
/// tests use a fake so they neither need audio hardware nor make sound.
@MainActor
protocol AudioPlayback: AnyObject {
    var loadedURL: URL? { get }
    var hasItem: Bool { get }
    var duration: TimeInterval { get }
    var currentTime: TimeInterval { get }
    func load(_ url: URL?)
    func transition(to url: URL?, playing: Bool, fadeDuration: TimeInterval)
    func play()
    func pause()
    func pauseAndRewind()
    func seek(to seconds: TimeInterval)
    func hasFinished(duration: TimeInterval) -> Bool
    func apply(equalizer state: EqualizerState)
    /// Output gain from 0 (silent) to 1 (full).
    func setVolume(_ gain: Float)
}

extension AudioPlayback {
    func pauseAndRewind() {
        pause()
        seek(to: 0)
    }

    func transition(to url: URL?, playing: Bool, fadeDuration: TimeInterval) {
        load(url)
        if playing { play() } else { pause() }
    }
}

/// Plays local audio files through `AVAudioEngine` so an equalizer can sit in the signal path:
/// player node -> 10-band EQ -> main mixer -> output.
///
/// Decoding is done by `AVAudioFile`, which handles everything macOS can decode (MP3, AAC/M4A, ALAC, FLAC, WAV, AIFF, CAF...).
/// The engine and its audio graph are created on first use, so catalogs without audio never touch the audio hardware.
@MainActor
final class AudioPlaybackEngine {
    private struct Graph {
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        let eq = AVAudioUnitEQ(numberOfBands: EqualizerState.bandFrequencies.count)
    }

    /// Created the first time a file is loaded, so catalogs without audio never touch the audio system.
    private var graph: Graph?
    /// Format the graph's node -> eq -> mixer connections were last made with; lets `reconnect` skip
    /// redundant rebuilds when consecutive tracks share a format.
    private var connectedFormat: AVAudioFormat?
    private var configurationObserver: NSObjectProtocol?
    private var transitionTask: Task<Void, Never>?
    private var fadeTask: Task<Void, Never>?
    private var pendingPlaying: Bool?
    private var lastKnownTime: TimeInterval = 0
    private var fadeGain: Float = 1
    private(set) var volume: Float = 1

    private var file: AVAudioFile?
    private(set) var loadedURL: URL?
    private var segmentStart: TimeInterval = 0
    private(set) var isPlaying = false
    private(set) var equalizer = EqualizerState.flat

    var hasItem: Bool { file != nil && transitionTask == nil }

    /// True while audio is actually being rendered (an item is loaded, playing, and the engine started).
    var isActive: Bool { file != nil && isPlaying }

    var duration: TimeInterval {
        guard let file else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    var currentTime: TimeInterval {
        guard file != nil else { return 0 }
        guard isPlaying, let node = graph?.node, let renderTime = node.lastRenderTime,
              let playerTime = node.playerTime(forNodeTime: renderTime), playerTime.sampleRate > 0 else { return segmentStart }
        let elapsed = max(0, Double(playerTime.sampleTime) / playerTime.sampleRate)
        lastKnownTime = min(segmentStart + elapsed, duration)
        return lastKnownTime
    }

    // MARK: Transport

    func load(_ url: URL?) {
        guard url != loadedURL || (url != nil && file == nil) else { return }
        transitionTask?.cancel()
        transitionTask = nil
        fadeTask?.cancel()
        fadeTask = nil
        pendingPlaying = nil
        halt()
        loadedURL = url
        file = nil
        segmentStart = 0
        lastKnownTime = 0
        guard let url else { return }
        do {
            let opened = try AVAudioFile(forReading: url)
            file = opened
            reconnect(format: opened.processingFormat)
        } catch {
            // Unreadable file: leave `hasItem` false so callers fall back to the synthetic clock.
            file = nil
        }
    }

    func transition(to url: URL?, playing: Bool, fadeDuration: TimeInterval) {
        guard url != loadedURL || (url != nil && file == nil) || transitionTask != nil else {
            if playing { play() } else { pause() }
            return
        }

        transitionTask?.cancel()
        transitionTask = nil
        fadeTask?.cancel()
        fadeTask = nil
        pendingPlaying = playing
        let shouldFadeOut = isPlaying && file != nil && fadeDuration > 0
        loadedURL = url

        guard shouldFadeOut else {
            halt()
            file = nil
            segmentStart = 0
            lastKnownTime = 0
            loadFile(at: url)
            pendingPlaying = nil
            if playing { play(fadeDuration: fadeDuration) }
            return
        }

        transitionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.rampVolume(to: 0, duration: fadeDuration)
            guard !Task.isCancelled else { return }
            self.halt()
            self.file = nil
            self.segmentStart = 0
            self.lastKnownTime = 0
            self.fadeGain = 0
            self.loadFile(at: url)
            let shouldPlay = self.pendingPlaying ?? playing
            self.pendingPlaying = nil
            self.transitionTask = nil
            if shouldPlay { self.play(fadeDuration: fadeDuration) }
            else { self.setMixerVolume() }
        }
    }

    func play() {
        if transitionTask != nil {
            pendingPlaying = true
            return
        }
        if isPlaying, fadeTask != nil {
            fadeTask?.cancel()
            fadeTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.rampVolume(to: 1, duration: 0.2)
                guard !Task.isCancelled else { return }
                self.fadeTask = nil
            }
            return
        }
        play(fadeDuration: 0.25)
    }

    private func play(fadeDuration: TimeInterval) {
        guard file != nil, !isPlaying, let graph else { return }
        transitionTask?.cancel()
        transitionTask = nil
        do {
            if !graph.engine.isRunning { try graph.engine.start() }
        } catch {
            return
        }
        schedule(from: segmentStart)
        graph.node.play()
        isPlaying = true
        if fadeDuration > 0 {
            fadeGain = 0
            setMixerVolume()
            fadeTask?.cancel()
            fadeTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.rampVolume(to: 1, duration: fadeDuration)
                guard !Task.isCancelled else { return }
                self.fadeTask = nil
            }
        } else {
            fadeGain = 1
            setMixerVolume()
        }
    }

    func pause() {
        if transitionTask != nil {
            pendingPlaying = false
            return
        }
        guard isPlaying else { return }
        fadeTask?.cancel()
        fadeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.rampVolume(to: 0, duration: 0.2)
            guard !Task.isCancelled else { return }
            self.segmentStart = self.currentTime
            self.halt()
            self.fadeGain = 1
            self.setMixerVolume()
            self.fadeTask = nil
        }
    }

    func pauseAndRewind() {
        transitionTask?.cancel()
        transitionTask = nil
        fadeTask?.cancel()
        fadeTask = nil
        pendingPlaying = nil
        halt()
        segmentStart = 0
        lastKnownTime = 0
        fadeGain = 1
        setMixerVolume()
    }

    func seek(to seconds: TimeInterval) {
        guard file != nil else { return }
        segmentStart = min(max(seconds, 0), duration)
        if isPlaying, let graph {
            schedule(from: segmentStart)
            graph.node.play()
        }
    }

    /// True once playback has reached the end of the file. Derived from the same render-time clock as
    /// `currentTime` (lock-free, read directly off the node) rather than an `AVAudioPlayerNode` completion
    /// handler: a completion handler needs AVFoundation's internal completion-callback queue, and
    /// `stop()` then has to synchronize with it, which is a cross-QoS blocking wait when `stop()` runs on
    /// the main thread at User-interactive QoS. Callers already poll this alongside `currentTime` on a
    /// fixed tick, so the detection is exactly as timely as before.
    func hasFinished(duration: TimeInterval) -> Bool {
        isPlaying && currentTime >= duration
    }

    // MARK: Volume

    func setVolume(_ gain: Float) {
        volume = min(max(gain, 0), 1)
        setMixerVolume()
    }

    // MARK: Equalizer

    func apply(equalizer state: EqualizerState) {
        equalizer = state
        if let graph { Self.configure(graph.eq, with: state) }
    }

    /// Maps an `EqualizerState` onto the EQ unit: shelves at the ends, parametric bands (one octave wide) between.
    nonisolated static func configure(_ eq: AVAudioUnitEQ, with state: EqualizerState) {
        let last = eq.bands.count - 1
        for (index, band) in eq.bands.enumerated() {
            band.filterType = index == 0 ? .lowShelf : (index == last ? .highShelf : .parametric)
            band.frequency = EqualizerState.bandFrequencies[index]
            band.bandwidth = 1.0
            band.gain = state.gains[index]
            band.bypass = false
        }
        eq.globalGain = state.preamp
        eq.bypass = !state.isEnabled
    }

    // MARK: Internals

    private func schedule(from position: TimeInterval) {
        guard let file, let node = graph?.node else { return }
        let rate = file.processingFormat.sampleRate
        let startFrame = AVAudioFramePosition(min(max(position, 0), duration) * rate)
        let remaining = file.length - startFrame

        node.stop()
        segmentStart = Double(startFrame) / rate
        guard remaining > 0 else { return }
        node.scheduleSegment(file, startingFrame: startFrame, frameCount: AVAudioFrameCount(remaining), at: nil)
    }

    private func halt() {
        graph?.node.stop()
        isPlaying = false
    }

    private func loadFile(at url: URL?) {
        guard let url else { return }
        do {
            let opened = try AVAudioFile(forReading: url)
            file = opened
            reconnect(format: opened.processingFormat)
        } catch {
            file = nil
        }
    }

    private func setMixerVolume() {
        graph?.engine.mainMixerNode.outputVolume = volume * fadeGain
    }

    private func rampVolume(to target: Float, duration: TimeInterval) async {
        guard duration > 0 else {
            fadeGain = target
            setMixerVolume()
            return
        }
        let start = fadeGain
        let steps = max(1, Int(duration / 0.02))
        for step in 1...steps {
            if Task.isCancelled { return }
            let fraction = Float(step) / Float(steps)
            fadeGain = start + (target - start) * fraction
            setMixerVolume()
            try? await Task.sleep(for: .milliseconds(20))
        }
        fadeGain = target
        setMixerVolume()
    }

    /// Rebuilds the node -> eq -> mixer connections for `format`, skipping the rebuild entirely when the
    /// graph is already wired for that exact format (the common case: most track changes don't change
    /// sample rate/channel count). `AVAudioEngine.stop()`/`connect`/`prepare()` hand off to the engine's
    /// internal graph-management thread and block the caller until it acknowledges, which is a cross-QoS
    /// wait when this runs on the main thread at User-interactive QoS; not reconnecting when nothing
    /// would change avoids that wait on every load instead of only when the format actually changes.
    private func reconnect(format: AVAudioFormat) {
        let graph = self.graph ?? makeGraph()
        guard connectedFormat != format else { return }
        graph.engine.stop()
        graph.engine.disconnectNodeOutput(graph.node)
        graph.engine.disconnectNodeOutput(graph.eq)
        graph.engine.connect(graph.node, to: graph.eq, format: format)
        graph.engine.connect(graph.eq, to: graph.engine.mainMixerNode, format: format)
        graph.engine.prepare()
        connectedFormat = format
    }

    private func makeGraph() -> Graph {
        let graph = Graph()
        graph.engine.attach(graph.node)
        graph.engine.attach(graph.eq)
        Self.configure(graph.eq, with: equalizer)
        graph.engine.mainMixerNode.outputVolume = volume * fadeGain
        self.graph = graph

        // The engine stops itself when the output device changes (headphones, AirPlay, sample rate).
        // Resume from where playback was.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: graph.engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.recoverFromConfigurationChange() }
        }
        return graph
    }

    private func recoverFromConfigurationChange() {
        guard file != nil else { return }
        let wasPlaying = isPlaying
        segmentStart = lastKnownTime
        halt()
        if wasPlaying { play() }
    }
}

extension AudioPlaybackEngine: AudioPlayback {}
