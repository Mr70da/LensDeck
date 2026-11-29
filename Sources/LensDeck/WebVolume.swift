import Foundation

/// Volume (and VLC-style boost up to 200%) for sound inside web pages: VR websites, games, web video.
/// Injected into every page and frame of the in-app browser.
/// - Web Audio: anything a page connects to `audioContext.destination` goes through our gain stage
///   and a limiter first (so boosted sound doesn't clip).
/// - <video>/<audio>: plain volume up to 100%; above that the element is routed through the same stage.
///   Only same-origin, blob: (YouTube) or CORS-enabled media is routed: the browser would silence others.
/// The app sets the level with `__sbsvol.set(v)` in the main frame; frames pass it on to child frames.
enum WebVolume {
    static let source = #"""
    (() => {
      if (window.__sbsvol) return;
      const AC = window.AudioContext || window.webkitAudioContext;
      const Base = window.BaseAudioContext || AC;
      let level = 1;
      const stages = new Set();

      // ---- Web Audio: put gain + limiter in front of every context's real output ----
      const destDesc = Base && Object.getOwnPropertyDescriptor(Base.prototype, 'destination');
      function stageFor(ctx) {
        if (ctx.__sbsStage) return ctx.__sbsStage;
        const real = destDesc.get.call(ctx);
        const gain = ctx.createGain(), limiter = ctx.createDynamicsCompressor();
        gain.connect(limiter); limiter.connect(real);
        for (const k of ['maxChannelCount']) Object.defineProperty(gain, k, { get: () => real[k] });
        const stage = { ctx, gain, limiter };
        ctx.__sbsStage = gain; gain.__sbsStage = stage;
        stages.add(stage); apply(stage);
        return gain;
      }
      function apply(stage) {
        const t = stage.ctx.currentTime, l = stage.limiter;
        stage.gain.gain.setTargetAtTime(level, t, 0.02);
        // Only limit when boosting; at 100% and below the sound passes untouched.
        const boost = level > 1;
        l.threshold.setValueAtTime(boost ? -3 : 0, t); l.knee.setValueAtTime(boost ? 3 : 0, t);
        l.ratio.setValueAtTime(boost ? 20 : 1, t); l.attack.setValueAtTime(0.002, t); l.release.setValueAtTime(0.1, t);
      }
      if (destDesc && destDesc.get) {
        Object.defineProperty(Base.prototype, 'destination', {
          configurable: true,
          get() {
            if (window.OfflineAudioContext && this instanceof OfflineAudioContext) return destDesc.get.call(this);
            return stageFor(this);
          },
        });
      }

      // ---- <video> / <audio> ----
      let mediaCtx = null;
      const routed = new WeakSet();
      function canRoute(el) {
        const src = el.currentSrc || el.src || '';
        if (!src || src.startsWith('blob:') || src.startsWith('data:') || el.crossOrigin) return true;
        try { return new URL(src, location.href).origin === location.origin; } catch (e) { return false; }
      }
      function handleMedia(el) {
        if (!el.__sbsVol) el.__sbsVol = { pageVolume: el.volume };
        if (routed.has(el)) return;
        if (level > 1 && AC && canRoute(el)) {
          try {
            mediaCtx = mediaCtx || new AC();
            const node = mediaCtx.createMediaElementSource(el);
            node.connect(mediaCtx.destination);   // our stage, via the hook above
            routed.add(el);
            mediaCtx.resume().catch(() => {});
            el.volume = el.__sbsVol.pageVolume;
            return;
          } catch (e) { /* already routed by the page, or not allowed: fall back to plain volume */ }
        }
        el.volume = Math.min(level, 1) * el.__sbsVol.pageVolume;
      }
      const allMedia = () => document.querySelectorAll('video, audio');
      document.addEventListener('play', e => { if (e.target instanceof HTMLMediaElement) handleMedia(e.target); }, true);

      // ---- level from the app, passed down to child frames ----
      function setLevel(v, fromParent) {
        level = Math.max(0, Math.min(2, Number(v) || 0));
        for (const s of stages) apply(s);
        allMedia().forEach(handleMedia);
        for (let i = 0; i < window.frames.length; i++) {
          try { window.frames[i].postMessage({ __sbsvol: level }, '*'); } catch (e) {}
        }
      }
      window.addEventListener('message', e => {
        const d = e.data;
        if (d && typeof d.__sbsvol === 'number' && e.source === window.parent) setLevel(d.__sbsvol, true);
        if (d && d.__sbsvolAsk && e.source) { try { e.source.postMessage({ __sbsvol: level }, '*'); } catch (err) {} }
      });
      if (window.parent !== window) { try { window.parent.postMessage({ __sbsvolAsk: 1 }, '*'); } catch (e) {} }

      window.__sbsvol = { set: v => setLevel(v), get level() { return level; }, get mediaContext() { return mediaCtx; } };
    })();
    """#
}
