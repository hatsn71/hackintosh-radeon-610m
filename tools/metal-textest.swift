// metal-textest: checks that the CPU and the GPU agree on where each texel of a texture lives.
// Every path writes a known pattern, another path reads it back, and the two are compared.
// Changes nothing on the system: it only allocates Metal objects in its own process.
//   swiftc -O -o /tmp/metal-textest tools/metal-textest.swift && /tmp/metal-textest
//   /tmp/metal-textest x    same, with the pipeBankXor 0 patch applied in this process only
// "BAD" on the managed paths = the striped icons / broken text of patch 0057 (kext without the fix,
// or booted with -rmbnoxor0). Exit status 0 when every path agrees.
import Metal
import Foundation
import MachO

let dev = MTLCreateSystemDefaultDevice()!
let q = dev.makeCommandQueue()!

// `x`: patch the Metal driver in this process only, as the kext does system-wide in stage 3 since patch 0057:
// HwlComputePipeBankXor returns 0 (copy-on-write of our own mapping of the shared cache page).
if CommandLine.arguments.contains("x") {
    let pat: [UInt8] = [0x48, 0x63, 0x04, 0x87, 0x48, 0x01, 0xf8, 0x8b, 0x76, 0x04, 0x83, 0xe6, 0x07, 0x8b,
                        0x04, 0xb0, 0x80, 0xc1, 0x02, 0xd3, 0xe0, 0x89, 0x42, 0x04]
    let rep: [UInt8] = [0x31, 0xc0, 0x0f, 0x1f, 0x40, 0x00, 0x66, 0x90]
    var hits = 0
    for i in 0..<_dyld_image_count() {
        let name = String(cString: _dyld_get_image_name(i))
        guard name.contains("AMDRadeonX6000MTLDriver"), let hdr = _dyld_get_image_header(i) else { continue }
        var size: UInt = 0
        guard let text = getsegmentdata(UnsafeRawPointer(hdr).assumingMemoryBound(to: mach_header_64.self), "__TEXT", &size) else { continue }
        let p = UnsafeMutableRawPointer(text).assumingMemoryBound(to: UInt8.self)
        var o = 0
        while o + pat.count <= Int(size) {
            if p[o] == 0x48 && memcmp(p + o, pat, pat.count) == 0 {
                let at = p + o + 13
                let page = UInt(bitPattern: at) & ~UInt(vm_page_size - 1)
                var kr = vm_protect(mach_task_self_, vm_address_t(page), vm_size_t(vm_page_size * 2), 0, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY)
                if kr == KERN_SUCCESS { memcpy(at, rep, rep.count); hits += 1 }
                kr = vm_protect(mach_task_self_, vm_address_t(page), vm_size_t(vm_page_size * 2), 0, VM_PROT_READ | VM_PROT_EXECUTE)
                print("in-process pipeBankXor 0 patch at \(name.split(separator: "/").last!) +0x\(String(o, radix: 16)), reprotect kr=\(kr)")
            }
            o += 1
        }
    }
    print("in-process patch sites: \(hits)")
}
print("device: \(dev.name)")

func pattern(_ w: Int, _ h: Int, _ seed: UInt32) -> [UInt32] {
    var a = [UInt32](repeating: 0, count: w * h)
    for y in 0..<h { for x in 0..<w { a[y * w + x] = (UInt32(x) & 0xffff) | (UInt32(y) << 16) ^ seed } }
    return a
}

func compare(_ got: [UInt32], _ want: [UInt32], _ w: Int) -> (Int, String) {
    var bad = 0, first = ""
    for i in 0..<want.count where got[i] != want[i] {
        if bad == 0 { first = " first at (\(i % w),\(i / w)) got \(String(got[i], radix: 16)) want \(String(want[i], radix: 16))" }
        bad += 1
    }
    return (bad, first)
}

func run(_ name: String, _ w: Int, _ h: Int, _ body: () -> (Int, String)) -> Bool {
    let (bad, first) = body()
    print(String(format: "%-44@ %5dx%-5d %@", name as NSString, w, h, bad == 0 ? "ok" : "BAD \(bad)/\(w * h)\(first)" as NSString))
    return bad == 0
}

func tex(_ w: Int, _ h: Int, _ mode: MTLStorageMode, _ usage: MTLTextureUsage = [.shaderRead, .shaderWrite, .renderTarget]) -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Uint, width: w, height: h, mipmapped: false)
    d.storageMode = mode
    d.usage = usage
    return dev.makeTexture(descriptor: d)!
}

// GPU texture -> linear buffer (blit), read on the CPU.
func gpuRead(_ t: MTLTexture) -> [UInt32] {
    let w = t.width, h = t.height
    let b = dev.makeBuffer(length: w * h * 4, options: .storageModeShared)!
    let cb = q.makeCommandBuffer()!, bl = cb.makeBlitCommandEncoder()!
    bl.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: w, height: h, depth: 1), to: b, destinationOffset: 0,
            destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
    bl.endEncoding(); cb.commit(); cb.waitUntilCompleted()
    return Array(UnsafeBufferPointer(start: b.contents().assumingMemoryBound(to: UInt32.self), count: w * h))
}

