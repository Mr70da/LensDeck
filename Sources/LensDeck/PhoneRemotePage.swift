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
    </style></head>
    <body>
      <div id="start">
        <h1>🕶 LensDeck Controller</h1>
        <p>Hold your phone like a remote, top edge pointing at the screen.<br>It aims like a VR controller.</p>
        <button id="go">Start</button>
        <p id="err" style="color:#f87171"></p>
      </div>
      <header><span class="dot" id="dot"></span><b>LensDeck</b><span id="aim">—</span></header>
      <div id="hint">Connecting…</div>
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

      function send() {
        if (!ws || ws.readyState !== 1) return;
        const y = o.ok ? rad(wrap(o.a - (a0 ?? o.a))) : 0, p = o.ok ? rad(Math.max(-80, Math.min(80, o.b))) : 0, r = o.ok ? rad(o.g) : 0;
        const msg = JSON.stringify({ t: 's', y: +y.toFixed(4), p: +p.toFixed(4), r: +r.toFixed(3), b: buttons, x: +stick[0].toFixed(2), z: +stick[1].toFixed(2) });
        const now = performance.now();
        if (msg !== lastSent || now - lastSendAt > 250) { ws.send(msg); lastSent = msg; lastSendAt = now; }
        $('aim').textContent = o.ok ? `${(y * 57.3).toFixed(0)}° ${(p * 57.3).toFixed(0)}°` : 'no gyro';
      }

      // A long press must stay a press: no text selection, magnifier, context menu or scrolling taking the touch away.
      document.addEventListener('contextmenu', e => e.preventDefault());
      document.addEventListener('selectstart', e => e.preventDefault());
      document.addEventListener('touchstart', e => { if (e.target.closest('.btn, #stick')) e.preventDefault(); }, { passive: false });
      document.addEventListener('touchmove', e => e.preventDefault(), { passive: false });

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
