import AVFoundation
import MediaPlayer
import Observation
import ReaderCore
import UIKit

/// One app-owned session. Native inference stays on LocalSpeechService's serial queue.
@MainActor @Observable
final class SpeechPlaybackCoordinator: NSObject, AVAudioPlayerDelegate {
    enum State: Equatable { case idle, preparing, playing, paused, completed, failed }
    private(set) var state: State = .idle
    private(set) var documentID: UUID?
    private(set) var title = ""
    private(set) var paragraphIndex = 0
    private(set) var segmentIndex = 0
    private(set) var segmentCount = 0
    private(set) var errorMessage: String?
    private(set) var voice: SpeechVoice = .cn0202
    private(set) var rate = 1.0
    private(set) var highlightedSegmentIndex: Int?
    var onParagraph: ((UUID, Int) -> Void)?
    let service: LocalSpeechService
    var isActive: Bool { state == .playing || state == .preparing }
    var hasSession: Bool { state != .idle }
    var canChangeVoice: Bool { !isActive }
    var highlightedSentence: SpeechSegment? {
        guard let index = highlightedSegmentIndex, segments.indices.contains(index) else { return nil }
        return segments[index]
    }
    var status: String {
        switch state {
        case .idle: return "中文 · 离线朗读"
        case .preparing: return "正在准备语音…"
        case .playing: return "正在朗读"
        case .paused: return "已暂停"
        case .completed: return "朗读完成"
        case .failed: return errorMessage ?? "朗读失败，请重试"
        }
    }

    @ObservationIgnored private let audioSession = SpeechAudioSession()
    @ObservationIgnored private var activationTask: Task<Void, Never>?
    @ObservationIgnored private var document: ReaderDocument?
    @ObservationIgnored private var segments: [SpeechSegment] = []
    @ObservationIgnored private var session = UUID()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var segmentLimit = 90
    @ObservationIgnored private var prefetchQueue = PrefetchRingBuffer(capacity: 2)
    @ObservationIgnored private var currentAudio: [AudioTask] = []
    @ObservationIgnored private var idleRelease: Task<Void, Never>?
    @ObservationIgnored private var resumeAfterInterruption = false
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var completion: CheckedContinuation<Void, Error>?
    @ObservationIgnored private var wantsPlayback = true
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var observations: [NSObjectProtocol] = []
    @ObservationIgnored private var remoteTargets: [(MPRemoteCommand, Any)] = []

    init(service: LocalSpeechService) {
        self.service = service
        super.init()
        installSystemControls()
    }

    static func makeDefault() -> SpeechPlaybackCoordinator {
        let resources = Bundle.main.bundleURL.appendingPathComponent("ESPnet", isDirectory: true)
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Speech-v1", isDirectory: true)
        return SpeechPlaybackCoordinator(service: LocalSpeechService(runtime: ESPnetNativeRuntime(resourceDirectory: resources), cacheDirectory: cache))
    }

    func toggle(document: ReaderDocument, paragraph: Int, voice: SpeechVoice, rate: Double) {
        if documentID == document.id && self.document?.contentRevision == document.contentRevision {
            if isActive { pause(); return }
            if state == .paused { resume(); return }
        }
        start(document: document, paragraph: paragraph, voice: voice, rate: rate)
    }

    func start(document: ReaderDocument, paragraph: Int, voice: SpeechVoice, rate: Double) {
        // The model stays loaded: another session is about to use it.
        cancelPipeline()
        segments = []; segmentCount = 0; errorMessage = nil; highlightedSegmentIndex = nil
        self.document = document; documentID = document.id; title = document.title
        self.voice = voice; self.rate = rate
        guard document.language == "zh-CN" else { fail(SpeechError.unsupportedLanguage); return }
        wantsPlayback = true; state = .preparing
        segment(document, autoplay: true) { segments in
            segments.firstIndex { $0.chunkRanges.contains { $0.paragraphIndex >= paragraph } } ?? 0
        }
    }

