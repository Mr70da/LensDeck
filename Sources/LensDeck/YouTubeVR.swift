import Foundation

/// "Watch in VR" for YouTube, without downloading: a small WebXR viewer injected into youtube.com that
/// takes YouTube's own playing <video> and draws it around you, once per eye — like the YouTube app on a
/// VR headset. It runs on top of the WebXR support (WebXRPolyfill), so the glasses switch to 3D, follow
/// your head, recenter, zoom and leave with Esc exactly like any VR website.
///
/// Layouts: 360° (equirectangular or YouTube's equi-angular cubemap, 2D or 3D top-bottom), VR180
/// (side-by-side half sphere), and a big cinema screen for normal and 3D side-by-side / top-bottom videos.
/// The layout comes from YouTube's player data and the frame's shape; V cycles through them.
/// Moving the mouse shows a control bar in front of you (play, seek, quality, speed, layout, zoom);
/// dragging turns the view.
enum YouTubeVR {
    static let source = #"""
    (() => {
      if (window.__sbsytvr || window.top !== window || !/(^|\.)youtube\.com$/.test(location.hostname)) return;

      // Ask YouTube for VP9 instead of AV1: YouTube's AV1 is 10-bit, and WebKit copies 10-bit frames into
      // WebGL 3–5× slower (measured: ~6 ms vs ~1.5 ms per 1080p frame), which made VR choppy. VP9 has the
      // same resolutions up to 4K (usually 8K too) and the Mac decodes it in hardware.
      if (window.MediaSource && MediaSource.isTypeSupported) {
        const isType = MediaSource.isTypeSupported.bind(MediaSource);
        MediaSource.isTypeSupported = t => /av01/i.test(t) ? false : isType(t);
        const canPlay = HTMLMediaElement.prototype.canPlayType;
        HTMLMediaElement.prototype.canPlayType = function (t) { return /av01/i.test(t) ? '' : canPlay.call(this, t); };
      }

      const MODES = [
        { id: 'eq360',  name: '360°',                       proj: 'eq360',  pack: 'mono' },
        { id: 'eq360tb', name: '360° 3D',                   proj: 'eq360',  pack: 'tb' },
        { id: 'eac',    name: 'YouTube 360°',               proj: 'eac',    pack: 'mono' },
        { id: 'eactb',  name: 'YouTube 360° 3D',            proj: 'eac',    pack: 'tb' },
        { id: 'fish180', name: '180°',                      proj: 'fish180', pack: 'mono' },
        { id: 'eq180',  name: '180° (flat map)',            proj: 'eq180',  pack: 'mono' },
        { id: 'vr180',  name: '180° 3D side-by-side',       proj: 'eq180',  pack: 'sbs' },
        { id: 'eq180tb', name: '180° 3D top-bottom',        proj: 'eq180',  pack: 'tb' },
        { id: 'screen', name: 'Cinema screen',              proj: 'screen', pack: 'mono' },
        { id: 'sbs',    name: 'Cinema screen, 3D side-by-side', proj: 'screen', pack: 'sbs' },
        { id: 'tb',     name: 'Cinema screen, 3D top-bottom',   proj: 'screen', pack: 'tb' },
      ];
      const st = { session: null, gl: null, ref: null, prog: null, tex: null, meshes: {}, mode: null, video: null, chosen: false,
                   theater: false, room: null, roomProg: null, glow: [0.3, 0.3, 0.35], glowAt: 0 };

      const toast = text => { try { window.webkit.messageHandlers.sbsxr.postMessage({ type: 'toast', text }).catch(() => {}); } catch (e) {} };
      const player = () => document.getElementById('movie_player');
      const videoEl = () => document.querySelector('video.html5-main-video') || document.querySelector('#movie_player video');

      // ---- Which layout? YouTube's player data says if it's spherical, if it's only the front half
      // (vrConfig.partialSpherical = VR180) and the picture layout (the format's "xtags": vlayout mono /
      // left-right / top-bottom). 360° "MESH" is YouTube's cubemap; "EQUIRECTANGULAR" a 2:1 panorama.
      // Note: on the web YouTube sends VR180 as ONE picture (mono, a 180° fisheye-like view); the 3D
      // pair only goes to its headset apps.
      function detect() {
        let proj = '', layout = '', title = '', partial = false;
        try {
          const p = player(), r = (p && p.getPlayerResponse && p.getPlayerResponse()) || window.ytInitialPlayerResponse;
          const fs = (r && r.streamingData && r.streamingData.adaptiveFormats) || [];
          const f = fs.find(f => f.projectionType && f.projectionType !== 'RECTANGULAR') || fs.find(f => f.width);
          proj = (f && f.projectionType) || '';
          layout = (f && f.stereoLayout) || '';
          try {
            const x = atob(((f && f.xtags) || '').replace(/-/g, '+').replace(/_/g, '/') + '==='.slice(((f && f.xtags) || '').length % 4 || 3));
            const m = /vlayout\x12[\s\S]([a-z_-]+)/i.exec(x);
            if (m) layout = m[1];
          } catch (e) {}
          partial = !!(r && r.playerConfig && r.playerConfig.vrConfig && r.playerConfig.vrConfig.partialSpherical);
          title = (r && r.videoDetails && r.videoDetails.title) || document.title;
        } catch (e) {}
        const v = st.video, a = v && v.videoHeight ? v.videoWidth / v.videoHeight : 16 / 9;
        const spherical = /EQUIRECT|MESH|SPHER/.test(proj);
        const sbs = /LEFT_RIGHT|left.?right/i.test(layout), tb = /TOP_BOTTOM|top.?bottom/i.test(layout);
        const T = ' ' + title.toUpperCase().replace(/[^A-Z0-9]+/g, ' ') + ' ';
        if (spherical && (partial || / VR180 | 180 /.test(T))) {
          if (sbs) return 'vr180';
          if (tb) return 'eq180tb';
          return proj === 'MESH' ? 'fish180' : 'eq180';
        }
        if (spherical) {
          if (sbs) return 'vr180';
          // YouTube's "MESH" 360° streams are its 3×2 cubemap, squeezed into whatever frame size (3:2, 16:9…).
          if (proj === 'MESH') return tb || Math.abs(a - 0.75) < 0.06 ? 'eactb' : 'eac';
          if (Math.abs(a - 1.5) < 0.1) return 'eac';
          if (Math.abs(a - 0.75) < 0.06) return 'eactb';
          if (tb || Math.abs(a - 1) < 0.06) return 'eq360tb';
          return 'eq360';
        }
        if (/ VR180 | 180 3D | 3D 180 /.test(T)) return 'vr180';
        if (/ (SBS|HSBS|SIDE BY SIDE|3D LR) /.test(T)) return 'sbs';
        if (/ (OU|TB|TOP BOTTOM|OVER UNDER) /.test(T)) return 'tb';
        if (a >= 3) return 'sbs';
        return 'screen';
      }

      // ---- Geometry (positions in meters, uv from the frame's top-left), one mesh per eye ----
      function region(pack, eye) {
        if (pack === 'tb') return [0, eye ? 0.5 : 0, 1, 0.5];
        if (pack === 'sbs') return [eye ? 0.5 : 0, 0, 0.5, 1];
        return [0, 0, 1, 1];
      }
      function build(mode, eye) {
        const R = 50, pos = [], uv = [], idx = [], reg = region(mode.pack, eye);
        const put = (x, y, z, u, v) => { pos.push(x, y, z); uv.push(reg[0] + u * reg[2], reg[1] + v * reg[3]); };
        const grid = (cols, rows, f) => {
          const base = pos.length / 3;
          for (let r = 0; r <= rows; r++) for (let c = 0; c <= cols; c++) f(c / cols, r / rows);
          for (let r = 0; r < rows; r++) for (let c = 0; c < cols; c++) {
            const a = base + r * (cols + 1) + c, b = a + 1, d = a + cols + 1, e = d + 1;
            idx.push(a, d, b, b, d, e);
          }
        };
        const norm = (x, y, z) => { const l = Math.hypot(x, y, z); return [x / l * R, y / l * R, z / l * R]; };
        if (mode.proj === 'fish180') {
          // The front half sphere, read from a 180° fisheye-like picture stretched over the whole frame
          // (how YouTube sends VR180 to browsers): angle from straight ahead = distance from the center.
          grid(64, 64, (s, t) => {
            const lon = (s - 0.5) * Math.PI, lat = (0.5 - t) * Math.PI;
            const x = Math.cos(lat) * Math.sin(lon), y = Math.sin(lat), z = -Math.cos(lat) * Math.cos(lon);
            const th = Math.acos(Math.max(-1, Math.min(1, -z))), ph = Math.atan2(y, x), rr = th / (Math.PI / 2);
            pos.push(x * R, y * R, z * R);
            uv.push(reg[0] + (0.5 + 0.5 * rr * Math.cos(ph)) * reg[2], reg[1] + (0.5 - 0.5 * rr * Math.sin(ph)) * reg[3]);
          });
        } else if (mode.proj === 'eq360' || mode.proj === 'eq180') {
          const span = mode.proj === 'eq360' ? 2 * Math.PI : Math.PI;
          grid(mode.proj === 'eq360' ? 128 : 64, 64, (s, t) => {
            const lon = (s - 0.5) * span, lat = (0.5 - t) * Math.PI;
            put(R * Math.cos(lat) * Math.sin(lon), R * Math.sin(lat), -R * Math.cos(lat) * Math.cos(lon), s, t);
          });
        } else if (mode.proj === 'eac') {
          // YouTube's equi-angular cubemap, 3×2: left front right / bottom back top (bottom row turned).
          const D = [-1, 0, 0];
          const faces = [
            [[-1, 0, 0], [0, 0, -1], [0, -1, 0], 0, 0], [[0, 0, -1], [1, 0, 0], [0, -1, 0], 1, 0], [[1, 0, 0], [0, 0, 1], [0, -1, 0], 2, 0],
            [[0, -1, 0], [0, 0, 1], D, 0, 1], [[0, 0, 1], [0, 1, 0], D, 1, 1], [[0, 1, 0], [0, 0, -1], D, 2, 1],
          ];
          for (const [c, r, d, col, row] of faces) grid(24, 24, (s, t) => {
            const a = Math.tan((s - 0.5) * Math.PI / 2), b = Math.tan((t - 0.5) * Math.PI / 2);
            const p = norm(c[0] + a * r[0] + b * d[0], c[1] + a * r[1] + b * d[1], c[2] + a * r[2] + b * d[2]);
            put(p[0], p[1], p[2], (col + s) / 3, (row + t) / 2);
          });
        } else {
          // Cinema screen: 2.8 m wide, 4.5 m away (a 125" screen, a little narrower than the view; scroll to zoom).
          const v = st.video, w0 = v.videoWidth || 16, h0 = v.videoHeight || 9;
          let aspect = w0 / h0;
          if (mode.pack === 'sbs' && aspect >= 3) aspect /= 2;          // full side-by-side
          if (mode.pack === 'tb' && aspect <= 1.2) aspect *= 2;         // full top-bottom
          // In theater mode the screen sits at the front of the room, a bit smaller, so the room shows around it.
          const W = st.theater ? 2.5 : 2.8, H = W / aspect, Z = st.theater ? -4.9 : -4.5;
          grid(1, 1, (s, t) => put((s - 0.5) * W, (0.5 - t) * H, Z, s, t));
        }
        const gl = st.gl, m = { n: idx.length };
        m.pos = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, m.pos); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(pos), gl.STATIC_DRAW);
        m.uv = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, m.uv); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(uv), gl.STATIC_DRAW);
        m.idx = gl.createBuffer(); gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, m.idx);
        gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, idx.length > 65535 ? new Uint32Array(idx) : new Uint16Array(idx), gl.STATIC_DRAW);
        m.type = idx.length > 65535 ? gl.UNSIGNED_INT : gl.UNSIGNED_SHORT;
        return m;
      }
      function meshes() {
        const key = st.mode.id + (st.mode.proj === 'screen' ? ':' + st.video.videoWidth + 'x' + st.video.videoHeight + (st.theater ? ':t' : '') : '');
        return st.meshes[key] || (st.meshes[key] = [build(st.mode, 0), build(st.mode, 1)]);
      }


      function setup(gl) {
        gl.getExtension('OES_element_index_uint');
        const sh = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); return s; };
        const p = gl.createProgram();
        gl.attachShader(p, sh(gl.VERTEX_SHADER, 'attribute vec3 p; attribute vec2 t; uniform mat4 P, V; varying vec2 uv;' +
          'void main(){ uv = t; gl_Position = P * V * vec4(p, 1.0); }'));
        gl.attachShader(p, sh(gl.FRAGMENT_SHADER, 'precision mediump float; varying vec2 uv; uniform sampler2D tex; uniform float o;' +
          'void main(){ vec4 c = texture2D(tex, uv); gl_FragColor = vec4(c.rgb, c.a * o); }'));
        gl.linkProgram(p);
        st.prog = p;
        const texture = () => {
          const t = gl.createTexture();
          gl.bindTexture(gl.TEXTURE_2D, t);
          for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]])
            gl.texParameteri(gl.TEXTURE_2D, k, v);
          return t;
        };
        st.tex = texture();
        hud.tex = texture(); hud.uploaded = 0;
        hud.pos = gl.createBuffer();
        hud.uv = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, hud.uv); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([0, 0, 1, 0, 0, 1, 1, 1]), gl.STATIC_DRAW);
        hud.idx = gl.createBuffer(); gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, hud.idx); gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array([0, 2, 1, 1, 2, 3]), gl.STATIC_DRAW);
      }

      // ---- Theater: a dark cinema room around the cinema screen, lit by the picture ----
      function roomSetup(gl) {
        const sh = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); return s; };
        const p = gl.createProgram();
        gl.attachShader(p, sh(gl.VERTEX_SHADER, 'attribute vec3 p; attribute vec3 n; attribute vec3 c; uniform mat4 P, V;' +
          'varying vec3 vp, vn, vc; void main(){ vp = p; vn = n; vc = c; gl_Position = P * V * vec4(p, 1.0); }'));
        gl.attachShader(p, sh(gl.FRAGMENT_SHADER, 'precision mediump float; varying vec3 vp, vn, vc; uniform vec3 L, Lp;' +
          'void main(){ vec3 d = Lp - vp; float k = abs(dot(normalize(vn), normalize(d))); float att = 3.0 / (1.0 + 0.06 * dot(d, d));' +
          'gl_FragColor = vec4(vc * (0.05 + L * k * att), 1.0); }'));
        gl.linkProgram(p);
        st.roomProg = p;
        // Boxes: [cx, cy, cz, w, h, d, r, g, b]. You sit at the origin; the screen is 4.5 m ahead.
        const boxes = [], F = -1.2, C = 3.2, X = 5, Z0 = -5, Z1 = 4;
        const wall = [0.16, 0.16, 0.17], floor = [0.14, 0.08, 0.08], seat = [0.2, 0.035, 0.045];
        boxes.push([0, F, (Z0 + Z1) / 2, 2 * X, 0.02, Z1 - Z0, ...floor], [0, C, (Z0 + Z1) / 2, 2 * X, 0.02, Z1 - Z0, ...wall],
                   [-X, (F + C) / 2, (Z0 + Z1) / 2, 0.02, C - F, Z1 - Z0, ...wall], [X, (F + C) / 2, (Z0 + Z1) / 2, 0.02, C - F, Z1 - Z0, ...wall],
                   [0, (F + C) / 2, Z0, 2 * X, C - F, 0.02, ...wall], [0, (F + C) / 2, Z1, 2 * X, C - F, 0.02, ...wall]);
        for (let row = 1; row <= 3; row++) for (let k = -4; k <= 4; k++) {
          const top = -0.2 - row * 0.1, h = top - F;            // seat backs just show below the screen
          boxes.push([k * 0.6 + (row % 2 ? 0 : 0.3), F + h / 2, -row * 1.15, 0.5, h, 0.12, ...seat]);
        }
        const pos = [], nor = [], col = [];
        for (const [cx, cy, cz, w, h, d, r, g, b] of boxes) {
          const x0 = cx - w / 2, x1 = cx + w / 2, y0 = cy - h / 2, y1 = cy + h / 2, z0 = cz - d / 2, z1 = cz + d / 2;
          const quad = (a, b2, c2, d2, n) => { for (const v of [a, b2, c2, a, c2, d2]) { pos.push(...v); nor.push(...n); col.push(r, g, b); } };
          quad([x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1], [0, 0, 1]);
          quad([x1, y0, z0], [x0, y0, z0], [x0, y1, z0], [x1, y1, z0], [0, 0, -1]);
          quad([x0, y1, z1], [x1, y1, z1], [x1, y1, z0], [x0, y1, z0], [0, 1, 0]);
          quad([x0, y0, z0], [x1, y0, z0], [x1, y0, z1], [x0, y0, z1], [0, -1, 0]);
          quad([x1, y0, z1], [x1, y0, z0], [x1, y1, z0], [x1, y1, z1], [1, 0, 0]);
          quad([x0, y0, z0], [x0, y0, z1], [x0, y1, z1], [x0, y1, z0], [-1, 0, 0]);
        }
        const buf = a => { const b = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, b); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(a), gl.STATIC_DRAW); return b; };
        st.room = { pos: buf(pos), nor: buf(nor), col: buf(col), n: pos.length / 3 };
      }

      // The screen's average color, a few times a second, so the room glows with the picture.
      const glowCanvas = document.createElement('canvas'); glowCanvas.width = glowCanvas.height = 4;
      function updateGlow(v) {
        const now = performance.now(); if (now - st.glowAt < 200) return; st.glowAt = now;
        try {
          const c = glowCanvas.getContext('2d', { willReadFrequently: true }); c.drawImage(v, 0, 0, 4, 4);
          const d = c.getImageData(0, 0, 4, 4).data; let r = 0, g = 0, b = 0;
          for (let i = 0; i < d.length; i += 4) { r += d[i]; g += d[i + 1]; b += d[i + 2]; }
          const n = d.length / 4 * 255; st.glow = st.glow.map((o, i) => o + ([r, g, b][i] / n - o) * 0.5);
        } catch (e) {}
      }

      function drawRoom(gl, view, V) {
        const p = st.roomProg, R = st.room;
        gl.useProgram(p);
        gl.uniformMatrix4fv(gl.getUniformLocation(p, 'P'), false, view.projectionMatrix);
        gl.uniformMatrix4fv(gl.getUniformLocation(p, 'V'), false, V);
        gl.uniform3fv(gl.getUniformLocation(p, 'L'), st.glow.map(x => 0.25 + x * 1.2));
        gl.uniform3f(gl.getUniformLocation(p, 'Lp'), 0, 0.1, -3.9);
        for (const [name, buf] of [['p', R.pos], ['n', R.nor], ['c', R.col]]) {
          const a = gl.getAttribLocation(p, name); gl.bindBuffer(gl.ARRAY_BUFFER, buf); gl.enableVertexAttribArray(a); gl.vertexAttribPointer(a, 3, gl.FLOAT, false, 0, 0);
        }
        gl.drawArrays(gl.TRIANGLES, 0, R.n);
        const ac = gl.getAttribLocation(p, 'c'), an = gl.getAttribLocation(p, 'n'); gl.disableVertexAttribArray(ac); gl.disableVertexAttribArray(an);
        gl.useProgram(st.prog);
      }

      function toggleTheater() {
        st.theater = !st.theater; hud.dirty = true;
        toast(st.theater ? (st.mode.proj === 'screen' ? 'Theater mode' : 'Theater mode (for the cinema screen layouts)') : 'Theater mode off');
      }

      // ---- Matrices (column-major) ----
      function mul(a, b) {
        const o = new Float32Array(16);
        for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) {
          let s = 0; for (let k = 0; k < 4; k++) s += a[k * 4 + r] * b[c * 4 + k]; o[c * 4 + r] = s;
        }
        return o;
      }
      const rotY = a => { const c = Math.cos(a), s = Math.sin(a); return new Float32Array([c, 0, -s, 0, 0, 1, 0, 0, s, 0, c, 0, 0, 0, 0, 1]); };
      const rotX = a => { const c = Math.cos(a), s = Math.sin(a); return new Float32Array([1, 0, 0, 0, 0, c, s, 0, 0, -s, c, 0, 0, 0, 0, 1]); };
      const IDENTITY = new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);

      // View matrix = inverse of the eye's pose, turned further by mouse dragging (look.yaw / look.pitch).
      // For spheres the eye stays at the center (no parallax: the picture is "infinitely" far); the
      // cinema screen keeps it for real depth.
      const look = { yaw: 0, pitch: 0 };
      function viewMatrix(m, keepPosition) {
        const r = [m[0], m[4], m[8], 0, m[1], m[5], m[9], 0, m[2], m[6], m[10], 0, 0, 0, 0, 1];
        if (keepPosition) {
          r[12] = -(m[0] * m[12] + m[1] * m[13] + m[2] * m[14]);
          r[13] = -(m[4] * m[12] + m[5] * m[13] + m[6] * m[14]);
          r[14] = -(m[8] * m[12] + m[9] * m[13] + m[10] * m[14]);
        }
        const v = new Float32Array(r);
        if (!look.yaw && !look.pitch) return v;
        return mul(v, mul(rotX(-look.pitch), rotY(-look.yaw)));
      }

      // ---- Control bar (like YouTube's), drawn on a 2D canvas and shown in front of you in both eyes ----
      const HW = 1600, HH = 760, BAR = 236;       // canvas size; the bar is the bottom BAR pixels, menus open above
      const hud = { canvas: null, ctx: null, tex: null, cx: HW / 2, cy: HH - 60, moved: 0, menu: null, rects: [],
                    dirty: true, drawnAt: 0, uploaded: 0, alpha: 0, pos: null, uv: null, idx: null, press: null };
      const QUALITY = { highres: '4320p  8K', hd2880: '2880p  5K', hd2160: '2160p  4K', hd1440: '1440p', hd1080: '1080p',
                        hd720: '720p', large: '480p', medium: '360p', small: '240p', tiny: '144p', auto: 'Auto' };
      const SPEEDS = [0.5, 0.75, 1, 1.25, 1.5, 2];
      const hudShown = () => !!st.video && (hud.menu || st.video.paused || performance.now() - hud.moved < 3000 || hud.press);

      function qualityNow() {
        try { const q = player().getPlaybackQuality(); return QUALITY[q] || q; } catch (e) { return ''; }
      }
      function qualities() {
        try { return (player().getAvailableQualityLevels() || []).filter(q => QUALITY[q]); } catch (e) { return []; }
      }
      function setQuality(q, quiet) {
        try {
          const p = player();
          p.setPlaybackQualityRange(q, q);
          if (p.setPlaybackQuality) p.setPlaybackQuality(q);
          if (!quiet) toast('Quality: ' + (QUALITY[q] || q));
        } catch (e) { toast("This video doesn't let the quality change"); }
      }
      function setSpeed(r) {
        try { const p = player(); if (p.setPlaybackRate) p.setPlaybackRate(r); else st.video.playbackRate = r; } catch (e) { st.video.playbackRate = r; }
        toast('Speed ' + r + '×');
      }
      const post = (type, extra = {}) => { try { return window.webkit.messageHandlers.sbsxr.postMessage(Object.assign({ type }, extra)).catch(() => {}); } catch (e) {} };

      function rr(c, x, y, w, h, r) { c.beginPath(); c.roundRect ? c.roundRect(x, y, w, h, r) : c.rect(x, y, w, h); }
      const inside = (r, x, y) => x >= r.x && x <= r.x + r.w && y >= r.y && y <= r.y + r.h;

      function drawHud() {
        if (!hud.canvas) { hud.canvas = document.createElement('canvas'); hud.canvas.width = HW; hud.canvas.height = HH; hud.ctx = hud.canvas.getContext('2d'); }
        const c = hud.ctx, v = st.video, top = HH - BAR, rects = [];
        c.clearRect(0, 0, HW, HH);
        const font = (size, weight = 500) => { c.font = weight + ' ' + size + 'px -apple-system, "SF Pro Text", "Helvetica Neue", sans-serif'; };
        c.textBaseline = 'middle';

        // Bar
        rr(c, 0, top, HW, BAR, 34); c.fillStyle = 'rgba(16,16,20,0.86)'; c.fill();
        let title = '';
        try { const r = player().getPlayerResponse(); title = r && r.videoDetails ? r.videoDetails.title : ''; } catch (e) {}
        title = title || document.title.replace(/ - YouTube$/, '');
        // Time on the right of the title row
        const dur0 = st.video.duration || 0, cur0 = hud.press && hud.press.id === 'seek' ? hud.scrub : st.video.currentTime;
        const time = fmt(cur0) + ' / ' + fmt(dur0);
        font(30, 500); c.fillStyle = 'rgba(255,255,255,0.85)'; c.textAlign = 'right';
        c.fillText(time, HW - 40, top + 40); c.textAlign = 'left';
        const tw = c.measureText(time).width + 40;
        font(30, 600); c.fillStyle = '#fff';
        let t = title; while (t.length > 4 && c.measureText(t).width > HW - 80 - tw) t = t.slice(0, -2);
        c.fillText(t === title ? t : t + '…', 40, top + 40);

        // Seek bar
        const sx = 40, sw = HW - 80, sy = top + 88, dur = v.duration || 0, cur = hud.press && hud.press.id === 'seek' ? hud.scrub : v.currentTime;
        rr(c, sx, sy - 5, sw, 10, 5); c.fillStyle = 'rgba(255,255,255,0.22)'; c.fill();
        try { if (dur && v.buffered.length) { const b = v.buffered.end(v.buffered.length - 1) / dur; rr(c, sx, sy - 5, sw * Math.min(1, b), 10, 5); c.fillStyle = 'rgba(255,255,255,0.4)'; c.fill(); } } catch (e) {}
        const f = dur ? Math.min(1, cur / dur) : 0;
        rr(c, sx, sy - 5, sw * f, 10, 5); c.fillStyle = '#ff2d2d'; c.fill();
        c.beginPath(); c.arc(sx + sw * f, sy, 13, 0, 7); c.fill();
        rects.push({ id: 'seek', x: sx - 10, y: sy - 26, w: sw + 20, h: 52 });

        // Buttons
        const by = top + 136, bh = 72;
        const button = (id, label, x, opts = {}) => {
          font(opts.size || 30, 600);
          const w = opts.w || c.measureText(label).width + 44, r = { id, x: opts.right ? x - w : x, y: by, w, h: bh };
          const hot = inside(r, hud.cx, hud.cy) || (hud.menu && hud.menu.id === id);
          rr(c, r.x, r.y, r.w, r.h, 20); c.fillStyle = hot ? 'rgba(255,255,255,0.28)' : 'rgba(255,255,255,0.1)'; c.fill();
          c.fillStyle = '#fff'; c.textAlign = 'center'; c.fillText(label, r.x + r.w / 2, r.y + r.h / 2 + 1); c.textAlign = 'left';
          rects.push(r); return r;
        };
        let x = 40;
        const bk = button('back', '↺ 10', x); x = bk.x + bk.w + 12;
        const pr = button('play', v.paused ? '▶' : '❚❚', x, { w: 96, size: 34 }); x = pr.x + pr.w + 12;
        const fw = button('fwd', '10 ↻', x); x = fw.x + fw.w + 12;
        const nx = button('next', 'Next ⏭', x); x = nx.x + nx.w + 12;
        const th = button('theater', st.theater ? '🎬 Theater ✓' : '🎬 Theater', x);

        let rx = HW - 40;
        const ex = button('exit', 'Exit VR', rx, { right: true }); rx = ex.x - 12;
        const zi = button('zoomin', '+', rx, { right: true, w: 72, size: 38 }); rx = zi.x - 6;
        const zo = button('zoomout', '−', rx, { right: true, w: 72, size: 38 }); rx = zo.x - 12;
        const rc = button('recenter', 'Recenter', rx, { right: true }); rx = rc.x - 12;
        const ly = button('layout', st.mode.name.replace('Cinema screen', 'Screen').replace(' side-by-side', ' SBS').replace(' top-bottom', ' TB').replace(' (flat map)', ' flat'), rx, { right: true }); rx = ly.x - 12;
        const sp = button('speed', (v.playbackRate || 1) + '×', rx, { right: true }); rx = sp.x - 12;
        button('quality', '⚙ ' + (qualityNow() || 'Quality'), rx, { right: true });

        // Open menu above its button
        if (hud.menu) {
          const m = hud.menu, anchor = rects.find(r => r.id === m.id), ih = 60;
          font(30, 500);
          const w = Math.max(260, ...m.items.map(i => c.measureText(i.label).width + 90));
          const h = m.items.length * ih + 20 + (m.title ? 50 : 0);
          const mx = Math.min(HW - w, Math.max(0, anchor.x + anchor.w - w)), my = Math.max(0, top - 14 - h);
          rr(c, mx, my, w, h, 26); c.fillStyle = 'rgba(28,28,34,0.95)'; c.fill();
          let iy = my + 10;
          if (m.title) { font(24, 600); c.fillStyle = 'rgba(255,255,255,0.55)'; c.fillText(m.title, mx + 28, iy + 25); iy += 50; }
          for (const it of m.items) {
            const r = { id: 'item', item: it, x: mx + 8, y: iy, w: w - 16, h: ih };
            if (inside(r, hud.cx, hud.cy)) { rr(c, r.x, r.y, r.w, r.h, 16); c.fillStyle = 'rgba(255,255,255,0.16)'; c.fill(); }
            font(30, it.on ? 700 : 500); c.fillStyle = '#fff';
            if (it.on) c.fillText('✓', r.x + 18, r.y + ih / 2 + 1);
            c.fillText(it.label, r.x + 58, r.y + ih / 2 + 1);
            rects.unshift(r); iy += ih;
          }
        }

        // Pointer
        c.beginPath(); c.arc(hud.cx, hud.cy, 14, 0, 7);
        c.fillStyle = 'rgba(255,255,255,0.95)'; c.fill(); c.lineWidth = 4; c.strokeStyle = 'rgba(0,0,0,0.7)'; c.stroke();
        hud.rects = rects; hud.dirty = false; hud.drawnAt = performance.now();
      }

      function openMenu(id) {
        if (hud.menu && hud.menu.id === id) { hud.menu = null; return; }
        const v = st.video;
        let items = [], title = '';
        if (id === 'quality') {
          let cur = ''; try { cur = player().getPlaybackQuality(); } catch (e) {}
          items = qualities().map(q => ({ label: QUALITY[q], on: q === cur, run: () => setQuality(q) }));
          title = 'Stream now: ' + v.videoWidth + '×' + v.videoHeight;
          if (!items.length) items = [{ label: 'Not available for this video', run: () => {} }];
        } else if (id === 'speed') {
          items = SPEEDS.map(r => ({ label: r === 1 ? 'Normal' : r + '×', on: r === (v.playbackRate || 1), run: () => setSpeed(r) }));
        } else if (id === 'layout') {
          items = MODES.map(m => ({ label: m.name, on: m === st.mode, run: () => { st.mode = m; st.chosen = true; toast('Layout: ' + m.name); } }));
        }
        hud.menu = { id, items, title };
      }

      function act(r) {
        const v = st.video;
        if (r.id === 'item') { hud.menu = null; r.item.run(); return; }
        if (['quality', 'speed', 'layout'].includes(r.id)) { openMenu(r.id); return; }
        hud.menu = null;
        if (r.id === 'play') togglePlay();
        else if (r.id === 'back') seek(-10);
        else if (r.id === 'fwd') seek(10);
        else if (r.id === 'next') { try { player().nextVideo(); toast('Next video'); } catch (e) {} }
        else if (r.id === 'theater') toggleTheater();
        else if (r.id === 'recenter') { look.yaw = look.pitch = 0; post('recenter'); toast('Recentered'); }
        else if (r.id === 'zoomin') post('zoom', { factor: 1.25 });
        else if (r.id === 'zoomout') post('zoom', { factor: 0.8 });
        else if (r.id === 'exit') { if (st.session) st.session.end(); }
      }

      // Bar placement in each eye's own space: 1.5 m away, 86% of the view wide, near the bottom.
      // Sized from the projection, so it stays the same size on the glasses at any zoom.
      function drawHudQuad(gl, p, view, aP, aT) {
        const P = view.projectionMatrix, d = 1.5, hw = d / P[0], hh = d / P[5];
        const w = 1.72 * hw, h = w * HH / HW, x0 = -w / 2 + (view.eye === 'right' ? -0.032 : 0.032), y0 = -hh * 0.94 + h;
        gl.bindBuffer(gl.ARRAY_BUFFER, hud.pos);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([x0, y0, -d, x0 + w, y0, -d, x0, y0 - h, -d, x0 + w, y0 - h, -d]), gl.DYNAMIC_DRAW);
        gl.vertexAttribPointer(aP, 3, gl.FLOAT, false, 0, 0);
        gl.bindBuffer(gl.ARRAY_BUFFER, hud.uv); gl.vertexAttribPointer(aT, 2, gl.FLOAT, false, 0, 0);
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, hud.idx);
        gl.uniformMatrix4fv(gl.getUniformLocation(p, 'V'), false, IDENTITY);
        gl.uniform1f(gl.getUniformLocation(p, 'o'), hud.alpha);
        gl.drawElements(gl.TRIANGLES, 6, gl.UNSIGNED_SHORT, 0);
      }

      let lastUpload = -1;
      const stats = { frames: 0, uploads: 0, uploadMs: 0, since: performance.now() };
      function onFrame(t, frame) {
        const s = st.session; if (!s) return;
        s.requestAnimationFrame(onFrame);
        stats.frames++;
        const gl = st.gl, layer = s.renderState.baseLayer, pose = frame.getViewerPose(st.ref);
        if (!pose || !layer) return;
        const v = st.video;
        if (!v || !v.isConnected) { st.video = videoEl(); return; }
        gl.bindFramebuffer(gl.FRAMEBUFFER, layer.framebuffer);
        gl.clearColor(0, 0, 0, 1);
        gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
        if (v.readyState < 2 || !v.videoWidth) return;
        gl.bindTexture(gl.TEXTURE_2D, st.tex);
        if (v.currentTime !== lastUpload) {
          const t0 = performance.now();
          try { gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, v); lastUpload = v.currentTime; } catch (e) {}
          stats.uploads++; stats.uploadMs += performance.now() - t0;
        }
        // Control bar: fades in when the mouse moves or the video is paused, out 3 s after.
        hud.alpha += ((hudShown() ? 1 : 0) - hud.alpha) * 0.2;
        if (hud.alpha < 0.01) { hud.alpha = 0; if (!hudShown()) hud.menu = null; }
        const showBar = hud.alpha > 0;
        if (showBar && (hud.dirty || performance.now() - hud.drawnAt > 250)) {
          drawHud();
          gl.bindTexture(gl.TEXTURE_2D, hud.tex);
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, hud.canvas);
        }
        const p = st.prog, ms = meshes(), screen = st.mode.proj === 'screen';
        const room = screen && st.theater;
        if (room) { if (!st.room) roomSetup(gl); updateGlow(v); }
        gl.useProgram(p);
        gl.disable(gl.CULL_FACE); gl.disable(gl.DEPTH_TEST);
        gl.enable(gl.BLEND); gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
        const aP = gl.getAttribLocation(p, 'p'), aT = gl.getAttribLocation(p, 't');
        for (const view of pose.views) {
          const vp = layer.getViewport(view), m = ms[view.eye === 'right' ? 1 : 0];
          gl.viewport(vp.x, vp.y, vp.width, vp.height);
          const V = viewMatrix(view.transform.matrix, screen);
          if (room) drawRoom(gl, view, V);
          gl.uniformMatrix4fv(gl.getUniformLocation(p, 'P'), false, view.projectionMatrix);
          gl.uniformMatrix4fv(gl.getUniformLocation(p, 'V'), false, V);
          gl.uniform1f(gl.getUniformLocation(p, 'o'), 1);
          gl.bindTexture(gl.TEXTURE_2D, st.tex);
          gl.bindBuffer(gl.ARRAY_BUFFER, m.pos); gl.enableVertexAttribArray(aP); gl.vertexAttribPointer(aP, 3, gl.FLOAT, false, 0, 0);
          gl.bindBuffer(gl.ARRAY_BUFFER, m.uv); gl.enableVertexAttribArray(aT); gl.vertexAttribPointer(aT, 2, gl.FLOAT, false, 0, 0);
          gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, m.idx);
          gl.drawElements(gl.TRIANGLES, m.n, m.type, 0);
          if (showBar) { gl.bindTexture(gl.TEXTURE_2D, hud.tex); drawHudQuad(gl, p, view, aP, aT); }
        }
      }

      // ---- Video controls while in VR (YouTube's own keys can't reach the hidden player) ----
      const fmt = s => { s = Math.max(0, Math.floor(s || 0)); const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, x = s % 60;
        return (h ? h + ':' + String(m).padStart(2, '0') : m) + ':' + String(x).padStart(2, '0'); };
      const status = () => fmt(st.video.currentTime) + ' / ' + fmt(st.video.duration);
      function togglePlay() {
        const v = st.video; if (!v) return;
        if (v.paused) { v.play(); toast('▶︎  ' + status()); } else { v.pause(); toast('❚❚  ' + status()); }
        hud.dirty = true;
      }
      function seek(d) { const v = st.video; if (!v) return; v.currentTime = Math.max(0, Math.min((v.duration || 1e9) - 1, v.currentTime + d)); toast(status()); hud.dirty = true; }
      function onKey(e) {
        if (!st.session) return;
        const k = e.code;
        const handled = ['Space', 'KeyK', 'ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown', 'KeyJ', 'KeyL', 'KeyN', 'KeyV', 'KeyC', 'KeyQ'].includes(k);
        if (!handled) return;
        e.preventDefault(); e.stopImmediatePropagation();
        if (e.type !== 'keydown') return;
        if (k === 'Space' || k === 'KeyK') togglePlay();
        else if (k === 'ArrowLeft') seek(-10);
        else if (k === 'ArrowRight') seek(10);
        else if (k === 'KeyJ') seek(-10);
        else if (k === 'KeyL') seek(10);
        else if (k === 'ArrowDown') seek(-60);
        else if (k === 'ArrowUp') seek(60);
        else if (k === 'KeyN') { try { player().nextVideo(); toast('Next video'); } catch (err) {} }
        else if (k === 'KeyV') cycle();
        else if (k === 'KeyQ') { hud.moved = performance.now(); openMenu('quality'); hud.dirty = true; }   // Q: quality menu
        else if (k === 'KeyC') toggleTheater();                                                            // C: theater
      }
      // Registered before the VR session exists, so these keys reach us before the hand controllers.
      window.addEventListener('keydown', onKey, true);
      window.addEventListener('keyup', onKey, true);

      // ---- Mouse: move = pointer on the control bar, click = press a button (or play/pause),
      // drag = turn the view (look around a 360° video without turning your head). Taken before the
      // generic VR hand controllers see it.
      const drag = { down: false, x: 0, y: 0, moved: 0 };
      function onMouse(e) {
        if (!st.session || e.button > 0 && e.type !== 'mousemove') return;
        e.preventDefault(); e.stopImmediatePropagation();
        const mx = e.movementX || 0, my = e.movementY || 0;
        if (e.type === 'mousedown') {
          drag.down = true; drag.moved = 0;
          const hit = hud.alpha > 0.5 ? hud.rects.find(r => inside(r, hud.cx, hud.cy)) : null;
          hud.press = hit || null;
          if (hit && hit.id === 'seek') hud.scrub = scrubTime();
        } else if (e.type === 'mousemove') {
          if (drag.down) drag.moved += Math.abs(mx) + Math.abs(my);
          if (drag.down && hud.press && hud.press.id === 'seek') {        // scrubbing along the seek bar
            hud.cx = Math.max(0, Math.min(HW, hud.cx + mx * 1.6)); hud.scrub = scrubTime(); hud.dirty = true;
          } else if (drag.down && !hud.press) {                            // turning the view
            if (drag.moved > 6) {
              const k = 0.0035 * (st.mode.proj === 'screen' ? 0.5 : 1);
              look.yaw += mx * k;
              look.pitch = Math.max(-1.45, Math.min(1.45, look.pitch + my * k));
            }
          } else if (!drag.down) {                                         // moving the pointer
            hud.cx = Math.max(0, Math.min(HW, hud.cx + mx * 1.6));
            hud.cy = Math.max(0, Math.min(HH, hud.cy + my * 1.6));
            hud.moved = performance.now(); hud.dirty = true;
          }
        } else if (e.type === 'mouseup' && drag.down) {
          drag.down = false;
          const r = hud.press; hud.press = null;
          if (r && r.id === 'seek') { st.video.currentTime = hud.scrub; hud.dirty = true; hud.moved = performance.now(); return; }
          if (drag.moved > 6) return;                                       // it was a drag
          if (r) { act(r); hud.moved = performance.now(); hud.dirty = true; return; }
          if (hud.menu) { hud.menu = null; hud.dirty = true; return; }      // click outside a menu closes it
          togglePlay(); hud.moved = performance.now();
        } else if (e.type === 'dblclick') {
          look.yaw = look.pitch = 0; toast('View reset');
        }
      }
      function scrubTime() {
        const v = st.video, f = Math.max(0, Math.min(1, (hud.cx - 40) / (HW - 80)));
        return (v.duration || 0) * f;
      }
      for (const type of ['mousedown', 'mousemove', 'mouseup', 'dblclick', 'click'])
        window.addEventListener(type, e => type === 'click' ? (st.session && (e.preventDefault(), e.stopImmediatePropagation())) : onMouse(e), true);

      // ---- Phone controller: point at the control bar, trigger = click, A = play/pause, B = layout,
      // thumbstick ← → = 10 s, ↑ ↓ = zoom, grip = recenter, menu = exit.
      let padPrev = 0, padStick = [0, 0];
      function pad(yaw, pitch, bits, sx, sy) {
        if (!st.session) return;
        const nx = Math.max(0, Math.min(HW, HW / 2 - yaw * HW / 0.9));
        const ny = Math.max(0, Math.min(HH, (HH - 64) - pitch * HH / 0.55));
        if (Math.abs(nx - hud.cx) + Math.abs(ny - hud.cy) > 6) { hud.moved = performance.now(); hud.dirty = true; }
        hud.cx = nx; hud.cy = ny;
        const down = bits & ~padPrev; padPrev = bits;
        if (down & 1) {
          hud.moved = performance.now();
          const hit = hud.alpha > 0.5 ? hud.rects.find(r => inside(r, hud.cx, hud.cy)) : null;
          if (hit && hit.id === 'seek') { st.video.currentTime = (st.video.duration || 0) * Math.max(0, Math.min(1, (hud.cx - 40) / (HW - 80))); }
          else if (hit) act(hit);
          else if (hud.menu) hud.menu = null;
          else togglePlay();
          hud.dirty = true;
        }
        if (down & 4) togglePlay();
        if (down & 8) cycle();
        if (down & 2) { look.yaw = look.pitch = 0; post('recenter'); toast('Recentered'); }
        if (down & 16) { if (st.session) st.session.end(); }
        const s = [Math.abs(sx) > 0.7 ? Math.sign(sx) : 0, Math.abs(sy) > 0.7 ? Math.sign(sy) : 0];
        if (s[0] && s[0] !== padStick[0]) seek(10 * s[0]);
        if (s[1] && s[1] !== padStick[1]) post('zoom', { factor: s[1] < 0 ? 1.15 : 1 / 1.15 });
        padStick = s;
      }

      function cycle() {
        const i = MODES.indexOf(st.mode);
        st.mode = MODES[(i + 1) % MODES.length];
        st.chosen = true; hud.dirty = true;
        toast('Layout: ' + st.mode.name + '   (V to change)');
        return st.mode.name;
      }

      // YouTube picks the stream by the player's size on the page, so a normal-sized player gets 720p or
      // 1080p. While in VR the player fills the window (hidden behind the VR view) and asks for the best
      // quality the video has — 4K for a 4K video on the glasses' 3840-wide screen.
      let savedStyle = null;
      function bigPlayer(on) {
        const p = player(); if (!p) return;
        if (on) {
          if (savedStyle === null) savedStyle = p.getAttribute('style') || '';
          Object.assign(p.style, { position: 'fixed', left: '0', top: '0', width: '100vw', height: '100vh', zIndex: '2147483646' });
          window.dispatchEvent(new Event('resize'));
          setTimeout(() => setQuality(bestQuality(), true), 300);
        } else if (savedStyle !== null) {
          p.setAttribute('style', savedStyle); savedStyle = null;
          window.dispatchEvent(new Event('resize'));
          try { p.setPlaybackQualityRange('auto', 'auto'); } catch (e) {}
        }
      }
      const bestQuality = () => qualities().filter(q => q !== 'auto')[0] || 'auto';

      async function start(opts = {}) {
        st.theater = !!opts.theater;
        if (st.session) return 'already';
        st.video = videoEl();
        if (!st.video) { toast('Open a video first'); return 'no video'; }
        bigPlayer(true);
        st.mode = MODES.find(m => m.id === detect());
        st.chosen = false;
        look.yaw = look.pitch = 0; hud.menu = null; hud.moved = performance.now();
        const canvas = document.createElement('canvas');
        const gl = canvas.getContext('webgl', { xrCompatible: true, antialias: true, alpha: false });
        if (!gl) { toast("WebGL isn't available"); return 'no webgl'; }
        st.gl = gl; st.meshes = {}; st.room = null;
        setup(gl);
        let s;
        try { s = await navigator.xr.requestSession('immersive-vr'); }
        catch (e) { toast('VR didn\'t start: ' + e.message); return 'failed'; }
        st.session = s;
        s.updateRenderState({ baseLayer: new XRWebGLLayer(s, gl) });
        st.ref = await s.requestReferenceSpace('local');
        s.addEventListener('end', () => { st.session = null; st.gl = null; st.meshes = {}; st.room = null; hud.menu = null; bigPlayer(false); });
        if (st.video.paused) st.video.play().catch(() => {});
        s.requestAnimationFrame(onFrame);
        setTimeout(() => toast(st.mode.name + '   ·   move the mouse for controls · drag to look around · Esc exit'), 1500);
        // The player may switch to a better stream (another shape) once it's full screen: re-check the layout.
        const recheck = setInterval(() => {
          if (!st.session) return clearInterval(recheck);
          if (!st.chosen) { const id = detect(); if (id !== st.mode.id) st.mode = MODES.find(m => m.id === id); }
        }, 2000);
        return st.mode.name;
      }

      window.__sbsytvr = { start, cycle, togglePlay, pad, recenter() { look.yaw = look.pitch = 0; },
                           get active() { return !!st.session; }, get mode() { return st.mode && st.mode.name; },
                           // Frames drawn, video frames uploaded, and average upload time since the last call.
                           stats() { const now = performance.now(), d = (now - stats.since) / 1000, v = st.video;
                             const r = { fps: +(stats.frames / d).toFixed(1), videoFps: +(stats.uploads / d).toFixed(1),
                                         uploadMs: +(stats.uploadMs / Math.max(1, stats.uploads)).toFixed(2),
                                         stream: v ? v.videoWidth + 'x' + v.videoHeight : '', quality: qualityNow() };
                             Object.assign(stats, { frames: 0, uploads: 0, uploadMs: 0, since: now }); return r; },
                           _test: { hud, look, drawHud, openMenu, act, detect, setMode(id) { st.mode = MODES.find(m => m.id === id); st.chosen = true; } } };
    })();
    """#
}
