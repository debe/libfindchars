// The small framework of the figures. A figure is
//   { state, view(state, library) -> HTML, on: { name(state, ...arguments) }, share: [keys] }
// The same view draws the picture into the page at build time, so it is there
// without JavaScript, and again after every action.
//
// In a view: data-do="name a b" acts on click, data-in="name a" on input,
// data-keys="name" on arrow keys.

export const esc = s => String(s).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);
const NAMES = { 9: "⇥", 10: "↵", 13: "␍", 32: "␣" };
/** A byte as one printable sign, or nothing. */
export const glyph = b => NAMES[b] ?? (b > 32 && b < 127 ? String.fromCharCode(b) : "");
/** Text for an input field, where line breaks are typed as \n. */
export const show = s => s.replace(/\\/g, "\\\\").replace(/\n/g, "\\n").replace(/\r/g, "\\r").replace(/\t/g, "\\t");
export const read = s => s.replace(/\\(.)/g, (_, c) => ({ n: "\n", r: "\r", t: "\t" })[c] ?? c);

/** A target keeps its colour in every figure. Defined in figures.css. */
export const dye = value => `dye d${(value - 1) % 12}`;

export const button = (action, label, { on, off, title } = {}) =>
  `<button type="button" data-do="${esc(action)}"${on === undefined ? "" : ` aria-pressed="${!!on}"`}${off ? " disabled" : ""}${title ? ` aria-label="${esc(title)}"` : ""}>${label}</button>`;
export const choice = (label, items, action, current) =>
  `<div class="choice" role="group" aria-label="${esc(label)}">${items.map(([value, text]) =>
    button(`${action} ${value}`, text, { on: String(value) === String(current) })).join("")}</div>`;
export const field = (name, label, value) =>
  `<label class="field"><span>${label}</span><input data-in="${name}" value="${esc(show(value))}" autocomplete="off" autocapitalize="off" spellcheck="false"></label>`;

/** Characters of `text` that start within its first `max` bytes. */
export function clip(text, max) {
  let out = "", n = 0;
  for (const c of text) {
    n += new TextEncoder().encode(c).length;
    if (n > max) break;
    out += c;
  }
  return out;
}

/** Makes `old` look like `next`, keeping elements, focus and transitions. */
function morph(old, next) {
  if (old.nodeType !== next.nodeType || old.nodeName !== next.nodeName) return old.replaceWith(next);
  if (old.nodeType !== 1) { if (old.data !== next.data) old.data = next.data; return; }
  for (const { name } of [...old.attributes]) if (!next.hasAttribute(name)) old.removeAttribute(name);
  for (const { name, value } of [...next.attributes]) if (old.getAttribute(name) !== value) old.setAttribute(name, value);
  if (old.nodeName === "INPUT") {
    if (old !== document.activeElement && old.value !== next.value) old.value = next.value;
    return;
  }
  children(old, next);
}
function children(old, next) {
  const a = [...old.childNodes], b = [...next.childNodes];
  b.forEach((n, i) => a[i] ? morph(a[i], n) : old.append(n));
  a.slice(b.length).forEach(n => n.remove());
}

export function mount(root, name, figure, library) {
  const state = structuredClone(figure.state);
  try {
    const shared = JSON.parse(new URLSearchParams(location.search).get(name));
    for (const key of figure.share ?? []) {
      if (typeof shared?.[key] === typeof state[key]) state[key] = shared[key];
    }
    figure.view(state, library);
  } catch { Object.assign(state, structuredClone(figure.state)); }

  const draw = () => {
    const t = document.createElement("template");
    t.innerHTML = figure.view(state, library);
    children(root, t.content);
  };
  const act = (action, ...more) => {
    const [name, ...args] = action.split(" ");
    figure.on[name](state, ...args, ...more);
    draw();
  };
  let timer;
  const stop = () => { clearInterval(timer); timer = undefined; state.playing = false; };
  root.addEventListener("click", e => {
    const el = e.target.closest("[data-do]");
    if (!el || el.disabled) return;
    if (el.dataset.do === "play") {
      if (timer) { stop(); return draw(); }
      state.playing = true;
      act("begin");
      timer = setInterval(() => {
        if (!root.isConnected || figure.on.tick(state) === false) stop();
        draw();
      }, figure.pace ?? 1100);
      return;
    }
    stop();
    act(el.dataset.do);
  });
  root.addEventListener("input", e => {
    const action = e.target.dataset.in;
    if (!action || e.isComposing) return;
    stop();
    act(action, e.target.type === "range" ? e.target.value : read(e.target.value));
  });
  root.addEventListener("compositionend", e => e.target.dispatchEvent(new Event("input", { bubbles: true })));
  root.addEventListener("focusout", e => { if (e.target.dataset?.in) setTimeout(draw); });
  root.addEventListener("keydown", e => {
    if ((e.key === "Enter" || e.key === " ") && e.target.matches("g[role=button]")) {
      e.preventDefault();
      e.target.dispatchEvent(new MouseEvent("click", { bubbles: true }));
    }
    const action = e.target.closest("[data-keys]")?.dataset.keys;
    const step = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[e.key];
    if (action && step) { e.preventDefault(); stop(); act(action, ...step); }
  });
  draw();
  return {
    link() {
      const url = new URL(location.href);
      url.search = new URLSearchParams({ [name]: JSON.stringify(Object.fromEntries(figure.share.map(k => [k, state[k]]))) });
      url.hash = `figure-${name}`;
      return url.href;
    },
  };
}
