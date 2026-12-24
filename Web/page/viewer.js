// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC
//
// A Dimensional document in a canvas, as the app draws it: the engine's glTF, its triangles and its edges as lines.
//
//   const doc = parse(glb);
//   const view = showModel(canvas, doc, { from: [1, -1, 0.8], hand });     hand moves things: see live.js
//   view.show(another); showSketch(canvas, doc, "Body/Sketch");
//
// The gestures are the app's: two fingers turn, with Shift they slide, a pinch or a mouse's wheel zooms, and a drag
// moves the part under it, or turns from empty canvas. A page is scrolled with the same two fingers, so a canvas takes
// them once it is clicked, and until something else is. No dependencies and no build step.

// ---- small vectors ---------------------------------------------------------------------------
const add = (a, b, s = 1) => [a[0] + b[0] * s, a[1] + b[1] * s, a[2] + b[2] * s];
const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const unit = (a) => { const l = Math.hypot(...a) || 1; return [a[0] / l, a[1] / l, a[2] / l]; };
const about = (v, k, t) => { // v turned by t about the unit vector k
  const c = Math.cos(t), s = Math.sin(t), x = cross(k, v), d = dot(k, v) * (1 - c);
  return [v[0] * c + x[0] * s + k[0] * d, v[1] * c + x[1] * s + k[1] * d, v[2] * c + x[2] * s + k[2] * d];
};
const IDENTITY = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1];
const place = (m, p, w = 1) => [0, 1, 2].map((r) => m[r] * p[0] + m[4 + r] * p[1] + m[8 + r] * p[2] + m[12 + r] * w);

// ---- the file --------------------------------------------------------------------------------
export function parse(bytes) {
  const head = new DataView(bytes), length = head.getUint32(12, true);
  const json = JSON.parse(new TextDecoder().decode(new Uint8Array(bytes, 20, length)));
  const start = 20 + length + 8;
  const read = (i) => {
    const a = json.accessors[i], v = json.bufferViews[a.bufferView];
    const type = { 5120: Int8Array, 5123: Uint16Array, 5125: Uint32Array, 5126: Float32Array }[a.componentType];
    const width = v.byteStride ? v.byteStride / type.BYTES_PER_ELEMENT : a.type === "VEC3" ? 3 : 1;
    return Object.assign(new type(bytes, start + v.byteOffset, a.count * width), { low: a.min, high: a.max });
  };
  const meshes = (json.meshes ?? []).map((m) => {
    const surface = m.primitives.find((p) => p.mode !== 1), edges = m.primitives.find((p) => p.mode === 1);
    return {
      positions: read(surface.attributes.POSITION), normals: read(surface.attributes.NORMAL), indices: read(surface.indices),
      points: edges && read(edges.attributes.POSITION), segments: edges && read(edges.indices),
      material: json.materials[surface.material],
    };
  });
  const parts = json.nodes.filter((n) => n.mesh !== undefined)
    .map((n) => ({ name: n.name, mesh: meshes[n.mesh], matrix: n.matrix ?? IDENTITY }));
  return { bytes: bytes.byteLength, meshes, parts, sketches: json.scenes[0].extras?.sketches ?? [] };
}

const dark = () => matchMedia("(prefers-color-scheme: dark)").matches;

