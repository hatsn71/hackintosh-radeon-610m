// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 Roger Luft <https://github.com/RLuf>
// Part of the Radeon 610M macOS port: https://github.com/RLuf/hackintosh-radeon-610m-sequoia
// Added by hatsn71 (2026-12-28), patch 0072.
//
// vt-encode-test: is the picture of the H.264 encoder right in every frame type? Encodes 40 drawn frames with frame
// reordering allowed, as a screen recording does, decodes them in software and compares luma and chroma with what was
// drawn, per slice type. Changes nothing on the system and records nothing from the screen.
//   swiftc -O -o /tmp/vt-encode-test tools/vt-encode-test.swift
//   /tmp/vt-encode-test        hardware encoder (required)
//   /tmp/vt-encode-test sw     Apple's software encoder, for comparison
// Exit status 0: every frame type is right. Before patch 0072 the B line says "chroma off" at ~140000 per frame.
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

let W = 1920, H = 1080, N = 40, Fps: Int32 = 60
let hw = CommandLine.arguments.dropFirst().first != "sw"

func plane(_ pb: CVPixelBuffer, _ i: Int) -> (UnsafeMutablePointer<UInt8>, Int) {
    (CVPixelBufferGetBaseAddressOfPlane(pb, i)!.assumingMemoryBound(to: UInt8.self), CVPixelBufferGetBytesPerRowOfPlane(pb, i))
}

// Frame t: a dark page with text-like bars and coloured squares that move 1 px per frame.
func draw(_ t: Int) -> CVPixelBuffer {
    var out: CVPixelBuffer?
    CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
    let pb = out!
    CVPixelBufferLockBaseAddress(pb, [])
    let (y, ys) = plane(pb, 0), (c, cs) = plane(pb, 1)
    for j in 0..<H { for i in 0..<W { y[j * ys + i] = (i + t) / 6 % 3 == 0 && j / 10 % 3 == 0 && j > H / 8 ? 200 : 36 } }
    for j in 0..<H / 2 { for i in 0..<W / 2 {
        let on = (i + t) / 20 % 7 == 0 && j / 20 % 5 == 0
        c[j * cs + 2 * i] = on ? 90 : 128; c[j * cs + 2 * i + 1] = on ? 170 : 128
    } }
    CVPixelBufferUnlockBaseAddress(pb, [])
    return pb
}

func sliceType(_ sb: CMSampleBuffer) -> String {
    let bb = CMSampleBufferGetDataBuffer(sb)!, len = CMBlockBufferGetDataLength(bb)
    var b = [UInt8](repeating: 0, count: len)
    CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: len, destination: &b)
    var at = 0
    while at + 6 <= len {
        let size = b[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }, nal = b[at + 4] & 31
        if nal == 1 || nal == 5 {
            var bit = (at + 5) * 8
            func u() -> Int { defer { bit += 1 }; return Int(b[bit >> 3] >> UInt8(7 - bit & 7)) & 1 }
            func ue() -> Int { var z = 0, v = 1; while u() == 0 { z += 1 }; for _ in 0..<z { v = v << 1 | u() }; return v - 1 }
            _ = ue()  // first_mb_in_slice
            return ["P", "B", "I", "SP", "SI"][ue() % 5]
        }
        at += 4 + size
    }
    return "?"
}

func die(_ what: String, _ st: OSStatus) -> Never { print("\(what): error \(st)"); exit(2) }

var enc: VTCompressionSession?
let spec = [hw ? kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder : kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: hw]
var st = VTCompressionSessionCreate(allocator: nil, width: Int32(W), height: Int32(H), codecType: kCMVideoCodecType_H264, encoderSpecification: spec as CFDictionary,
                                    imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &enc)
if st != noErr { die("VTCompressionSessionCreate", st) }
for (k, v) in [(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanTrue as CFTypeRef),
               (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Main_AutoLevel),
               (kVTCompressionPropertyKey_AverageBitRate, 8_000_000 as CFNumber)] {
    st = VTSessionSetProperty(enc!, key: k, value: v)
    if st != noErr { die("set \(k)", st) }
}
var samples: [CMSampleBuffer] = [], errors = 0
let lock = NSLock()
for t in 0..<N {
    VTCompressionSessionEncodeFrame(enc!, imageBuffer: draw(t), presentationTimeStamp: CMTime(value: CMTimeValue(t), timescale: Fps),
                                    duration: CMTime(value: 1, timescale: Fps), frameProperties: nil, infoFlagsOut: nil) { _, _, sb in
        lock.lock(); if let sb = sb { samples.append(sb) } else { errors += 1 }; lock.unlock()
    }
}
VTCompressionSessionCompleteFrames(enc!, untilPresentationTimeStamp: .invalid)
guard let first = samples.first else { print("no frame came out"); exit(2) }

var dec: VTDecompressionSession?
st = VTDecompressionSessionCreate(allocator: nil, formatDescription: CMSampleBufferGetFormatDescription(first)!,
                                  decoderSpecification: [kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: false] as CFDictionary,
                                  imageBufferAttributes: [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange] as CFDictionary,
                                  outputCallback: nil, decompressionSessionOut: &dec)
if st != noErr { die("VTDecompressionSessionCreate", st) }
var sum: [String: (frames: Int, luma: Int, chroma: Int)] = [:]
for sb in samples {
    let type = sliceType(sb), want = draw(Int((CMSampleBufferGetPresentationTimeStamp(sb).seconds * Double(Fps)).rounded()))
    VTDecompressionSessionDecodeFrame(dec!, sampleBuffer: sb, flags: [], infoFlagsOut: nil) { _, _, image, _, _ in
        guard let got = image else { errors += 1; return }
        CVPixelBufferLockBaseAddress(got, .readOnly); CVPixelBufferLockBaseAddress(want, .readOnly)
        var off = [0, 0]
        for p in 0..<2 {
            let (a, ar) = plane(want, p), (b, br) = plane(got, p)
            for j in 0..<H / (p + 1) { for i in 0..<W where abs(Int(a[j * ar + i]) - Int(b[j * br + i])) > 40 { off[p] += 1 } }
        }
        CVPixelBufferUnlockBaseAddress(got, .readOnly); CVPixelBufferUnlockBaseAddress(want, .readOnly)
        let o = sum[type] ?? (0, 0, 0)
        sum[type] = (o.frames + 1, o.luma + off[0], o.chroma + off[1])
    }
    VTDecompressionSessionWaitForAsynchronousFrames(dec!)
}
print("\(hw ? "hardware" : "software") encoder, \(samples.count) of \(N) frames, \(errors) errors; samples off by more than 40 per frame:")
for (type, s) in sum.sorted(by: { $0.key < $1.key }) {
    print("  \(type): \(s.frames) frames, luma off \(s.luma / s.frames), chroma off \(s.chroma / s.frames)")
}
// The text-like edges cost a good encoder a few luma samples; a wrong block costs whole blocks.
let bad = samples.count != N || errors > 0 || sum.values.contains { $0.chroma / $0.frames > 500 || $0.luma / $0.frames > 5000 }
print(bad ? "WRONG picture" : "OK")
exit(bad ? 1 : 0)
