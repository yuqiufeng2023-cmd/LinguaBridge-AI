const api = typeof browser !== "undefined" ? browser : chrome;
const $ = (id) => document.getElementById(id);
const native = (payload) => new Promise((resolve) =>
  api.runtime.sendMessage({ kind: "native", payload }, resolve));
const toTab = (message) => new Promise((resolve) =>
  api.tabs.query({ active: true, currentWindow: true }, (tabs) => {
    if (!tabs[0]) return resolve({ ok: false, error: "没有活动页面" });
    api.tabs.sendMessage(tabs[0].id, message, (reply) =>
      resolve(api.runtime.lastError
        ? { ok: false, error: "此页面不能翻译，请在普通网页使用" } : reply));
  }));
async function init() {
  const config = await native({ type: "getConfig" });
  if (config && config.ok) {
    $("source").value = config.sourceID; $("target").value = config.targetID;
    $("engine").textContent = config.providerReady
      ? `引擎：${config.providerName} · ${config.providerModel}（在主 App 插件设置里选）`
      : "未找到引擎，请先打开主 App 设置";
  } else $("engine").textContent = "读取引擎失败，请打开主 App 后重试";
}
const save = () => native({ type: "setConfig",
  sourceID: $("source").value, targetID: $("target").value });
$("source").onchange = save; $("target").onchange = save;
$("page").onclick = async () => {
  await save(); $("status").textContent = "翻译中…";
  const reply = await toTab({ kind: "togglePage" });
  $("status").textContent = reply && reply.ok
    ? (reply.count ? `已翻译 ${reply.count} 段，再点一次关闭` : "已关闭双语")
    : (reply && reply.error || "失败");
};
$("video").onclick = async () => {
  await save();
  const reply = await toTab({ kind: "toggleVideo" });
  $("status").textContent = reply && reply.ok
    ? "双语字幕已开关切换；请确认视频已开启字幕" : (reply && reply.error || "失败");
};
init();