// Pointers, wheel and pinch, the same for both views, as the app's CanvasInput.swift has them. On a trackpad two
// fingers turn the view, with Shift they slide it, and a pinch zooms. A mouse's wheel zooms, and so does Option with
// either. The right button turns and with Shift slides, the middle one slides. On glass one finger turns, two slide and
// pinch. The main button or a pen moves the thing it goes down on, where `grab` takes it, and otherwise turns.
function gestures(canvas, { turn, pan, zoom, roll, fit, grab }) {
  const down = new Map();
  let held = null; // what moves the thing in hand, once the pointer has gone 5 points
  canvas.tabIndex = 0; canvas.style.touchAction = "pan-y"; canvas.style.userSelect = canvas.style.webkitUserSelect = "none";
  const taken = () => document.activeElement === canvas;
  canvas.addEventListener("focus", () => { canvas.style.touchAction = "none"; });
  canvas.addEventListener("blur", () => { canvas.style.touchAction = "pan-y"; });
  canvas.addEventListener("keydown", (e) => {
    const step = { ArrowLeft: [-20, 0], ArrowRight: [20, 0], ArrowUp: [0, -20], ArrowDown: [0, 20] }[e.key], w = canvas.clientWidth / 2, h = canvas.clientHeight / 2;
    if (e.metaKey || e.ctrlKey) return;
    if (step) { if (turn && !e.shiftKey) turn(...step, null); else pan(...step); }
    else if (e.key === "+" || e.key === "=") zoom(1.25, w, h); else if (e.key === "-") zoom(0.8, w, h); else if (e.key === "0") fit();
    else return;
    e.preventDefault();
  });
  canvas.addEventListener("pointerdown", (e) => {
    canvas.focus({ preventScroll: true }); canvas.setPointerCapture(e.pointerId); down.set(e.pointerId, e);
    if (down.size > 1) { held?.end(false); held = null; }
    else if (grab && e.button === 0 && e.pointerType !== "touch" && !e.shiftKey && !e.ctrlKey) {
      const hand = grab(e.offsetX, e.offsetY);
      held = hand && { ...hand, from: e, moving: false };
    }
  });
  const up = (e) => {
    if (!down.delete(e.pointerId)) return;
    if (held?.moving) held.end(e.type === "pointerup");
    held = null; if (turn && !down.size) turn(0, 0, null);
  };
  canvas.addEventListener("pointerup", up);
  canvas.addEventListener("pointercancel", up);
  addEventListener("keydown", (e) => { if (e.key === "Escape" && held) { if (held.moving) held.end(false); held = null; down.clear(); } });
  canvas.addEventListener("pointermove", (e) => {
    const was = down.get(e.pointerId);
    if (!was) return;
    const dx = e.offsetX - was.offsetX, dy = e.offsetY - was.offsetY;
    if (held) {
      if (!held.moving && Math.hypot(e.offsetX - held.from.offsetX, e.offsetY - held.from.offsetY) >= 5) held.moving = held.begin();
      if (held.moving) held.move(e.offsetX, e.offsetY);
    } else if (down.size === 2) {
      const other = [...down.values()].find((p) => p.pointerId !== e.pointerId);
      const span = (p) => Math.hypot(p.offsetX - other.offsetX, p.offsetY - other.offsetY) || 1;
      pan(dx / 2, dy / 2);
      zoom(span(e) / span(was), (e.offsetX + other.offsetX) / 2, (e.offsetY + other.offsetY) / 2);
    } else if (turn && !e.shiftKey && !(e.buttons & 4)) turn(dx, dy, e.timeStamp);
    else pan(dx, dy);
    down.set(e.pointerId, e);
  });
  canvas.addEventListener("contextmenu", (e) => e.preventDefault());
  // A page is not told which of the two scrolled. A mouse's wheel goes a notch at a time, straight up or down: in
  // lines, or in the 120ths Windows counts by, which a trackpad's do not come to. What began a scroll carries it on.
  let last = -Infinity, wheel = false;
  canvas.addEventListener("wheel", (e) => {
    if (!taken() && !e.ctrlKey) return; // the page's
    e.preventDefault();
    if (held?.moving) return;
    if (e.timeStamp - last > 200) wheel = e.deltaMode !== 0 || (e.deltaX === 0 && e.wheelDeltaY && e.wheelDeltaY % 120 === 0 && e.wheelDeltaY !== -3 * e.deltaY);
    last = e.timeStamp;
    if (e.ctrlKey) zoom(1 / Math.max(0.2, 1 + e.deltaY * 0.01), e.offsetX, e.offsetY); // a pinch, as browsers tell of one
    else if (e.altKey || (wheel && !e.shiftKey)) zoom(Math.exp(-e.deltaY * (e.deltaMode ? 0.03 : 0.002)), e.offsetX, e.offsetY);
    else if (e.shiftKey || !turn) pan(-e.deltaX, -e.deltaY);
    else turn(-e.deltaX * 0.5, -e.deltaY * 0.5, null); // half a drag's turn, as in the app
  }, { passive: false });
  // Safari tells of a pinch and a twist itself.
  let scale = 1, angle = 0;
  canvas.addEventListener("gesturestart", (e) => { e.preventDefault(); scale = 1; angle = 0; });
  canvas.addEventListener("gesturechange", (e) => {
    e.preventDefault(); if (down.size) return;
    const box = canvas.getBoundingClientRect();
    zoom(e.scale / scale, e.clientX - box.x, e.clientY - box.y); roll?.((angle - e.rotation) * Math.PI / 180); scale = e.scale; angle = e.rotation;
  });
  canvas.addEventListener("dblclick", fit);
}

// Draws on the next frame, however often it is asked, and again when the size or appearance changes: while it is near
// the screen, and when it comes near. `rest` is told when it goes.
function painter(canvas, paint, rest) {
  let asked = false, near = false;
  const ask = () => { if (!asked && near) { asked = true; requestAnimationFrame(() => { asked = false; if (canvas.clientWidth) paint(); }); } };
  new ResizeObserver(ask).observe(canvas);
  new IntersectionObserver((seen) => { near = seen.at(-1).isIntersecting; if (near) ask(); else rest?.(); }, { rootMargin: "50%" }).observe(canvas);
  matchMedia("(prefers-color-scheme: dark)").addEventListener("change", ask);
  return ask;
}
function size(canvas) {
  const ratio = devicePixelRatio || 1, w = Math.round(canvas.clientWidth * ratio), h = Math.round(canvas.clientHeight * ratio);
  if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; }
  return { w, h, ratio };
}

