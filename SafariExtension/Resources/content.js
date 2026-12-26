// LinguaBridge content script: webpage bilingual translation and
// bilingual subtitles for videos that already have a caption track
// (YouTube caption DOM + generic HTML5 <track>). No screen recording,
// no audio capture: unsubtitled video is out of scope by design.
(() => {
  if (window.__linguaBridgeLoaded) return;
  window.__linguaBridgeLoaded = true;
  const api = typeof browser !== "undefined" ? browser : chrome;
  const cache = new Map();
  let pageOn = false, videoOn = false, observer = null, captionObserver = null;

  const native = (payload) => new Promise((resolve) => {
    api.runtime.sendMessage({ kind: "native", payload }, (reply) => {
      if (api.runtime.lastError) resolve({ ok: false, error: api.runtime.lastError.message });
      else resolve(reply || { ok: false, error: "无响应" });
    });
  });

  async function translateTexts(texts) {
    const missing = [...new Set(texts.filter((t) => !cache.has(t)))];
    for (let i = 0; i < missing.length; i += 10) {
      const batch = missing.slice(i, i + 10);
      const reply = await native({ type: "translate", texts: batch });
      if (!reply.ok) throw new Error(reply.error || "翻译失败");
      batch.forEach((t, j) => cache.set(t, reply.translations[j] || ""));
    }
    return texts.map((t) => cache.get(t) || "");
  }

  // ---- Webpage bilingual ----
  const SELECTOR = "p, h1, h2, h3, h4, li, blockquote, td, figcaption";
  function collect(root) {
    return [...root.querySelectorAll(SELECTOR)].filter((el) => {
      if (el.dataset.lbDone || el.closest(".lb-translation, nav, header, footer, aside")) return false;
      const text = el.innerText && el.innerText.trim();
      return text && text.length >= 2 && text.length <= 2000 && !el.querySelector(SELECTOR);
    });
  }
  async function translatePage(root = document.body) {
    const els = collect(root).slice(0, 200);
    if (!els.length) return 0;
    const texts = els.map((el) => el.innerText.trim());
    const translations = await translateTexts(texts);
    els.forEach((el, i) => {
      if (!translations[i] || translations[i] === texts[i]) return;
      el.dataset.lbDone = "1";
      const node = document.createElement("div");
      node.className = "lb-translation";
      node.textContent = translations[i];
      node.style.cssText = "opacity:.85;margin:.25em 0 .75em;padding-left:.6em;border-left:3px solid #007aff;font-size:.95em;line-height:1.5";
      el.after(node);
    });
    return els.length;
  }
  function setPage(on) {
    pageOn = on;
    if (!on) {
      document.querySelectorAll(".lb-translation").forEach((n) => n.remove());
      document.querySelectorAll("[data-lb-done]").forEach((n) => delete n.dataset.lbDone);
      observer && observer.disconnect(); observer = null;
      return Promise.resolve({ ok: true, count: 0 });
    }
    observer = new MutationObserver((mutations) => {
      if (!pageOn) return;
      mutations.forEach((m) => m.addedNodes.forEach((n) => {
        if (n.nodeType === 1 && !n.classList.contains("lb-translation")) translatePage(n).catch(() => {});
      }));
    });
    observer.observe(document.body, { childList: true, subtree: true });
    return translatePage().then((count) => ({ ok: true, count }))
      .catch((e) => ({ ok: false, error: e.message }));
  }

  // ---- Bilingual subtitles ----
  let overlay = null, lastCaption = "";
  function ensureOverlay(video) {
    if (overlay) return overlay;
    overlay = document.createElement("div");
    overlay.className = "lb-subtitle";
    overlay.style.cssText = "position:absolute;left:50%;transform:translateX(-50%);bottom:8%;z-index:2147483647;max-width:92%;text-align:center;pointer-events:none;color:#fff;text-shadow:0 1px 3px #000;font-size:18px;line-height:1.45;background:rgba(0,0,0,.45);border-radius:8px;padding:4px 12px";
    const host = video ? (video.closest(".html5-video-player") || video.parentElement) : document.body;
    if (host && getComputedStyle(host).position === "static") host.style.position = "relative";
    (host || document.body).appendChild(overlay);
    return overlay;
  }
  async function showCaption(original) {
    const text = (original || "").trim();
    if (!text || text === lastCaption) return;
    lastCaption = text;
    try {
      const [translated] = await translateTexts([text]);
      if (!videoOn || lastCaption !== text) return;
      const video = document.querySelector("video");
      ensureOverlay(video).innerHTML = "";
      const a = document.createElement("div"); a.textContent = text;
      const b = document.createElement("div"); b.textContent = translated;
      b.style.color = "#ffd60a";
      overlay.append(a, b);
    } catch (_) { /* keep original-only on failure */ }
  }
  function setVideo(on) {
    videoOn = on; lastCaption = "";
    if (!on) {
      captionObserver && captionObserver.disconnect(); captionObserver = null;
      overlay && overlay.remove(); overlay = null;
      return { ok: true };
    }
    // YouTube: watch caption segment DOM.
    captionObserver = new MutationObserver(() => {
      const segs = document.querySelectorAll(".ytp-caption-segment");
      if (segs.length) showCaption([...segs].map((s) => s.textContent).join(" "));
    });
    captionObserver.observe(document.body, { childList: true, subtree: true, characterData: true });
    // Generic HTML5 track.
    document.querySelectorAll("video").forEach((video) => {
      [...video.textTracks].forEach((track) => {
        track.mode = "hidden";
        track.addEventListener("cuechange", () => {
          if (!videoOn) return;
          const cue = track.activeCues && track.activeCues[0];
          if (cue) showCaption(cue.text.replace(/<[^>]+>/g, ""));
        });
      });
    });
    return { ok: true };
  }

  api.runtime.onMessage.addListener((message, sender, sendResponse) => {
    if (!message) return false;
    if (message.kind === "togglePage") { setPage(!pageOn).then(sendResponse); return true; }
    if (message.kind === "toggleVideo") { sendResponse(setVideo(!videoOn)); return false; }
    if (message.kind === "state") { sendResponse({ pageOn, videoOn }); return false; }
    return false;
  });
})();
