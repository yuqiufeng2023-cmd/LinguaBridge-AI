const api = typeof browser !== "undefined" ? browser : chrome;
const $ = (id) => document.getElementById(id);
const native = (payload) => new Promise((resolve) =>
  api.runtime.sendMessage({ kind: "native", payload }, (reply) =>
    resolve(api.runtime.lastError
      ? { ok: false, error: api.runtime.lastError.message } : reply)));
const activeTab = () => new Promise((resolve) =>
  api.tabs.query({ active: true, currentWindow: true },
    (tabs) => resolve(tabs && tabs[0])));
const toTab = async (message) => {
  const tab = await activeTab();
  if (!tab) return { ok: false, error: "没有活动页面" };
  return new Promise((resolve) =>
    api.tabs.sendMessage(tab.id, message, (reply) =>
      resolve(api.runtime.lastError
        ? { ok: false, error: "此页面不能翻译，请在普通网页使用" } : reply)));
};
const storageGet = (keys) => new Promise((resolve) => {
  try { api.storage.local.get(keys, (v) => resolve(v || {})); }
  catch (_) { resolve({}); }
});
let config = null, host = "";

function engineText() {
  if (!config) return "读取引擎失败，请打开主 App 后重试";
  if (config.providerReady) {
    return `引擎：${config.providerName}${config.providerModel ? " · " + config.providerModel : ""}`;
  }
  if (config.providerStatus === "missingKey") {
    return "引擎还没同步：打开主 App 设置→浏览器插件，确认所选引擎已填 API Key";
  }
  if (config.providerStatus === "appleOffline") {
    return "主引擎是 Apple 离线，插件需云端引擎：在下方单独选一个";
  }
  return "未找到引擎：先打开 LinguaBridge 主 App 一次，再回来";
}
function render() {
  if (!config) return;
  $("source").value = config.sourceID;
  $("target").value = config.targetID;
  $("auto").checked = !!config.autoTranslate;
  $("engine").textContent = engineText();
  const select = $("provider");
  select.innerHTML = "";
  const follow = document.createElement("option");
  follow.value = ""; follow.textContent = "跟随主引擎";
  select.appendChild(follow);
  (config.providers || []).forEach((p) => {
    const option = document.createElement("option");
    option.value = p.id;
    option.textContent = `${p.name}${p.model ? " · " + p.model : ""}${p.ready ? "" : "（未同步）"}`;
    select.appendChild(option);
  });
  select.value = config.providerID || "";
}
async function save(patch) {
  const reply = await native({ type: "setConfig", ...patch });
  if (reply && reply.ok) { config = reply; render(); }
  return reply;
}
async function init() {
  const tab = await activeTab();
  try { host = tab && tab.url ? new URL(tab.url).hostname : ""; } catch (_) { host = ""; }
  const saved = await storageGet(["lbAutoSites", "lbDisplayMode"]);
  $("site").checked = !!host && Array.isArray(saved.lbAutoSites)
    && saved.lbAutoSites.includes(host);
  $("site").disabled = !host;
  if (saved.lbDisplayMode) $("display").value = saved.lbDisplayMode;
  config = await native({ type: "getConfig" });
  if (config && config.ok) render();
  else $("engine").textContent = "读取引擎失败，请打开主 App 后重试";
  const state = await toTab({ kind: "state" });
  if (state && state.pageOn) $("page").textContent = "关闭网页双语";
  if (state && state.videoOn) $("video").textContent = "关闭双语字幕";
}
$("source").onchange = () => save({ sourceID: $("source").value });
$("target").onchange = () => save({ targetID: $("target").value });
$("provider").onchange = async () => {
  await save({ providerID: $("provider").value });
  $("status").textContent = config && config.providerReady
    ? `已切换引擎：${config.providerName}` : engineText();
};
$("auto").onchange = () => save({ autoTranslate: $("auto").checked });
$("display").onchange = () => {
  try { api.storage.local.set({ lbDisplayMode: $("display").value }); } catch (_) {}
  $("status").textContent = "显示方式已保存，重新翻译网页后生效";
};
$("site").onchange = async () => {
  if (!host) return;
  const saved = await storageGet(["lbAutoSites"]);
  const sites = new Set(Array.isArray(saved.lbAutoSites) ? saved.lbAutoSites : []);
  if ($("site").checked) sites.add(host); else sites.delete(host);
  try { api.storage.local.set({ lbAutoSites: [...sites] }); } catch (_) {}
  $("status").textContent = $("site").checked
    ? `已记住 ${host}，以后打开自动翻译` : `已取消 ${host} 自动翻译`;
};
$("page").onclick = async () => {
  $("status").textContent = "翻译中…";
  const reply = await toTab({ kind: "togglePage" });
  $("status").textContent = reply && reply.ok
    ? (reply.count ? `已翻译 ${reply.count} 段，再点一次关闭` : "已关闭双语")
    : (reply && reply.error || "失败");
};
$("video").onclick = async () => {
  const reply = await toTab({ kind: "toggleVideo" });
  $("status").textContent = reply && reply.ok
    ? "双语字幕已开关切换；请确认视频已开启字幕" : (reply && reply.error || "失败");
};
$("panel").onclick = async () => {
  const reply = await toTab({ kind: "openPanel" });
  $("status").textContent = reply && reply.ok
    ? "已在网页打开设置面板" : (reply && reply.error || "失败");
};
init();
