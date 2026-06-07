import Accelerate
@preconcurrency import AVFoundation
import Foundation
import QuartzCore

struct OnsetEvent: Equatable {
    var time: TimeInterval
    var strength: Double
}

struct OnsetDetector {
    private var smoothedRMS: Float = 0
    private var previousRMS: Float = 0
    private var previousCentroid: Float = 0
    private var lastOnsetTime: TimeInterval = 0

    var minimumInterval: TimeInterval = 0.09
    var rmsFloor: Float = 0.003

    mutating func process(samples: UnsafePointer<Float>, count: Int, sampleRate: Double, time: TimeInterval) -> OnsetEvent? {
        guard count > 8 else { return nil }

        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(count))

        let centroid = spectralCentroid(samples: samples, count: count, sampleRate: sampleRate)
        let rmsRise = max(0, rms - previousRMS)
        let centroidRise = max(0, centroid - previousCentroid) / Float(max(sampleRate / 2, 1))

        smoothedRMS = smoothedRMS == 0 ? rms : (0.94 * smoothedRMS + 0.06 * rms)
        previousRMS = rms
        previousCentroid = centroid

        let dynamicFloor = max(rmsFloor, smoothedRMS * 1.25)
        let strength = Double((rmsRise * 16) + (centroidRise * 2.5))
        let isLoudEnough = rms > dynamicFloor
        let isTransient = strength > 0.012 || rmsRise > max(0.0025, smoothedRMS * 0.18)
        let isSeparated = time - lastOnsetTime > minimumInterval

        guard isLoudEnough, isTransient, isSeparated else { return nil }
        lastOnsetTime = time
        return OnsetEvent(time: time, strength: min(max(strength, 0), 1))
    }

    private func spectralCentroid(samples: UnsafePointer<Float>, count: Int, sampleRate: Double) -> Float {
        let sampleStride = max(1, count / 96)
        var weighted: Float = 0
        var magnitudeSum: Float = 0

        for index in stride(from: 0, to: count, by: sampleStride) {
            let magnitude = abs(samples[index])
            let frequency = Float(Double(index) / Double(count) * sampleRate / 2)
            weighted += magnitude * frequency
            magnitudeSum += magnitude
        }

        guard magnitudeSum > 0.0001 else { return 0 }
        return weighted / magnitudeSum
    }
}

struct TempoTracker {
    private var onsetTimes: [TimeInterval] = []
    private(set) var estimate = TempoEstimate(bpm: 0, confidence: 0)

    mutating func record(_ event: OnsetEvent) -> TempoEstimate {
        onsetTimes.append(event.time)
        if onsetTimes.count > 16 {
            onsetTimes.removeFirst(onsetTimes.count - 16)
        }

        let intervals = zip(onsetTimes.dropFirst(), onsetTimes)
            .map { $0.0 - $0.1 }
            .filter { $0 >= 0.18 && $0 <= 2.0 }

        guard intervals.count >= 1 else {
            estimate = TempoEstimate(bpm: estimate.bpm, confidence: 0.18)
            return estimate
        }

        let sorted = intervals.sorted()
        let median = sorted[sorted.count / 2]
        let bpm = min(max(60 / median, 40), 220)
        let meanError = intervals.reduce(0) { $0 + abs($1 - median) } / Double(intervals.count)
        let stability = max(0, 1 - (meanError / max(median, 0.01)) * 2.5)
        let historyWeight = min(1, Double(intervals.count) / 5)

        estimate = TempoEstimate(
            bpm: bpm,
            confidence: min(1, max(0.18, stability * historyWeight))
        )
        return estimate
    }

    mutating func reset() {
        onsetTimes = []
        estimate = TempoEstimate(bpm: 0, confidence: 0)
    }
}

struct ScoreFollower {
    private(set) var state = TrackingState()
    private var lastClock: TimeInterval?
    private var beatAccumulator: Double = 0
    private var document: ScoreDocument?

