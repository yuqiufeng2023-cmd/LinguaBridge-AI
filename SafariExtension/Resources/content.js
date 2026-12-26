// LinguaBridge content script — webpage bilingual translation and
// bilingual subtitles for videos that already have captions
// (YouTube caption DOM + generic HTML5 <track>). No screen recording,
// no audio capture: unsubtitled video is out of scope by design.
// Experience modelled on mainstream bilingual-translation extensions
// (floating button, in-page settings panel, per-site auto-translate);
// all code here is original. The API key never reaches JS: translation
// goes through the native handler.
(() => {
  if (window.__linguaBridgeLoaded) return;
  window.__linguaBridgeLoaded = true;
  const api = typeof browser !== "undefined" ? browser : chrome;
  const cache = new Map();
  const host = location.hostname;
  let config = { sourceID: "auto", targetID: "zh-CN", autoTranslate: false,
    providerID: "", providers: [], providerName: "", providerReady: false };
  let pageOn = false, videoOn = false, translating = false;
  let observer = null, captionObserver = null, captionTimer = null;
  let displayMode = "bilingual"; // or "translationOnly"
  let subtitleScale = 1;

  const native = (payload) => new Promise((resolve) => {
    try {
      api.runtime.sendMessage({ kind: "native", payload }, (reply) => {
        if (api.runtime.lastError) resolve({ ok: false, error: api.runtime.lastError.message });
        else resolve(reply || { ok: false, error: "无响应" });
      });
    } catch (e) { resolve({ ok: false, error: String(e) }); }
  });
  const storageGet = (keys) => new Promise((resolve) => {
    try { api.storage.local.get(keys, (v) => resolve(v || {})); }
    catch (_) { resolve({}); }
  });
  const storageSet = (obj) => { try { api.storage.local.set(obj); } catch (_) {} };

  async function translateTexts(texts) {
    const missing = [...new Set(texts.filter((t) => !cache.has(t)))];
    for (let i = 0; i < missing.length; i += 8) {
      const batch = missing.slice(i, i + 8);
      const reply = await native({ type: "translate", texts: batch,
        sourceID: config.sourceID, targetID: config.targetID });
      if (!reply.ok) throw new Error(reply.error || "翻译失败");
      batch.forEach((t, j) => cache.set(t, reply.translations[j] || ""));
    }
    return texts.map((t) => cache.get(t) || "");
  }
  // Skip text already in the target language (cheap heuristic for zh).
  function alreadyTarget(text) {
    if (!config.targetID.startsWith("zh")) return false;
    const cjk = (text.match(/[一-鿿]/g) || []).length;
    return cjk > 0 && cjk / text.length > 0.5;
  }

  // ---------- styles ----------
  const style = document.createElement("style");
  style.textContent = `
    .lb-translation{opacity:.88;margin:.2em 0 .8em;padding-left:.55em;
      border-left:3px solid rgba(0,122,255,.55);font-size:.96em;line-height:1.55;
      font-weight:400;letter-spacing:normal}
    .lb-only-translation [data-lb-done]{display:none!important}
    #lb-fab{position:fixed;right:10px;top:42%;z-index:2147483646;width:44px;height:44px;
      border-radius:50%;border:0;background:#007aff;color:#fff;font-size:17px;font-weight:600;
      box-shadow:0 2px 10px rgba(0,0,0,.35);touch-action:none;-webkit-user-select:none;user-select:none}
    #lb-fab.lb-on{background:#34c759}
    #lb-vfab{position:fixed;z-index:2147483646;width:38px;height:38px;border-radius:10px;border:0;background:rgba(0,122,255,.92);color:#fff;font-size:15px;font-weight:600;box-shadow:0 2px 8px rgba(0,0,0,.35)}
    #lb-vfab.lb-on{background:rgba(52,199,89,.95)}
    #lb-fab.lb-busy{opacity:.65}
    #lb-panel{position:fixed;right:10px;top:calc(42% + 54px);z-index:2147483646;width:min(300px,86vw);
      background:rgba(255,255,255,.97);color:#111;border-radius:16px;padding:14px;
      box-shadow:0 6px 28px rgba(0,0,0,.35);font:15px -apple-system,sans-serif}
    #lb-panel h2{font-size:16px;margin:0 0 4px}
    #lb-panel .lb-muted{color:#666;font-size:13px;margin:2px 0 8px}
    #lb-panel label{display:flex;justify-content:space-between;align-items:center;margin:9px 0;gap:8px}
    #lb-panel select{font-size:15px;max-width:62%}
    #lb-panel button.lb-act{display:block;width:100%;margin:8px 0;padding:11px;border:0;
      border-radius:11px;background:#007aff;color:#fff;font-size:15px}
    #lb-panel button.lb-act.lb-off{background:#8e8e93}
    #lb-toast{position:fixed;left:50%;bottom:9%;transform:translateX(-50%);z-index:2147483647;
      background:rgba(0,0,0,.82);color:#fff;padding:9px 16px;border-radius:11px;
      font:14px -apple-system,sans-serif;max-width:88vw;text-align:center}
    .lb-subtitle{position:absolute;left:50%;transform:translateX(-50%);bottom:7%;
      z-index:2147483647;max-width:94%;text-align:center;pointer-events:none;color:#fff;
      text-shadow:0 1px 3px #000;line-height:1.4;background:rgba(0,0,0,.45);
      border-radius:8px;padding:4px 12px}
    @media(prefers-color-scheme:dark){#lb-panel{background:rgba(28,28,30,.97);color:#fff}
      #lb-panel .lb-muted{color:#aaa}}`;
  (document.head || document.documentElement).appendChild(style);

  function toast(text, ms = 2600) {
    document.getElementById("lb-toast")?.remove();
    const node = document.createElement("div");
    node.id = "lb-toast"; node.textContent = text;
    document.body.appendChild(node);
    setTimeout(() => node.remove(), ms);
  }

  // ---------- webpage bilingual ----------
  const SELECTOR = "p, h1, h2, h3, h4, h5, h6, li, blockquote, td, th, figcaption, dt, dd";
  function collect(root) {
    const scope = root && root.querySelectorAll ? root : document.body;
    return [...scope.querySelectorAll(SELECTOR)].filter((el) => {
      if (el.dataset.lbDone || el.closest(".lb-translation, #lb-panel, nav, header, footer, aside, script, style")) return false;
      const text = el.innerText && el.innerText.trim();
      return text && text.length >= 2 && text.length <= 2000
        && !el.querySelector(SELECTOR) && !alreadyTarget(text);
    });
  }
  async function translatePage(root = document.body) {
    const els = collect(root).slice(0, 240);
    if (!els.length) return 0;
    const texts = els.map((el) => el.innerText.trim());
    const translations = await translateTexts(texts);
    let done = 0;
    els.forEach((el, i) => {
      if (!translations[i] || translations[i] === texts[i] || el.dataset.lbDone) return;
      el.dataset.lbDone = "1";
      const node = document.createElement("div");
      node.className = "lb-translation";
      node.textContent = translations[i];
      el.after(node);
      done += 1;
    });
    return done;
  }
  function applyDisplayMode() {
    document.documentElement.classList.toggle(
      "lb-only-translation", pageOn && displayMode === "translationOnly");
  }
  async function setPage(on, quiet) {
    pageOn = on;
    updateFab();
    if (!on) {
      document.querySelectorAll(".lb-translation").forEach((n) => n.remove());
      document.querySelectorAll("[data-lb-done]").forEach((n) => delete n.dataset.lbDone);
      observer && observer.disconnect(); observer = null;
      applyDisplayMode();
      return { ok: true, count: 0 };
    }
    if (!config.providerReady) {
      const fresh = await native({ type: "getConfig" });
      if (fresh && fresh.ok) config = { ...config, ...fresh };
    }
    observer = new MutationObserver((mutations) => {
      if (!pageOn || translating) return;
      const roots = [];
      mutations.forEach((m) => m.addedNodes.forEach((n) => {
        if (n.nodeType === 1 && !n.classList?.contains("lb-translation")
          && n.id !== "lb-panel" && n.id !== "lb-fab") roots.push(n);
      }));
      if (roots.length) roots.forEach((r) => translatePage(r).catch(() => {}));
    });
    observer.observe(document.body, { childList: true, subtree: true });
    translating = true; updateFab();
    try {
      const count = await translatePage();
      applyDisplayMode();
      if (!quiet) toast(count ? `已双语翻译 ${count} 段，再点悬浮按钮关闭` : "这一页没有可翻译的段落");
      return { ok: true, count };
    } catch (e) {
      pageOn = false; updateFab();
      if (!quiet) toast(e.message);
      return { ok: false, error: e.message };
    } finally { translating = false; updateFab(); }
  }

  // ---------- bilingual subtitles ----------
  let overlay = null, lastCaption = "", lastShown = "";
  function ensureOverlay() {
    const video = document.querySelector("video");
    const hostEl = document.fullscreenElement
      || (video && (video.closest(".html5-video-player") || video.parentElement))
      || document.body;
    if (!overlay) {
      overlay = document.createElement("div");
      overlay.className = "lb-subtitle";
    }
    if (overlay.parentElement !== hostEl) {
      if (getComputedStyle(hostEl).position === "static") hostEl.style.position = "relative";
      hostEl.appendChild(overlay);
    }
    overlay.style.fontSize = `${Math.round(18 * subtitleScale)}px`;
    return overlay;
  }
  async function showCaption(original) {
    const text = (original || "").replace(/\s+/g, " ").trim();
    if (!videoOn) return;
    if (!text) { if (overlay) overlay.style.display = "none"; lastCaption = ""; return; }
    if (text === lastCaption) return;
    lastCaption = text;
    try {
      const [translated] = await translateTexts([text]);
      if (!videoOn || lastCaption !== text) return;
      const box = ensureOverlay();
      box.style.display = "";
      box.innerHTML = "";
      if (displayMode !== "translationOnly") {
        const a = document.createElement("div"); a.textContent = text; box.append(a);
      }
      const b = document.createElement("div");
      b.textContent = translated || text;
      b.style.color = "#ffd60a";
      box.append(b);
      lastShown = text;
    } catch (_) {
      // Keep original-only caption visible on failure.
      const box = ensureOverlay();
      box.style.display = ""; box.textContent = text;
    }
  }
  function currentCaptionText() {
    const segs = document.querySelectorAll(
      ".ytp-caption-segment, .caption-visual-line, .ytp-caption-window-container span");
    if (segs.length) return [...segs].map((s) => s.textContent).join(" ");
    for (const video of document.querySelectorAll("video")) {
      for (const track of video.textTracks || []) {
        const cue = track.activeCues && track.activeCues[0];
        if (cue) return cue.text.replace(/<[^>]+>/g, "");
      }
    }
    return "";
  }
  function hookTracks() {
    document.querySelectorAll("video").forEach((video) => {
      [...(video.textTracks || [])].forEach((track) => {
        if (track.__lbHooked) return;
        track.__lbHooked = true;
        if (track.mode === "disabled") track.mode = "hidden";
        track.addEventListener("cuechange", () => {
          if (!videoOn) return;
          const cue = track.activeCues && track.activeCues[0];
          showCaption(cue ? cue.text.replace(/<[^>]+>/g, "") : "");
        });
      });
    });
  }
  function setVideo(on, quiet) {
    videoOn = on; lastCaption = ""; lastShown = "";
    if (!on) {
      captionObserver && captionObserver.disconnect(); captionObserver = null;
      captionTimer && clearInterval(captionTimer); captionTimer = null;
      overlay && overlay.remove(); overlay = null;
      return { ok: true };
    }
    hookTracks();
    captionObserver = new MutationObserver(() => { hookTracks(); });
    captionObserver.observe(document.body, { childList: true, subtree: true });
    // Poll caption DOM/track: covers YouTube mobile and SPA video swaps
    // more reliably than characterData observers alone.
    captionTimer = setInterval(() => showCaption(currentCaptionText()), 450);
    showCaption(currentCaptionText());
    if (!quiet) toast("双语字幕已开：请确认视频已开启字幕（无字幕视频请下载到 App 里译）", 3400);
    return { ok: true };
  }

  // ---------- floating button + panel ----------
  let fab = null, panel = null, vfab = null;
  function updateFab() {
    if (!fab) return;
    fab.classList.toggle("lb-on", pageOn);
    fab.classList.toggle("lb-busy", translating);
    fab.textContent = translating ? "…" : "译";
    fab.title = pageOn ? "关闭双语翻译（长按设置）" : "双语翻译此页（长按设置）";
  }
  function engineText() {
    if (config.providerReady) {
      return `引擎：${config.providerName}${config.providerModel ? " · " + config.providerModel : ""}`;
    }
    if (config.providerStatus === "missingKey") return "引擎还没同步：打开主 App 设置→浏览器插件确认 Key";
    if (config.providerStatus === "appleOffline") return "插件需云端引擎：在下方或主 App 里单独选一个";
    return "未找到引擎：先打开 LinguaBridge 主 App 一次";
  }
  const LANGS = [["auto", "自动识别"], ["zh-CN", "中文"], ["it-IT", "意大利语"], ["en-US", "英语"]];
  function langOptions(selected, allowAuto) {
    return LANGS.filter(([v]) => allowAuto || v !== "auto")
      .map(([v, label]) => `<option value="${v}"${v === selected ? " selected" : ""}>${label}</option>`).join("");
  }
  async function refreshConfig() {
    const fresh = await native({ type: "getConfig" });
    if (fresh && fresh.ok) config = { ...config, ...fresh };
    return config;
  }
  async function saveConfig(patch) {
    config = { ...config, ...patch };
    const reply = await native({ type: "setConfig", ...patch });
    if (reply && reply.ok) config = { ...config, ...reply };
    return config;
  }
  async function siteAuto() {
    const saved = await storageGet(["lbAutoSites"]);
    return Array.isArray(saved.lbAutoSites) && saved.lbAutoSites.includes(host);
  }
  async function setSiteAuto(on) {
    const saved = await storageGet(["lbAutoSites"]);
    const sites = new Set(Array.isArray(saved.lbAutoSites) ? saved.lbAutoSites : []);
    if (on) sites.add(host); else sites.delete(host);
    storageSet({ lbAutoSites: [...sites] });
  }
  async function togglePanel(force) {
    if (panel) { panel.remove(); panel = null; if (!force) return; }
    await refreshConfig();
    const autoSite = await siteAuto();
    panel = document.createElement("div");
    panel.id = "lb-panel";
    const providerOpts = [`<option value=""${!config.providerID ? " selected" : ""}>跟随主引擎</option>`]
      .concat((config.providers || []).map((p) =>
        `<option value="${p.id}"${p.id === config.providerID ? " selected" : ""}>${p.name}${p.model ? " · " + p.model : ""}${p.ready ? "" : "（未同步）"}</option>`))
      .join("");
    panel.innerHTML = `
      <h2>LinguaBridge</h2>
      <p class="lb-muted" id="lb-engine"></p>
      <label>原文 <select id="lb-source">${langOptions(config.sourceID, true)}</select></label>
      <label>译文 <select id="lb-target">${langOptions(config.targetID, false)}</select></label>
      <label>引擎 <select id="lb-provider">${providerOpts}</select></label>
      <label>显示 <select id="lb-display">
        <option value="bilingual"${displayMode === "bilingual" ? " selected" : ""}>双语对照</option>
        <option value="translationOnly"${displayMode === "translationOnly" ? " selected" : ""}>仅译文</option>
      </select></label>
      <label>打开网页自动翻译 <input type="checkbox" id="lb-auto"${config.autoTranslate ? " checked" : ""}></label>
      <label>本站自动翻译 <input type="checkbox" id="lb-site"${autoSite ? " checked" : ""}></label>
      <button class="lb-act${pageOn ? " lb-off" : ""}" id="lb-page">${pageOn ? "关闭网页双语" : "翻译此网页（双语对照）"}</button>
      <button class="lb-act${videoOn ? " lb-off" : ""}" id="lb-video">${videoOn ? "关闭双语字幕" : "视频双语字幕（需自带字幕）"}</button>
      <label>字幕大小 <span><button id="lb-sub-minus">－</button> <button id="lb-sub-plus">＋</button></span></label>
      <p class="lb-muted">悬浮按钮点按翻译/关闭，长按打开本面板。无字幕视频请下载到 App 里边播边译。</p>`;
    document.body.appendChild(panel);
    const $ = (id) => panel.querySelector(id);
    $("#lb-engine").textContent = engineText();
    $("#lb-source").onchange = (e) => saveConfig({ sourceID: e.target.value });
    $("#lb-target").onchange = async (e) => {
      await saveConfig({ targetID: e.target.value });
      cache.clear();
      if (pageOn) { await setPage(false, true); setPage(true, true); }
    };
    $("#lb-provider").onchange = async (e) => {
      await saveConfig({ providerID: e.target.value });
      $("#lb-engine").textContent = engineText();
      toast(config.providerReady ? `已切换引擎：${config.providerName}` : engineText());
    };
    $("#lb-display").onchange = (e) => {
      displayMode = e.target.value;
      storageSet({ lbDisplayMode: displayMode });
      applyDisplayMode();
      if (videoOn) { lastCaption = ""; showCaption(currentCaptionText()); }
    };
    $("#lb-auto").onchange = (e) => saveConfig({ autoTranslate: e.target.checked });
    $("#lb-site").onchange = (e) => setSiteAuto(e.target.checked);
    $("#lb-page").onclick = async () => { panel.remove(); panel = null; setPage(!pageOn); };
    $("#lb-video").onclick = () => { panel.remove(); panel = null; setVideo(!videoOn); };
    $("#lb-sub-minus").onclick = () => {
      subtitleScale = Math.max(0.7, subtitleScale - 0.15);
      storageSet({ lbSubtitleScale: subtitleScale }); ensureOverlay();
    };
    $("#lb-sub-plus").onclick = () => {
      subtitleScale = Math.min(1.8, subtitleScale + 0.15);
      storageSet({ lbSubtitleScale: subtitleScale }); ensureOverlay();
    };
  }
  function mountFab() {
    if (fab && fab.isConnected) return;
    if (!document.body) return;
    fab = document.createElement("button");
    fab.id = "lb-fab"; fab.textContent = "译";
    document.body.appendChild(fab);
    updateFab();
    let pressTimer = null, longPressed = false, startY = 0, startTop = 0, moved = false;
    fab.addEventListener("pointerdown", (e) => {
      longPressed = false; moved = false;
      startY = e.clientY; startTop = fab.getBoundingClientRect().top;
      pressTimer = setTimeout(() => { longPressed = true; togglePanel(); }, 520);
    });
    fab.addEventListener("pointermove", (e) => {
      if (Math.abs(e.clientY - startY) > 14) {
        moved = true; clearTimeout(pressTimer);
        const top = Math.min(innerHeight - 54, Math.max(6, startTop + e.clientY - startY));
        fab.style.top = `${top}px`;
        if (panel) panel.style.top = `${top + 54}px`;
      }
    });
    fab.addEventListener("pointerup", () => {
      clearTimeout(pressTimer);
      if (!longPressed && !moved) setPage(!pageOn);
    });
    fab.addEventListener("contextmenu", (e) => { e.preventDefault(); togglePanel(); });
    document.addEventListener("pointerdown", (e) => {
      if (panel && !panel.contains(e.target) && e.target !== fab) {
        panel.remove(); panel = null;
      }
    }, true);
  }

  function mountVideoFab() {
    const video = document.querySelector("video");
    if (!video) { vfab && vfab.remove(); vfab = null; return; }
    if (!vfab || !vfab.isConnected) {
      vfab = document.createElement("button");
      vfab.id = "lb-vfab"; vfab.textContent = "译";
      vfab.title = "双语字幕开关";
      vfab.addEventListener("click", (e) => { e.preventDefault(); e.stopPropagation(); setVideo(!videoOn); mountVideoFab(); });
      document.body.appendChild(vfab);
    }
    const r = video.getBoundingClientRect();
    vfab.style.left = `${Math.max(6, r.right - 48)}px`;
    vfab.style.top = `${Math.max(6, r.top + 8)}px`;
    vfab.classList.toggle("lb-on", videoOn);
    vfab.style.display = r.width > 120 && r.bottom > 0 && r.top < innerHeight ? "" : "none";
  }

  // ---------- boot / SPA ----------
  async function boot() {
    mountFab(); mountVideoFab();
    const saved = await storageGet(["lbDisplayMode", "lbSubtitleScale", "lbAutoSites"]);
    if (saved.lbDisplayMode) displayMode = saved.lbDisplayMode;
    if (saved.lbSubtitleScale) subtitleScale = saved.lbSubtitleScale;
    await refreshConfig();
    const autoSite = Array.isArray(saved.lbAutoSites) && saved.lbAutoSites.includes(host);
    if ((config.autoTranslate || autoSite) && !pageOn) setPage(true, true);
    if (document.querySelector("video") && autoSite && !videoOn) setVideo(true, true);
  }
  let lastURL = location.href;
  setInterval(() => {
    mountFab(); mountVideoFab();
    if (location.href === lastURL) return;
    lastURL = location.href;
    cache.clear();
    if (pageOn) { setPage(false, true).then(() => setPage(true, true)); }
    mountFab();
  }, 1200);
  if (document.body) boot();
  else document.addEventListener("DOMContentLoaded", boot);

  api.runtime.onMessage.addListener((message, sender, sendResponse) => {
    if (!message) return false;
    if (message.kind === "togglePage") { setPage(!pageOn).then(sendResponse); return true; }
    if (message.kind === "toggleVideo") { sendResponse(setVideo(!videoOn)); return false; }
    if (message.kind === "openPanel") { togglePanel(true).then(() => sendResponse({ ok: true })); return true; }
    if (message.kind === "state") { sendResponse({ pageOn, videoOn }); return false; }
    return false;
  });
})();
