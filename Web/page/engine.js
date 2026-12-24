// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC
//
// Dimensional's core and kernel, dimensional.wasm, as calls a script can make. worker.js runs it beside a page, and
// ../bake.js with no page at all.
//
//   const engine = await start(module);            a compiled WebAssembly.Module
//   engine.build({ "model.cadmium": "…" })         → { glb, said }: the model, or null, and how it went
//   engine.sheet(0)                                → the first drawing's sheet, as SVG
//   engine.grab(node, at, toward), engine.pull(origin, way), engine.drop(keeps)     a thing dragged

export async function start(module, print = console.log) {
  let memory;
  const view = () => new DataView(memory.buffer), text = new TextDecoder(), utf8 = new TextEncoder();
  // The system calls the module names (WASI). It has a clock, chance and somewhere to print; there are no files.
  const none = (a, b) => { view().setUint32(a, 0, true); view().setUint32(b, 0, true); return 0; };
  const system = {
    args_get: () => 0, args_sizes_get: none, environ_get: () => 0, environ_sizes_get: none, sched_yield: () => 0,
    clock_res_get(_, at) { view().setBigUint64(at, 1000n, true); return 0; },
    clock_time_get(id, _, at) {
      const ms = id === 0 ? Date.now() : performance.now();
      view().setBigUint64(at, BigInt(Math.round(ms * 1e6)), true); return 0;
    },
    random_get(at, n) {
      for (let i = 0; i < n; i += 65536) crypto.getRandomValues(new Uint8Array(memory.buffer, at + i, Math.min(65536, n - i)));
      return 0;
    },
    fd_write(_, list, n, out) {
      let all = 0, said = "";
      for (let i = 0; i < n; i++) {
        const at = view().getUint32(list + i * 8, true), size = view().getUint32(list + i * 8 + 4, true);
        said += text.decode(new Uint8Array(memory.buffer, at, size).slice()); all += size;
      }
      if (said.trim()) print(said.trim());
      view().setUint32(out, all, true); return 0;
    },
    fd_fdstat_get(fd, at) {
      new Uint8Array(memory.buffer, at, 24).fill(0); view().setUint8(at, fd < 3 ? 2 : 0); return fd < 3 ? 0 : 8;
    },
    proc_exit(code) { throw new Error(`the engine ended (${code})`); },
  };
  const imports = {};
  for (const { module: from, name } of WebAssembly.Module.imports(module)) {
    (imports[from] ??= {})[name] = from !== "wasi_snapshot_preview1" ? () => { throw new Error(`${from}.${name} is not here`); }
      : system[name] ?? (() => 8); // no such file
  }
  const { exports } = await WebAssembly.instantiate(module, imports);
  memory = exports.memory;
  exports._initialize();

  const put = (bytes) => { const at = exports.web_alloc(bytes.length); new Uint8Array(memory.buffer, at, bytes.length).set(bytes); return at; };
  const take = (size, give) => {
    const n = size(), at = exports.web_alloc(n);
    give(at); const out = new Uint8Array(memory.buffer, at, n).slice(); exports.web_free(at); return out;
  };
  const answer = () => take(exports.web_answer_size, exports.web_answer);
  const said = () => JSON.parse(text.decode(take(exports.web_said_size, exports.web_said)));
  const six = (a, b, call) => {
    const at = exports.web_alloc(48); new Float64Array(memory.buffer, at, 6).set([...a, ...b]); call(at); exports.web_free(at);
  };
  return {
    build(files) {
      exports.web_clear();
      for (const [name, body] of Object.entries(files)) {
        const n = utf8.encode(name), b = utf8.encode(body), p = put(n), q = put(b);
        exports.web_file(p, n.length, q, b.length); exports.web_free(p); exports.web_free(q);
      }
      const made = exports.web_build();
      return { glb: made ? answer().buffer : null, said: said() };
    },
    sheet: (index) => (exports.web_sheet(index) ? text.decode(answer()) : null),
    grab(node, at, toward) { six(at, toward, (p) => exports.web_grab(node, p)); return said(); },
    pull(origin, way) { six(origin, way, (p) => exports.web_pull(p)); return said(); },
    drop(keeps) { const made = exports.web_drop(keeps ? 1 : 0); return { glb: made ? answer().buffer : null, said: said() }; },
  };
}