    mutating func configure(document: ScoreDocument, startPageIndex: Int) {
        self.document = document.normalizedForStorage()
        let firstMeasure = document.firstMeasureIndex(onPage: startPageIndex) ?? 0
        state = TrackingState(
            isRunning: false,
            currentMeasureIndex: firstMeasure,
            beatInMeasure: 0,
            measureProgress: 0,
            bpm: 0,
            confidence: 0,
            lastOnsetAt: nil,
            status: "已定位到第 \(firstMeasure + 1) 小节"
        )
        lastClock = nil
        beatAccumulator = 0
    }

    mutating func start(clock: TimeInterval) {
        state.isRunning = true
        state.status = state.bpm > 0 ? "跟踪中" : "等待速度估算"
        lastClock = clock
    }

    mutating func stop() {
        state.isRunning = false
        state.confidence = min(state.confidence, 0.2)
        state.status = "已暂停"
        lastClock = nil
    }

    mutating func reset(toPage pageIndex: Int) {
        guard let document else { return }
        configure(document: document, startPageIndex: pageIndex)
    }

    mutating func update(clock: TimeInterval, tempo: TempoEstimate?, onset: OnsetEvent?) -> TrackingState {
        guard state.isRunning, let document else { return state }

        if let onset {
            state.lastOnsetAt = onset.time
        }

        if let tempo, tempo.bpm > 0 {
            state.bpm = tempo.bpm
            state.confidence = tempo.confidence
        } else {
            state.confidence = max(0, state.confidence * 0.985)
        }

        guard state.bpm > 0 else {
            state.measureProgress = 0
            state.status = onset == nil ? "等待速度估算" : "正在估计速度"
            lastClock = clock
            return state
        }

        let previousClock = lastClock ?? clock
        let elapsed = min(max(clock - previousClock, 0), 0.25)
        lastClock = clock

        if let lastOnsetAt = state.lastOnsetAt, clock - lastOnsetAt > 3 {
            state.confidence = min(state.confidence, 0.25)
            state.status = "检测到停顿"
            return state
        }

        let beatsPerSecond = state.bpm / 60
        beatAccumulator += elapsed * beatsPerSecond

        while beatAccumulator >= 1 {
            beatAccumulator -= 1
            advanceOneBeat(document: document)
        }

        updateMeasureProgress(document: document)
        state.status = "跟踪中"
        return state
    }

    private mutating func advanceOneBeat(document: ScoreDocument) {
        let signature = document.timeSignature(forMeasure: state.currentMeasureIndex)
        let beatsPerMeasure = max(signature.beatsPerMeasure, 1)
        state.beatInMeasure += 1

        if Int(state.beatInMeasure) >= beatsPerMeasure {
            state.beatInMeasure = 0
            state.currentMeasureIndex = min(
                state.currentMeasureIndex + 1,
                max(document.totalMeasureCount - 1, 0)
            )
        }
        updateMeasureProgress(document: document)
    }

    private mutating func updateMeasureProgress(document: ScoreDocument) {
        let signature = document.timeSignature(forMeasure: state.currentMeasureIndex)
        let beatsPerMeasure = max(Double(signature.beatsPerMeasure), 1)
        let progress = (state.beatInMeasure + beatAccumulator) / beatsPerMeasure
        state.measureProgress = min(max(progress, 0), 0.999)
    }
}

final class AudioEngineService: ObservableObject, @unchecked Sendable {
    @Published private(set) var trackingState = TrackingState()
    @Published private(set) var lastError: String?

    private let engine = AVAudioEngine()
    private var detector = OnsetDetector()
    private var tempoTracker = TempoTracker()
    private var follower = ScoreFollower()
    private let processingQueue = DispatchQueue(label: "PianoAutoPage.AudioProcessing")

