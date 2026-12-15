// vt-decode-test: does VideoToolbox decode on the GPU's video engine (VCN)? Changes nothing on the
// system; it only reads and writes the clip file it is given.
//   swiftc -O -o /tmp/vt-decode-test tools/vt-decode-test.swift
//   /tmp/vt-decode-test check                 VTIsHardwareDecodeSupported for H.264, HEVC, VP9, AV1
//   /tmp/vt-decode-test gen  clip.mov [codec]  write a 2 s 1280x720 test clip (h264 default, or hevc)
//   /tmp/vt-decode-test decode clip.mov [sw]  decode every frame, hardware decoder REQUIRED (sw: allowed
//                                             to fall back), and compare each frame with what gen drew
// Patch 0060 step 3 (-rmbvcndecode): "check" should say yes for H.264 and HEVC, and "decode" should
// decode all 120 frames with 0 mismatches; `ioreg` then shows "HWChannel VCN0Dec Commands Completed" > 0.
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

let W = 1280, H = 720, Frames = 120, Fps: Int32 = 60

// Frame i: a vertical bar at x = 10*i on a grey ramp, so a wrong frame or a scrambled one shows.
func expectedLuma(_ x: Int, _ y: Int, _ i: Int) -> Int {
    let bar = (i * 10) % W
    return (x >= bar && x < bar + 40) ? 235 : 16 + (y * 200) / H
}

func draw(_ pb: CVPixelBuffer, _ i: Int) {
    CVPixelBufferLockBaseAddress(pb, [])
    let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
    let row = CVPixelBufferGetBytesPerRow(pb)
    for y in 0..<H {
        for x in 0..<W {
            let v = UInt8(expectedLuma(x, y, i))
            let p = base + y * row + x * 4
            p[0] = v; p[1] = v; p[2] = v; p[3] = 255  // BGRA grey
        }
    }
    CVPixelBufferUnlockBaseAddress(pb, [])
}

func check() {
    let codecs: [(String, CMVideoCodecType)] = [("H.264", kCMVideoCodecType_H264), ("HEVC", kCMVideoCodecType_HEVC),
                                                 ("VP9", kCMVideoCodecType_VP9), ("AV1", kCMVideoCodecType_AV1)]
    for (n, c) in codecs { print("hardware decode \(n): \(VTIsHardwareDecodeSupported(c) ? "yes" : "no")") }
}

func gen(_ path: String, _ codec: String) {
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.removeItem(at: url)
    let w = try! AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: codec == "hevc" ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
        AVVideoWidthKey: W, AVVideoHeightKey: H,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000, AVVideoMaxKeyFrameIntervalKey: 30]])
    input.expectsMediaDataInRealTime = false
    let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W,
        kCVPixelBufferHeightKey as String: H])
    w.add(input)
    w.startWriting(); w.startSession(atSourceTime: .zero)
    for i in 0..<Frames {
        while !input.isReadyForMoreMediaData { usleep(1000) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, ad.pixelBufferPool!, &pb)
        draw(pb!, i)
        ad.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: Fps))
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    w.finishWriting { done.signal() }
    done.wait()
    print(w.status == .completed ? "wrote \(path): \(Frames) frames \(W)x\(H) \(codec)" : "write failed: \(String(describing: w.error))")
}

