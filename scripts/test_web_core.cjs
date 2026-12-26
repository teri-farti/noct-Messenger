// Exercise two isolated Go runtimes with the same bootstrap used by the worker.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const runtime = path.join(__dirname, '../client/web/runtime');
require(path.join(runtime, 'wasm_exec.js'));
const init = require(path.join(runtime, 'sql-wasm.js'));

async function session() {
  const go = new Go();
  const {instance} = await WebAssembly.instantiate(fs.readFileSync(path.join(runtime, 'core.wasm')), go.importObject);
  go.run(instance);
  const invoke = globalThis.invokeNoct;
  return (op, params = {}) => {
    const value = invoke(JSON.stringify({op, ...params}));
    assert.notEqual(value, null, op);
    return JSON.parse(value);
  };
}
async function run() {
  globalThis.SQL = await init();
  const a = await session(), b = await session();
  const alice = a('pair'), bob = b('pair');
  assert.notEqual(alice, bob);
  assert.equal(a('safety', {peer:bob}), b('safety', {peer:alice}));
  const bundle = b('bundles')[0];
  const data = Buffer.from([10,16,...crypto.getRandomValues(new Uint8Array(16)),26,2,111,107]).toString('base64');
  const envelope = a('send', {peer:bob, bundle, data, expires:Date.now()+60000});
  assert.equal(b('receive', {peer:alice, data:envelope}), data);
  assert.equal(b('page',{peer:alice})[0].Data, data);
  assert.equal(a('page',{peer:bob})[0].Sent, true);
  console.log('WebAssembly PQXDH round trip passed');
}
run().catch(e=>{ console.error(e.message); process.exitCode = 1; });
