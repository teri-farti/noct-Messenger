importScripts("runtime/wasm_exec.js", "runtime/sql-wasm.js");
const ready = (async () => {
  const go = new Go();
  self.SQL = await initSqlJs({ locateFile: name => "runtime/" + name });
  const wasm = await fetch("runtime/core.wasm");
  const { instance } = await WebAssembly.instantiate(await wasm.arrayBuffer(), go.importObject);
  go.run(instance);
})();
self.onmessage = async ({ data: [id, data] }) => {
  try {
    await ready;
    postMessage([id, self.invokeNoct(data)]);
  } catch {
    postMessage([id, null]);
  }
};
