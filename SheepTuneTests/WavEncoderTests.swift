import Foundation
import Testing

@testable import SheepTune

struct WavEncoderTests {
    @Test func writesA44ByteRIFFHeader() {
        let data = WavEncoder.encode(samples: [0, 0, 0, 0], sampleRate: 16_000)

        #expect(data.count == 44 + 8)
        #expect(String(decoding: data[0 ..< 4]) == "RIFF")
        #expect(String(decoding: data[8 ..< 12]) == "WAVE")
        #expect(String(decoding: data[12 ..< 16]) == "fmt ")
        #expect(String(decoding: data[36 ..< 40]) == "data")
    }

    @Test func headerDescribes16BitMonoAtTheGivenRate() {
        let data = WavEncoder.encode(samples: Array(repeating: 0, count: 100), sampleRate: 16_000)

        #expect(data.uint32(at: 4) == UInt32(36 + 200)) // RIFF chunk size
        #expect(data.uint16(at: 20) == 1) // PCM
        #expect(data.uint16(at: 22) == 1) // mono
        #expect(data.uint32(at: 24) == 16_000)
        #expect(data.uint32(at: 28) == 32_000) // byte rate
        #expect(data.uint16(at: 32) == 2) // block align
        #expect(data.uint16(at: 34) == 16) // bits per sample
        #expect(data.uint32(at: 40) == 200) // data chunk size
    }

    @Test func mapsFullScaleSamplesToTheEdgesOfInt16() {
        let data = WavEncoder.encode(samples: [1.0, -1.0, 0.0])

        #expect(data.int16(at: 44) == 32_767)
        #expect(data.int16(at: 46) == -32_768)
        #expect(data.int16(at: 48) == 0)
    }

    @Test func clampsSamplesOutsideMinusOneToOne() {
        let data = WavEncoder.encode(samples: [4.2, -9.9])

        #expect(data.int16(at: 44) == 32_767)
        #expect(data.int16(at: 46) == -32_768)
    }
}

extension String {
    fileprivate init?(decoding slice: Data) {
        self.init(data: Data(slice), encoding: .utf8)
    }
}

extension Data {
    fileprivate func integer<T: FixedWidthInteger>(at offset: Int, as type: T.Type) -> T {
        let bytes = Array(self[offset ..< offset + MemoryLayout<T>.size])
        return bytes.reversed().reduce(T(0)) { ($0 << 8) | T(truncatingIfNeeded: $1) }
    }

    fileprivate func uint32(at offset: Int) -> UInt32 { integer(at: offset, as: UInt32.self) }
    fileprivate func uint16(at offset: Int) -> UInt16 { integer(at: offset, as: UInt16.self) }
    fileprivate func int16(at offset: Int) -> Int16 { Int16(bitPattern: uint16(at: offset)) }
}
