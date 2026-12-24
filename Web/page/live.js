// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC
//
// Live examples of Cadmium on a page. Each is a figure,
//
//   <figure class="live" data-name="features-1" [data-from="1,-1,0.8"] [data-shows="sketch"] [data-inside="body"]>
//     <pre data-file="model.cadmium"><code>…</code></pre> …
//   </figure>
//
// and stands as it is, text to read, where there is no script. With one, the text can be changed, and what it builds is
// beside it. The first pictures are in the page's pack, built ahead (<script src="live.js" data-pack="features.pack">);
// the engine, some megabytes, is fetched when somebody first reaches for an example, and one is enough for all of them.
import { parse, showModel, showSketch } from "./viewer.js";
import { unpacked } from "./pack.js";

const make = (tag, given = {}, ...inside) => { const e = Object.assign(document.createElement(tag), given); e.append(...inside); return e; };

// ---- the engine ------------------------------------------------------------------------------------------------------
// One, in a worker, asked one thing at a time. `holds` is the example whose document it has built last.
const engine = {
  worker: null, holds: null, waiting: new Map(), next: 0, size: 0, tells: new Set(), coming: null,
  start() {
    if (this.worker) return;
    const url = new URL("worker.js", import.meta.url); url.search = `size=${this.size}`;
    this.worker = new Worker(url, { type: "module" }); this.coming = 0;
    this.worker.onerror = () => this.end("The engine could not be started.");
    this.worker.onmessage = ({ data }) => {
      if ("loaded" in data) { this.coming = data.of ? Math.min(0.99, data.loaded / data.of) : 0; for (const tell of this.tells) tell(); return; }
      this.coming = null;
      const { done, fail } = this.waiting.get(data.id) ?? {}; this.waiting.delete(data.id);
      if ("failed" in data) { fail?.(new Error(data.failed)); this.end(data.failed); } else done?.(data.answer);
    };
  },
  // What stopped it has left it in no state to go on: the next thing asked starts another.
  end(why) {
    this.worker?.terminate(); this.worker = null; this.holds = null; this.coming = null;
    const left = [...this.waiting.values()]; this.waiting.clear(); for (const { fail } of left) fail(new Error(why));
  },
  ask(call, ...given) {
    this.start();
    return new Promise((done, fail) => { const id = ++this.next; this.waiting.set(id, { done, fail }); this.worker.postMessage({ id, call, with: given }); });
  },
};

// ---- the text --------------------------------------------------------------------------------------------------------
const escaped = (text) => text.replace(/&/g, "&amp;").replace(/</g, "&lt;");
const WORDS = {
  cadmium: /(\/\/.*)|("(?:\\.|[^"\\\n])*")|(`[^`\n]*`)|(@\w+)|((?<![\w.])(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?(?:[a-zA-Zµ°]+(?:[*/^][\w^()*]+)*)?)|\b(var|true|false)\b(?![ -][A-Za-z_])|([A-Za-z_]\w*)(?=\s*\()|([A-Za-z_]\w*(?:[ -]\w+)*)(?=\s*=)|([A-Za-z_]\w*(?:[ -]\w+)+)/g,
  calcium: /(\/\/.*)|("[^"\n]*")|(\0)|(\0)|((?<![\w.])(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)|\b(in|of|to)\b|([A-Za-z_]\w*)(?=\()|(^[A-Za-z_][\w ]*?)(?=\s*=)/gm,
};
const KIND = ["comment", "string", "quoted", "at", "number", "word", "call", "name", "named"];
// The text with each piece in a span of its kind; `inside` a bracket, a name before = is an argument's label.
export function colored(text, language) {
  const words = WORDS[language]; if (!words) return escaped(text);
  let out = "", at = 0, depth = 0;
  for (const m of text.matchAll(words)) {
    const between = text.slice(at, m.index); for (const c of between) depth += c === "(" || c === "[" ? 1 : c === ")" || c === "]" ? -1 : 0;
    let kind = KIND[m.slice(1).findIndex((g) => g !== undefined)]; if (kind === "name" && depth > 0) kind = "label";
    out += `${escaped(between)}<span class="${kind}">${escaped(m[0])}</span>`; at = m.index + m[0].length;
  }
  return out + escaped(text.slice(at));
}