    /// Splitting a whole book into sentences takes long enough to drop
    /// frames, so it runs off the main thread before playback starts.
    private func segment(_ document: ReaderDocument, autoplay: Bool, startIndex: @escaping ([SpeechSegment]) -> Int) {
        let token = session
        let limit = SpeechSegmenter.maximumCharacters(forRate: rate)
        task = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                SpeechSegmenter.segments(document: document, maximumCharacters: limit)
            }.value
            guard let self, self.session == token, !Task.isCancelled else { return }
            self.segments = result; self.segmentCount = result.count; self.segmentLimit = limit
            guard !result.isEmpty else { self.fail(SpeechError.invalidText); return }
            // A pause during segmentation must survive into the session.
            self.run(from: startIndex(result), autoplay: autoplay && self.wantsPlayback)
        }
    }

    func preview(_ voice: SpeechVoice, rate: Double) {
        let sample = ReaderDocument(title: "音色试听", text: "你好，欢迎使用离线朗读。让我们一起读一段中文。", language: "zh-CN")
        start(document: sample, paragraph: 0, voice: voice, rate: rate)
        // Previews use this same service and player, but never write library progress.
        documentID = nil
    }

    func pause() {
        guard isActive else { return }
        resumeAfterInterruption = false
        // Audio already being prepared stays queued so resuming is immediate.
        wantsPlayback = false; player?.pause(); state = .paused
        updateNowPlaying()
        endBackgroundTask()
        scheduleIdleRelease()
    }

    /// A long pause should not keep the model in memory. Loading it again
    /// takes a fraction of a second.
    private func scheduleIdleRelease() {
        idleRelease?.cancel()
        idleRelease = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard let self, !Task.isCancelled, !self.isActive else { return }
            self.service.releaseResources()
        }
    }

    func resume() {
        if (state == .completed || state == .failed) && !segments.isEmpty {
            let index = state == .completed ? 0 : segmentIndex
            cancelPipeline()
            if segmentLimit != SpeechSegmenter.maximumCharacters(forRate: rate), let document, segments.indices.contains(index) {
                let old = segments[index]
                wantsPlayback = true; state = .preparing
                segment(document, autoplay: true) { SpeechSegmenter.index(in: $0, resuming: old) }
            } else { run(from: index) }
            return
        }
        guard state == .paused else { return }
        idleRelease?.cancel()
        wantsPlayback = true
        state = .preparing
        let token = session
        activationTask?.cancel()
        activationTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.audioSession.activate()
                guard self.session == token, self.wantsPlayback, !Task.isCancelled else { return }
                self.fillPrefetchQueue(after: self.segmentIndex, session: token, voice: self.voice, rate: self.rate)
                if let player = self.player {
                    guard player.play() else { self.fail(SpeechError.invalidAudio); return }
                    self.highlightedSegmentIndex = self.segmentIndex
                    self.state = .playing
                } else { self.beginBackgroundTask() }
                self.updateNowPlaying()
            } catch {
                guard self.session == token else { return }
                self.fail(error)
            }
        }
    }

    func skip(_ offset: Int) {
        guard !segments.isEmpty else { return }
        let next = min(max(segmentIndex + offset, 0), segments.count - 1)
        cancelPipeline()
        run(from: next)
    }

    func stop() {
        cancelPipeline()
        state = .idle; documentID = nil; document = nil; title = ""
        segments = []; segmentCount = 0; errorMessage = nil; highlightedSegmentIndex = nil
        service.releaseResources()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        audioSession.deactivate()
    }

    /// Repository snapshots are the authority for revision, deletion, voice and rate changes.
    func reconcile(documents: [ReaderDocument], preferences: ReaderPreferences) {
        guard let id = documentID, let old = document else { return }
        guard let current = documents.first(where: { $0.id == id && $0.deletedAt == nil }), current.contentRevision == old.contentRevision else { stop(); return }
        let newRate = current.playbackRate ?? preferences.defaultRate
        if voice != preferences.voice || abs(rate - newRate) > 0.001 {
            if state == .completed || state == .failed {
                document = current; voice = preferences.voice; rate = newRate; return
            }
            let wasActive = isActive
            let index = segmentIndex
            cancelPipeline(); document = current; voice = preferences.voice; rate = newRate
            if segmentLimit != SpeechSegmenter.maximumCharacters(forRate: newRate), segments.indices.contains(index) {
                // Slow rates need shorter requests; continue from the same text.
                let old = segments[index]
                wantsPlayback = wasActive; state = wasActive ? .preparing : .paused
                segment(current, autoplay: wasActive) { SpeechSegmenter.index(in: $0, resuming: old) }
            } else { run(from: index, autoplay: wasActive) }
        }
    }

    func clearAudioCache() async throws {
        stop()
        try await service.clearCache()
        service.releaseResources()
    }

    private func run(from index: Int, autoplay: Bool = true) {
        let token = session
        idleRelease?.cancel()
        wantsPlayback = autoplay; errorMessage = nil; segmentIndex = index
        state = autoplay ? .preparing : .paused
        let currentVoice = voice, currentRate = rate
        task = Task { [weak self] in
            guard let self else { return }
            do {
                if autoplay { try await self.audioSession.activate() }
                try Task.checkCancellation()
                guard self.session == token else { return }
                var spoke = false
                for position in index..<self.segments.count {
                    try Task.checkCancellation()
                    guard self.session == token else { return }
                    self.segmentIndex = position
                    let segment = self.segments[position]
                    let enteredParagraph = position == index || self.paragraphIndex != segment.paragraphIndex
                    self.paragraphIndex = segment.paragraphIndex
                    if enteredParagraph, let id = self.documentID { self.onParagraph?(id, segment.paragraphIndex) }
                    if self.wantsPlayback { self.beginBackgroundTask() }
                    if let pending = self.takePrefetchedAudio(for: position) {
                        self.currentAudio = [pending]
                    } else {
                        // Only the first request of a session makes the listener
                        // wait, so it starts with a short part unless the whole
                        // sentence is already cached.
                        let cached = self.service.hasCachedAudio(text: segment.text, language: "zh-CN", voice: currentVoice, rate: currentRate)
                        let texts = position == index && !cached ? SpeechSegmenter.leadParts(segment.text) : [segment.text]
                        var tasks: [AudioTask] = []
                        for text in texts {
                            tasks.append(self.audioTask(text, after: tasks.last, voice: currentVoice, rate: currentRate))
                        }
                        self.currentAudio = tasks
                    }
                    self.fillPrefetchQueue(after: position, session: token, voice: currentVoice, rate: currentRate)
                    // Between sentences the next audio is normally ready. Show
                    // progress only when the listener actually has to wait.
                    let waiting = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(300))
                        guard let self, !Task.isCancelled, self.session == token,
                              self.wantsPlayback, self.state == .playing else { return }
                        self.state = .preparing
                    }
                    defer { waiting.cancel() }
                    do {
                        for pending in self.currentAudio {
                            let audio = try await pending.value
                            waiting.cancel()
                            try Task.checkCancellation()
                            guard self.session == token else { return }
                            try await self.play(audio.player, session: token, position: position)
                            guard self.session == token else { return }
                            self.player = nil
                            spoke = true
                        }
                    } catch SpeechError.invalidText {
                        // Nothing pronounceable here, such as a line of symbols
                        // or Latin text. Continue with the next sentence.
                        for pending in self.currentAudio { pending.cancel() }
                    }
                    self.currentAudio = []
                }
                guard spoke else { throw SpeechError.invalidText }
                self.state = .completed
                self.highlightedSegmentIndex = nil
                self.player = nil; self.endBackgroundTask(); self.updateNowPlaying()
                self.audioSession.deactivate()
                self.service.releaseResources()
            } catch {
                guard self.session == token else { return }
                if error is CancellationError { self.stop() }
                else { self.fail(error) }
            }
        }
    }

    private func play(_ audio: AVAudioPlayer, session token: UUID, position: Int) async throws {
        audio.delegate = self
        player = audio
        try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            if wantsPlayback {
                if audio.play() {
                    highlightedSegmentIndex = position
                    state = .playing
                }
                else { finishAudio(.failure(SpeechError.invalidAudio)) }
            } else { state = .paused }
            endBackgroundTask(); updateNowPlaying()
        }
    }

    private func cancelPipeline() {
        session = UUID()
        activationTask?.cancel(); activationTask = nil
        task?.cancel(); task = nil
        idleRelease?.cancel(); idleRelease = nil
        resumeAfterInterruption = false
        for pending in currentAudio { pending.cancel() }
        currentAudio = []
        clearPrefetchQueue()
        service.invalidate()
        player?.stop(); player?.delegate = nil; player = nil
        finishAudio(.failure(CancellationError()))
        endBackgroundTask()
    }

    private func finishAudio(_ result: Result<Void, Error>) {
        let pending = completion; completion = nil
        pending?.resume(with: result)
    }

    private func fail(_ error: Error) {
        cancelPipeline(); state = .failed; errorMessage = error.localizedDescription; highlightedSegmentIndex = nil
        updateNowPlaying()
        audioSession.deactivate()
        service.releaseResources()
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard self.player === player else { return }
        finishAudio(flag ? .success(()) : .failure(SpeechError.invalidAudio))
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        guard self.player === player else { return }
        finishAudio(.failure(error ?? SpeechError.invalidAudio))
    }

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Prepare reading audio") { [weak self] in
            Task { @MainActor in self?.stop() }
        }
    }
    private func endBackgroundTask() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
    }

    private func updateNowPlaying() {
        guard hasSession else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: voice.credit,
            MPMediaItemPropertyAlbumTitle: "中文 · 离线朗读",
            MPMediaItemPropertyPlaybackDuration: player?.duration ?? 0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player?.currentTime ?? 0,
            MPNowPlayingInfoPropertyPlaybackRate: state == .playing ? 1.0 : 0.0
        ]
    }

    private func installSystemControls() {
        let center = MPRemoteCommandCenter.shared()
        func bind(_ command: MPRemoteCommand, action: @escaping @MainActor () -> Void) {
            let target = command.addTarget { _ in Task { @MainActor in action() }; return .success }
            remoteTargets.append((command, target)); command.isEnabled = true
        }
        bind(center.playCommand) { [weak self] in self?.resume() }
        bind(center.pauseCommand) { [weak self] in self?.pause() }
        bind(center.togglePlayPauseCommand) { [weak self] in
            guard let self else { return }; self.isActive ? self.pause() : self.resume()
        }
        bind(center.nextTrackCommand) { [weak self] in self?.skip(1) }
        bind(center.previousTrackCommand) { [weak self] in self?.skip(-1) }
        bind(center.stopCommand) { [weak self] in self?.stop() }
        let notifications = NotificationCenter.default
        observations.append(notifications.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
            let type = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            let options = AVAudioSession.InterruptionOptions(rawValue: notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            Task { @MainActor in
                guard let self else { return }
                if type == .ended {
                    // Continue after a call or alarm only if it was the
                    // interruption, not the listener, that paused reading.
                    let shouldResume = self.resumeAfterInterruption && options.contains(.shouldResume) && self.state == .paused
                    self.resumeAfterInterruption = false
                    if shouldResume { self.resume() }
                } else {
                    let wasActive = self.isActive
                    self.pause()
                    self.resumeAfterInterruption = wasActive
                }
            }
        })
        observations.append(notifications.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            guard let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in self?.pause() }
        })
        observations.append(notifications.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        })
        observations.append(notifications.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // Cancelling audio that is about to play only adds a stall; an
                // inference in progress cannot be interrupted anyway.
                if !self.isActive { self.clearPrefetchQueue() }
                self.service.releaseResources()
            }
        })
    }

    /// Synthesized audio with its player already created, so the next
    /// sentence starts as soon as the current one ends.
    private typealias AudioTask = Task<SpeechAudioSession.PreparedAudio, Error>

    private struct PrefetchedAudio {
        let position: Int
        let task: AudioTask
    }

    /// Requests run one at a time in the order they are created. Waiting for
    /// the predecessor keeps at most one request admitted to the service.
    private func audioTask(_ text: String, after predecessor: AudioTask?, voice: SpeechVoice, rate: Double) -> AudioTask {
        Task { [service, audioSession] in
            if let predecessor { _ = try? await predecessor.value }
            try Task.checkCancellation()
            let url = try await service.synthesize(text: text, language: "zh-CN", voice: voice, rate: rate)
            return try await audioSession.preparePlayer(url)
        }
    }

    private struct PrefetchRingBuffer {
        private var storage: [PrefetchedAudio?]
        private var head = 0
        private(set) var count = 0
        var capacity: Int { storage.count }
        var isEmpty: Bool { count == 0 }
        var first: PrefetchedAudio? { isEmpty ? nil : storage[head] }
        var last: PrefetchedAudio? { isEmpty ? nil : storage[(head + count - 1) % capacity] }
        var elements: [PrefetchedAudio] {
            (0..<count).compactMap { storage[(head + $0) % capacity] }
        }

        init(capacity: Int) {
            storage = Array(repeating: nil, count: max(1, capacity))
        }

        mutating func append(_ audio: PrefetchedAudio) {
            guard count < capacity else { return }
            storage[(head + count) % capacity] = audio
            count += 1
        }

        mutating func popFirst() -> PrefetchedAudio? {
            guard count > 0 else { return nil }
            let audio = storage[head]
            storage[head] = nil
            head = (head + 1) % capacity
            count -= 1
            return audio
        }

        mutating func removeAll() -> [PrefetchedAudio] {
            let pending = elements
            storage = Array(repeating: nil, count: capacity)
            head = 0
            count = 0
            return pending
        }
    }

    private func fillPrefetchQueue(after position: Int, session token: UUID, voice: SpeechVoice, rate: Double) {
        guard wantsPlayback, self.session == token else { return }
        var positions = Set(prefetchQueue.elements.map(\.position))
        var predecessor = prefetchQueue.last?.task ?? currentAudio.last
        var next = position + 1
        while prefetchQueue.count < prefetchQueue.capacity && next < segments.count {
            if !positions.contains(next) {
                let task = audioTask(segments[next].text, after: predecessor, voice: voice, rate: rate)
                prefetchQueue.append(PrefetchedAudio(position: next, task: task))
                positions.insert(next)
                predecessor = task
            }
            next += 1
        }
    }

    private func takePrefetchedAudio(for position: Int) -> AudioTask? {
        guard prefetchQueue.first?.position == position else { return nil }
        return prefetchQueue.popFirst()?.task
    }

    private func clearPrefetchQueue() {
        for item in prefetchQueue.removeAll() { item.task.cancel() }
    }

    deinit {
        for observer in observations { NotificationCenter.default.removeObserver(observer) }
        for (command, target) in remoteTargets { command.removeTarget(target) }
    }
}

/// Audio session IPC can block; keep category/activation changes off the UI thread.
final class SpeechAudioSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.aireader.audio-session", qos: .userInitiated)
    func activate() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    let session = AVAudioSession.sharedInstance()
                    if session.category != .playback || session.mode != .spokenAudio {
                        try session.setCategory(.playback, mode: .spokenAudio)
                    }
                    try session.setActive(true)
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    struct PreparedAudio: @unchecked Sendable { let player: AVAudioPlayer }
    func preparePlayer(_ url: URL) async throws -> PreparedAudio {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let audio = try AVAudioPlayer(contentsOf: url)
                    guard audio.prepareToPlay() else { throw SpeechError.invalidAudio }
                    continuation.resume(returning: PreparedAudio(player: audio))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    func deactivate() {
        queue.async { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
}
