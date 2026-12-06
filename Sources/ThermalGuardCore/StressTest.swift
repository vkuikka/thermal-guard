import CoreGraphics
import Foundation
import Metal
import Vision

/// Runs the parts of the chip at full load, one after another and then all together, so the app sees the highest
/// power of each part. The app stops the test early when the CPU gets hot.
public final class StressTest: @unchecked Sendable {
    public enum Step: String, Sendable {
        /// No load. The search for the Neural Engine's sensors reads them in this step while the Neural Engine is off.
        case idle = "Idle"
        case cpu = "CPU", gpu = "GPU", neuralEngine = "Neural Engine", all = "All together"
    }

    /// The steps of the stress test. Intel Macs have no Neural Engine, so they skip that step.
    public static let steps: [Step] = SMCReader.isAppleSilicon ? [.cpu, .gpu, .neuralEngine, .all] : [.cpu, .gpu, .all]

    public let steps: [Step]
    public let stepSeconds: TimeInterval
    public var seconds: TimeInterval { steps.map(seconds(of:)).reduce(0, +) }

    private let lock = NSLock()
    private var cancelled = false

    public init(steps: [Step] = StressTest.steps, stepSeconds: TimeInterval = 8) {
        self.steps = steps
        self.stepSeconds = stepSeconds
    }

    /// An idle step takes half as long as a step with load.
    public func seconds(of step: Step) -> TimeInterval {
        step == .idle ? stepSeconds / 2 : stepSeconds
    }

    private var isCancelled: Bool { lock.withLock { cancelled } }

    /// Runs the steps on a background thread. Calls `onStep` on the main queue at the start of each step, and with
    /// nil when the test ends.
    public func start(onStep: @escaping @Sendable (Step?) -> Void) {
        lock.withLock { cancelled = false }
        let thread = Thread { [self] in
            for step in steps where !isCancelled {
                DispatchQueue.main.async { onStep(step) }
                let load = Load(step)
                let end = Date().addingTimeInterval(seconds(of: step))
                while Date() < end, !isCancelled { Thread.sleep(forTimeInterval: 0.05) }
                load.stop()
            }
            DispatchQueue.main.async { onStep(nil) }
        }
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    /// Ends the test within about 0.1 s.
    public func stop() {
        lock.withLock { cancelled = true }
    }
}

/// The threads that load the parts of one step. They run until `stop()`.
private final class Load: @unchecked Sendable {
    private let lock = NSLock()
    private var on = true
    private let group = DispatchGroup()

    private var isOn: Bool { lock.withLock { on } }

    init(_ step: StressTest.Step) {
        if step == .cpu || step == .all {
            for _ in 0..<ProcessInfo.processInfo.activeProcessorCount { run { self.cpu() } }
        }
        if step == .gpu || step == .all { run { self.gpu() } }
        if step == .neuralEngine || step == .all {
            for _ in 0..<4 { run { self.neuralEngine() } }
        }
    }

    func stop() {
        lock.withLock { on = false }
        _ = group.wait(timeout: .now() + 3)
    }

    private func run(_ work: @escaping @Sendable () -> Void) {
        group.enter()
        let t = Thread { [group] in
            work()
            group.leave()
        }
        // The scheduler puts high-priority threads on the performance cores too.
        t.qualityOfService = .userInitiated
        t.start()
    }

    /// Results of the CPU threads. Adding them up keeps the compiler from removing the math.
    private var sum = 0.0

    private func cpu() {
        var x = 1.0
        while isOn {
            for _ in 0..<100_000 { x = sin(x * 1.000001 + 0.5) }
        }
        lock.withLock { sum += x }
    }

    /// A math kernel and a copy of 64 MB in each command buffer. The copy keeps the memory busy. Each command buffer
    /// takes a few milliseconds on an M2 Pro, so the screen still updates.
    private func gpu() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.kernel, options: nil),
              let function = library.makeFunction(name: "burn"),
              let pipeline = try? device.makeComputePipelineState(function: function) else { return }
        let count = 1 << 20
        let size = 64 << 20
        guard let work = device.makeBuffer(length: count * 4, options: .storageModePrivate),
              let from = device.makeBuffer(length: size, options: .storageModePrivate),
              let to = device.makeBuffer(length: size, options: .storageModePrivate) else { return }
        // Two command buffers at a time. libdispatch stops the app if a semaphore ends with a lower value than it
        // started with, so this one starts at 0 and ends at 0.
        let inFlight = DispatchSemaphore(value: 0)
        inFlight.signal()
        inFlight.signal()
        while isOn {
            inFlight.wait()
            guard let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else { inFlight.signal(); break }
            enc.setComputePipelineState(pipeline)
            enc.setBuffer(work, offset: 0, index: 0)
            enc.dispatchThreads(MTLSize(width: count, height: 1, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: min(256, pipeline.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
            enc.endEncoding()
            if let blit = cmd.makeBlitCommandEncoder() {
                blit.copy(from: from, sourceOffset: 0, to: to, destinationOffset: 0, size: size)
                blit.endEncoding()
            }
            cmd.addCompletedHandler { _ in inFlight.signal() }
            cmd.commit()
        }
        for _ in 0..<2 { inFlight.wait() }
    }

    private static let kernel = """
    #include <metal_stdlib>
    using namespace metal;
    kernel void burn(device float *out [[buffer(0)]], uint id [[thread_position_in_grid]]) {
        float x = float(id);
        for (int i = 0; i < 1000; i++) { x = sin(fma(x, 1.000001f, 0.5f)); }
        out[id] = x;
    }
    """

    /// Vision's image classifier runs on the Neural Engine on Apple silicon.
    private func neuralEngine() {
        let size = 512
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        guard let image = bytes.withUnsafeMutableBytes({ raw -> CGImage? in
            CGContext(data: raw.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }) else { return }
        let request = VNClassifyImageRequest()
        if let ane = (try? request.supportedComputeStageDevices)?[.main]?.first(where: { "\($0)".contains("NeuralEngine") }) {
            request.setComputeDevice(ane, for: .main)
        }
        while isOn {
            try? VNImageRequestHandler(cgImage: image).perform([request])
        }
    }
}
