import Foundation
import Compression

/// Spherical Video V2 metadata in an MP4 (Google's spec, used by YouTube and VR cameras):
/// 'st3d' says how the eyes are packed; 'proj' says how the picture wraps around you.
/// YouTube's own mesh projection ('ytmp', same layout as 'mshp') is decoded to tell 180° from 360°.
struct SphericalInfo: Codable, Equatable {
    var stereo: Int           // 0 mono, 1 top-bottom, 2 side-by-side
    var projection: String    // "mesh", "equi", "cbmp" or "" (st3d only)
    var hemisphere: Bool      // true = 180° (front half only)

    /// The player mode for this metadata.
    var vrMode: VRMode {
        let packing: VRPacking = stereo == 1 ? .topBottom : stereo == 2 ? .sideBySide : .mono
        let threeD = packing == .mono ? "" : " 3D"
        if hemisphere { return VRMode(name: "180°\(threeD)", projection: .equirect180, packing: packing) }
        if projection == "equi" { return VRMode(name: "360°\(threeD)", projection: .equirect360, packing: packing) }
        return VRMode(name: "YouTube 360°\(threeD)", projection: .eac, packing: packing)
    }

    /// Looks for the boxes near the start and end of the file (where 'moov' lives). nil if none.
    static func read(_ url: URL) -> SphericalInfo? {
        guard let f = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? f.close() }
        let window = 16 << 20
        let size = (try? f.seekToEnd()) ?? 0
        var chunks: [Data] = []
        try? f.seek(toOffset: 0)
        if let head = try? f.read(upToCount: window) { chunks.append(head) }
        if size > UInt64(window) {
            try? f.seek(toOffset: size - UInt64(window))
            if let tail = try? f.read(upToCount: window) { chunks.append(tail) }
        }
        for data in chunks {
            let bytes = [UInt8](data)
            guard let proj = find("proj", in: bytes) ?? find("st3d", in: bytes) else { continue }
            var info = SphericalInfo(stereo: 0, projection: "", hemisphere: false)
            if let s = find("st3d", in: bytes), s.body + 4 < bytes.count { info.stereo = Int(bytes[s.body + 4]) }
            if let m = find("ytmp", in: bytes, from: proj.start) ?? find("mshp", in: bytes, from: proj.start) {
                info.projection = "mesh"
                info.hemisphere = meshIsHemisphere(Array(bytes[m.body..<min(m.end, bytes.count)])) ?? false
            } else if let e = find("equi", in: bytes, from: proj.start), e.body + 20 <= bytes.count {
                info.projection = "equi"
                // Bounds are 0.32 fixed-point crops; VR180 crops a quarter off the left and right.
                func u32(_ o: Int) -> Double { Double(UInt32(bytes[o]) << 24 | UInt32(bytes[o + 1]) << 16 | UInt32(bytes[o + 2]) << 8 | UInt32(bytes[o + 3])) / 4294967296 }
                let left = u32(e.body + 12), right = u32(e.body + 16)
                info.hemisphere = left + right > 0.4
            } else if find("cbmp", in: bytes, from: proj.start) != nil {
                info.projection = "cbmp"
            }
            return info
        }
        return nil
    }

    private struct Box { let start: Int, body: Int, end: Int }

    /// Finds an atom by type; `body` points after the size+type header.
    private static func find(_ type: String, in b: [UInt8], from: Int = 0) -> Box? {
        let t = Array(type.utf8)
        var i = max(from, 4)
        while i + 4 <= b.count {
            if b[i] == t[0], b[i + 1] == t[1], b[i + 2] == t[2], b[i + 3] == t[3] {
                let size = Int(UInt32(b[i - 4]) << 24 | UInt32(b[i - 3]) << 16 | UInt32(b[i - 2]) << 8 | UInt32(b[i - 1]))
                if size >= 8 { return Box(start: i - 4, body: i + 4, end: i - 4 + size) }
            }
            i += 1
        }
        return nil
    }

    /// Decodes the first mesh of a 'ytmp'/'mshp' body and reports whether it only covers the front half.
    private static func meshIsHemisphere(_ body: [UInt8]) -> Bool? {
        guard body.count > 12 else { return nil }
        let encoding = String(bytes: body[8..<12], encoding: .ascii)
        var payload = Array(body[12...])
        if encoding == "dfl8" { guard let d = inflate(payload) else { return nil }; payload = d }
        guard payload.count > 8, String(bytes: payload[4..<8], encoding: .ascii) == "mesh" else { return nil }

        var bits = BitReader(Array(payload[8...]))
        func zz(_ v: UInt32) -> Int { Int(v >> 1) ^ -Int(v & 1) }
        let coordCount = Int(bits.read(32) & 0x7fff_ffff)
        guard coordCount > 0, coordCount < 1_000_000 else { return nil }
        var coords: [Float] = []
        coords.reserveCapacity(coordCount)
        for _ in 0..<coordCount { coords.append(Float(bitPattern: bits.read(32))) }
        let vertexCount = Int(bits.read(32) & 0x7fff_ffff)
        guard vertexCount > 0, vertexCount < 1_000_000 else { return nil }
        let ccsb = Int(ceil(log2(Double(coordCount * 2))))
        var idx = [0, 0, 0, 0, 0]
        var maxZ: Float = -.infinity
        for _ in 0..<vertexCount {
            for k in 0..<5 { idx[k] += zz(bits.read(ccsb)) }
            guard idx[2] >= 0, idx[2] < coordCount else { return nil }
            maxZ = max(maxZ, coords[idx[2]])
            if bits.overrun { return nil }
        }
        return maxZ < 0.05   // forward is -z: a 360° mesh reaches z = +1 behind you
    }

    private static func inflate(_ input: [UInt8]) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: max(input.count * 20, 1 << 16))
        let n = compression_decode_buffer(&out, out.count, input, input.count, nil, COMPRESSION_ZLIB)
        return n > 0 ? Array(out[..<n]) : nil
    }

    private struct BitReader {
        let b: [UInt8]
        var p = 0
        var overrun = false
        init(_ b: [UInt8]) { self.b = b }
        mutating func read(_ n: Int) -> UInt32 {
            var v: UInt32 = 0
            for _ in 0..<n {
                guard p >> 3 < b.count else { overrun = true; return v }
                v = v << 1 | UInt32(b[p >> 3] >> (7 - UInt8(p & 7)) & 1)
                p += 1
            }
            return v
        }
    }
}
