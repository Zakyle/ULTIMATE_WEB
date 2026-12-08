"""AetherEngine 有一处写法 Xcode 26 编译不过（超出类型检查时间），编译前改写一下，不改功能。"""
import os
import sys

path = os.path.join(sys.argv[1], "AetherEngine/Sources/AetherEngine/Diagnostics/PerFrameBenchmark.swift")
PAIRS = [
    ("""            + (0 ..< 4).map { i in [19 << 1, 1] + (0 ..< sliceBytes / 4).map { UInt8(0x11 &+ UInt8(truncatingIfNeeded: $0 &* 7 &+ i)) | 1 } }
""", """            + (0 ..< 4).map { (i: Int) -> [UInt8] in
                let head: [UInt8] = [38, 1]
                let slice: [UInt8] = (0 ..< sliceBytes / 4).map { (k: Int) -> UInt8 in
                    let value = UInt8(truncatingIfNeeded: k &* 7 &+ i &+ 0x11)
                    return value | 1
                }
                return head + slice
            }
"""),
    ("""        return nals.flatMap { nal in
            [UInt8(nal.count >> 24 & 0xFF), UInt8(nal.count >> 16 & 0xFF), UInt8(nal.count >> 8 & 0xFF),
             UInt8(nal.count & 0xFF)] + nal
        }
""", """        return nals.flatMap { (nal: [UInt8]) -> [UInt8] in
            let n = nal.count
            let head: [UInt8] = [24, 16, 8, 0].map { (shift: Int) -> UInt8 in UInt8(truncatingIfNeeded: n >> shift) }
            return head + nal
        }
"""),
]
text = open(path, encoding="utf-8").read()
for old, new in PAIRS:
    if old not in text:
        sys.exit("AetherEngine 换了版本，这里的改写要更新")
    text = text.replace(old, new)
os.chmod(path, 0o644)
open(path, "w", encoding="utf-8", newline="\n").write(text)
