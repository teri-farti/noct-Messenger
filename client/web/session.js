if ('serviceWorker' in navigator) {
  navigator.serviceWorker.register('sw.js').catch(() => console.warn('Shell cache unavailable'));
}
let worker;
let seq = 0;
const pending = new Map();
function closeSession() {
  worker?.terminate();
  worker = null;
  for (const resolve of pending.values()) resolve(null);
  pending.clear();
}
window.noctRequest = function (data) {
  if (data === "lock") {
    closeSession();
    return Promise.resolve("true");
  }
  if (!worker) {
    worker = new Worker("noct_worker.js");
    worker.onmessage = ({ data: [id, value] }) => {
      pending.get(id)?.(value);
      pending.delete(id);
    };
    worker.onerror = closeSession;
  }
  return new Promise(resolve => {
    pending.set(++seq, resolve);
    worker.postMessage([seq, data]);
  });
};