// ---- the model -------------------------------------------------------------------------------
const CAMERA = `uniform vec3 eye, right, up, ahead; uniform vec4 lens; // lens: 1/(tan*aspect), 1/tan, near, far
vec4 seen(vec3 p) { vec3 d = p - eye; float z = dot(d, ahead);
  return vec4(dot(d, right) * lens.x, dot(d, up) * lens.y, (z * (lens.w + lens.z) - 2.0 * lens.w * lens.z) / (lens.w - lens.z), z); }`;
const SURFACE = [`#version 300 es
in vec3 position; in vec3 normal; uniform mat4 stand; out vec3 n; out vec3 at; ${CAMERA}
void main() { vec4 p = stand * vec4(position, 1.0); at = p.xyz; n = mat3(stand) * normal; gl_Position = seen(p.xyz); }`,
// The app's two lamps on the camera, key and fill, with a plain sky in place of its environment.
`#version 300 es
precision highp float; in vec3 n; in vec3 at; out vec4 color; ${CAMERA}
uniform vec4 base; uniform vec2 finish; // metallic, roughness
float lamp(vec3 N, vec3 V, vec3 L, float rough, out float shine) {
  vec3 H = normalize(L + V); float a = max(rough * rough, 0.05), h = max(dot(N, H), 0.0), d = h * h * (a * a - 1.0) + 1.0;
  float l = max(dot(N, L), 0.0); shine = l * a * a / (4.0 * d * d) / max(0.35, max(dot(N, V), l)); return l; }
void main() {
  vec3 V = normalize(eye - at), N = normalize(n); if (dot(N, V) < 0.0) N = -N;
  vec3 key = -normalize(0.35 * right - 0.45 * up + ahead), fill = -normalize(-0.5 * right + 0.3 * up + ahead);
  float s1, s2, l1 = lamp(N, V, key, finish.y, s1), l2 = lamp(N, V, fill, finish.y, s2);
  vec3 f0 = mix(vec3(0.04), base.rgb, finish.x);
  float sky = 0.5 + 0.5 * N.z, rim = pow(1.0 - max(dot(N, V), 0.0), 5.0);
  vec3 c = base.rgb * (1.0 - 0.55 * finish.x) * (0.72 * l1 + 0.27 * l2 + 0.10 + 0.14 * sky) + f0 * (0.9 * s1 + 0.35 * s2 + 0.35 * sky) + 0.06 * rim;
  color = vec4(pow(c, vec3(1.0 / 2.2)) * base.a, base.a); }`];
// A line is a quad as wide as asked, brought a little nearer the eye so that its own faces do not hide it.
const LINE = [`#version 300 es
in vec3 a; in vec3 b; in vec2 corner; uniform mat4 stand; uniform vec3 screen; ${CAMERA}
void main() { vec3 A = (stand * vec4(a, 1.0)).xyz, B = (stand * vec4(b, 1.0)).xyz;
  vec4 p = seen(A + (eye - A) * 0.0015), q = seen(B + (eye - B) * 0.0015);
  vec2 way = (q.xy / q.w - p.xy / p.w) * screen.xy; way = length(way) > 1e-6 ? normalize(way) : vec2(1, 0);
  vec4 r = corner.x < 0.5 ? p : q; r.xy += vec2(-way.y, way.x) * corner.y * screen.z / screen.xy * r.w; gl_Position = r; }`,
`#version 300 es
precision highp float; uniform vec4 ink; out vec4 color; void main() { color = ink; }`];

function program(gl, [vertex, fragment], names) {
  const p = gl.createProgram();
  for (const [kind, text] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
    const s = gl.createShader(kind); gl.shaderSource(s, text); gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
    gl.attachShader(p, s);
  }
  names.forEach((name, i) => gl.bindAttribLocation(p, i, name));
  gl.linkProgram(p);
  const at = {};
  for (let i = 0; i < gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS); i++) {
    const { name } = gl.getActiveUniform(p, i); at[name] = gl.getUniformLocation(p, name);
  }
  return { p, at };
}

// Every model on a page is drawn by the one card, on a canvas of its own that nobody sees, and copied to where it is
// shown: a browser lets a page have some sixteen, and a page may show a hundred.
let stage = null;
function card() {
  if (stage) return stage;
  const canvas = document.createElement("canvas"), gl = canvas.getContext("webgl2", { antialias: true });
  if (!gl) throw new Error("This browser has no WebGL 2 to draw with.");
  const corners = gl.createBuffer();
  gl.bindBuffer(gl.ARRAY_BUFFER, corners); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([0, -1, 1, -1, 0, 1, 1, 1]), gl.STATIC_DRAW);
  canvas.addEventListener("webglcontextlost", () => { stage = null; dispatchEvent(new Event("resize")); });
  return (stage = { canvas, gl, corners, surface: program(gl, SURFACE, ["position", "normal"]), line: program(gl, LINE, ["a", "b", "corner"]) });
}

