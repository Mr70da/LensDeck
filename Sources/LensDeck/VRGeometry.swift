import SceneKit
import simd

/// How a 360/180 video frame wraps around the viewer.
enum VRProjection {
    case equirect360   // classic 2:1 panorama
    case equirect180   // VR180: front hemisphere only
    case eac           // YouTube's equi-angular cubemap (3x2: left front right / bottom back top, rotated)
    case theater       // a normal (or 3D) movie on a big screen inside a cinema room (built by VRView)
    case window        // a big floating screen in the dark, like Apple Vision Pro's video window (built by VRView)
}

/// Which part of the frame one eye uses.
enum VRPacking {
    case mono, topBottom, sideBySide
    /// Two separate pictures, one per eye (iPhone / Vision Pro spatial video, MV-HEVC).
    case stereoTracks
}

/// Builds the inside-out geometry for one eye. Texture coordinates are computed per vertex on the CPU,
/// and no triangle crosses a texture seam (cube faces are separate grids; the panorama seam is duplicated).
enum VRGeometry {
    static let radius: Float = 50

    static func make(_ projection: VRProjection, packing: VRPacking, eye: Int) -> SCNGeometry {
        // Region of the frame for this eye: (u0, v0, du, dv), v measured from the top.
        let region: SIMD4<Float>
        switch packing {
        case .mono, .stereoTracks: region = SIMD4(0, 0, 1, 1)
        case .topBottom:  region = SIMD4(0, eye == 0 ? 0 : 0.5, 1, 0.5)
        case .sideBySide: region = SIMD4(eye == 0 ? 0 : 0.5, 0, 0.5, 1)
        }
        func place(_ uv: SIMD2<Float>) -> CGPoint {
            CGPoint(x: CGFloat(region.x + uv.x * region.z), y: CGFloat(region.y + uv.y * region.w))
        }

        var positions: [SCNVector3] = []
        var uvs: [CGPoint] = []
        var indices: [UInt32] = []

        func grid(cols: Int, rows: Int, _ vertex: (Float, Float) -> (SIMD3<Float>, SIMD2<Float>)?) {
            let base = UInt32(positions.count)
            for r in 0...rows {
                for c in 0...cols {
                    let (dir, uv) = vertex(Float(c) / Float(cols), Float(r) / Float(rows)) ?? (SIMD3(0, 0, -1), SIMD2(0, 0))
                    let p = simd_normalize(dir) * radius
                    positions.append(SCNVector3(p.x, p.y, p.z))
                    uvs.append(place(uv))
                }
            }
            let stride = UInt32(cols + 1)
            for r in 0..<UInt32(rows) {
                for c in 0..<UInt32(cols) {
                    let a = base + r * stride + c, b = a + 1, d = a + stride, e = d + 1
                    indices += [a, d, b, b, d, e]
                }
            }
        }

        switch projection {
        case .equirect360, .equirect180:
            let span: Float = projection == .equirect360 ? 2 * .pi : .pi
            grid(cols: projection == .equirect360 ? 128 : 64, rows: 64) { s, t in
                let lon = (s - 0.5) * span           // 0 = straight ahead, + = to the right
                let lat = (0.5 - t) * .pi            // + = up
                let dir = SIMD3(cos(lat) * sin(lon), sin(lat), -cos(lat) * cos(lon))
                return (dir, SIMD2(s, t))
            }
        case .theater, .window:
            break
        case .eac:
            // Each face: center, image-right axis, image-down axis, and its cell in the 3x2 grid.
            // Top row is upright; the bottom row is one continuous strip turned on its side.
            let faces: [(c: SIMD3<Float>, r: SIMD3<Float>, d: SIMD3<Float>, col: Float, row: Float)] = [
                (SIMD3(-1, 0, 0), SIMD3(0, 0, -1), SIMD3(0, -1, 0), 0, 0),   // left
                (SIMD3(0, 0, -1), SIMD3(1, 0, 0), SIMD3(0, -1, 0), 1, 0),    // front
                (SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, -1, 0), 2, 0),     // right
                (SIMD3(0, -1, 0), SIMD3(0, 0, 1), eacStripDown, 0, 1),       // bottom
                (SIMD3(0, 0, 1), SIMD3(0, 1, 0), eacStripDown, 1, 1),        // back
                (SIMD3(0, 1, 0), SIMD3(0, 0, -1), eacStripDown, 2, 1),       // top
            ]
            for f in faces {
                grid(cols: 24, rows: 24) { s, t in
                    // Equi-angular: equal steps in angle across the face, not in tangent.
                    let a = tan((s - 0.5) * .pi / 2), b = tan((t - 0.5) * .pi / 2)
                    let dir = f.c + a * f.r + b * f.d
                    return (dir, SIMD2((f.col + s) / 3, (f.row + t) / 2))
                }
            }
        }

        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: positions),
                                             SCNGeometrySource(textureCoordinates: uvs)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.isDoubleSided = true
        m.diffuse.wrapS = .clamp
        m.diffuse.wrapT = .clamp
        geometry.materials = [m]
        return geometry
    }

    /// Image-down direction for the turned bottom row of YouTube's EAC layout (checked against ffmpeg's v360).
    static var eacStripDown = SIMD3<Float>(-1, 0, 0)
}
