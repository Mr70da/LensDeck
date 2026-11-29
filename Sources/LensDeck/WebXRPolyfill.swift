import Foundation

/// A WebXR Device API implementation injected into every page of the in-app browser
/// (WebKit on the Mac has no `navigator.xr`). `immersive-vr` sessions draw into the page's own
/// WebGL canvas, stretched over the whole window: left eye on the left half, right eye on the right,
/// which is exactly what the glasses show in 3D mode. Head orientation comes from the app
/// (`__sbsxr.setPose`), a mouse click is a "select" from a gaze pointer.
/// Talks to the app through the `sbsxr` message handler: "start" (app answers once the glasses are
/// in 3D full screen) and "end".
enum WebXRPolyfill {
    static let source = #"""
    (() => {
      if (window.__sbsxr) return;
      const native = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.sbsxr;
      if (!native) return;

      // RayNeo Air 4 Pro: ~46° diagonal per eye -> ~23.5° vertical; 64 mm between the eyes.
      const FOVY = 23.5 * Math.PI / 180, FLOOR_HEIGHT = 1.6;
      let IPD = 0.064;               // eye distance in meters, set by the app ([ and ] in VR)
      let headPose = [0, 0, 0, 1];   // quaternion x y z w, written by the app every frame
      let zoom = 1;                  // > 1 zooms in (narrower field of view), set by the app
      let active = null;

      // ---- 4x4 column-major math ----
      function fromQuatPos(q, p) {
        const [x, y, z, w] = q, x2 = x + x, y2 = y + y, z2 = z + z;
        const xx = x * x2, xy = x * y2, xz = x * z2, yy = y * y2, yz = y * z2, zz = z * z2, wx = w * x2, wy = w * y2, wz = w * z2;
        return new Float32Array([1 - (yy + zz), xy + wz, xz - wy, 0, xy - wz, 1 - (xx + zz), yz + wx, 0,
                                 xz + wy, yz - wx, 1 - (xx + yy), 0, p[0], p[1], p[2], 1]);
      }
      function mul(a, b) {
        const o = new Float32Array(16);
        for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) {
          let s = 0; for (let k = 0; k < 4; k++) s += a[k * 4 + r] * b[c * 4 + k]; o[c * 4 + r] = s;
        }
        return o;
      }
      function invertRigid(m) {   // rotation + translation only
        const o = new Float32Array(16);
        for (let r = 0; r < 3; r++) for (let c = 0; c < 3; c++) o[c * 4 + r] = m[r * 4 + c];
        for (let r = 0; r < 3; r++) o[12 + r] = -(o[r] * m[12] + o[4 + r] * m[13] + o[8 + r] * m[14]);
        o[15] = 1; return o;
      }
      const translation = (x, y, z) => fromQuatPos([0, 0, 0, 1], [x, y, z]);
      function quatFromMat(m) {
        const t = m[0] + m[5] + m[10]; let x, y, z, w;
        if (t > 0) { const s = Math.sqrt(t + 1) * 2; w = s / 4; x = (m[6] - m[9]) / s; y = (m[8] - m[2]) / s; z = (m[1] - m[4]) / s; }
        else if (m[0] > m[5] && m[0] > m[10]) { const s = Math.sqrt(1 + m[0] - m[5] - m[10]) * 2; w = (m[6] - m[9]) / s; x = s / 4; y = (m[4] + m[1]) / s; z = (m[8] + m[2]) / s; }
        else if (m[5] > m[10]) { const s = Math.sqrt(1 + m[5] - m[0] - m[10]) * 2; w = (m[8] - m[2]) / s; x = (m[4] + m[1]) / s; y = s / 4; z = (m[9] + m[6]) / s; }
        else { const s = Math.sqrt(1 + m[10] - m[0] - m[5]) * 2; w = (m[1] - m[4]) / s; x = (m[8] + m[2]) / s; y = (m[9] + m[6]) / s; z = s / 4; }
        return [x, y, z, w];
      }
      function perspective(fovy, aspect, near, far) {
        const f = 1 / Math.tan(fovy / 2), nf = 1 / (near - far), o = new Float32Array(16);
        o[0] = f / aspect; o[5] = f; o[10] = (far + near) * nf; o[11] = -1; o[14] = 2 * far * near * nf; return o;
      }

      // ---- WebXR types ----
      class XRRigidTransform {
        constructor(position = {}, orientation = {}) {
          const p = [position.x || 0, position.y || 0, position.z || 0];
          let q = [orientation.x || 0, orientation.y || 0, orientation.z || 0, orientation.w === undefined ? 1 : orientation.w];
          const n = Math.hypot(...q) || 1; q = q.map(v => v / n);
          this.position = new DOMPointReadOnly(p[0], p[1], p[2], 1);
          this.orientation = new DOMPointReadOnly(q[0], q[1], q[2], q[3]);
          this.matrix = fromQuatPos(q, p);
        }
        get inverse() { return XRRigidTransform._fromMatrix(invertRigid(this.matrix)); }
        static _fromMatrix(m) {
          const q = quatFromMat(m), t = new XRRigidTransform({ x: m[12], y: m[13], z: m[14] }, { x: q[0], y: q[1], z: q[2], w: q[3] });
          t.matrix = new Float32Array(m); return t;
        }
      }
      class XRSpace extends EventTarget { constructor(toOrigin) { super(); this._toOrigin = toOrigin; } }
      class XRReferenceSpace extends XRSpace {
        getOffsetReferenceSpace(t) { const base = this._toOrigin; return new XRReferenceSpace(() => mul(base(), t.matrix)); }
      }
      const viewerToOrigin = () => fromQuatPos(headPose, [0, 0, 0]);
      const viewerSpace = new XRReferenceSpace(viewerToOrigin);

      class XRPose { constructor(transform) { this.transform = transform; this.emulatedPosition = true; this.linearVelocity = null; this.angularVelocity = null; } }
      class XRView {
        constructor(eye, transform, projectionMatrix) { this.eye = eye; this.transform = transform; this.projectionMatrix = projectionMatrix; this.recommendedViewportScale = null; }
        requestViewportScale() {}
      }
      class XRViewerPose extends XRPose { constructor(transform, views) { super(transform); this.views = views; } }

      class XRFrame {
        constructor(session, time) { this.session = session; this.predictedDisplayTime = time; }
        getPose(space, base) {
          if (!space || !base) return null;
          return new XRPose(XRRigidTransform._fromMatrix(mul(invertRigid(base._toOrigin()), space._toOrigin())));
        }
        getViewerPose(base) {
          const viewer = viewerToOrigin(), toBase = invertRigid(base._toOrigin()), s = this.session;
          const layer = s.renderState.baseLayer, gl = layer && layer.context;
          const aspect = gl ? (gl.drawingBufferWidth / 2) / gl.drawingBufferHeight : 16 / 9;
          const fovy = 2 * Math.atan(Math.tan(FOVY / 2) / zoom);
          const proj = perspective(fovy, aspect, s.renderState.depthNear, s.renderState.depthFar);
          // IPD also slides each eye's picture sideways (wider IPD = pictures further apart), like the IPD
          // setting of display glasses, so it lines up with your pupils. 64 mm = centered; 4 px per mm.
          const eyeWidth = gl ? gl.drawingBufferWidth / 2 : 1920;
          const shift = 2 * ((IPD - 0.064) * 1000 * 4) / eyeWidth;   // in NDC
          const views = [['left', -IPD / 2, 1], ['right', IPD / 2, -1]].map(([eye, dx, dir]) => {
            const p = new Float32Array(proj); p[8] = dir * shift;
            return new XRView(eye, XRRigidTransform._fromMatrix(mul(toBase, mul(viewer, translation(dx, 0, 0)))), p);
          });
          return new XRViewerPose(XRRigidTransform._fromMatrix(mul(toBase, viewer)), views);
        }
        getJointPose() { return null; }
        fillPoses() { return false; }
        fillJointRadii() { return false; }
      }

      class XRWebGLLayer {
        constructor(session, context, init = {}) {
          this.session = session; this.context = context; this.antialias = init.antialias !== false;
          this.ignoreDepthValues = false; this.framebuffer = null; this.fixedFoveation = null;
          session._attachCanvas(context.canvas);
        }
        get framebufferWidth() { return this.context.drawingBufferWidth; }
        get framebufferHeight() { return this.context.drawingBufferHeight; }
        getViewport(view) {
          const w = this.framebufferWidth, h = this.framebufferHeight;
          return { x: view.eye === 'right' ? Math.floor(w / 2) : 0, y: 0, width: Math.floor(w / 2), height: h };
        }
        static getNativeFramebufferScaleFactor() { return 1; }
      }

      // ---- Two hand controllers driven by mouse and keyboard ----
      // The mouse aims the active hand (Tab switches). Hands sit in front of the body (head yaw only,
      // so looking down doesn't swing them). Gamepads follow the 'xr-standard' layout:
      // buttons [trigger, squeeze, touchpad, thumbstick, A/X, B/Y], axes [touch x, touch y, stick x, stick y].
      const rotY = a => [0, Math.sin(a / 2), 0, Math.cos(a / 2)];
      const rotX = a => [Math.sin(a / 2), 0, 0, Math.cos(a / 2)];
      function bodyToOrigin() {
        const m = viewerToOrigin(), yaw = Math.atan2(-m[8], m[10]);   // heading of the head's -z axis
        return fromQuatPos(rotY(-yaw), [0, 0, 0]);
      }
      function quatFromTo(a, b) {   // shortest rotation taking unit vector a to b
        const n = Math.hypot(...b), v = b.map(c => c / n);
        const c = [a[1] * v[2] - a[2] * v[1], a[2] * v[0] - a[0] * v[2], a[0] * v[1] - a[1] * v[0]];
        const q = [c[0], c[1], c[2], 1 + a[0] * v[0] + a[1] * v[1] + a[2] * v[2]], m = Math.hypot(...q);
        return q.map(x => x / m);
      }
      const quatConj = q => [-q[0], -q[1], -q[2], q[3]];
      function makeHand(handedness, x) {
        // The glasses only show ~23° vertically, so the hands sit just below and beside the center of
        // view (a real headset would put them at your hips, out of sight here).
        const hand = { yaw: 0, pitch: 0.1, offset: [x, -0.12, -0.6] };
        const toOrigin = () => mul(bodyToOrigin(), mul(fromQuatPos([0, 0, 0, 1], hand.offset),
                                                       mul(fromQuatPos(rotY(hand.yaw), [0, 0, 0]), fromQuatPos(rotX(hand.pitch), [0, 0, 0]))));
        // On a real Touch controller the laser (target ray) points ~37° below the handle (grip). Sites that
        // know the controller (A-Frame, …) re-derive the laser from the grip using that angle, so the grip
        // must be tilted the same way or their laser misses what the mouse aims at.
        const r = handedness === 'right' ? [-0.124, -0.594, -0.795] : [0.124, -0.594, -0.795];   // laser in grip space
        const rayToGrip = quatConj(quatFromTo([0, 0, -1], r));
        const gripToOrigin = () => mul(toOrigin(), fromQuatPos(rayToGrip, [0, 0, 0]));
        const button = () => ({ pressed: false, touched: false, value: 0 });
        hand.source = {
          handedness, targetRayMode: 'tracked-pointer', hand: null,
          targetRaySpace: new XRSpace(toOrigin), gripSpace: new XRSpace(gripToOrigin),
          profiles: ['oculus-touch-v3', 'oculus-touch-v2', 'oculus-touch', 'generic-trigger-squeeze-thumbstick'],
          gamepad: { id: '', index: -1, connected: true, mapping: 'xr-standard', timestamp: performance.now(),
                     axes: [0, 0, 0, 0], buttons: [button(), button(), button(), button(), button(), button()],
                     // Vibration goes to the phone when it's the controller (LensDeck's phone controller).
                     hapticActuators: [{ type: 'vibration', pulse: (value, ms) => { native.postMessage({ type: 'haptic', ms: Math.round(ms || 0), value: value || 0 }).catch(() => {}); return Promise.resolve(true); } }] },
        };
        return hand;
      }
      const hands = { left: makeHand('left', -0.16), right: makeHand('right', 0.16) };
      let activeHand = 'right';
      const allSources = () => [hands.left.source, hands.right.source];

      function fire(target, type, props = {}) {
        const ev = new Event(type); Object.assign(ev, props);
        target.dispatchEvent(ev);
        const h = target['on' + type]; if (typeof h === 'function') h.call(target, ev);
      }

      class XRSession extends EventTarget {
        constructor(mode) {
          super();
          this.mode = mode;
          this.renderState = { baseLayer: null, depthNear: 0.1, depthFar: 1000, inlineVerticalFieldOfView: null, layers: undefined };
          this.inputSources = allSources();
          this.environmentBlendMode = 'opaque'; this.interactionMode = 'world-space'; this.visibilityState = 'visible';
          this.enabledFeatures = ['viewer', 'local', 'local-floor']; this.supportedFrameRates = null; this.frameRate = undefined;
          this._callbacks = new Map(); this._nextId = 0; this._raf = 0; this._timer = 0; this._ended = false; this._canvas = null; this._saved = null;
          // Left click = trigger (select), right click = grip (squeeze), on the active hand.
          this._onDown = e => { if (e.button === 0) this._press(0, true); if (e.button === 2) this._press(1, true); e.preventDefault(); e.stopPropagation(); };
          this._onUp = e => { if (e.button === 0) this._press(0, false); if (e.button === 2) this._press(1, false); e.preventDefault(); e.stopPropagation(); };
          this._onMenu = e => e.preventDefault();
          this._onKey = e => this._key(e, e.type === 'keydown');
          window.addEventListener('mousedown', this._onDown, true);
          window.addEventListener('mouseup', this._onUp, true);
          window.addEventListener('contextmenu', this._onMenu, true);
          window.addEventListener('keydown', this._onKey, true);
          window.addEventListener('keyup', this._onKey, true);
          setTimeout(() => fire(this, 'inputsourceschange', { session: this, added: allSources(), removed: [] }), 0);
        }
        _press(index, down, handName = activeHand) {
          if (this._ended) return;
          const src = hands[handName].source, b = src.gamepad.buttons[index];
          if (b.pressed === down && !b._releaseTimer) return;
          // Sites that check the button once per frame would miss a quick click, so the button state
          // stays pressed for at least 120 ms (the select/squeeze events below still fire right away).
          clearTimeout(b._releaseTimer); b._releaseTimer = 0;
          const setState = on => { b.pressed = on; b.touched = on; b.value = on ? 1 : 0; src.gamepad.timestamp = performance.now(); };
          if (down) { b._downAt = performance.now(); setState(true); }
          else {
            const wait = 120 - (performance.now() - (b._downAt || 0));
            if (wait > 0) b._releaseTimer = setTimeout(() => { b._releaseTimer = 0; setState(false); }, wait);
            else setState(false);
          }
          const [start, action, end] = index === 0 ? ['selectstart', 'select', 'selectend'] : index === 1 ? ['squeezestart', 'squeeze', 'squeezeend'] : [];
          if (!start) return;
          const ev = () => ({ frame: new XRFrame(this, performance.now()), inputSource: src });
          if (down) fire(this, start, ev());
          else { fire(this, action, ev()); fire(this, end, ev()); }
        }
        // W A S D = left thumbstick, arrows = right thumbstick, Space = A/X, Shift = B/Y, Tab = switch hand.
        _key(e, down) {
          if (this._ended) return;
          const stick = ['KeyW', 'KeyA', 'KeyS', 'KeyD', 'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(e.code);
          if (stick) {
            const held = this._held = this._held || new Set();
            if (down) held.add(e.code); else held.delete(e.code);
            const on = c => held.has(c) ? 1 : 0;
            const L = hands.left.source.gamepad, R = hands.right.source.gamepad;
            L.axes[2] = on('KeyD') - on('KeyA'); L.axes[3] = on('KeyS') - on('KeyW');
            R.axes[2] = on('ArrowRight') - on('ArrowLeft'); R.axes[3] = on('ArrowDown') - on('ArrowUp');
            for (const g of [L, R]) { g.buttons[3].touched = g.axes[2] !== 0 || g.axes[3] !== 0; g.timestamp = performance.now(); }
          } else if (e.code === 'Space') this._press(4, down);
          else if (e.code === 'ShiftLeft' || e.code === 'ShiftRight') this._press(5, down);
          else if (e.code === 'Tab') { if (down) activeHand = activeHand === 'right' ? 'left' : 'right'; }
          else return;
          e.preventDefault(); e.stopPropagation();
        }
        updateRenderState(state = {}) { Object.assign(this.renderState, state); }
        updateTargetFrameRate() { return Promise.resolve(); }
        requestReferenceSpace(type) {
          if (type === 'viewer') return Promise.resolve(viewerSpace);
          if (type === 'local') return Promise.resolve(new XRReferenceSpace(() => translation(0, 0, 0)));
          if (type === 'local-floor') return Promise.resolve(new XRReferenceSpace(() => translation(0, -FLOOR_HEIGHT, 0)));
          return Promise.reject(new DOMException(type + ' reference space is not supported', 'NotSupportedError'));
        }
        requestAnimationFrame(cb) { const id = ++this._nextId; this._callbacks.set(id, cb); this._schedule(); return id; }
        cancelAnimationFrame(id) { this._callbacks.delete(id); }
        // Display-synced frames; WebKit pauses requestAnimationFrame for hidden or covered pages,
        // so a timer keeps the headset view running then.
        _schedule() {
          if (this._raf || this._timer || this._ended) return;
          const run = t => {
            if (this._raf) window.cancelAnimationFrame(this._raf);
            if (this._timer) clearTimeout(this._timer);
            this._raf = 0; this._timer = 0;
            this._fitCanvas();
            const cbs = this._callbacks; this._callbacks = new Map();
            const frame = new XRFrame(this, t);
            for (const cb of cbs.values()) { try { cb(t, frame); } catch (e) { console.error(e); } }
          };
          this._raf = window.requestAnimationFrame(run);
          this._timer = setTimeout(() => run(performance.now()), 50);
        }
        // The page's canvas becomes the whole window while presenting.
        _attachCanvas(canvas) {
          if (this._canvas === canvas) return;
          this._canvas = canvas;
          this._saved = { style: canvas.getAttribute('style'), width: canvas.width, height: canvas.height,
                          overflow: document.documentElement.style.overflow, added: false };
          // Real headsets show the canvas even when the page never put it in the document.
          if (!canvas.isConnected) { (document.body || document.documentElement).appendChild(canvas); this._saved.added = true; }
          Object.assign(canvas.style, { position: 'fixed', left: '0', top: '0', width: '100vw', height: '100vh', zIndex: '2147483647', display: 'block' });
          document.documentElement.style.overflow = 'hidden';
          this._fitCanvas();
        }
        _fitCanvas() {
          const c = this._canvas; if (!c) return;
          const w = Math.round(window.innerWidth * devicePixelRatio), h = Math.round(window.innerHeight * devicePixelRatio);
          if (c.width !== w) c.width = w;
          if (c.height !== h) c.height = h;
        }
        end() {
          if (this._ended) return Promise.resolve();
          this._ended = true; active = null;
          if (this._raf) window.cancelAnimationFrame(this._raf);
          if (this._timer) clearTimeout(this._timer);
          window.removeEventListener('mousedown', this._onDown, true);
          window.removeEventListener('mouseup', this._onUp, true);
          window.removeEventListener('contextmenu', this._onMenu, true);
          window.removeEventListener('keydown', this._onKey, true);
          window.removeEventListener('keyup', this._onKey, true);
          const c = this._canvas, s = this._saved;
          if (c && s) {
            if (s.style === null) c.removeAttribute('style'); else c.setAttribute('style', s.style);
            c.width = s.width; c.height = s.height; document.documentElement.style.overflow = s.overflow;
            if (s.added) c.remove();
          }
          native.postMessage({ type: 'end' });
          fire(this, 'end', { session: this });
          return Promise.resolve();
        }
      }

      class XRSystem extends EventTarget {
        isSessionSupported(mode) { return Promise.resolve(mode === 'immersive-vr'); }
        async requestSession(mode, init = {}) {
          if (mode !== 'immersive-vr') throw new DOMException(mode + ' is not supported on these glasses', 'NotSupportedError');
          if (active) throw new DOMException('An immersive session is already running', 'InvalidStateError');
          const supported = ['viewer', 'local', 'local-floor'];
          for (const f of init.requiredFeatures || []) {
            if (!supported.includes(f)) throw new DOMException('Required feature not supported: ' + f, 'NotSupportedError');
          }
          active = 'starting';   // reserve before awaiting, so a second request fails
          try { await native.postMessage({ type: 'start' }); }   // the app answers once the glasses are 3D full screen
          catch (e) { active = null; throw new DOMException('Could not start VR: ' + e, 'NotSupportedError'); }
          active = new XRSession(mode);
          return active;
        }
      }

      const xr = new XRSystem();
      try { Object.defineProperty(Navigator.prototype, 'xr', { get() { return xr; }, configurable: true }); }
      catch (e) { Object.defineProperty(navigator, 'xr', { value: xr, configurable: true }); }
      for (const proto of [window.WebGLRenderingContext, window.WebGL2RenderingContext]) {
        if (proto && !proto.prototype.makeXRCompatible) proto.prototype.makeXRCompatible = function () { return Promise.resolve(); };
      }
      Object.assign(window, { XRSystem, XRSession, XRFrame, XRSpace, XRReferenceSpace, XRRigidTransform, XRPose,
                              XRViewerPose, XRView, XRWebGLLayer });

      window.__sbsxr = {
        // Head orientation, plus mouse movement since the last call (pixels) and the zoom factor.
        setPose(x, y, z, w, dx = 0, dy = 0, z2 = 1, ipd = 0.064) {
          headPose = [x, y, z, w]; zoom = z2; IPD = ipd;
          const h = hands[activeHand], k = 0.0025;
          h.yaw = Math.max(-1.3, Math.min(1.3, h.yaw - dx * k));
          h.pitch = Math.max(-1.2, Math.min(1.2, h.pitch - dy * k));
        },
        end() { if (active && active !== 'starting') active.end(); },
        // The phone as the active hand's controller: where it points (world yaw + = left, pitch + = up),
        // buttons (bits: 1 trigger, 2 grip, 4 A, 8 B, 32 thumbstick click) and thumbstick (-1…1).
        setPad(yaw, pitch, bits, sx, sy) {
          const h = hands[activeHand], m = viewerToOrigin();
          h.yaw = yaw + Math.atan2(-m[8], m[10]);          // hands hang off the body, which turns with the head
          h.pitch = Math.max(-1.2, Math.min(1.2, pitch));
          const g = h.source.gamepad;
          g.axes[2] = sx; g.axes[3] = sy;
          g.buttons[3].touched = Math.abs(sx) + Math.abs(sy) > 0.05;
          g.timestamp = performance.now();
          const map = [[1, 0], [2, 1], [32, 3], [4, 4], [8, 5]];
          const prev = this._padBits || 0;
          for (const [bit, index] of map) {
            if ((bits & bit) !== (prev & bit)) {
              if (active && active !== 'starting') active._press(index, !!(bits & bit));
              else { const b = g.buttons[index]; b.pressed = b.touched = !!(bits & bit); b.value = b.pressed ? 1 : 0; }
            }
          }
          this._padBits = bits;
        },
      };
    })();
    """#
}
