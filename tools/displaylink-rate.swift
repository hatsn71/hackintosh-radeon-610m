// displaylink-rate: the refresh rate macOS believes the panel has, and how evenly the display link
// fires (WindowServer paces frames from the same vblank). Changes nothing on the system.
//   swiftc -O -o /tmp/displaylink-rate tools/displaylink-rate.swift && /tmp/displaylink-rate [seconds=5]
// Patch 0058 on a 60 Hz panel: nominal ~60.0 Hz (was 61.9 Hz on the boot of 2026-12-15) and about
// 60 callbacks a second. Before 0058 the callbacks came from a free-running IOSleep(16) (~61.7/s).
import CoreVideo
import Foundation

let secs = Double(CommandLine.arguments.dropFirst().first ?? "5") ?? 5
var link: CVDisplayLink?
CVDisplayLinkCreateWithActiveCGDisplays(&link)
guard let link = link else { print("no display link"); exit(1) }
let nom = CVDisplayLinkGetNominalOutputVideoRefreshPeriod(link)
print(String(format: "nominal refresh: %.3f Hz (period %lld/%d)", Double(nom.timeScale) / Double(nom.timeValue), nom.timeValue, nom.timeScale))
var stamps = [UInt64]()
let lock = NSLock()
CVDisplayLinkSetOutputHandler(link) { _, now, _, _, _ in
    lock.lock(); stamps.append(now.pointee.hostTime); lock.unlock()
    return kCVReturnSuccess
}
CVDisplayLinkStart(link)
Thread.sleep(forTimeInterval: secs)
CVDisplayLinkStop(link)
var tb = mach_timebase_info(); mach_timebase_info(&tb)
lock.lock(); let s = stamps; lock.unlock()
guard s.count > 2 else { print("too few callbacks: \(s.count)"); exit(1) }
let d = zip(s.dropFirst(), s).map { Double($0 - $1) * Double(tb.numer) / Double(tb.denom) / 1e6 }.sorted()
let span = Double(s.last! - s.first!) * Double(tb.numer) / Double(tb.denom) / 1e9
print(String(format: "callbacks: %d in %.2f s = %.3f per second", s.count - 1, span, Double(s.count - 1) / span))
print(String(format: "interval ms: min %.2f  p5 %.2f  median %.2f  p95 %.2f  max %.2f; over 1.5 periods: %d",
             d.first!, d[d.count / 20], d[d.count / 2], d[d.count * 19 / 20], d.last!, d.filter { $0 > 1.5 * d[d.count / 2] }.count))