// Shader that reads texel (x,y) and writes it to buffer[y*w+x]: the GPU's own view of the texture.
let src = """
#include <metal_stdlib>
using namespace metal;
kernel void rd(texture2d<uint, access::read> t [[texture(0)]], device uint *o [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
    if (g.x >= t.get_width() || g.y >= t.get_height()) return;
    uint4 c = t.read(g);
    o[g.y * t.get_width() + g.x] = c.r | (c.g << 8) | (c.b << 16) | (c.a << 24);
}
kernel void wr(texture2d<uint, access::write> t [[texture(0)]], constant uint &seed [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
    if (g.x >= t.get_width() || g.y >= t.get_height()) return;
    uint v = ((g.x & 0xffff) | (g.y << 16)) ^ seed;
    t.write(uint4(v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, v >> 24), g);
}
"""
let lib = try! dev.makeLibrary(source: src, options: nil)
let rdP = try! dev.makeComputePipelineState(function: lib.makeFunction(name: "rd")!)
let wrP = try! dev.makeComputePipelineState(function: lib.makeFunction(name: "wr")!)

func dispatch(_ p: MTLComputePipelineState, _ t: MTLTexture, _ b: MTLBuffer?, _ seed: UInt32) {
    let cb = q.makeCommandBuffer()!, e = cb.makeComputeCommandEncoder()!
    e.setComputePipelineState(p); e.setTexture(t, index: 0)
    if let b = b { e.setBuffer(b, offset: 0, index: 0) } else { var s = seed; e.setBytes(&s, length: 4, index: 0) }
    e.dispatchThreads(MTLSize(width: t.width, height: t.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
    e.endEncoding(); cb.commit(); cb.waitUntilCompleted()
}

func shaderRead(_ t: MTLTexture) -> [UInt32] {
    let b = dev.makeBuffer(length: t.width * t.height * 4, options: .storageModeShared)!
    dispatch(rdP, t, b, 0)
    return Array(UnsafeBufferPointer(start: b.contents().assumingMemoryBound(to: UInt32.self), count: t.width * t.height))
}

var allOk = true
let sizes = [(64, 64), (72, 72), (128, 128), (256, 256), (512, 512), (1024, 1024), (2048, 2048), (1000, 300)]
var seed: UInt32 = 0x5a000000
for (w, h) in sizes {
    seed &+= 0x01010101
    let want = pattern(w, h, seed)
    let region = MTLRegionMake2D(0, 0, w, h)
    // 1. CPU replaceRegion (managed) -> shader read
    allOk = run("managed replaceRegion -> shader read", w, h) {
        let t = tex(w, h, .managed)
        want.withUnsafeBytes { t.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 4) }
        return compare(shaderRead(t), want, w)
    } && allOk
    // 2. CPU replaceRegion (managed) -> blit to buffer
    allOk = run("managed replaceRegion -> blit to buffer", w, h) {
        let t = tex(w, h, .managed)
        want.withUnsafeBytes { t.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 4) }
        return compare(gpuRead(t), want, w)
    } && allOk
    // 3. shader write (private) -> blit to buffer
    allOk = run("shader write (private) -> blit to buffer", w, h) {
        let t = tex(w, h, .private)
        dispatch(wrP, t, nil, seed)
        return compare(gpuRead(t), want, w)
    } && allOk
    // 4. blit buffer -> private texture -> shader read
    allOk = run("blit buffer -> private texture -> shader read", w, h) {
        let t = tex(w, h, .private)
        let b = want.withUnsafeBytes { dev.makeBuffer(bytes: $0.baseAddress!, length: w * h * 4, options: .storageModeShared)! }
        let cb = q.makeCommandBuffer()!, bl = cb.makeBlitCommandEncoder()!
        bl.copy(from: b, sourceOffset: 0, sourceBytesPerRow: w * 4, sourceBytesPerImage: w * h * 4,
                sourceSize: MTLSize(width: w, height: h, depth: 1), to: t, destinationSlice: 0, destinationLevel: 0,
                destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        bl.endEncoding(); cb.commit(); cb.waitUntilCompleted()
        return compare(shaderRead(t), want, w)
    } && allOk
    // 5. shader write (managed) -> synchronize -> CPU getBytes
    allOk = run("shader write (managed) -> CPU getBytes", w, h) {
        let t = tex(w, h, .managed)
        dispatch(wrP, t, nil, seed)
        let cb = q.makeCommandBuffer()!, bl = cb.makeBlitCommandEncoder()!
        bl.synchronize(resource: t); bl.endEncoding(); cb.commit(); cb.waitUntilCompleted()
        var got = [UInt32](repeating: 0, count: w * h)
        got.withUnsafeMutableBytes { t.getBytes($0.baseAddress!, bytesPerRow: w * 4, from: region, mipmapLevel: 0) }
        return compare(got, want, w)
    } && allOk
    // 6. partial replaceRegion (atlas-style sub-rect update) -> shader read
    if w >= 128 {
        allOk = run("managed partial replaceRegion (atlas) -> shader", w, h) {
            let t = tex(w, h, .managed)
            want.withUnsafeBytes { t.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 4) }
            var exp = want
            let sx = 37, sy = 21, sw = 50, sh = 33
            let sub = pattern(sw, sh, 0x00a5a5a5)
            for y in 0..<sh { for x in 0..<sw { exp[(sy + y) * w + sx + x] = sub[y * sw + x] } }
            sub.withUnsafeBytes { t.replace(region: MTLRegionMake2D(sx, sy, sw, sh), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: sw * 4) }
            return compare(shaderRead(t), exp, w)
        } && allOk
    }
}
print(allOk ? "RESULT: all paths agree" : "RESULT: MISMATCH between CPU and GPU texture layouts")
exit(allOk ? 0 : 1)
