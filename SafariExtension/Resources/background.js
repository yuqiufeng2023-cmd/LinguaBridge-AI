// Relay between content/popup and the native handler. The API key stays
// in the native side; JS only ever sees text and translations.
const api = typeof browser !== "undefined" ? browser : chrome;

api.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (!message || message.kind !== "native") return false;
  api.runtime.sendNativeMessage("application.id", message.payload)
    .then((reply) => sendResponse(reply))
    .catch((error) => sendResponse({ ok: false, error: String(error && error.message || error) }));
  return true; // async response
});