// An editor: what is typed into is clear, and over the same text in color, so that it is a plain text area to a reader,
// a keyboard and a screen alike.
function editor(name, text, changed) {
  const language = name.split(".").pop(), area = make("textarea", { value: text, spellcheck: false, autocapitalize: "off", autocomplete: "off", ariaLabel: `${name}, which can be changed` });
  area.setAttribute("autocorrect", "off"); area.setAttribute("wrap", "off");
  const under = make("pre", { ariaHidden: "true" }), box = make("div", { className: "live-edit" }, make("div", {}, under, area));
  let bad = 0;
  const paint = () => {
    under.innerHTML = colored(area.value, language).split("\n").map((l, i) => (i + 1 === bad ? `<mark>${l || " "}</mark>` : l)).join("\n") + "\n";
  };
  area.addEventListener("input", () => { bad = 0; paint(); changed(); });
  // Tab goes on to the next thing on the page, as it does anywhere: two spaces are typed with Option.
  paint();
  return {
    box, area, get text() { return area.value; }, mark(line) { if (bad !== line) { bad = line; paint(); } },
    // Another text in its place, as typing it would have it, so that Undo takes it back.
    set(now) {
      const was = area.value; if (now === was) return;
      let a = 0, b = 0; while (a < was.length && was[a] === now[a]) a++;
      while (b < was.length - a && b < now.length - a && was[was.length - 1 - b] === now[now.length - 1 - b]) b++;
      const back = document.activeElement;
      area.focus({ preventScroll: true }); area.setSelectionRange(a, was.length - b);
      const part = now.slice(a, now.length - b);
      if (!document.execCommand(part ? "insertText" : "delete", false, part) || area.value !== now) { area.value = now; paint(); }
      if (back && back !== area) back.focus({ preventScroll: true });
      const line = now.slice(0, a).split("\n").length; box.scrollTop = Math.max(0, (line - 4) * parseFloat(getComputedStyle(area).lineHeight));
    },
  };
}

// ---- an example ------------------------------------------------------------------------------------------------------
// What a page shows of a body's braces or a sketch's is that much of a document: this is the rest of it.
const AROUND = {
  body: ["Example = body() {\n", "}\n", "  "],
  sketch: ["Example = body() {\n  Sketch = sketch(on = XY) {\n", "  }\n}\n", "    "],
};

