// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC
//
// What a browser has that JavaScriptCore's own command line has not, as much as engine.js asks for.
globalThis.TextEncoder ??= class {
  encode(text) {
    const packed = unescape(encodeURIComponent(text.toWellFormed())), out = new Uint8Array(packed.length);
    for (let i = 0; i < packed.length; i++) out[i] = packed.charCodeAt(i);
    return out;
  }
};
globalThis.TextDecoder ??= class {
  decode(bytes) {
    let out = "";
    for (let i = 0; i < bytes.length;) {
      const a = bytes[i++], n = a < 0x80 ? 0 : a < 0xe0 ? 1 : a < 0xf0 ? 2 : 3;
      let code = n ? a & (0x3f >> n) : a;
      for (let k = 0; k < n; k++) code = (code << 6) | (bytes[i++] & 0x3f);
      out += String.fromCodePoint(code);
    }
    return out;
  }
};
globalThis.crypto ??= { getRandomValues(bytes) { for (let i = 0; i < bytes.length; i++) bytes[i] = Math.random() * 256; return bytes; } };
