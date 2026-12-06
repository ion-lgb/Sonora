import Foundation
import Testing
@testable import SonoraCore

@Suite("SonoraCore Tests")
struct SonoraCoreTests {
    @Test("AudioQuality LX key parsing and ranking")
    func qualityMappingAndRanking() {
        #expect(AudioQuality(lxKey: "128k") == .standard128)
        #expect(AudioQuality(lxKey: "256k") == .medium256)
        #expect(AudioQuality(lxKey: "320K") == .high320)
        #expect(AudioQuality(lxKey: "flac") == .losslessFlac)
        #expect(AudioQuality(lxKey: "flac24bit") == .hiRes24Bit)
        #expect(AudioQuality(lxKey: "hires") == .hiRes)
        #expect(AudioQuality(lxKey: "atmos") == .atmos)
        #expect(AudioQuality(lxKey: "atmos_plus") == .atmosPlus)
        #expect(AudioQuality(lxKey: "master") == .master)
        #expect(AudioQuality(lxKey: "dsd") == .dsd)
        #expect(AudioQuality(lxKey: "unknown") == nil)

        #expect(AudioQuality.hiRes.lxKey == "hires")
        #expect(AudioQuality.hiRes24Bit.lxKey == "flac24bit")
        #expect(AudioQuality.atmosPlus.lxKey == "atmos_plus")
        #expect(AudioQuality.master.lxKey == "master")

        #expect(AudioQuality.standard128 < AudioQuality.high320)
        #expect(AudioQuality.high320 < AudioQuality.losslessFlac)
        #expect(AudioQuality.losslessFlac < AudioQuality.hiRes24Bit)
        #expect(AudioQuality.hiRes24Bit < AudioQuality.hiRes)
        #expect(AudioQuality.hiRes < AudioQuality.master)
    }

    @Test("Fallback sequence respects allowFallback and available qualities")
    func qualityFallbackSequence() {
        let available: [AudioQuality] = [.standard128, .high320, .losslessFlac, .hiRes24Bit]
        let seq = AudioQuality.fallbackSequence(from: .hiRes24Bit, available: available, allowFallback: true)
        #expect(seq == [.hiRes24Bit, .losslessFlac, .high320, .standard128])

        let strict = AudioQuality.fallbackSequence(from: .losslessFlac, available: [.standard128, .high320], allowFallback: false)
        #expect(strict.isEmpty)

        let strictSupported = AudioQuality.fallbackSequence(from: .high320, available: [.standard128, .high320], allowFallback: false)
        #expect(strictSupported == [.high320])

        let upgradeFallback = AudioQuality.fallbackSequence(from: .standard128, available: [.high320, .losslessFlac], allowFallback: true)
        #expect(upgradeFallback == [.high320, .losslessFlac])
    }

    @Test("AudioFormatInfo badge and detailed label formatting")
    func formatInfoBadges() {
        let hiRes = AudioFormatInfo(codec: "flac", sampleRate: 96_000, bitDepth: 24, bitrateKbps: 2800, isLossless: true, isHiRes: true, isDSD: false)
        #expect(hiRes.formattedBadge == "Hi-Res Lossless")
        #expect(hiRes.detailedLabel == "FLAC · 24-bit/96 kHz")

        let cdLossless = AudioFormatInfo(codec: "alac", sampleRate: 44_100, bitDepth: 16, bitrateKbps: 900, isLossless: true, isHiRes: false, isDSD: false)
        #expect(cdLossless.formattedBadge == "Lossless")
        #expect(cdLossless.detailedLabel == "ALAC · 16-bit/44.1 kHz")

        let dsd = AudioFormatInfo(codec: "dsd_lsbf_planar", sampleRate: 2_822_400, bitDepth: 1, bitrateKbps: 5644, isLossless: true, isHiRes: true, isDSD: true)
        #expect(dsd.formattedBadge == "DSD64")
    }
}
