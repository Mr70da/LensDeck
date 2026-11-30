import Foundation

/// The controller page the phone opens (served by PhoneRemote). Hold the phone like a remote, top edge pointing
/// at what you want: the gyroscope aims, like a Quest controller. Buttons like the right Touch controller:
/// trigger, grip, A, B, thumbstick (drag), menu, and ◎ to recenter.
enum PhoneRemotePage {
    static let html = #"""
    <!doctype html>
    <html lang="en"><head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover">
    <meta name="theme-color" content="#0b0d17">
    <meta name="mobile-web-app-capable" content="yes">
    <meta name="apple-mobile-web-app-capable" content="yes">
    <title>LensDeck Controller</title>
    <style>
      :root { --bg: #0b0d17; --panel: #171a2b; --line: #2a2f4a; --text: #f2f4ff; --dim: #8d93b8; --accent: #7c4dff; --cyan: #3fd0ff; }
      * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; user-select: none; -webkit-user-select: none; -webkit-touch-callout: none; }
      html, body { margin: 0; height: 100%; background: var(--bg); color: var(--text); font: 600 15px -apple-system, system-ui, Roboto, sans-serif; overflow: hidden; touch-action: none; }
      body { display: flex; flex-direction: column; padding: max(12px, env(safe-area-inset-top)) 14px max(14px, env(safe-area-inset-bottom)); gap: 12px; }
      header { display: flex; align-items: center; gap: 10px; }
      .dot { width: 10px; height: 10px; border-radius: 50%; background: #f59e0b; box-shadow: 0 0 10px currentColor; color: #f59e0b; }
      .dot.on { background: #22c55e; color: #22c55e; }
      header b { flex: 1; font-size: 16px; }
      #aim { font: 500 12px ui-monospace, monospace; color: var(--dim); }
      #hint { min-height: 20px; color: var(--cyan); font-size: 13px; text-align: center; }
      .btn { background: var(--panel); border: 1px solid var(--line); border-radius: 20px; display: flex; align-items: center; justify-content: center;
             flex-direction: column; gap: 4px; font-size: 18px; transition: transform .06s, background .06s; }
      .btn small { font-size: 11px; color: var(--dim); font-weight: 500; }
      .btn.down { background: var(--accent); transform: scale(.97); border-color: transparent; }
      .btn.down small { color: #e9e2ff; }
      #trigger { flex: 1.3; border-radius: 28px; font-size: 22px; background: linear-gradient(180deg, #1d2140, #171a2b); }
      #trigger.down { background: var(--accent); }
      .row { display: flex; gap: 12px; }
      #mid { flex: 2; }
      #stick { flex: 1.25; position: relative; border-radius: 50%; aspect-ratio: 1; align-self: center; background: radial-gradient(circle, #1c2038, #121527);
               border: 1px solid var(--line); }
      #knob { position: absolute; width: 38%; height: 38%; left: 31%; top: 31%; border-radius: 50%; background: #2c3258; border: 1px solid #3a4170;
              box-shadow: 0 4px 14px #0008; }
      #stick.down #knob { background: var(--accent); }
      #ab { flex: 1; display: flex; flex-direction: column; gap: 12px; }
      #ab .btn { flex: 1; border-radius: 50%; aspect-ratio: 1; font-size: 26px; max-height: 120px; align-self: center; width: 100%; max-width: 120px; }
      #grip { flex: .8; }
      #bottom .btn { flex: 1; height: 54px; border-radius: 16px; font-size: 15px; }
      #start { position: fixed; inset: 0; background: var(--bg); display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 18px; padding: 30px; text-align: center; z-index: 9; }
      #start h1 { margin: 0; font-size: 26px; }
      #start p { margin: 0; color: var(--dim); font-weight: 500; line-height: 1.45; }
      #go { background: var(--accent); color: white; border: 0; border-radius: 16px; padding: 16px 34px; font: 700 18px -apple-system, system-ui, sans-serif; }
      .pane { flex: 1; display: flex; flex-direction: column; gap: 12px; min-height: 0; }
      .pane[hidden] { display: none; }
      #tabs { display: flex; background: var(--panel); border: 1px solid var(--line); border-radius: 12px; padding: 3px; gap: 3px; }
      #tabs button { flex: 1; border: 0; border-radius: 9px; padding: 8px 0; background: transparent; color: var(--dim); font: 600 14px -apple-system, system-ui, sans-serif; }
      #tabs button.on { background: var(--accent); color: white; }
      #touch { flex: 1; min-height: 160px; border-radius: 22px; background: radial-gradient(circle at 50% 40%, #1a1e36, #11142a); border: 1px solid var(--line);
               display: flex; align-items: flex-end; justify-content: center; padding: 12px; color: var(--dim); font: 500 12px -apple-system, system-ui, sans-serif; text-align: center; touch-action: none; }
      #touch.drag { border-color: var(--accent); box-shadow: inset 0 0 0 2px var(--accent); }
      #lr { display: flex; gap: 12px; }
      #lr .btn { flex: 1; height: 64px; border-radius: 18px; font-size: 15px; }
      .scrollx { display: flex; gap: 8px; overflow-x: auto; padding-bottom: 2px; scrollbar-width: none; touch-action: pan-x; }
      .scrollx::-webkit-scrollbar { display: none; }
      .k { flex: none; min-width: 48px; height: 44px; padding: 0 12px; border-radius: 12px; border: 1px solid var(--line); background: var(--panel); color: var(--text);
           font: 600 15px -apple-system, system-ui, sans-serif; touch-action: manipulation; }
      .k.on { background: var(--accent); border-color: transparent; }
      .k:active { background: #2c3258; }
      #kb { position: fixed; left: 0; bottom: 0; width: 1px; height: 1px; opacity: 0; font-size: 16px; border: 0; padding: 0; resize: none; }
    </style></head>
    <body>
      <div id="start">
        <h1>🕶 LensDeck Controller</h1>
        <p>Hold your phone like a remote, top edge pointing at the screen.<br>It aims like a VR controller.</p>
        <button id="go">Start</button>
        <p id="err" style="color:#f87171"></p>
      </div>
      <header><span class="dot" id="dot"></span><b>LensDeck</b><span id="aim">—</span></header>
      <div id="tabs"><button id="tab-ctl" class="on">🎮 Controller</button><button id="tab-pad">🖱 Touchpad · ⌨</button></div>
      <div id="hint">Connecting…</div>
      <main class="pane" id="ctl">
      <div class="btn" id="trigger" data-b="1">Trigger<small>click · hold to drag, aim or fire</small></div>
      <div class="row" id="mid">
        <div id="stick" data-b="32"><div id="knob"></div></div>
        <div id="ab">
          <div class="btn" id="bbtn" data-b="8">B</div>
          <div class="btn" id="abtn" data-b="4">A</div>
        </div>
      </div>
      <div class="btn" id="grip" data-b="2">Grip<small>squeeze · right button · hold to grab</small></div>
      <div class="row" id="bottom">
        <div class="btn" id="menu" data-b="16">☰ Menu</div>
        <div class="btn" id="center">◎ Recenter<small>pointer to the middle</small></div>
      </div>
      </main>
      <main class="pane" id="pad" hidden>
        <div id="touch">Slide to move · tap = click · hold = drag<br>Two fingers: scroll · tap = right-click<br>Three fingers: ← → spaces · ↑ Mission Control · ↓ app windows · tap = next window</div>
        <div id="lr"><div class="btn" id="lbtn">Left</div><div class="btn" id="rbtn">Right</div></div>
        <div class="scrollx" id="mods">
          <button class="k" id="kbtn">⌨ Type</button>
          <button class="k" data-mod="cmd">⌘</button><button class="k" data-mod="opt">⌥</button>
          <button class="k" data-mod="ctrl">⌃</button><button class="k" data-mod="shift">⇧</button>
          <button class="k" data-key="enter">⏎</button><button class="k" data-key="backspace">⌫</button>
          <button class="k" data-key="escape">esc</button><button class="k" data-key="tab">⇥</button>
        </div>
        <div class="scrollx" id="keys">
          <button class="k" data-sw="1">⌘⇥ Apps</button>
          <button class="k" data-key="space" data-m="cmd">⌘␣ Search</button>
          <button class="k" data-key="up" data-m="ctrl">Mission Control</button>
          <button class="k" data-key="left">←</button><button class="k" data-key="up">↑</button>
          <button class="k" data-key="down">↓</button><button class="k" data-key="right">→</button>
          <button class="k" data-key="c" data-m="cmd">⌘C</button><button class="k" data-key="v" data-m="cmd">⌘V</button>
          <button class="k" data-key="z" data-m="cmd">⌘Z</button><button class="k" data-key="a" data-m="cmd">⌘A</button>
          <button class="k" data-key="w" data-m="cmd">⌘W</button><button class="k" data-key="t" data-m="cmd">⌘T</button>
          <button class="k" data-key="f" data-m="ctrl,cmd">Full screen</button>
          <button class="k" data-key="playpause">⏯</button>
          <button class="k" data-key="volumedown">🔉</button><button class="k" data-key="volumeup">🔊</button><button class="k" data-key="mute">🔇</button>
          <button class="k" data-ctr="1">◎ Center</button>
        </div>
        <textarea id="kb" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false"></textarea>
      </main>
    <script>
    (() => {
      const $ = id => document.getElementById(id);
      let ws = null, buttons = 0, stick = [0, 0], o = { a: 0, b: 0, g: 0, ok: false }, a0 = null, lastSent = '', lastSendAt = 0;
      const name = /iPhone/.test(navigator.userAgent) ? 'iPhone' : /iPad/.test(navigator.userAgent) ? 'iPad'
                 : (navigator.userAgent.match(/Android[^;]*;\s*([^;)]+)/) || [])[1] || 'Phone';
      const buzz = ms => { try { navigator.vibrate && navigator.vibrate(ms); } catch (e) {} };

      function connect() {
        ws = new WebSocket('wss://' + location.host + '/ws');
        ws.onopen = () => { $('dot').classList.add('on'); $('hint').textContent = 'Connected · point at the screen'; ws.send(JSON.stringify({ t: 'hi', n: name })); };
        ws.onclose = () => { $('dot').classList.remove('on'); $('hint').textContent = 'Reconnecting…'; setTimeout(connect, 1000); };
        ws.onmessage = e => { try { const m = JSON.parse(e.data); if (m.t === 'v') buzz(m.ms); if (m.t === 'h') $('hint').textContent = m.s; } catch (x) {} };
      }

      // Orientation: where the phone's top edge points. yaw = alpha (counter-clockwise), pitch = beta.
      window.addEventListener('deviceorientation', e => {
        if (e.alpha == null) return;
        o = { a: e.alpha, b: e.beta, g: e.gamma, ok: true };
        if (a0 === null) a0 = e.alpha;
      });
      const rad = d => d * Math.PI / 180;
      const wrap = d => { while (d > 180) d -= 360; while (d < -180) d += 360; return d; };
      function recenter() { a0 = o.a; buzz(30); if (ws && ws.readyState === 1) ws.send('{"t":"rc"}'); }

      let tab = 'ctl';
      const sendJSON = m => { if (ws && ws.readyState === 1) ws.send(JSON.stringify(m)); };
      function send() {
        if (!ws || ws.readyState !== 1 || tab !== 'ctl') return;
        const y = o.ok ? rad(wrap(o.a - (a0 ?? o.a))) : 0, p = o.ok ? rad(Math.max(-80, Math.min(80, o.b))) : 0, r = o.ok ? rad(o.g) : 0;
        const msg = JSON.stringify({ t: 's', y: +y.toFixed(4), p: +p.toFixed(4), r: +r.toFixed(3), b: buttons, x: +stick[0].toFixed(2), z: +stick[1].toFixed(2) });
        const now = performance.now();
        if (msg !== lastSent || now - lastSendAt > 250) { ws.send(msg); lastSent = msg; lastSendAt = now; }
        $('aim').textContent = o.ok ? `${(y * 57.3).toFixed(0)}° ${(p * 57.3).toFixed(0)}°` : 'no gyro';
      }

      // A long press must stay a press: no text selection, magnifier, context menu or scrolling taking the touch away.
      document.addEventListener('contextmenu', e => e.preventDefault());
      document.addEventListener('selectstart', e => e.preventDefault());
      document.addEventListener('touchstart', e => { if (e.target.closest('.btn, #stick, #touch')) e.preventDefault(); }, { passive: false });
      document.addEventListener('touchmove', e => { if (!e.target.closest('.scrollx')) e.preventDefault(); }, { passive: false });

      // Buttons: multi-touch, held for as long as a finger is on it (two fingers on one button: until both lift).
      const held = new Map();
      for (const el of document.querySelectorAll('[data-b]')) {
        const bit = +el.dataset.b;
        if (el.id === 'stick') continue;
        const fingers = new Set();
        held.set(el, fingers);
        el.addEventListener('pointerdown', e => {
          try { el.setPointerCapture(e.pointerId); } catch (x) {}
          fingers.add(e.pointerId); buttons |= bit; el.classList.add('down'); buzz(12); send();
        });
        const up = e => {
          fingers.delete(e.pointerId);
          if (fingers.size) return;
          buttons &= ~bit; el.classList.remove('down'); send();
        };
        el.addEventListener('pointerup', up); el.addEventListener('pointercancel', up); el.addEventListener('lostpointercapture', up);
      }
      // Volume buttons as trigger (up) and grip (down), held while pressed — only where the phone's browser passes
      // them to web pages (some Android browsers; iPhone browsers never do).
      const volKeys = { AudioVolumeUp: [1, 'trigger'], VolumeUp: [1, 'trigger'], AudioVolumeDown: [2, 'grip'], VolumeDown: [2, 'grip'] };
      const volKey = (e, down) => {
        const k = volKeys[e.key] || volKeys[e.code] || (e.keyCode === 175 ? volKeys.VolumeUp : e.keyCode === 174 ? volKeys.VolumeDown : null);
        if (!k) return;
        e.preventDefault();
        const [bit, id] = k;
        if (down === !!(buttons & bit)) return;
        buttons = down ? buttons | bit : buttons & ~bit;
        $(id).classList.toggle('down', down); if (down) buzz(12); send();
      };
      window.addEventListener('keydown', e => volKey(e, true), true);
      window.addEventListener('keyup', e => volKey(e, false), true);
      // The page going to the background (screen off, app switch) lets go of everything.
      function releaseAll() {
        for (const [el, f] of held) { f.clear(); el.classList.remove('down'); }
        buttons = 0; stick = [0, 0]; knob.style.transform = ''; st.classList.remove('down'); stickDown = 0; send();
      }
      $('center').addEventListener('pointerdown', () => { $('center').classList.add('down'); recenter(); });
      $('center').addEventListener('pointerup', () => $('center').classList.remove('down'));

      // Thumbstick: drag inside the circle; a quick tap is a stick click.
      const st = $('stick'), knob = $('knob');
      let stickDown = 0;
      st.addEventListener('pointerdown', e => { st.setPointerCapture(e.pointerId); stickDown = performance.now(); move(e); });
      st.addEventListener('pointermove', e => { if (stickDown) move(e); });
      const release = () => {
        if (stickDown && performance.now() - stickDown < 180 && Math.hypot(...stick) < 0.25) { buttons |= 32; send(); setTimeout(() => { buttons &= ~32; send(); }, 120); buzz(12); }
        stickDown = 0; stick = [0, 0]; knob.style.transform = ''; st.classList.remove('down'); send();
      };
      st.addEventListener('pointerup', release); st.addEventListener('pointercancel', release);
      function move(e) {
        const r = st.getBoundingClientRect(), cx = r.left + r.width / 2, cy = r.top + r.height / 2, R = r.width / 2 * 0.62;
        let dx = (e.clientX - cx) / R, dy = (e.clientY - cy) / R; const l = Math.hypot(dx, dy); if (l > 1) { dx /= l; dy /= l; }
        stick = [dx, dy]; knob.style.transform = `translate(${dx * R}px, ${dy * R}px)`; st.classList.toggle('down', l > 0.2); send();
      }

      // ---- Touchpad & keyboard: the phone as the Mac's mouse and keyboard ----
      function showTab(t) {
        if (t === tab) return;
        if (tab === 'ctl') releaseAll();
        tab = t;
        $('ctl').hidden = t !== 'ctl'; $('pad').hidden = t !== 'pad';
        $('tab-ctl').classList.toggle('on', t === 'ctl'); $('tab-pad').classList.toggle('on', t === 'pad');
        $('aim').textContent = t === 'pad' ? 'touchpad' : '—';
        $('hint').textContent = t === 'pad' ? 'Touchpad · ⌨ Type opens the keyboard' : 'Point at the screen';
        try { localStorage.setItem('tab', t); } catch (e) {}
      }
      $('tab-ctl').addEventListener('click', () => showTab('ctl'));
      $('tab-pad').addEventListener('click', () => showTab('pad'));
      setInterval(() => { if (tab === 'pad') sendJSON({ t: 'p' }); }, 250);   // "still here", so held buttons stay held

      // Movement is gathered and sent once per frame.
      let mx = 0, my = 0, sx = 0, sy = 0;
      (function flush() {
        if (mx || my) { sendJSON({ t: 'm', x: +mx.toFixed(2), y: +my.toFixed(2) }); mx = my = 0; }
        if (Math.abs(sx) >= 1 || Math.abs(sy) >= 1) { sendJSON({ t: 'w', x: Math.round(sx), y: Math.round(sy) }); sx = sy = 0; }
        requestAnimationFrame(flush);
      })();

      const pad = $('touch'), pts = new Map();
      let gesture = null;   // { start, moved, fingers, holdTimer, dragging }
      pad.addEventListener('pointerdown', e => {
        try { pad.setPointerCapture(e.pointerId); } catch (x) {}
        pts.set(e.pointerId, { x: e.clientX, y: e.clientY });
        if (!gesture) gesture = { start: performance.now(), moved: 0, fingers: 1, dragging: false };
        gesture.fingers = Math.max(gesture.fingers, pts.size);
        clearTimeout(gesture.holdTimer);
        if (pts.size === 1) gesture.holdTimer = setTimeout(() => {
          // Held still: press the left button and drag until the finger lifts.
          if (gesture && gesture.moved < 10 && pts.size === 1) { gesture.dragging = true; pad.classList.add('drag'); buzz(25); sendJSON({ t: 'mb', b: 'l', d: true }); }
        }, 450);
      });
      pad.addEventListener('pointermove', e => {
        const p = pts.get(e.pointerId); if (!p || !gesture) return;
        const dx = e.clientX - p.x, dy = e.clientY - p.y;
        p.x = e.clientX; p.y = e.clientY;
        gesture.moved += Math.abs(dx) + Math.abs(dy);
        if (pts.size >= 3 || gesture.fingers >= 3 || three.on || three.done) {}   // three fingers: see the touch handlers below
        else if (pts.size === 2) { sx += dx / 2; sy += dy / 2; }
        else if (!gesture.fired && gesture.fingers < 3) { mx += dx; my += dy; }
      });
      const padUp = e => {
        if (!pts.delete(e.pointerId) || !gesture || pts.size) return;
        const g = gesture; gesture = null;
        clearTimeout(g.holdTimer);
        if (g.dragging) { pad.classList.remove('drag'); sendJSON({ t: 'mb', b: 'l', d: false }); return; }
        if (g.fired || g.fingers >= 3 || three.done) return;
        if (performance.now() - g.start < 260 && g.moved < 12) { sendJSON({ t: 'c', b: g.fingers >= 2 ? 'r' : 'l' }); buzz(8); }
      };
      pad.addEventListener('pointerup', padUp); pad.addEventListener('pointercancel', padUp);

      // Three fingers, like a Mac trackpad. Read from touch events: they see every finger even when the phone's
      // browser stops sending pointer events once a third finger lands. One swipe = one gesture.
      const three = { on: false, done: false, x: 0, y: 0, tx: 0, ty: 0, start: 0 };
      const centroid = ts => { let x = 0, y = 0; for (const t of ts) { x += t.clientX; y += t.clientY; } return [x / ts.length, y / ts.length]; };
      const fireThree = d => { if (three.done) return; three.done = true; buzz(20); sendJSON({ t: 'g', d }); };
      const threeSwipe = () => {
        if (Math.hypot(three.tx, three.ty) < 40) return false;
        // Swipe left = the space on the right (like the trackpad); up = Mission Control; down = this app's windows.
        fireThree(Math.abs(three.tx) > Math.abs(three.ty) ? (three.tx < 0 ? 'right' : 'left') : (three.ty < 0 ? 'up' : 'down'));
        return true;
      };
      pad.addEventListener('touchstart', e => {
        e.preventDefault();
        if (document.activeElement && document.activeElement.blur) document.activeElement.blur();   // no "undo" gestures from a focused text box
        if (e.touches.length >= 3 && !three.on) {
          [three.x, three.y] = centroid(e.touches); three.tx = three.ty = 0; three.on = true; three.done = false; three.start = performance.now();
          if (gesture) { clearTimeout(gesture.holdTimer); gesture.fingers = 3; }
        }
      }, { passive: false });
      pad.addEventListener('touchmove', e => {
        e.preventDefault();
        if (!three.on || e.touches.length < 3) return;
        const [x, y] = centroid(e.touches);
        three.tx += x - three.x; three.ty += y - three.y; three.x = x; three.y = y;
        threeSwipe();
      }, { passive: false });
      const threeEnd = e => {
        if (!three.on) { if (!e.touches.length) three.done = false; return; }
        if (e.touches.length >= 3) return;
        // Fingers lifting (or the phone taking the touch over): a swipe that went far enough, or a quick tap = ⌘` next window.
        if (!three.done && !threeSwipe() && performance.now() - three.start < 350 && Math.hypot(three.tx, three.ty) < 25) {
          three.done = true; buzz(8); sendJSON({ t: 'g', d: 'tap' });
        }
        three.on = false;
        if (!e.touches.length) { setTimeout(() => { three.done = false; }, 0); pts.clear(); if (gesture) { clearTimeout(gesture.holdTimer); if (gesture.dragging) { pad.classList.remove('drag'); sendJSON({ t: 'mb', b: 'l', d: false }); } gesture = null; } }
      };
      pad.addEventListener('touchend', threeEnd); pad.addEventListener('touchcancel', threeEnd);

      // Left / Right: held for as long as the finger is on them.
      for (const [id, b] of [['lbtn', 'l'], ['rbtn', 'r']]) {
        const el = $(id);
        el.addEventListener('pointerdown', e => { try { el.setPointerCapture(e.pointerId); } catch (x) {} el.classList.add('down'); buzz(10); sendJSON({ t: 'mb', b, d: true }); });
        const up = () => { if (!el.classList.contains('down')) return; el.classList.remove('down'); sendJSON({ t: 'mb', b, d: false }); };
        el.addEventListener('pointerup', up); el.addEventListener('pointercancel', up); el.addEventListener('lostpointercapture', up);
      }

      // Modifiers: tap one, then a key or a letter (one shot).
      const mods = new Set();
      const useMods = () => { const m = [...mods]; mods.clear(); document.querySelectorAll('[data-mod]').forEach(b => b.classList.remove('on')); return m; };
      document.querySelectorAll('[data-mod]').forEach(b => b.addEventListener('click', () => {
        const m = b.dataset.mod; if (mods.has(m)) mods.delete(m); else mods.add(m); b.classList.toggle('on', mods.has(m)); buzz(8);
      }));
      document.querySelectorAll('[data-key]').forEach(b => b.addEventListener('click', () => {
        const m = (b.dataset.m ? b.dataset.m.split(',') : []).concat(useMods());
        sendJSON({ t: 'key', k: b.dataset.key, m }); buzz(8);
      }));
      document.querySelector('[data-sw]').addEventListener('click', () => { sendJSON({ t: 'sw', back: mods.has('shift') }); useMods(); buzz(8); });
      document.querySelector('[data-ctr]').addEventListener('click', () => { sendJSON({ t: 'ctr' }); });

      // Typing: the phone's own keyboard (any language, autocorrect off) into a hidden text box. What changed in
      // the box is sent: new text is typed on the Mac, removed characters become backspaces.
      const kb = $('kb'), BASE = '__';
      let prev = BASE; kb.value = BASE;
      $('kbtn').addEventListener('click', () => {
        if (document.activeElement === kb) { kb.blur(); return; }
        kb.value = prev = BASE; kb.focus(); kb.setSelectionRange(BASE.length, BASE.length);
      });
      kb.addEventListener('focus', () => $('kbtn').classList.add('on'));
      kb.addEventListener('blur', () => $('kbtn').classList.remove('on'));
      kb.addEventListener('input', e => {
        const v = kb.value; let p = 0;
        while (p < prev.length && p < v.length && prev[p] === v[p]) p++;
        const del = prev.length - p, ins = v.slice(p);
        if (del > 0) sendJSON({ t: 'key', k: 'backspace', n: del, m: [] });
        if (ins) {
          if (mods.size) {
            const m = useMods();
            for (const c of ins) { const l = c.toLowerCase(); sendJSON({ t: 'key', k: c === ' ' ? 'space' : l, m: c !== l ? m.concat('shift') : m }); }
          } else sendJSON({ t: 'k', s: ins });
        }
        prev = v;
        if (v.length < BASE.length || ((v.length > 40 || v.includes('\n')) && !e.isComposing)) {
          kb.value = prev = BASE; kb.setSelectionRange(BASE.length, BASE.length);
        }
      });
      try { if (localStorage.getItem('tab') === 'pad') showTab('pad'); } catch (e) {}

      $('go').addEventListener('click', async () => {
        try {
          if (window.DeviceOrientationEvent && typeof DeviceOrientationEvent.requestPermission === 'function') {
            const p = await DeviceOrientationEvent.requestPermission();
            if (p !== 'granted') { $('err').textContent = 'Motion access is needed to aim. Allow it and tap Start again.'; return; }
          }
        } catch (e) { $('err').textContent = e.message; return; }
        if (!window.isSecureContext) { $('err').textContent = 'Open the https:// address from LensDeck.'; return; }
        try { await navigator.wakeLock?.request('screen'); } catch (e) {}
        try { await document.documentElement.requestFullscreen?.(); } catch (e) {}
        $('start').style.display = 'none';
        connect();
        setInterval(send, 16);
        setTimeout(() => { if (!o.ok) $('hint').textContent = 'No gyroscope readings — buttons still work'; }, 2000);
      });
      document.addEventListener('visibilitychange', async () => { if (document.hidden) releaseAll(); if (!document.hidden) { try { await navigator.wakeLock?.request('screen'); } catch (e) {} } });
    })();
    </script>
    </body></html>
    """#
}
