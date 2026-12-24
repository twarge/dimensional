// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC
//
// Builds documents with the engine a page runs, and no page, in the JavaScriptCore every Mac has: make-guide.py runs it.
//
//   bake.js -- ENGINE.wasm IN.json OUT-FOLDER
//
// IN.json: [{ name, files: { path: text }, sheets: true }]. OUT-FOLDER/NAME.pack is each one's model (page/pack.js), NAME-0.svg the
// sheets of its drawings, and said.json what the engine said of each, by name.
import "./jsc.js";
import { start } from "./page/engine.js";
import { packed, unpacked } from "./page/pack.js";

const [wasm, list, out] = arguments;
const engine = await start(new WebAssembly.Module(readFile(wasm, "binary")), print), told = {};
for (const { name, files, sheets } of JSON.parse(readFile(list))) {
  try {
    const { glb, said } = engine.build(files);
    if (glb) {
      const pack = packed(glb), again = packed(unpacked(pack));
      if (pack.length !== again.length || pack.some((b, i) => b !== again[i])) throw new Error("it does not unpack to what was packed");
      writeFile(`${out}/${name}.pack`, pack);
    }
    if (sheets) (said.drawings ?? []).forEach((_, i) => { const svg = engine.sheet(i); if (svg) writeFile(`${out}/${name}-${i}.svg`, svg); });
    told[name] = said;
  } catch (error) { told[name] = { error: `The engine stopped: ${error}`, stopped: true }; break; }
}
writeFile(`${out}/said.json`, JSON.stringify(told));