export function showModel(canvas, doc, { from, hand } = {}) {
  const paper = canvas.getContext("2d", { alpha: false });
  let on = null, gl, surface, line, corners, made = []; // what the document shown has on the card
  const buffer = (data, kind = gl.ARRAY_BUFFER, use = gl.STATIC_DRAW) => {
    const b = gl.createBuffer(), its = gl; made.push(() => its.deleteBuffer(b)); gl.bindBuffer(kind, b); if (data) gl.bufferData(kind, data, use); return b;
  };
  const strokes = (ends, use) => {
    const vao = gl.createVertexArray(); gl.bindVertexArray(vao); made.push(() => gl.deleteVertexArray(vao));
    const b = buffer(ends, gl.ARRAY_BUFFER, use);
    for (const i of [0, 1]) { gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, 3, gl.FLOAT, false, 24, i * 12); gl.vertexAttribDivisor(i, 1); }
    gl.bindBuffer(gl.ARRAY_BUFFER, corners); gl.enableVertexAttribArray(2); gl.vertexAttribPointer(2, 2, gl.FLOAT, false, 0, 0);
    gl.bindVertexArray(null);
    return { vao, b, count: ends ? ends.length / 6 : 0 };
  };
  let low, high, middle, radius, outer; // outer: the corners of the box around each part
  const rest = () => { for (const drop of made) drop(); made = []; on = null; };
  const load = () => {
  if (on === card()) return;
  rest(); on = stage; ({ gl, surface, line, corners } = on);
  for (const m of doc.meshes) {
    m.vao = gl.createVertexArray(); gl.bindVertexArray(m.vao); made.push(() => gl.deleteVertexArray(m.vao));
    buffer(m.positions); gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 0, 0);
    buffer(m.normals); gl.enableVertexAttribArray(1); gl.vertexAttribPointer(1, 3, gl.BYTE, true, 4, 0);
    buffer(m.indices, gl.ELEMENT_ARRAY_BUFFER);
    m.wide = m.indices.BYTES_PER_ELEMENT === 4 ? gl.UNSIGNED_INT : gl.UNSIGNED_SHORT;
    gl.bindVertexArray(null);
    if (m.segments) {
      const ends = new Float32Array(m.segments.length * 3);
      m.segments.forEach((p, i) => ends.set(m.points.subarray(p * 3, p * 3 + 3), i * 3));
      m.edges = strokes(ends, gl.STATIC_DRAW);
    }
    // The triangles an outline can cross: those whose corners' normals differ (MeshOutline.swift).
    const N = m.normals, I = m.indices, curved = [];
    const alike = (i, j) => N[i * 4] * N[j * 4] + N[i * 4 + 1] * N[j * 4 + 1] + N[i * 4 + 2] * N[j * 4 + 2] > 16115;
    for (let t = 0; t < I.length; t += 3) if (!(alike(I[t], I[t + 1]) && alike(I[t + 1], I[t + 2]) && alike(I[t + 2], I[t]))) curved.push(t);
    m.curved = curved;
  }
  for (const part of doc.parts) part.outline = part.mesh.curved.length ? strokes(null) : null;
  };
  const take = (next) => {
  rest(); doc = next;
  for (const part of doc.parts) part.stood = part.matrix;
  low = [Infinity, Infinity, Infinity]; high = [-Infinity, -Infinity, -Infinity]; outer = [];
  for (const { mesh: { positions: { low: l, high: h } }, matrix } of doc.parts) {
    for (let i = 0; i < 8; i++) {
      const p = place(matrix, [i & 1 ? h[0] : l[0], i & 2 ? h[1] : l[1], i & 4 ? h[2] : l[2]]);
      outer.push(p); low = low.map((x, k) => Math.min(x, p[k])); high = high.map((x, k) => Math.max(x, p[k]));
    }
  }
  if (!doc.parts.length) { low = [-1, -1, -1]; high = [1, 1, 1]; }
  middle = add(low, high).map((x) => x / 2); radius = Math.hypot(...add(high, low, -1)) / 2 || 1;
  };
  take(doc);
  const HALF = Math.tan(Math.PI / 8); // the app's 45 degrees, Viewpoint.standardFieldOfView
  const view = {};
  const fit = () => { // the app's isometric, from the front right, Z up
    view.back = unit(from ?? [1, -1, 1]);
    view.up = unit(add([0, 0, 1], view.back, -view.back[2])); view.target = middle; view.zoom = 1; view.fresh = true;
    // As near as shows all of it, with a little room round it.
    const right = unit(cross(view.up, view.back)), wide = HALF * canvas.clientWidth / canvas.clientHeight; let away = 0;
    for (const p of outer) {
      const d = add(p, middle, -1), toward = dot(d, view.back);
      away = Math.max(away, Math.abs(dot(d, right)) / wide + toward, Math.abs(dot(d, view.up)) / HALF + toward);
    }
    if (away > 0 && wide > 0) view.zoom = away * 1.12 / far();
  };
  const far = () => radius / Math.sin(Math.PI / 8) * view.zoom / Math.min(1, canvas.clientWidth / canvas.clientHeight);

  // Where each curved face turns from facing the eye to facing away: found again for each view.
  const outline = (part, eye) => {
    const { mesh: { positions: P, normals: N, indices: I, curved }, matrix: m } = part;
    const e = add(eye, [m[12], m[13], m[14]], -1), own = [0, 4, 8].map((c) => m[c] * e[0] + m[c + 1] * e[1] + m[c + 2] * e[2]);
    const side = (i) => N[i * 4] * (own[0] - P[i * 3]) + N[i * 4 + 1] * (own[1] - P[i * 3 + 1]) + N[i * 4 + 2] * (own[2] - P[i * 3 + 2]);
    const out = [];
    for (const t of curved) {
      const c = [I[t], I[t + 1], I[t + 2]], s = c.map(side);
      if ((s[0] > 0) === (s[1] > 0) && (s[1] > 0) === (s[2] > 0)) continue;
      for (let k = 0; k < 3; k++) {
        const j = (k + 1) % 3;
        if ((s[k] > 0) === (s[j] > 0)) continue;
        const f = s[k] / (s[k] - s[j]), a = c[k] * 3, b = c[j] * 3;
        out.push(P[a] + (P[b] - P[a]) * f, P[a + 1] + (P[b + 1] - P[a + 1]) * f, P[a + 2] + (P[b + 2] - P[a + 2]) * f);
      }
    }
    gl.bindBuffer(gl.ARRAY_BUFFER, part.outline.b); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(out), gl.STREAM_DRAW);
    part.outline.count = out.length / 6;
  };

  const stats = { frames: 0, ms: 0 };
  const ask = painter(canvas, () => {
    load(); if (view.unfit) { view.unfit = false; fit(); }
    const began = performance.now(), { w, h, ratio } = size(canvas), light = !dark(), all = on.canvas;
    if (all.width < w || all.height < h) { all.width = Math.max(all.width, w); all.height = Math.max(all.height, h); }
    const distance = far(), eye = add(view.target, view.back, distance), right = unit(cross(view.up, view.back));
    const reach = Math.hypot(...add(eye, middle, -1)), near = Math.max(reach - radius * 1.1, radius * 0.002), depth = reach + radius * 1.1;
    const ground = light ? 0.925 : 0.12;
    gl.viewport(0, 0, w, h); gl.clearColor(ground, ground, ground, 1); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.enable(gl.DEPTH_TEST);
    const look = ({ p, at }) => {
      gl.useProgram(p); gl.uniform3fv(at.eye, eye); gl.uniform3fv(at.right, right); gl.uniform3fv(at.up, view.up);
      gl.uniform3fv(at.ahead, view.back.map((x) => -x)); gl.uniform4f(at.lens, h / w / HALF, 1 / HALF, near, depth);
    };
    const solid = (part) => {
      const { mesh, matrix } = part, pbr = mesh.material.pbrMetallicRoughness;
      gl.uniformMatrix4fv(surface.at.stand, false, matrix); gl.uniform4fv(surface.at.base, pbr.baseColorFactor);
      gl.uniform2f(surface.at.finish, pbr.metallicFactor, pbr.roughnessFactor);
      gl.bindVertexArray(mesh.vao); gl.drawElements(gl.TRIANGLES, mesh.indices.length, mesh.wide, 0);
    };
    const clear = (part) => part.mesh.material.alphaMode === "BLEND";
    look(surface); gl.enable(gl.POLYGON_OFFSET_FILL); gl.polygonOffset(1, 1);
    doc.parts.filter((p) => !clear(p)).forEach(solid);
    look(line); gl.uniform3f(line.at.screen, w, h, 0.65 * ratio);
    const ink = light ? 0.08 : 0.03; gl.uniform4f(line.at.ink, ink, ink, ink, 1);
    for (const part of doc.parts) {
      gl.uniformMatrix4fv(line.at.stand, false, part.matrix);
      if (part.outline) outline(part, eye);
      for (const s of [part.mesh.edges, part.outline]) if (s?.count) { gl.bindVertexArray(s.vao); gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, s.count); }
    }
    look(surface); gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA); gl.depthMask(false);
    doc.parts.filter(clear).forEach(solid);
    gl.depthMask(true); gl.disable(gl.BLEND); gl.disable(gl.POLYGON_OFFSET_FILL); gl.bindVertexArray(null);
    paper.drawImage(all, 0, all.height - h, w, h, 0, 0, w, h);
    stats.frames++; stats.ms = performance.now() - began;
  }, rest);
  // The line of sight through a point of the canvas, and what it strikes first.
  const sight = (x, y) => {
    const w = canvas.clientWidth, h = canvas.clientHeight, right = unit(cross(view.up, view.back)), k = 2 * HALF / h;
    return { origin: add(view.target, view.back, far()), way: unit(add(add(view.back.map((v) => -v), right, (x - w / 2) * k), view.up, (h / 2 - y) * k)) };
  };
  const struck = ({ origin, way }) => {
    let best = null, reach = Infinity;
    doc.parts.forEach(({ mesh: { positions: P, indices: I }, matrix: m }, node) => {
      const turned = (v) => [0, 4, 8].map((c) => m[c] * v[0] + m[c + 1] * v[1] + m[c + 2] * v[2]);
      const o = turned(add(origin, [m[12], m[13], m[14]], -1)), d = turned(way);
      let from = 0, to = reach; // the box around it first
      for (let k = 0; k < 3; k++) { const a = (P.low[k] - 1e-3 - o[k]) / d[k], b = (P.high[k] + 1e-3 - o[k]) / d[k]; from = Math.max(from, Math.min(a, b)); to = Math.min(to, Math.max(a, b)); }
      if (!(from <= to)) return;
      for (let t = 0; t < I.length; t += 3) {
        const a = I[t] * 3, b = I[t + 1] * 3, c = I[t + 2] * 3;
        const ux = P[b] - P[a], uy = P[b + 1] - P[a + 1], uz = P[b + 2] - P[a + 2], vx = P[c] - P[a], vy = P[c + 1] - P[a + 1], vz = P[c + 2] - P[a + 2];
        const px = d[1] * vz - d[2] * vy, py = d[2] * vx - d[0] * vz, pz = d[0] * vy - d[1] * vx, det = ux * px + uy * py + uz * pz;
        if (Math.abs(det) < 1e-12) continue;
        const sx = o[0] - P[a], sy = o[1] - P[a + 1], sz = o[2] - P[a + 2], f = (sx * px + sy * py + sz * pz) / det;
        if (f < 0 || f > 1) continue;
        const qx = sy * uz - sz * uy, qy = sz * ux - sx * uz, qz = sx * uy - sy * ux, g = (d[0] * qx + d[1] * qy + d[2] * qz) / det;
        if (g < 0 || f + g > 1) continue;
        const z = (vx * qx + vy * qy + vz * qz) / det;
        if (z > 0 && z < reach) { reach = z; best = { node, at: null }; }
      }
    });
    if (best) best.at = add(origin, way, reach);
    return best;
  };
  const slide = (dx, dy) => { view.fresh = false; // screen points to the plane through the target
    const k = 2 * HALF * far() / canvas.clientHeight, right = cross(view.up, view.back);
    view.target = add(add(view.target, right, -dx * k), view.up, dy * k);
  };
  // The view square to the document that this one is nearest, and how far a view is from it (Turntable.squared).
  const squared = () => {
    const axis = (v) => { const k = [0, 1, 2].reduce((a, b) => (Math.abs(v[b]) > Math.abs(v[a]) ? b : a)); return [0, 1, 2].map((i) => (i === k ? Math.sign(v[k]) : 0)); };
    const back = axis(view.back); return { back, up: axis(add(view.up, back, -dot(view.up, back))) };
  };
  const apart = (a, b) => {
    const trace = dot(a.back, b.back) + dot(a.up, b.up) + dot(cross(a.up, a.back), cross(b.up, b.back));
    return Math.acos(Math.min(1, Math.max(-1, (trace - 1) / 2)));
  };
  // About the screen's own axes, as Turntable.orbited has it: one turn, square across the way the hand went.
  const orbit = (dx, dy) => {
    view.fresh = false;
    const angle = Math.hypot(dx, dy) * 0.01; if (!angle) return;
    const axis = unit(add(view.up.map((v) => v * dx), unit(cross(view.up, view.back)), dy));
    view.back = unit(about(view.back, axis, -angle)); view.up = about(view.up, axis, -angle); view.up = unit(add(view.up, view.back, -dot(view.up, view.back)));
  };
  const LET = 4 * Math.PI / 180, CATCH = 2.5 * Math.PI / 180, copy = ({ back, up }) => ({ back, up });
  let drag = null; // an orbit under way stops at a square view it comes up to slowly (OrbitDrag)
  gestures(canvas, {
    turn(dx, dy, time) {
      if (time === null) { drag = null; orbit(dx, dy); ask(); return; }
      if (!drag) { const q = squared(); drag = { time, speed: null, held: null, shunned: apart(view, q) <= CATCH ? q : null }; }
      const pace = Math.hypot(dx, dy);
      if (pace && time > drag.time) { const now = pace / Math.max((time - drag.time) / 1000, 1 / 240); drag.speed = drag.speed === null ? now : drag.speed * 0.6 + now * 0.4; drag.time = time; }
      if (drag.held) {
        const { square, free } = drag.held; Object.assign(view, free); orbit(dx, dy);
        if (apart(view, square) <= LET) { drag.held.free = copy(view); Object.assign(view, square); return; }
        Object.assign(view, square); orbit(dx, dy); drag.held = null; drag.shunned = square; ask(); return;
      }
      orbit(dx, dy);
      if (drag.shunned && apart(view, drag.shunned) > LET) drag.shunned = null;
      const square = squared();
      if (pace && drag.speed !== null && drag.speed <= 60 && apart(view, square) <= CATCH && !(drag.shunned && apart(square, drag.shunned) <= CATCH)) {
        drag.held = { square, free: copy(view) }; Object.assign(view, square);
      }
      ask();
    },
    pan(dx, dy) { slide(dx, dy); ask(); },
    roll(by) { view.up = about(view.up, view.back, by); ask(); },
    zoom(by, x, y) { // what is under the pointer stays there, and on the model the eye closes on it
      view.fresh = false; const old = view.zoom, zoomed = Math.min(40, Math.max(0.02, old / by)), hit = struck(sight(x, y));
      if (hit) { view.target = add(hit.at, add(view.target, hit.at, -1), zoomed / old); view.zoom = zoomed; ask(); return; }
      const cx = x - canvas.clientWidth / 2, cy = y - canvas.clientHeight / 2;
      slide(-cx, -cy); view.zoom = zoomed; slide(cx, cy); ask();
    },
    fit() { fit(); ask(); },
    grab: hand && ((x, y) => {
      const hit = hand.ready() && struck(sight(x, y));
      if (!hit) return null;
      const toward = view.back;
      return { begin: () => hand.grab(hit.node, hit.at, toward), move: (px, py) => { const s = sight(px, py); hand.pull(s.origin, s.way); }, end: (keeps) => hand.drop(keeps) };
    }),
  });
  view.unfit = true; ask();
  // Another document in its place, looked at from where this one was: or all of it, where nobody has moved the view and
  // it is another size.
  const show = (next) => {
    const was = radius; take(next); view.zoom *= was / radius;
    if (view.fresh && Math.abs(radius / was - 1) > 0.2) view.unfit = true;
    ask();
  };
  // Each node named has gone so far, in the document, from where it was built; the others are where they were.
  const carry = (moves) => {
    doc.parts.forEach((part, i) => {
      const m = moves[i], s = part.stood;
      part.matrix = m ? [0, 1, 2, 3].flatMap((c) => [0, 1, 2, 3].map((r) => m[r] * s[c * 4] + m[4 + r] * s[c * 4 + 1] + m[8 + r] * s[c * 4 + 2] + m[12 + r] * s[c * 4 + 3])) : s;
    });
    ask();
  };
  return { view, stats, fit, draw: ask, show, carry, sight, struck, parts: () => doc.parts };
}