func decode(_ path: String, requireHw: Bool) -> Int32 {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = asset.tracks(withMediaType: .video).first else { print("no video track"); return 1 }
    let reader = try! AVAssetReader(asset: asset)
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)  // compressed samples
    reader.add(out); reader.startReading()
    var fmt: CMFormatDescription?, session: VTDecompressionSession?
    var decoded = 0, bad = 0, errors = 0, firstErr: OSStatus = 0, idx = 0
    let t0 = Date()
    while let sb = out.copyNextSampleBuffer() {
        guard CMSampleBufferGetNumSamples(sb) > 0 else { continue }
        if session == nil {
            fmt = CMSampleBufferGetFormatDescription(sb)
            let spec: [String: Any] = requireHw
                ? [kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder as String: true]
                : [kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder as String: true]
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            let st = VTDecompressionSessionCreate(allocator: nil, formatDescription: fmt!, decoderSpecification: spec as CFDictionary,
                                                  imageBufferAttributes: attrs as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
            if st != noErr { print("VTDecompressionSessionCreate (\(requireHw ? "hardware required" : "hardware allowed")): error \(st)"); return 2 }
            var hw: CFBoolean?
            VTSessionCopyProperty(session!, key: kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, allocator: nil, valueOut: &hw)
            print("session created, using hardware decoder: \(hw.map { CFBooleanGetValue($0) } ?? false)")
        }
        idx += 1
        let st = VTDecompressionSessionDecodeFrame(session!, sampleBuffer: sb, flags: [], infoFlagsOut: nil) { status, _, image, pts, _ in
            if status != noErr || image == nil { errors += 1; if firstErr == 0 { firstErr = status }; return }
            decoded += 1
            // B-frames: frames come back in decode order; the picture drawn is the presentation index.
            let frame = Int((pts.seconds * Double(Fps)).rounded())
            let pb = image!
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            var miss = 0
            for sy in stride(from: 8, to: H, by: 64) { for sx in stride(from: 4, to: W, by: 64) {
                // skip the bar's edges (compression blurs them)
                let bar = (frame * 10) % W
                if abs(sx - bar) < 8 || abs(sx - bar - 40) < 8 { continue }
                if abs(Int(y[sy * row + sx]) - expectedLuma(sx, sy, frame)) > 24 { miss += 1 }
            } }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            if miss > 4 { bad += 1 }
            if frame == 30 && ProcessInfo.processInfo.environment["VTDUMP"] != nil {
                CVPixelBufferLockBaseAddress(pb, .readOnly)
                let yy = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
                let r = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
                var line = "frame 30 luma (row 8, 360, 700; x 0..1240 step 160), expected bar at x \((30 * 10) % W):"
                for sy in [8, 360, 700] { line += "\n  y \(sy):"; for sx in stride(from: 0, to: W, by: 160) { line += " \(yy[sy * r + sx])/\(expectedLuma(sx, sy, 30))" } }
                print(line + "\n  format \(CVPixelBufferGetPixelFormatType(pb)) \(CVPixelBufferGetWidth(pb))x\(CVPixelBufferGetHeight(pb)) row \(r)")
                // VTPGM=path: frame 30's luma plane as a PGM picture, plus simple statistics.
                if let pgm = ProcessInfo.processInfo.environment["VTPGM"] {
                    let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
                    var data = Data("P5\n\(w) \(h)\n255\n".utf8)
                    var hist = [Int](repeating: 0, count: 256)
                    for yy2 in 0..<h { for xx in 0..<w { let v = yy[yy2 * r + xx]; data.append(v); hist[Int(v)] += 1 } }
                    try? data.write(to: URL(fileURLWithPath: pgm))
                    let total = w * h, mean = hist.enumerated().reduce(0) { $0 + $1.offset * $1.element } / max(total, 1)
                    let top = hist.enumerated().sorted { $0.element > $1.element }.prefix(4).map { "\($0.offset):\($0.element * 100 / max(total, 1))%" }
                    print("  luma mean \(mean), most common values \(top.joined(separator: " ")), written to \(pgm)")
                }
                CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            }
        }
        if st != noErr { errors += 1; if firstErr == 0 { firstErr = st } }
    }
    if let s = session { VTDecompressionSessionWaitForAsynchronousFrames(s); VTDecompressionSessionInvalidate(s) }
    print(String(format: "decoded %d of %d frames in %.2f s; %d frames differ from the drawn picture; %d errors (first %d)",
                 decoded, idx, Date().timeIntervalSince(t0), bad, errors, firstErr))
    return decoded == idx && bad == 0 && errors == 0 ? 0 : 3
}

let a = CommandLine.arguments
switch a.count > 1 ? a[1] : "" {
case "check": check()
case "gen" where a.count > 2: gen(a[2], a.count > 3 ? a[3] : "h264")
case "decode" where a.count > 2: exit(decode(a[2], requireHw: !(a.count > 3 && a[3] == "sw")))
default: print("usage: vt-decode-test check | gen clip.mov [h264|hevc] | decode clip.mov [sw]"); exit(1)
}
