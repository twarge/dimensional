// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC
//
// A model as a page keeps it before the engine is there: the engine's glTF with its numbers set out so that gzip makes
// little of them. Each is the step from the one before it, a byte of all of them at a time; and a place is told to about
// a thirty-thousandth of its mesh, which is finer than a screen. `unpacked(packed(glb))` is that glTF again.

const KINDS = { 5120: Int8Array, 5123: Uint16Array, 5125: Uint32Array, 5126: Float32Array };
const read = (glb) => {
  const length = new DataView(glb).getUint32(12, true);
  return { length, json: JSON.parse(new TextDecoder().decode(new Uint8Array(glb, 20, length))) };
};
// Each accessor of the file as one array, how many numbers of it make one thing, and how many of those are told.
function* arrays({ json, length }, glb) {
  for (const a of json.accessors ?? []) {
    const view = json.bufferViews[a.bufferView], type = KINDS[a.componentType], width = view.byteStride ?? (a.type === "VEC3" ? 3 : 1);
    yield { a, width, told: a.type === "VEC3" ? 3 : 1, array: new type(glb, 28 + length + view.byteOffset, a.count * width) };
  }
}

export function packed(glb) {
  const file = read(glb), { json } = file, bytes = [];
  for (const { a, width, told, array } of arrays(file, glb)) {
    if (a.componentType === 5126) a.step = 2 ** Math.ceil(Math.log2(Math.max(...a.max.map((h, i) => h - a.min[i]), 1e-6) / 32768));
    const steps = [];
    for (let k = 0; k < told; k++) for (let i = k, was = 0; i < array.length; i += width) {
      const now = a.step ? Math.round(array[i] / a.step) : array[i], by = now - was;
      steps.push(by < 0 ? -2 * by - 1 : 2 * by); was = now;
    }
    a.deep = steps.reduce((m, s) => Math.max(m, s < 256 ? 1 : s < 65536 ? 2 : s < 16777216 ? 3 : 4), 1);
    for (let b = 0; b < a.deep; b++) for (const s of steps) bytes.push(Math.floor(s / 256 ** b) & 255);
  }
  const head = new TextEncoder().encode(JSON.stringify(json)), out = new Uint8Array(4 + head.length + bytes.length);
  new DataView(out.buffer).setUint32(0, head.length, true); out.set(head, 4); out.set(bytes, 4 + head.length);
  return out;
}

export function unpacked(bytes) {
  const n = new DataView(bytes.buffer, bytes.byteOffset).getUint32(0, true), json = JSON.parse(new TextDecoder().decode(bytes.subarray(4, 4 + n)));
  const head = new TextEncoder().encode(JSON.stringify(json)), length = (head.length + 3) & ~3, size = json.buffers?.[0].byteLength ?? 0;
  const glb = new ArrayBuffer(20 + length + (size ? 8 + size : 0)), view = new DataView(glb);
  [0x46546c67, 2, glb.byteLength, length, 0x4e4f534a].forEach((word, i) => view.setUint32(i * 4, word, true));
  new Uint8Array(glb, 20, length).fill(32); new Uint8Array(glb, 20).set(head);
  if (size) { view.setUint32(20 + length, size, true); view.setUint32(24 + length, 0x004e4942, true); }
  let at = 4 + n;
  for (const { a, width, told, array } of arrays({ json, length }, glb)) {
    const all = a.count * told;
    for (let k = 0, j = 0; k < told; k++) for (let i = k, now = 0; i < array.length; i += width, j++) {
      let s = 0;
      for (let b = a.deep - 1; b >= 0; b--) s = s * 256 + bytes[at + b * all + j];
      now += s & 1 ? -(s + 1) / 2 : s / 2; array[i] = a.step ? now * a.step : now;
    }
    at += all * a.deep;
  }
  return glb;
}