    func configure(document: ScoreDocument, startPageIndex: Int) {
        follower.configure(document: document, startPageIndex: startPageIndex)
        tempoTracker.reset()
        trackingState = follower.state
    }

    func switchDocument(document: ScoreDocument, startPageIndex: Int, continueRunning: Bool) {
        processingQueue.async { [weak self] in
            guard let self else { return }
            self.follower.configure(document: document, startPageIndex: startPageIndex)
            self.tempoTracker.reset()
            self.detector = OnsetDetector()

            if continueRunning, self.engine.isRunning {
                self.follower.start(clock: CACurrentMediaTime())
            }

            let state = self.follower.state
            DispatchQueue.main.async {
                self.trackingState = state
            }
        }
    }

    func start() {
        requestMicrophonePermissionIfNeeded { [weak self] allowed in
            guard allowed else {
                DispatchQueue.main.async {
                    self?.lastError = "请在系统设置中允许 PianoAutoPage 使用麦克风。"
                }
                return
            }

            self?.processingQueue.async { [weak self] in
                self?.startEngine()
            }
        }
    }

    private func requestMicrophonePermissionIfNeeded(_ completion: @escaping @Sendable (Bool) -> Void) {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            completion(true)
        case .denied:
            completion(false)
        case .undetermined:
            session.requestRecordPermission { allowed in
                completion(allowed)
            }
        @unknown default:
            completion(false)
        }
    }

    func stop() {
        processingQueue.async { [weak self] in
            guard let self else { return }
            self.engine.inputNode.removeTap(onBus: 0)
            self.engine.stop()
            self.follower.stop()
            let state = self.follower.state
            DispatchQueue.main.async {
                self.trackingState = state
            }
        }
    }

    func reset(toPage pageIndex: Int) {
        processingQueue.async { [weak self] in
            guard let self else { return }
            self.follower.reset(toPage: pageIndex)
            self.tempoTracker.reset()
            let state = self.follower.state
            DispatchQueue.main.async {
                self.trackingState = state
            }
        }
    }

    private func startEngine() {
        do {
            if engine.isRunning {
                follower.start(clock: CACurrentMediaTime())
                let state = follower.state
                DispatchQueue.main.async {
                    self.lastError = nil
                    self.trackingState = state
                }
                return
            }

            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .mixWithOthers])
            try session.setActive(true)

            let input = engine.inputNode
            input.removeTap(onBus: 0)
            let format = input.outputFormat(forBus: 0)
            detector = OnsetDetector()
            tempoTracker.reset()
            follower.start(clock: CACurrentMediaTime())

            let sampleRate = format.sampleRate
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                guard let service = self,
                      let channel = buffer.floatChannelData?[0]
                else {
                    return
                }

                let count = Int(buffer.frameLength)
                let samples = Array(UnsafeBufferPointer(start: channel, count: count))
                service.processingQueue.async { [weak service, samples, sampleRate] in
                    service?.process(samples: samples, sampleRate: sampleRate)
                }
            }

            engine.prepare()
            try engine.start()

            let state = follower.state
            DispatchQueue.main.async {
                self.lastError = nil
                self.trackingState = state
            }
        } catch {
            follower.stop()
            let message = error.localizedDescription
            DispatchQueue.main.async {
                self.lastError = message
                self.trackingState = self.follower.state
            }
        }
    }

    private func process(samples: [Float], sampleRate: Double) {
        guard !samples.isEmpty else { return }
        let clock = CACurrentMediaTime()
        let onset = samples.withUnsafeBufferPointer { buffer -> OnsetEvent? in
            guard let baseAddress = buffer.baseAddress else { return nil }
            return detector.process(samples: baseAddress, count: buffer.count, sampleRate: sampleRate, time: clock)
        }
        let tempo = onset.map { tempoTracker.record($0) }
        let state = follower.update(clock: clock, tempo: tempo, onset: onset)

        DispatchQueue.main.async {
            self.trackingState = state
        }
    }
}
