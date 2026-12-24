// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC
//
// The engine beside the page. In: { id, call, with: […] }, a call of engine.js's. Out: { id, answer } or { id, failed },
// after which the engine is done with; and { loaded, of } as it comes down.
import { start } from "./engine.js";

const ready = (async () => {
  const response = await fetch(new URL("dimensional.wasm", import.meta.url));
  if (!response.ok) throw new Error(`The engine is not here (${response.status}).`);
  // How much has come, where it is known how much there is: what is sent is packed, and what is read is not.
  const all = Number(new URLSearchParams(self.location.search).get("size")) || 0;
  let loaded = 0, told = 0;
  const count = new TransformStream({ transform(part, out) {
    loaded += part.length; out.enqueue(part);
    if (loaded - told > 250000) { told = loaded; postMessage({ loaded, of: all }); }
  } });
  const module = await WebAssembly.compileStreaming(new Response(response.body.pipeThrough(count), { headers: { "Content-Type": "application/wasm" } }));
  return start(module);
})();
onmessage = async ({ data: { id, call, with: given } }) => {
  try {
    const answer = (await ready)[call](...given);
    postMessage({ id, answer }, answer?.glb ? [answer.glb] : []);
  } catch (error) { postMessage({ id, failed: String(error?.message ?? error) }); }
};