function live(figure, first) {
  const around = AROUND[figure.dataset.inside], from = figure.dataset.from?.split(",").map(Number), wants = figure.dataset.shows ?? "model";
  // A long document's text is in the pack, and the figure says which of its files to show: data-files="a|b".
  const others = { ...first?.files }, asked = figure.dataset.files?.split("|").filter((name) => name in others) ?? [];
  const texts = [...figure.querySelectorAll("pre[data-file]")].map((pre) => ({ name: pre.dataset.file, was: pre.textContent }))
    .concat(asked.map((name) => ({ name, was: others[name] })));
  for (const { name } of texts) delete others[name]; // what is left the page does not show
  for (const t of texts) t.edit = editor(t.name, t.was, () => changed());

  const foot = make("output", { className: "live-foot" }), reset = make("button", { type: "button", textContent: "Reset", hidden: true });
  const pick = make("select", { ariaLabel: "What is shown", hidden: true }), stand = make("div", { className: "live-stand" });
  const view = make("div", { className: "live-view" }, stand, pick);
  const tabs = make("div", { className: "live-tabs", role: "tablist" });
  const side = make("div", { className: "live-text" }, ...(texts.length > 1 ? [tabs] : []), ...texts.map((t) => t.edit.box));
  const open = (t) => { for (const u of texts) { u.edit.box.hidden = u !== t; if (u.tab) u.tab.ariaSelected = u === t; } };
  if (texts.length > 1) for (const t of texts) {
    t.tab = make("button", { type: "button", role: "tab", textContent: t.name.split("/").pop(), title: t.name, onclick: () => open(t) }); tabs.append(t.tab);
  }
  open(texts.find((t) => t.name === figure.dataset.open) ?? texts[0]);
  const bar = make("div", { className: "live-bar" }, foot, reset);
  figure.querySelectorAll("pre[data-file], picture, img").forEach((e) => e.remove());
  figure.prepend(side, view, bar);

  // ---- what is shown: one of what the document has
  let doc = null, said = {}, sheets = [], panes = {}, shown = "";
  const things = () => {
    const list = [];
    if (doc?.parts.length) list.push(["model", "Model"]);
    (said.drawings ?? []).forEach((title, i) => list.push([`sheet ${i}`, said.drawings.length > 1 ? `Drawing: ${title}` : "Drawing"]));
    (said.lists ?? []).forEach(({ name }, i) => list.push([`list ${i}`, name]));
    if (said.values?.some((v) => !/^\w+ of /.test(v.name))) list.push(["values", "Values"]);
    for (const { name } of doc?.sketches ?? []) list.push([`sketch ${name}`, `Sketch: ${name.split("/").join(" › ")}`]);
    return list;
  };
  const pane = (kind, tag, make_) => {
    if (!panes[kind]) { const e = make(tag); stand.append(e); panes[kind] = { e, ...make_(e) }; }
    for (const p of Object.values(panes)) p.e.hidden = p !== panes[kind];
    return panes[kind];
  };
  const label = figure.dataset.alt ?? "The model this text builds";
  const show = async (what = shown) => {
    const list = things();
    if (!list.some(([k]) => k === what)) what = (list.find(([k]) => k.startsWith(wants)) ?? list[0])?.[0] ?? "model";
    pick.replaceChildren(...list.map(([value, textContent]) => make("option", { value, textContent, selected: value === what }))); pick.hidden = list.length < 2;
    shown = what; const [kind] = what.split(" "), rest = what.slice(kind.length + 1);
    if (kind === "model") {
      if (!doc) return;
      const p = pane("model", "canvas", (e) => { e.ariaLabel = label; e.role = "img"; return { model: showModel(e, doc, { from, hand: around ? undefined : hand }) }; });
      if (p.doc !== doc) { if (p.doc) p.model.show(doc); p.doc = doc; }
    } else if (kind === "sketch") {
      const p = pane(what, "canvas", (e) => { e.ariaLabel = `A sketch: ${rest}`; e.role = "img"; return { sketch: showSketch(e, doc, rest) }; });
      if (p.doc !== doc) { if (p.doc) p.sketch.show(doc); p.doc = doc; }
    } else if (kind === "sheet") {
      const p = pane("sheet", "img", () => ({})); p.e.alt = `The sheet of the drawing ${said.drawings[rest]}`;
      const now = sheets; if (!now[rest]) { tell("Drawing the sheet…"); await built(); if (engine.holds === api && now === sheets) now[rest] = await engine.ask("sheet", +rest).catch(() => null); if (now === sheets) tell(""); }
      if (shown === what && now === sheets && now[rest]) p.e.src = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(now[rest])}`;
    } else if (kind === "values") {
      const rows = said.values.filter((v) => !(/^\w+ of /.test(v.name) && (v.bad || / of Example$/.test(v.name)))).map((v) => make("tr", { className: v.bad ? "bad" : "" }, make("th", { textContent: v.in ? `${v.in}: ${v.name}` : v.name, scope: "row" }), make("td", { textContent: v.value })));
      pane("values", "div", () => ({})).e.replaceChildren(make("table", {}, ...rows));
    } else {
      const fields = (line) => [...line.matchAll(/("(?:[^"]|"")*"|[^,]*)(?:,|$)/g)].slice(0, -1).map((m) => m[1].replace(/^"|"$/g, "").replace(/""/g, '"'));
      const rows = said.lists[rest].csv.trim().split("\r\n").map(fields), full = rows[0].map((_, i) => rows.slice(1).some((r) => r[i]));
      pane("list", "div", () => ({})).e.replaceChildren(make("table", {}, ...rows.map((r, n) => make("tr", {}, ...r.filter((_, i) => full[i]).map((textContent) => make(n ? "td" : "th", { textContent }))))));
    }
  };
  pick.onchange = () => show(pick.value).catch(failed);

  // ---- building it
  const files = () => ({ ...others, ...Object.fromEntries(texts.map((t) => [t.name, around ? around[0] + t.edit.text.replace(/^(?=.*\S)/gm, around[2]) + around[1] : t.edit.text])) });
  let message = "", isBad = false, timer = 0, dirty = false, building = null;
  const tell = (text, bad = false) => { message = text; isBad = bad; say(); };
  const say = () => {
    const coming = engine.coming !== null && building ? `Fetching the engine, ${Math.round(engine.coming * 100)}%` : null;
    foot.textContent = coming ?? message; foot.classList.toggle("bad", !coming && isBad);
  };
  engine.tells.add(say);
  const failed = (error) => tell(`The engine stopped, and starts again with the next change. ${error.message}`, true);
  // A message of the engine's names a line of the whole document: `Line 3: …`, `Drawings/Sheet.cadmium, line 3: …`.
  const placed = (text) => {
    const [, file, line] = /^(?:(.+?),? )?[Ll]ine (\d+):/.exec(text) ?? [], own = file && texts.find((t) => t.name === file || (/^Values$/.test(file) && t.name === "values.calcium"));
    for (const t of texts) t.edit.mark(0);
    if (!line) return text;
    const at = line - (around ? around[0].split("\n").length - 1 : 0), t = file ? own : texts.find((t) => t.name === "model.cadmium") ?? texts[0];
    t?.edit.mark(at); return around ? text.replace(/([Ll]ine )\d+/, `$1${at}`) : text;
  };
  let sound = false; // whether the text as it is made a model
  const took = ({ glb, said: now }) => {
    sound = !!glb;
    const bad = now.error ?? now.errors?.[0];
    if (glb) { doc = parse(glb); said = now; sheets = []; show().catch(failed); }
    tell(bad ? placed(bad) : "", !!bad); if (!bad) for (const t of texts) t.edit.mark(0);
    reset.hidden = texts.every((t) => t.edit.text === t.was);
  };
  // The engine with this example's document in it as it now reads.
  const built = async () => {
    while (building) await building;
    if (!dirty && engine.holds === api) return;
    dirty = false; clearTimeout(timer); engine.holds = api;
    building = engine.ask("build", files()).then(took, failed).finally(() => { building = null; say(); });
    say(); await building;
  };
  const changed = () => { dirty = true; reset.hidden = false; clearTimeout(timer); timer = setTimeout(() => built(), 200); };
  reset.onclick = () => { for (const t of texts) t.edit.set(t.was); changed(); };

  // ---- a thing dragged: the engine says where everything goes, one move at a time, the last asked for next; let go,
  // the text says where it is
  let holding = false, pulling = false, next = null;
  const hand = {
    ready: () => engine.holds === api && sound && !building && !dirty && !holding,
    grab(node, at, toward) {
      holding = true; pulling = false; next = null;
      engine.ask("grab", node, at, toward).then((s) => { if (s.held) tell(`Moving ${s.held}`); else { holding = false; tell(s.why ?? "That does not move."); } }, failed);
      return true;
    },
    pull(origin, way) {
      if (!holding) return; if (pulling) { next = [origin, way]; return; }
      pulling = true;
      engine.ask("pull", origin, way).then((s) => { pulling = false; if (!holding) return; panes.model.model.carry(s.moves ?? {}); if (next) { const n = next; next = null; hand.pull(...n); } }, failed);
    },
    async drop(keeps) {
      if (!holding) return; holding = false;
      if (next) { engine.ask("pull", ...next).catch(() => {}); next = null; }
      let done; building = engine.ask("drop", keeps).then((d) => { done = d; }, failed).finally(() => { building = null; }); await building;
      if (!done) return;
      if (!done.glb) { panes.model.model.carry({}); tell(done.said.why ?? ""); return; }
      for (const [name, text] of Object.entries(done.said.files ?? {})) {
        const t = texts.find((t) => t.name === name);
        if (t) { t.edit.set(text ?? ""); open(t); } else if (text === null) delete others[name]; else others[name] = text;
      }
      clearTimeout(timer); dirty = false; took(done); if (!isBad) tell(`Moved ${done.said.moved}: its line in the text says where.`);
    },
  };

  const api = { figure, reach() { if (!navigator.connection?.saveData && engine.holds !== api && !building) built().catch(failed); } };
  // Reached for: the engine comes, and has this document in it by the time something is dragged.
  view.addEventListener("pointerenter", () => { clearTimeout(api.soon); api.soon = setTimeout(() => api.reach(), 250); });
  view.addEventListener("pointerleave", () => clearTimeout(api.soon));
  view.addEventListener("pointerdown", () => { if (engine.holds !== api && !building) built().catch(failed); });
  for (const t of texts) t.edit.area.addEventListener("focus", () => engine.start());

  if (first) { said = first.said; sheets = [...(first.sheets ?? [])]; api.first = () => { doc = first.model ? parse(unpacked(first.model)) : null; show().catch(failed); }; }
  say();
  return api;
}

// ---- the page --------------------------------------------------------------------------------------------------------
export async function start(root = document, pack = null) {
  const figures = [...root.querySelectorAll("figure.live")]; let kept = {};
  if (pack) try {
    const response = await fetch(pack); if (!response.ok) throw new Error(response.status);
    const bytes = new Uint8Array(await new Response(response.body.pipeThrough(new DecompressionStream("gzip"))).arrayBuffer());
    const n = new DataView(bytes.buffer).getUint32(0, true), { engine: size, examples } = JSON.parse(new TextDecoder().decode(bytes.subarray(4, 4 + n)));
    engine.size = size;
    for (const [name, e] of Object.entries(examples)) kept[name] = { ...e, model: e.at === undefined ? null : bytes.subarray(4 + n + e.at, 4 + n + e.at + e.length) };
  } catch (error) { console.warn(`The pictures built ahead are not to be had: ${error}`); }
  // Each is made when it is near the screen: a page may have a hundred.
  const made = new Map(), near = new IntersectionObserver((seen) => {
    for (const { isIntersecting, target } of seen) if (isIntersecting) { near.unobserve(target); const e = made.get(target); if (e.first) e.first(); else e.reach(); }
  }, { rootMargin: "100%" });
  // Several in one frame, a tab for each: <div class="live-models"> <figure class="live" data-title="…"> …
  for (const frame of root.querySelectorAll(".live-models")) {
    const inside = [...frame.querySelectorAll("figure.live")], tabs = make("div", { className: "live-tabs", role: "tablist" });
    const open = (f) => inside.forEach((g, i) => { g.hidden = g !== f; tabs.children[i].ariaSelected = g === f; });
    for (const f of inside) tabs.append(make("button", { type: "button", role: "tab", textContent: f.dataset.title, onclick: () => open(f) }));
    frame.prepend(tabs); open(inside[0]);
  }
  for (const figure of figures) { made.set(figure, live(figure, kept[figure.dataset.name])); near.observe(figure); }
  return made;
}
// The licenses at the foot, fetched when they are first opened; the link to them stays where they are not to be had.
for (const foot of document.querySelectorAll(".live-licenses")) foot.addEventListener("toggle", async () => {
  const response = await fetch(foot.querySelector("a").href).catch(() => null); if (!response?.ok) return;
  const main = new DOMParser().parseFromString(await response.text(), "text/html").querySelector("main");
  if (main) foot.lastElementChild.replaceWith(make("div", { tabIndex: 0, role: "region", ariaLabel: "Licenses" }, ...main.childNodes));
}, { once: true });
const own = document.querySelector("script[data-pack]");
if (own) start(document, own.dataset.pack);
