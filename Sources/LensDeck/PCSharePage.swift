/// The page a Windows PC (or any computer) opens at https://<Mac>:8765/pc to show its screen in LensDeck's
/// Virtual Desktop: the browser captures the screen, encodes it as H.264 with the PC's own hardware encoder
/// (WebCodecs) and sends each frame over a WebSocket. Edge or Chrome; nothing to install.
enum PCSharePage {
    static let html = #"""
    <!doctype html>
    <html lang="en"><head>
    <meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <title>LensDeck · Share this screen</title>
    <style>
      :root { color-scheme: dark; --bg: #0d0f14; --card: #171a22; --text: #f2f4f8; --dim: #9aa3b2; --accent: #8b6cff; --ok: #3ccf7a; --bad: #ff6b6b; }
      * { box-sizing: border-box; }
      body { margin: 0; min-height: 100vh; background: var(--bg); color: var(--text); font: 15px/1.5 "Segoe UI", system-ui, sans-serif;
             display: flex; align-items: center; justify-content: center; padding: 24px; }
      main { width: min(560px, 100%); background: var(--card); border-radius: 18px; padding: 28px; }
      h1 { margin: 0 0 6px; font-size: 24px; }
      p { margin: 0 0 16px; color: var(--dim); }
      button { font: 600 16px "Segoe UI", system-ui, sans-serif; border: 0; border-radius: 12px; padding: 12px 20px; cursor: pointer;
               background: var(--accent); color: white; }
      button.secondary { background: #2a2f3b; }
      .row { display: flex; gap: 10px; flex-wrap: wrap; align-items: center; margin: 14px 0; }
      label { color: var(--dim); }
      select { font: inherit; background: #2a2f3b; color: var(--text); border: 0; border-radius: 8px; padding: 6px 10px; }
      #status { margin-top: 16px; font-weight: 600; }
      #status.ok { color: var(--ok); } #status.bad { color: var(--bad); }
      video { width: 100%; border-radius: 10px; margin-top: 14px; background: black; display: none; }
    </style></head>
    <body><main>
      <h1>Show this screen in LensDeck</h1>
      <p>Your screen appears as a floating screen in LensDeck's Virtual Desktop on the glasses, next to your Mac's screens.
         It only shows the picture — keep using this PC's keyboard and mouse.</p>
      <div class="row">
        <label>Quality <select id="quality">
          <option value="6">Smooth (6 Mbit/s)</option>
          <option value="12" selected>Sharp text (12 Mbit/s)</option>
          <option value="20">Best (20 Mbit/s)</option>
        </select></label>
        <label>Frames <select id="fps"><option>30</option><option selected>60</option></select></label>
      </div>
      <div class="row">
        <button id="share">Share screen</button>
        <button id="stop" class="secondary" style="display:none">Stop</button>
      </div>
      <div id="status">Not sharing</div>
      <video id="preview" muted playsinline></video>
    </main>
    <script>
    (() => {
      const $ = id => document.getElementById(id);
      const status = (t, cls = '') => { $('status').textContent = t; $('status').className = cls; };
      let ws = null, stream = null, reader = null, enc = null, cfg = null, needKey = true, sending = false, frames = 0, sent = 0, lastStat = performance.now();

      if (!('VideoEncoder' in window) || !('MediaStreamTrackProcessor' in window)) {
        status('This browser can’t share to LensDeck. Open this page in Microsoft Edge or Google Chrome.', 'bad');
        $('share').disabled = true;
      }

      function connect() {
        return new Promise((resolve, reject) => {
          ws = new WebSocket('wss://' + location.host + '/ws');
          ws.binaryType = 'arraybuffer';
          ws.onopen = () => { ws.send(JSON.stringify({ t: 'pc', n: navigator.userAgentData?.platform || 'PC' })); resolve(); };
          ws.onerror = () => reject(new Error('Can’t reach LensDeck on the Mac'));
          ws.onclose = () => { if (sending) { status('Connection to the Mac lost — reconnecting…', 'bad'); setTimeout(reconnect, 1000); } };
          ws.onmessage = e => { try { const m = JSON.parse(e.data); if (m.t === 'kf') needKey = true; } catch (x) {} };
        });
      }
      async function reconnect() {
        if (!sending) return;
        try { await connect(); needKey = true; status('Sharing', 'ok'); } catch (e) { setTimeout(reconnect, 2000); }
      }

      async function makeEncoder(w, h) {
        if (enc) { try { enc.close(); } catch (x) {} }
        const fps = +$('fps').value, bitrate = +$('quality').value * 1e6 * (w * h > 2560 * 1440 ? 1.5 : 1);
        const base = { width: w, height: h, bitrate, framerate: fps, latencyMode: 'realtime', avc: { format: 'annexb' } };
        let chosen = null;
        for (const codec of ['avc1.640034', 'avc1.640033', 'avc1.640032', 'avc1.4d0033', 'avc1.42e034', 'avc1.42e01f'])
          for (const hw of ['prefer-hardware', 'no-preference']) {
            const c = { ...base, codec, hardwareAcceleration: hw };
            try { if (!chosen && (await VideoEncoder.isConfigSupported(c)).supported) chosen = c; } catch (x) {}
          }
        if (!chosen) throw new Error('This PC can’t encode ' + w + '×' + h + ' video');
        enc = new VideoEncoder({
          output: chunk => {
            const buf = new Uint8Array(1 + chunk.byteLength);
            buf[0] = chunk.type === 'key' ? 1 : 0;
            chunk.copyTo(buf.subarray(1));
            // Wi-Fi can't keep up: drop this frame and start again from a key frame (no smeared picture).
            if (!ws || ws.readyState !== 1 || ws.bufferedAmount > 3e6) { needKey = true; return; }
            ws.send(buf); sent++;
          },
          error: e => { status('Encoder error: ' + e.message, 'bad'); cfg = null; }
        });
        enc.configure(chosen);
        cfg = { w, h };
        needKey = true;
      }

      async function pump() {
        while (sending) {
          const { value: frame, done } = await reader.read();
          if (done) break;
          try {
            // H.264 needs even sizes.
            const w = frame.displayWidth & ~1, h = frame.displayHeight & ~1;
            if (!cfg || cfg.w !== w || cfg.h !== h) await makeEncoder(w, h);
            if (enc.encodeQueueSize > 2) { needKey = true; continue; }   // the encoder is behind: skip a frame
            const f = (w === frame.displayWidth && h === frame.displayHeight) ? frame
              : new VideoFrame(frame, { visibleRect: { x: 0, y: 0, width: w, height: h } });
            enc.encode(f, { keyFrame: needKey || frames % 240 === 0 });
            needKey = false; frames++;
            if (f !== frame) f.close();
          } catch (e) { status(e.message, 'bad'); }
          finally { frame.close(); }
          const now = performance.now();
          if (now - lastStat > 1000) {
            status(`Sharing · ${cfg ? cfg.w + '×' + cfg.h : ''} · ${Math.round(sent * 1000 / (now - lastStat))} fps`, 'ok');
            sent = 0; lastStat = now;
          }
        }
      }

      async function start(source) {
        try {
          status('Connecting to LensDeck…');
          await connect();
          stream = source || await navigator.mediaDevices.getDisplayMedia({
            video: { frameRate: { ideal: +$('fps').value, max: 60 }, width: { max: 3840 }, height: { max: 2160 }, cursor: 'always' },
            audio: false });
          const track = stream.getVideoTracks()[0];
          track.addEventListener('ended', stop);
          try { track.contentHint = 'detail'; } catch (x) {}
          $('preview').srcObject = stream; $('preview').style.display = 'block'; $('preview').play().catch(() => {});
          reader = new MediaStreamTrackProcessor({ track }).readable.getReader();
          sending = true; frames = 0;
          $('share').style.display = 'none'; $('stop').style.display = '';
          status('Sharing', 'ok');
          pump();
        } catch (e) {
          status(e.name === 'NotAllowedError' ? 'Not shared — click Share screen and pick a screen' : e.message, 'bad');
          if (ws) ws.close();
        }
      }

      function stop() {
        sending = false;
        if (stream) stream.getTracks().forEach(t => t.stop());
        stream = null; cfg = null;
        if (enc) { try { enc.close(); } catch (x) {} enc = null; }
        if (ws) { ws.close(); ws = null; }
        $('preview').style.display = 'none';
        $('share').style.display = ''; $('stop').style.display = 'none';
        status('Not sharing');
      }

      $('share').addEventListener('click', () => start());
      $('stop').addEventListener('click', stop);
      // Test hook: share a moving test picture instead of a real screen.
      window.lensdeckTestShare = () => {
        const c = document.createElement('canvas'); c.width = 1280; c.height = 720;
        const g = c.getContext('2d'); let t = 0;
        (function draw() { g.fillStyle = `hsl(${t % 360},60%,35%)`; g.fillRect(0, 0, 1280, 720); g.fillStyle = 'white';
          g.font = 'bold 96px sans-serif'; g.fillText('Windows PC ' + (t++), 80, 380); requestAnimationFrame(draw); })();
        return start(c.captureStream(30));
      };
    })();
    </script>
    </body></html>
    """#
}
