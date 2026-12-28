import Accelerate
import Foundation

/// Measures sound the way NVIDIA's speech model was taught to hear it: how strong each of 128 pitches is, a hundred times
/// a second. It keeps its place between pieces of sound, so nothing is lost where one piece ends and the next begins.
final class NemotronSound {
    static let pitches = 128, step = 160, rate = 16_000.0
    private static let window = 400, size = 512, bins = 257

    /// Sound not yet measured. It starts half a window before the next measurement's middle.
    private var waiting = [Float](repeating: 0, count: window / 2)
    private var last: Float = 0
    private let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(size), .FORWARD)!
    private let hann: [Float] = (0..<window).map { 0.5 - 0.5 * cos(2 * .pi * Float($0) / Float(window - 1)) }
    private let bank = NemotronSound.pitchBank()

    deinit { vDSP_DFT_DestroySetup(setup) }

    func add(_ sound: [Float]) {
        waiting.reserveCapacity(waiting.count + sound.count)
        for sample in sound { waiting.append(sample - 0.97 * last); last = sample }
    }

    /// The next `count` measurements, each with every pitch, or nil until enough has been heard.
    func next(_ count: Int) -> [[Float]]? {
        guard waiting.count >= (count - 1) * Self.step + Self.window else { return nil }
        let result = (0..<count).map { measure(at: $0 * Self.step) }
        waiting.removeFirst(count * Self.step)
        return result
    }

    private func measure(at start: Int) -> [Float] {
        var real = [Float](repeating: 0, count: Self.size), power = [Float](repeating: 0, count: Self.bins)
        var realOut = real, imaginaryOut = real
        let none = real
        waiting.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + start, 1, hann, 1, &real, 1, vDSP_Length(Self.window)) }
        vDSP_DFT_Execute(setup, real, none, &realOut, &imaginaryOut)
        for bin in 0..<Self.bins { power[bin] = realOut[bin] * realOut[bin] + imaginaryOut[bin] * imaginaryOut[bin] }
        var result = [Float](repeating: 0, count: Self.pitches)
        vDSP_mmul(bank, 1, power, 1, &result, 1, vDSP_Length(Self.pitches), 1, vDSP_Length(Self.bins))
        return result.map { log($0 + 0x1p-24) }
    }

    /// How much each frequency counts toward each pitch, on the Slaney scale: even steps to 1000 Hz, then even ratios.
    private static func pitchBank() -> [Float] {
        let straight = 200.0 / 3, ratio = log(6.4) / 27
        func pitch(_ hertz: Double) -> Double { hertz < 1000 ? hertz / straight : 15 + log(hertz / 1000) / ratio }
        func hertz(_ pitch: Double) -> Double { pitch < 15 ? pitch * straight : 1000 * exp(ratio * (pitch - 15)) }
        let top = pitch(rate / 2), edges = (0..<(pitches + 2)).map { hertz(top * Double($0) / Double(pitches + 1)) }
        var bank = [Float](repeating: 0, count: pitches * bins)
        for index in 0..<pitches {
            let (low, middle, high) = (edges[index], edges[index + 1], edges[index + 2])
            for bin in 0..<bins {
                let at = Double(bin) * rate / Double(size)
                bank[index * bins + bin] = Float(max(0, min((at - low) / (middle - low), (high - at) / (high - middle))) * 2 / (high - low))
            }
        }
        return bank
    }
}