// ---- a sketch --------------------------------------------------------------------------------
// The colors are CanvasPalette's, light and dark, and the strokes SketchOverlay's.
const INK = {
  light: { ground: "#ececec", free: "#1a1a1a", held: "rgb(0,140,51)", construction: "rgb(38,89,230)", projected: "rgb(128,51,204)",
    driving: "rgb(179,77,20)", reference: "rgb(51,102,204)", axes: ["rgba(214,56,51,.6)", "rgba(51,158,64,.6)"], label: "rgba(255,255,255,.85)" },
  dark: { ground: "#1f1f1f", free: "#fff", held: "rgb(77,242,102)", construction: "rgb(102,153,255)", projected: "rgb(191,128,255)",
    driving: "rgb(255,140,89)", reference: "rgb(140,191,255)", axes: ["rgba(230,77,77,.5)", "rgba(77,217,102,.5)"], label: "rgba(0,0,0,.75)" },
};
export function showSketch(canvas, doc, name) {
  const c = canvas.getContext("2d");
  let sketch, low, high;
  const reach = (x, y) => { low = [Math.min(low[0], x), Math.min(low[1], y)]; high = [Math.max(high[0], x), Math.max(high[1], y)]; };
  const take = (next) => {
    sketch = next.sketches.find((s) => s.name === name) ?? next.sketches[0] ?? { curves: [], dimensions: [] };
    low = [Infinity, Infinity]; high = [-Infinity, -Infinity];
    for (const p of sketch.curves) {
      if (p.pts) for (let i = 0; i < p.pts.length; i += 2) reach(p.pts[i], p.pts[i + 1]);
      else if (p.o) { reach(p.o[0] - p.r, p.o[1] - p.r); reach(p.o[0] + p.r, p.o[1] + p.r); }
      else { reach(...p.a); if (p.b) reach(...p.b); }
    }
    if (!sketch.curves.length) { low = [-10, -10]; high = [10, 10]; }
  };
  take(doc);
  const view = { scale: 0 }; // points of the screen to a millimeter, and what is in the middle
  const fit = () => {
    const room = Math.min(70, canvas.clientHeight * 0.2), w = canvas.clientWidth - 2 * room, h = canvas.clientHeight - 2 * room;
    view.scale = Math.max(1e-6, Math.min(w / Math.max(high[0] - low[0], 1e-6), h / Math.max(high[1] - low[1], 1e-6)));
    view.x = (low[0] + high[0]) / 2; view.y = (low[1] + high[1]) / 2; view.fresh = true;
  };
  const ask = painter(canvas, () => {
    const { ratio } = size(canvas), w = canvas.clientWidth, h = canvas.clientHeight, ink = dark() ? INK.dark : INK.light;
    if (!view.scale) fit();
    const k = view.scale, X = (x) => w / 2 + (x - view.x) * k, Y = (y) => h / 2 - (y - view.y) * k;
    c.setTransform(ratio, 0, 0, ratio, 0, 0); c.fillStyle = ink.ground; c.fillRect(0, 0, w, h);
    const stroke = (color, width, path, dash = []) => { c.beginPath(); path(); c.strokeStyle = color; c.lineWidth = width; c.setLineDash(dash); c.lineCap = dash.length ? "butt" : "round"; c.stroke(); };
    stroke(ink.axes[0], 1, () => { c.moveTo(0, Y(0)); c.lineTo(w, Y(0)); });
    stroke(ink.axes[1], 1, () => { c.moveTo(X(0), 0); c.lineTo(X(0), h); });
    const spot = (x, y, r, color) => { c.beginPath(); c.arc(X(x), Y(y), r, 0, 7); c.fillStyle = color; c.fill(); };
    for (const p of sketch.curves) {
      const color = p.p ? ink.projected : p.c ? ink.construction : sketch.constrained ? ink.held : ink.free;
      if (p.k === "point") { spot(...p.a, 3.5, color); continue; }
      stroke(color, 1.5, () => {
        if (p.k === "line") { c.moveTo(X(p.a[0]), Y(p.a[1])); c.lineTo(X(p.b[0]), Y(p.b[1])); }
        else if (p.o) c.arc(X(p.o[0]), Y(p.o[1]), p.r * k, -(p.from ?? 0), -((p.from ?? 0) + (p.sweep ?? 2 * Math.PI)), (p.sweep ?? 1) > 0);
        else for (let i = 0; i < p.pts.length; i += 2) c.lineTo(X(p.pts[i]), Y(p.pts[i + 1]));
      }, p.c && !p.p ? [6, 4] : []);
      if (p.k === "line") { spot(...p.a, 2.5, color); spot(...p.b, 2.5, color); }
      if (p.k === "arc") for (const a of [p.from, p.from + p.sweep]) spot(p.o[0] + p.r * Math.cos(a), p.o[1] + p.r * Math.sin(a), 2.5, color);
      if (p.o) spot(...p.o, 2.5, color);
    }
    // Each place of a dimension is where it is at no stand-off, and how far it goes for a point of the screen.
    for (const d of sketch.dimensions) {
      const color = d.driving ? ink.driving : ink.reference, at = (v, i = 0) => [X(v[i] + v[i + 2] / k), Y(v[i + 1] + v[i + 3] / k)];
      c.globalAlpha = 0.7;
      for (const l of d.lines) stroke(color, 0.75, () => { c.moveTo(...at(l)); c.lineTo(...at(l, 4)); });
      for (const a of d.arrows) {
        const [x, y] = at(a), dx = a[4], dy = -a[5];
        c.beginPath(); c.moveTo(x, y); c.lineTo(x - dx * 7 - dy * 2.5, y - dy * 7 + dx * 2.5); c.lineTo(x - dx * 7 + dy * 2.5, y - dy * 7 - dx * 2.5);
        c.closePath(); c.fillStyle = color; c.fill();
      }
      c.globalAlpha = 1;
      let [dx, dy] = [d.reads[0], -d.reads[1]];
      if (dx < -1e-3 || (Math.abs(dx) <= 1e-3 && dy > 0)) [dx, dy] = [-dx, -dy];
      c.save(); c.translate(...at(d.at)); c.rotate(Math.atan2(dy, dx));
      c.font = "500 11px ui-monospace, SFMono-Regular, Menlo, monospace"; c.textAlign = "center"; c.textBaseline = "middle";
      const wide = c.measureText(d.text).width + 12;
      c.beginPath(); c.roundRect(-wide / 2, -8.5, wide, 17, 8.5); c.fillStyle = ink.label; c.fill();
      c.strokeStyle = color; c.lineWidth = 1; c.setLineDash([]); c.stroke(); c.fillStyle = color; c.fillText(d.text, 0, 0.5); c.restore();
    }
  });
  gestures(canvas, {
    pan(dx, dy) { view.fresh = false; view.x -= dx / view.scale; view.y += dy / view.scale; ask(); },
    zoom(by, x, y) {
      const dx = x - canvas.clientWidth / 2, dy = y - canvas.clientHeight / 2, was = view.scale; view.fresh = false;
      view.scale *= by; view.x += dx / was - dx / view.scale; view.y -= dy / was - dy / view.scale; ask();
    },
    fit() { fit(); ask(); },
  });
  ask();
  return { view, show(next) { take(next); if (view.fresh) view.scale = 0; ask(); } };
}
