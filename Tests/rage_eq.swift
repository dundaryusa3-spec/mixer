import Foundation
@main
struct RageEQTests {
    static func main() {
        precondition(Equalizer.design(Array(repeating:0,count:31),sampleRate:48000) == nil)
        for rate in [44100.0,48000.0,96000.0] {
            var gains = [Float](repeating:0,count:31)
            gains[17] = 6
            guard let design = Equalizer.design(gains,sampleRate:rate) else { fatalError("Missing band") }
            precondition(design.sections.count == 1)
            let center = Equalizer.response(design.sections,at:1000,sampleRate:rate)
            let other = Equalizer.response(design.sections,at:2000,sampleRate:rate)
            precondition(abs(center-6)<0.1 && other<center-3)
            precondition(design.preamp.isFinite && design.preamp > 0 && design.preamp <= 1)
            let full = Equalizer.design(Array(repeating:Float(3),count:31),sampleRate:rate)!
            precondition(full.sections.count >= 30)
            precondition(full.preamp.isFinite)
            var filter = Biquad()
            filter.coefficients = design.sections[0]
            for i in 0..<48000 {
                let output = filter.run(Float(sin(Double(i)*2*Double.pi*1000/rate))*0.1)
                precondition(output.isFinite)
            }
        }
        precondition(Equalizer.design(EqualizerPreset.rock.gains,sampleRate:48000) != nil)
        print("Rage MAX 31-band and legacy EQ tests passed.")
    }
}
