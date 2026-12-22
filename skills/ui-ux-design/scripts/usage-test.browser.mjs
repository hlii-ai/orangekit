// skills/ui-ux-design/scripts/usage-test.browser.mjs — the usage test runner (H4)
//
// Called by usage-test.sh. It follows a flow (a JSON list of steps) in a real browser **like a user, from start to end**, and
//   (1) measures the dead-end state of each screen (no controls · only disabled controls with no reason are left · no way back)
//   (2) takes the mistake paths (back · reload · offline · pressing twice · a wrong value · fixing · leaving and returning · permission denied · re-login)
//   (3) collects console errors · uncaught exceptions · failed requests throughout the flow
// The result is one JSON blob on stdout. Another file can use only the step runner with `import { runSteps }` (ui-probe's --setup uses it to get to a screen). ui-probe.browser.mjs uses the "hands" (reach · press · type · paste · pick · tick · upload · scrollEnd · reachSweep).
//
// Every action passes through the "hands" block below — only what a person can do (press what is visible · drag to reach · write with keys). Each screen marker is checked for reachability at two heights (mobile 844 → 667 · desktop default → 600).
// Every verdict is the machine's — there is no model in this script. The one screenshot sheet (contact.png) is the input of the model's evaluation.
// Playwright resolution is the same as ui-probe.browser.mjs (cwd → tools directory). If it is not found, {undecidable} and exit 2.
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import path from 'node:path';
import fs from 'node:fs';

const VIEWPORT = { width: 390, height: 844 };               // mobile (ios · android) — together with the device description
const VIEWPORT_DESKTOP = { width: 1280, height: 800 };      // a desktop product is used on a desktop screen
const DEVICE_NAMES = {
  ios: ['iPhone 15', 'iPhone 14', 'iPhone 13'],
  android: ['Pixel 7', 'Pixel 5'],
};
// names of controls that read as back · close · cancel
const BACK_RE = /^(뒤로|이전|닫기|취소|돌아가기|홈으로|back|close|cancel|previous|prev|dismiss|done|완료|←|‹|<|×|✕|✖|x)$|뒤로|이전 화면|돌아가|back\b/i;

// ── In-page collector: the screen state ───────────────────────────────────────
// It is evaluated as a string — it refers only to browser globals.
export function inPageScreenState() {
  const visible = (e) => {
    const r = e.getBoundingClientRect(); const cs = getComputedStyle(e);
    return r.width > 0 && r.height > 0 && cs.visibility !== 'hidden' && cs.display !== 'none' && Number(cs.opacity) > 0.01 && !e.closest('[aria-hidden="true"],[inert]');
  };
  const nameOf = (e) => (e.getAttribute('aria-label') || e.innerText || e.getAttribute('title') || e.value || e.getAttribute('alt') || e.querySelector('img[alt]')?.getAttribute('alt') || e.getAttribute('placeholder') || '').trim().replace(/\s+/g, ' ').slice(0, 40);
  // If a modal · sheet is open, only inside it is looked at — that is the current screen
  const modal = [...document.querySelectorAll('[role=dialog],[aria-modal=true],dialog[open]')].find(visible);
  const scope = modal || document;
  const SEL = 'a[href],button,input:not([type=hidden]),select,textarea,summary,[role=button],[role=link],[role=tab],[role=menuitem],[role=switch],[role=checkbox],[role=radio],[onclick],[tabindex]:not([tabindex="-1"])';
  const els = [...scope.querySelectorAll(SEL)].filter(visible);
  const isDisabled = (e) => e.disabled === true || e.getAttribute('aria-disabled') === 'true';
  const enabled = els.filter((e) => !isDisabled(e));
  const disabled = els.filter(isDisabled);
  const hintSel = '[role=alert],[role=status],[aria-live],.error,.hint,.helper,.help,small,[id*=error],[id*=hint],[class*=error],[class*=hint]';
  const hasReason = (e) => {
    const by = e.getAttribute('aria-describedby');
    if (by && by.split(/\s+/).some((id) => { const t = document.getElementById(id); return t && visible(t) && (t.innerText || '').trim(); })) return true;
    if ((e.getAttribute('title') || '').trim()) return true;
    const box = e.closest('form,[role=dialog],section,main') || document.body;
    return [...box.querySelectorAll(hintSel)].some((h) => visible(h) && (h.innerText || '').trim() && !h.contains(e));
  };
  const disabledWithReason = disabled.filter(hasReason).length;
  const backs = enabled.filter((e) => BACK.test(nameOf(e)));
  const navs = [...scope.querySelectorAll('nav a,nav button,[role=navigation] a,[role=navigation] button,[role=tablist] [role=tab],[role=tablist] button')].filter((e) => visible(e) && !isDisabled(e));
  const busy = !!document.querySelector('[aria-busy=true],[role=progressbar],.spinner,.loading,.skeleton');
  const text = (document.body.innerText || '').trim();
  const inputs = [...document.querySelectorAll('input:not([type=hidden]),textarea,select')].filter(visible).map((e, i) => ({ key: e.name || e.id || e.getAttribute('aria-label') || String(i), value: e.value }));
  return {
    url: location.href, hash: location.hash, title: document.title, textLen: text.length, textHead: text.slice(0, 60),
    controls: { enabled: enabled.length, disabled: disabled.length, disabledWithReason, names: enabled.slice(0, 8).map(nameOf) },
    back: backs.map(nameOf).slice(0, 3), nav: navs.length >= 2, busy, modal: !!modal, inputs,
  };
}
// BACK is the copy used inside the page (the function body is passed as a string, so it cannot see outer constants)
const inPageSrc = `(() => { const BACK = ${BACK_RE.toString()}; return (${inPageScreenState.toString()})(); })()`;

// Dead-end verdict (a pure function — the self-test calls it directly)
export function classifyDeadEnd(st, { root = false } = {}) {
  const c = st.controls;
  if (c.enabled === 0 && c.disabled === 0) return { type: 'no-controls', why: 'there is nothing to do at all (nothing to press · no place to type · no link)' };
  if (c.enabled === 0 && c.disabled > 0 && c.disabledWithReason === 0) return { type: 'only-disabled', why: `every remaining control is disabled and no reason is visible (${c.disabled})` };
  if (!root && st.back.length === 0 && !st.nav) return { type: 'no-way-back', why: 'there is no way back from this screen (no back · close · cancel control, no bottom tab · navigation either)' };
  return null;
}

// ═══ hands start ═════════════════════════════════════════════════════
// Only what a person can do — every action of both runners (usage-test · ui-probe) passes through this block (the self-test counts direct calls outside the block, which must be 0).
// A control that is invisible, unreachable (scroll locked · height fixed) or covered cannot be pressed — there are no shortcuts such as auto-scroll · value injection · synthetic events.
// How it reaches: on screen, press the spot · off screen, drag to it with the wheel (desktop) or a finger drag (touch) · mobile WebKit has no wheel, so it uses the same decision rule (only what can scroll moves).
// The only exception: pickers the browser draws outside the page (select · date · time · color · file) are checked for reachability and then given the value.
const nap = (ms) => new Promise((r) => setTimeout(r, ms));
const frames = (page, n = 2) => page.evaluate((k) => new Promise((res) => { const f = () => (--k > 0 ? requestAnimationFrame(f) : res()); requestAnimationFrame(f); }), n).catch(() => {});
const handEnv = new WeakMap();
async function envOf(page) {
  let e = handEnv.get(page); if (e) return e;
  const touch = await page.evaluate(() => navigator.maxTouchPoints > 0).catch(() => false);
  e = { touch, engine: page.context().browser()?.browserType().name() || 'chromium', cdp: null }; handEnv.set(page, e); return e;
}

// Look at one element with a person's eyes (runs inside that element's frame — references no outer values). Is it on screen · is it the thing at that spot · if not, where and how should it be dragged
function inFrameProbe(el, a) {
  const vw = window.innerWidth, vh = window.innerHeight, html = document.documentElement, cs = (n) => getComputedStyle(n);
  const up = (n) => n.parentElement || (n.getRootNode() instanceof ShadowRoot ? n.getRootNode().host : null);
  const within = (x, y) => { for (let n = y; n; n = up(n)) if (n === x) return true; return false; };
  const R = el.getBoundingClientRect();
  const nameOf = (n) => String(n.getAttribute('aria-label') || n.innerText || n.value || n.getAttribute('title') || n.getAttribute('placeholder') || n.getAttribute('alt') || n.id || n.tagName.toLowerCase()).trim().replace(/\s+/g, ' ').slice(0, 30);
  const descOf = (n) => '<' + n.tagName.toLowerCase() + (n.id ? '#' + n.id : typeof n.className === 'string' && n.className.trim() ? '.' + n.className.trim().split(/\s+/)[0] : '') + '>';
  let L = Math.max(R.left, 0), T = Math.max(R.top, 0), RR = Math.min(R.right, vw), B = Math.min(R.bottom, vh);
  const clips = []; let fixed = cs(el).position === 'fixed'; let abs = cs(el).position === 'absolute';
  if (!fixed) for (let n = up(el); n && n !== html; n = up(n)) {   // ancestors that clip this element (scroll · clipping) — an absolutely positioned one is clipped only inside its own containing box
    if (n === document.body) continue;
    const s = cs(n), positioned = s.position !== 'static' || s.transform !== 'none';
    if (!(abs && !positioned) && !/^(inline|contents)$/.test(s.display) && (s.overflowY !== 'visible' || s.overflowX !== 'visible')) {
      const b = n.getBoundingClientRect(), box = { l: b.left + n.clientLeft, t: b.top + n.clientTop }; box.r = box.l + n.clientWidth; box.b = box.t + n.clientHeight;
      clips.push({ n, box, oy: s.overflowY, ox: s.overflowX, sy: /^(auto|scroll|overlay)$/.test(s.overflowY) && n.scrollHeight > n.clientHeight + 1, sx: /^(auto|scroll|overlay)$/.test(s.overflowX) && n.scrollWidth > n.clientWidth + 1 });
      if (s.overflowY !== 'visible') { T = Math.max(T, box.t); B = Math.min(B, box.b); }
      if (s.overflowX !== 'visible') { L = Math.max(L, box.l); RR = Math.min(RR, box.r); }
    }
    if (abs && positioned) abs = s.position === 'absolute';
    if (s.position === 'fixed') { fixed = true; break; }
  }
  const inside = RR - L >= 1 && B - T >= 1;
  const out = { name: nameOf(el), R: { l: R.left, t: R.top, r: R.right, b: R.bottom }, vw, vh, inside, fixed, pass: false };
  if (inside) {
    const itv = (n) => (n && n.closest ? n.closest('a[href],button,summary,[role=button],[role=link],[role=tab],[role=menuitem],[role=checkbox],[role=radio],[role=switch],[role=option],input,select,textarea,label') : null);
    const at = (x, y) => { let t = document.elementFromPoint(x, y); while (t && t.shadowRoot) { const m = t.shadowRoot.elementFromPoint(x, y); if (!m || m === t) break; t = m; } return t; };
    const mine = (t) => !!t && (within(el, t) || (el.labels && Array.from(el.labels).some((l) => within(l, t))) || (el.control && el.control === t) || (!!itv(t) && itv(t) === itv(el)));
    // a person presses on the drawn text — a text link that wraps has someone else's spot at its box centre, so after the box centre look at the centre of each line fragment
    const pts = [[(L + RR) / 2, (T + B) / 2]];
    for (const q of el.getClientRects()) { const l = Math.max(q.left, L), r = Math.min(q.right, RR), tp = Math.max(q.top, T), b = Math.min(q.bottom, B); if (r - l >= 1 && b - tp >= 1) pts.push([(l + r) / 2, (tp + b) / 2]); }
    let t = null; for (const [x, y] of pts) { const h = at(x, y); if (!t) t = h; if (mine(h)) { t = h; out.cx = x; out.cy = y; out.pass = true; break; } }
    if (!out.pass) { out.cx = pts[0][0]; out.cy = pts[0][1]; }
    if (!out.pass) {
      out.cover = t ? descOf(t) : '(empty spot)'; out.bar = null;
      // what covers it is a bar stuck to a screen edge (fixed · sticky, or an absolute layer pinned to the top · bottom edge — many apps build the tab bar this way) — a person drags a little more and presses outside the bar
      for (let n = t; n && n !== html; n = up(n)) { const s = cs(n), b = n.getBoundingClientRect(), edge = b.bottom >= vh - 1 || b.top <= 1;
        if (s.position === 'fixed' || s.position === 'sticky') { if (b.height < vh * 0.6) out.bar = { t: b.top, b: b.bottom }; break; }
        if (s.position === 'absolute' && edge && b.height < vh * 0.6 && !within(n, el)) { out.bar = { t: b.top, b: b.bottom }; break; } }
    }
    if (out.pass || !out.bar) return out;
  }
  // the way to reach — the nearest user-scrollable ancestor → otherwise the screen itself. The decision rule stands in for mobile WebKit: only what can scroll moves
  const plan = { kind: 'none', axis: 'y', d: 0, rule: false, why: '', pts: [] };
  let box = { l: 0, t: 0, r: vw, b: vh }, node = null;
  const barNudge = inside && out.bar;   // what covers it is a fixed bar — push it out from behind the bar
  const outY = (c) => c.oy !== 'visible' && (R.bottom <= c.box.t + 0.5 || R.top >= c.box.b - 0.5), outX = (c) => c.ox !== 'visible' && (R.right <= c.box.l + 0.5 || R.left >= c.box.r - 0.5);
  if (barNudge) { plan.kind = 'vp'; plan.rule = true; node = document.scrollingElement || html; plan.axis = 'y'; plan.d = (R.top + R.bottom) / 2 - (out.bar.t < vh / 2 ? out.bar.b + (vh - out.bar.b) / 2 : out.bar.t / 2); }
  else {
    const c = clips.find((k) => outY(k) || outX(k));
    if (c) {
      const y = outY(c), dn = y ? R.top >= c.box.b - 0.5 : R.left >= c.box.r - 0.5; plan.axis = y ? 'y' : 'x';
      const room = y ? (dn ? c.n.scrollHeight - c.n.clientHeight - c.n.scrollTop > 0.5 : c.n.scrollTop > 0.5) : (dn ? c.n.scrollWidth - c.n.clientWidth - c.n.scrollLeft > 0.5 : c.n.scrollLeft > 0.5);
      if ((y ? c.sy : c.sx) && room) { plan.kind = 'el'; node = c.n; box = { l: Math.max(c.box.l, 0), t: Math.max(c.box.t, 0), r: Math.min(c.box.r, vw), b: Math.min(c.box.b, vh) }; plan.rule = true; plan.d = y ? (R.top + R.bottom) / 2 - (box.t + box.b) / 2 : (R.left + R.right) / 2 - (box.l + box.r) / 2; }
      else { plan.why = (y ? c.sy : c.sx) ? 'end of scroll' : `inner area overflow ${y ? c.oy : c.ox}`; plan.d = dn ? 1 : -1; }
    } else if (fixed) { plan.why = 'an element fixed to the screen is off the screen'; plan.d = R.top >= vh ? 1 : -1; }
    else {
      const root = cs(html), prop = root.overflowY !== 'visible' || root.overflowX !== 'visible' ? root : cs(document.body), which = prop === root ? 'html' : 'body';
      const dnY = R.top >= vh - 0.5, upY = R.bottom <= 0.5, y = dnY || upY || !(R.right <= 0.5 || R.left >= vw - 0.5);
      const se = document.scrollingElement || html, ov = y ? prop.overflowY : prop.overflowX, lock = ov === 'hidden' || ov === 'clip';
      const room = y ? (dnY || !upY ? se.scrollHeight - vh - se.scrollTop > 0.5 : se.scrollTop > 0.5) : (R.left >= vw - 0.5 ? se.scrollWidth - vw - se.scrollLeft > 0.5 : se.scrollLeft > 0.5);
      plan.axis = y ? 'y' : 'x'; plan.d = y ? (R.top + R.bottom) / 2 - vh / 2 : (R.left + R.right) / 2 - vw / 2;
      if (lock) plan.why = `${which} overflow ${ov}`; else if (!(y ? se.scrollHeight > vh + 1 : se.scrollWidth > vw + 1)) plan.why = 'there is no draggable area (the content is not longer than the screen)'; else if (!room) plan.why = 'end of scroll';
      if (!plan.why) { plan.kind = 'vp'; plan.rule = true; node = se; } else plan.kind = 'none';
    }
  }
  plan.fixedBar = !!barNudge;
  plan.raw = Math.abs(plan.d || 0);
  const span = plan.axis === 'y' ? box.b - box.t : box.r - box.l;
  plan.d = Math.max(-0.8 * span, Math.min(0.8 * span, plan.d || 0)); if (Math.abs(plan.d) < 1) plan.d = plan.d < 0 ? -1 : 1;
  const fr = plan.kind === 'el' ? [[0.5, 0.5], [0.5, 0.25], [0.5, 0.75]] : [[0.5, 0.5], [0.15, 0.35], [0.85, 0.65]];
  const okPt = (x, y) => {
    const h = document.elementFromPoint(x, y); if (!h || h.closest('canvas,video,iframe,[role=application]')) return false;
    if (plan.kind === 'el') return within(node, h);
    for (let n = h; n && n !== html; n = up(n)) { if (n === document.body) continue; const s = cs(n); if (/^(auto|scroll)$/.test(s.overflowY) && n.scrollHeight > n.clientHeight + 1) return false; }
    return true;
  };
  const cand = fr.map(([fx, fy]) => [box.l + (box.r - box.l) * fx, box.t + (box.b - box.t) * fy]);
  plan.pts = cand.filter(([x, y]) => okPt(x, y)).slice(0, 3); if (!plan.pts.length) plan.pts = cand.slice(0, 1);
  if (a && a.touch) {   // if touch-action at the spot the finger lands on blocks dragging in that direction, nothing moves
    const [x, y] = plan.pts[0]; const h = document.elementFromPoint(x, y); const need = plan.axis === 'y' ? /pan-y|pan-up|pan-down|manipulation/ : /pan-x|pan-left|pan-right|manipulation/;
    for (let n = h; n && n !== html; n = up(n)) { const ta = cs(n).touchAction; if (ta !== 'auto' && !need.test(ta)) { plan.rule = false; plan.why = plan.why || `touch-action ${ta}`; break; } if (n === node) break; }
  }
  if (a && a.apply && plan.rule && node) { if (plan.axis === 'y') node.scrollTop += plan.d; else node.scrollLeft += plan.d; }
  out.plan = plan; return out;
}
const rectOf = (h) => h.evaluate((e) => { const r = e.getBoundingClientRect(); return [r.left, r.top]; });
async function steady(page, h, t = 400) {   // until the position is the same twice (at most t ms) — wait for inertia · smooth scrolling after a drag to settle
  const t0 = Date.now(); await frames(page, 2); let a = await rectOf(h).catch(() => null);
  while (Date.now() - t0 < t) { await frames(page, 2); const b = await rectOf(h).catch(() => null); if (a && b && Math.abs(a[0] - b[0]) < 0.5 && Math.abs(a[1] - b[1]) < 0.5) return b; a = b; }
  return a;
}
async function drag(page, e, x, y, dx, dy) {   // push the content by (dx, dy) from one point on the screen — the wheel or a finger drag
  if (!e.touch) { await page.mouse.move(x, y); await page.mouse.wheel(dx, dy); return; }
  e.cdp ||= await page.context().newCDPSession(page);
  const vs = page.viewportSize() || { width: 390, height: 844 }, hx = dx / 2, hy = dy / 2;
  const x0 = Math.max(4, Math.min(vs.width - 4, x + hx)), y0 = Math.max(4, Math.min(vs.height - 4, y + hy)), x1 = Math.max(4, Math.min(vs.width - 4, x - hx)), y1 = Math.max(4, Math.min(vs.height - 4, y - hy));
  const send = (type, pts) => e.cdp.send('Input.dispatchTouchEvent', { type, touchPoints: pts });
  await send('touchStart', [{ x: x0, y: y0 }]);
  for (let i = 1; i <= 8; i++) { await send('touchMove', [{ x: x0 + ((x1 - x0) * i) / 8, y: y0 + ((y1 - y0) * i) / 8 }]); await nap(12); }
  await nap(80); await send('touchEnd', []);
}
async function tapAt(page, p) {
  const e = await envOf(page);
  if (e.touch) { try { await page.touchscreen.tap(p.x, p.y); return; } catch { /* a context without tap — use the mouse */ } }
  await page.mouse.click(p.x, p.y);
}
const failText = (g, why, kind) => {
  if (kind === 'covered') return `Covered: 「${g.name}」 has ${g.cover} at its position — a person cannot press it`;
  const p = g.plan || { axis: 'y', d: 1, raw: 0 }, x = p.axis === 'x', dn = p.d > 0, R = g.R;
  const gap = x ? (R.l >= g.vw - 0.5 ? R.l - g.vw : R.r <= 0.5 ? -R.r : p.raw) : (R.t >= g.vh - 0.5 ? R.t - g.vh : R.b <= 0.5 ? -R.b : p.raw);
  return `Unreachable: 「${g.name}」 is ${Math.round(gap)}px ${x ? (dn ? 'right of' : 'left of') : (dn ? 'below' : 'above')} the screen, but ${why} — a person cannot press it`;
};
// Drag one element (handle) onto the screen and find a spot where it can be pressed. With hit=false it only needs to be brought on screen (the iframe itself that holds an inner frame)
async function bring(page, h, o, hit) {
  const e = await envOf(page), T = o.timeout ?? 8000, t0 = Date.now(), asRule = (e.touch && e.engine === 'webkit') || !!o.rule;
  let stuck = 0, bars = 0, moved = false, steps = 0, coverT = 0, g = null;
  while (Date.now() - t0 < T) {
    const box = await h.boundingBox(); if (!box) { await nap(80); continue; }
    g = await h.evaluate(inFrameProbe, { touch: e.touch });
    const off = { x: box.x - g.R.l, y: box.y - g.R.t };
    if (g.inside && (g.pass || !hit)) return { ok: true, point: { x: g.cx + off.x, y: g.cy + off.y }, name: g.name, g };
    if (g.inside && !g.bar) {   // covered — wait a moment (animation · loading veil), and if it stays, a person cannot press it either
      coverT = coverT || Date.now(); if (Date.now() - coverT > Math.min(T, 3000)) return { ok: false, kind: 'covered', name: g.name, why: failText(g, '', 'covered'), g };
      await frames(page, 3); continue;
    }
    if (g.inside && g.bar && ++bars > 3) return { ok: false, kind: 'covered', name: g.name, why: failText(g, '', 'covered'), g };
    const p = g.plan;
    if (++steps > 30) break;
    const before = await rectOf(h).catch(() => null);
    if (asRule) { if (p.rule) await h.evaluate(inFrameProbe, { touch: e.touch, apply: true }); }
    else { const [px, py] = p.pts[Math.min(stuck, p.pts.length - 1)]; await drag(page, e, px + off.x, py + off.y, p.axis === 'x' ? p.d : 0, p.axis === 'y' ? p.d : 0); }
    const after = await steady(page, h);
    if (before && after && Math.abs(after[0] - before[0]) + Math.abs(after[1] - before[1]) > 0.5) { moved = true; stuck = 0; } else if (++stuck >= 2) break;
  }
  if (!g) return { ok: false, kind: 'hidden', name: '', why: 'Not visible — it did not appear on screen in time' };
  if (g.inside) return { ok: false, kind: 'covered', name: g.name, why: failText(g, '', 'covered'), g };   // on screen but covered to the end (under a fixed bar at the end)
  const p = g.plan, why = !p ? 'it does not come onto the screen' : p.kind === 'none' || !moved ? `the screen does not move ${asRule ? 'by the scroll rule' : 'even when dragged with the wheel · a finger'}${p.why ? ` (scroll locked: ${p.why})` : ''}` : 'it does not come onto the screen even when dragged to the end';
  return { ok: false, kind: 'unreachable', name: g.name, y: g.R.t, evident: !moved && !g.fixed, why: failText(g, why, 'unreachable'), g };
}
// Does a person reach one element on the screen — {ok:true, point} or {ok:false, kind:'unreachable'|'covered'|'hidden', why}. Inside an iframe, the outer frame is brought on screen first
export async function reach(page, target, o = {}) {
  const T = o.timeout ?? 8000;
  try { if (target.waitFor) await target.waitFor({ state: 'visible', timeout: T }); } catch { return { ok: false, kind: 'hidden', name: '', why: `Not visible: ${String(target).slice(0, 80)} — it did not appear on screen within ${Math.round(T / 1000)} seconds` }; }
  const hs = []; let r = null;
  try {
    let h = target.elementHandle ? await target.elementHandle({ timeout: T }) : target; hs.push(h);
    for (let f = await h.ownerFrame(); f && f.parentFrame(); f = f.parentFrame()) { const fe = await f.frameElement(); hs.unshift(fe); }
    for (let i = 0; i < hs.length; i++) { r = await bring(page, hs[i], o, i === hs.length - 1); if (!r.ok) break; }
  } catch (e) { r = { ok: false, kind: 'hidden', name: '', why: `Not visible: ${String(e.message).split('\n')[0]}` }; }
  finally { for (const x of hs) await x.dispose?.().catch(() => {}); }
  delete r.g; return r;
}
const handErr = (r) => Object.assign(new Error(r.why), { hand: r });
export async function press(page, target, o = {}) {   // a person presses — find a reachable spot and press that point. Returns the point pressed
  const r = await reach(page, target, o); if (!r.ok) throw handErr(r);
  await tapAt(page, r.point); return r.point;
}
export const pressAt = (page, point) => tapAt(page, point);   // press an already known point again (pressing twice)
const SELALL = process.platform === 'darwin' ? 'Meta+a' : 'Control+a';
const kindOf = (e) => { const t = e.tagName === 'INPUT' ? e.type : ''; return e.tagName === 'SELECT' ? 'select' : t === 'range' || e.getAttribute('role') === 'slider' ? 'range' : /^(date|time|datetime-local|month|week|color)$/.test(t) ? 'native' : t === 'file' ? 'file' : /^(checkbox|radio)$/.test(t) ? 'check' : 'text'; };
async function rangeTo(page, target, v, o) {   // slider — with a keyboard, press to focus then Home → arrow keys; on a touch-only screen, press the matching spot on the track to approach the value
  const rd = () => target.evaluate((e) => ({ v: Number(e.value ?? e.getAttribute('aria-valuenow')), min: Number(e.min ?? e.getAttribute('aria-valuemin') ?? 0), max: Number(e.max ?? e.getAttribute('aria-valuemax') ?? 100), step: Number(e.step) || 1 }));
  const want = Number(v); let now = await press(page, target, o), k = await rd();
  if ((await envOf(page)).touch) {
    const bx = await target.boundingBox(), span = Math.max(1, k.max - k.min), inset = 8, usable = Math.max(1, bx.width - 2 * inset);
    let x = bx.x + inset + ((want - k.min) / span) * usable;
    for (let i = 0; i < 6; i++) { await pressAt(page, { x, y: now.y }); k = await rd(); if (k.v === want) return; x += ((want - k.v) / span) * usable; }
  } else {
    await page.keyboard.press('Home'); k = await rd();
    for (let i = 0, n = Math.max(0, Math.min(2000, Math.round((want - k.min) / k.step))); i < n; i++) await page.keyboard.press('ArrowRight');
  }
  now = (await rd()).v; if (now !== want) throw new Error(`Could not set the slider to ${v} (now ${now})`);
}
export async function type(page, target, value, o = {}) {   // a person clicks the field and types — select all + clear + type (with append:true, continue without clearing)
  const k = await target.evaluate(kindOf, null, { timeout: o.timeout ?? 8000 }).catch(() => 'text'), v = String(value ?? '');
  if (k === 'range') return rangeTo(page, target, v, o);
  if (k === 'native' || k === 'select' || k === 'file') { await reach(page, target, o).then((r) => { if (!r.ok) throw handErr(r); }); return k === 'select' ? target.selectOption(v) : target.fill(v); }   // pickers the browser draws outside — check reachability, then only the value
  await press(page, target, o);
  if (!o.append) { await page.keyboard.press(SELALL); await page.keyboard.press('Backspace'); }
  if (v) { if (o.paste) await page.keyboard.insertText(v); else await page.keyboard.type(v, { delay: o.delay ?? 10 }); }
}
export const paste = (page, target, text, o = {}) => type(page, target, text, { ...o, paste: true });   // paste — a person pastes long text (the 300-character probe) too
export async function pick(page, target, value, o = {}) {   // native select — check reachability, then choose
  const r = await reach(page, target, o); if (!r.ok) throw handErr(r); return target.selectOption(String(value ?? ''));
}
export async function tick(page, target, want = true, o = {}) {   // checkbox · radio — if the state differs, a person presses once
  if ((await target.isChecked({ timeout: o.timeout ?? 8000 })) === want) return;
  await press(page, target, o);
  if ((await target.isChecked()) !== want) throw new Error('Pressed it but the checked state did not change');
}
export async function upload(page, target, files, o = {}) {   // a file input (if visible, reachability is checked first) or an action that opens a file chooser when pressed
  const isFile = await target.evaluate((e) => e.tagName === 'INPUT' && e.type === 'file', null, { timeout: o.timeout ?? 8000 }).catch(() => false);
  if (isFile) { if (await target.isVisible().catch(() => false)) { const r = await reach(page, target, o); if (!r.ok) throw handErr(r); } return target.setInputFiles(files); }
  const [fc] = await Promise.all([page.waitForEvent('filechooser', { timeout: o.timeout ?? 8000 }), press(page, target, o)]); return fc.setFiles(files);
}
// drag to the end (dir:-1 drags back up) — if a person cannot, it stays put. Used to measure "what shows only at the end", such as being covered by a fixed bar
export async function scrollEnd(page, o = {}) {
  const e = await envOf(page), dir = o.dir === -1 ? -1 : 1, rule = (e.touch && e.engine === 'webkit') || !!o.rule; let total = 0, stuck = 0;
  for (let i = 0; i < 30 && stuck < 2; i++) {
    const s = await page.evaluate(() => { const se = document.scrollingElement || document.documentElement; const r = getComputedStyle(document.documentElement), p = r.overflowY !== 'visible' ? r : getComputedStyle(document.body); return { y: se.scrollTop, max: se.scrollHeight - innerHeight, lock: p.overflowY === 'hidden' || p.overflowY === 'clip', vw: innerWidth, vh: innerHeight }; });
    if (s.lock || (dir > 0 ? s.y >= s.max - 1 : s.y <= 1)) break;
    const d = dir * Math.min(0.8 * s.vh, dir > 0 ? s.max - s.y : s.y);
    if (rule) await page.evaluate((dd) => { (document.scrollingElement || document.documentElement).scrollTop += dd; }, d); else await drag(page, e, s.vw / 2, s.vh / 2, 0, d);
    await frames(page, 2); const y1 = await page.evaluate(() => (document.scrollingElement || document.documentElement).scrollTop);
    if (Math.abs(y1 - s.y) < 0.5) stuck++; else { stuck = 0; total += y1 - s.y; }
  }
  return total;
}
// Controls beyond the fold — and whether a person reaches them. With a modal open, only inside it; horizontally off-screen (carousel) · parked fixed overlays · invisible ones are left out. Only the farthest one per scroll area is actually dragged to
function inPageReachCands() {
  const vis = (e) => { const r = e.getBoundingClientRect(), s = getComputedStyle(e); return r.width >= 4 && r.height >= 4 && s.visibility !== 'hidden' && s.display !== 'none' && Number(s.opacity) > 0.01 && s.pointerEvents !== 'none' && (s.clip === 'auto' || s.clip === '') && !e.closest('[aria-hidden="true"],[inert],[hidden]'); };
  const modal = Array.from(document.querySelectorAll('[role=dialog],[aria-modal=true],dialog[open]')).find(vis);
  const SEL = 'a[href],button,input:not([type=hidden]),select,textarea,summary,[role=button],[role=link],[role=tab],[role=menuitem],[role=switch],[role=checkbox],[role=radio]';
  const vw = innerWidth, vh = innerHeight, groups = new Map(), scs = new Map();
  const scroller = (e) => { for (let n = e.parentElement; n && n !== document.body && n !== document.documentElement; n = n.parentElement) if (/^(auto|scroll)$/.test(getComputedStyle(n).overflowY) && n.scrollHeight > n.clientHeight + 1) return n; return null; };
  for (const e of (modal || document).querySelectorAll(SEL)) {
    if (!vis(e) || e.disabled || e.getAttribute('aria-disabled') === 'true') continue;
    const r = e.getBoundingClientRect(), cx = (r.left + r.right) / 2, below = r.top >= vh - 1, above = r.bottom <= 1;
    if (!(below || above) || cx < 0 || cx > vw) continue;
    if (r.bottom + scrollY <= 0 || r.right + scrollX <= 0) continue;   // outside the front of the document (an off-screen device such as a skip link)
    let parked = false, clipped = false, ab = getComputedStyle(e).position === 'absolute';
    for (let n = e; n && n !== document.documentElement; n = n.parentElement) {
      const s = getComputedStyle(n); if (s.position === 'fixed') { parked = true; break; }
      if (n !== e && n !== document.body && (s.overflowY === 'hidden' || s.overflowY === 'clip') && !/^(inline|contents)$/.test(s.display) && !(ab && s.position === 'static')) { const b = n.getBoundingClientRect(); if (r.top >= b.bottom - 0.5 || r.bottom <= b.top + 0.5) { clipped = true; break; } }
      if (ab && s.position !== 'static') ab = s.position === 'absolute';
    }
    if (parked || clipped) continue;
    const sc = scroller(e); let k = scs.get(sc); if (k === undefined) { k = scs.size; scs.set(sc, k); }
    const key = k + (below ? 'v' : '^'), far = below ? r.top : -r.bottom, cur = groups.get(key);
    if (!cur || far > cur.far) groups.set(key, { e, far });
  }
  return Array.from(groups.values()).slice(0, 6).map((g, i) => { g.e.setAttribute('data-hands-reach', String(i)); return { i, name: String(g.e.getAttribute('aria-label') || g.e.innerText || g.e.value || g.e.getAttribute('title') || g.e.id || g.e.tagName.toLowerCase()).trim().replace(/\s+/g, ' ').slice(0, 30) }; });
}
export async function screenReach(page, o = {}) {
  const cands = await page.evaluate(inPageReachCands), out = [];
  try { for (const c of cands) { const r = await reach(page, page.locator(`[data-hands-reach="${c.i}"]`).first(), { timeout: o.timeout ?? 2500 }); if (!r.ok && r.kind === 'unreachable') out.push({ name: r.name || c.name, kind: r.kind, evident: !!r.evident, y: r.y, why: r.why }); } }
  finally { await page.evaluate(() => document.querySelectorAll('[data-hands-reach]').forEach((e) => e.removeAttribute('data-hands-reach'))).catch(() => {}); }
  return out;
}
// Look at two heights — the current one, then a lower screen (mobile 667 · desktop 600). If it is unreachable only at the lower height, the height is fixed to the design dimensions. The height is restored afterwards
export async function reachSweep(page, o = {}) {
  const vs = page.viewportSize(); if (!vs) return [];
  const low = o.low || (vs.width < 600 ? 667 : 600), base = await screenReach(page); let lo = [];
  if (low < vs.height) { await page.setViewportSize({ width: vs.width, height: low }); await frames(page, 3); try { lo = await screenReach(page); } finally { await page.setViewportSize(vs); await frames(page, 3); } }
  const seen = new Set(base.map((b) => b.name));
  return [...base.map((b) => ({ ...b, height: vs.height })), ...lo.filter((l) => !seen.has(l.name)).map((l) => ({ ...l, height: low, onlyLow: true, why: `At screen height ${low} it is unreachable (visible at ${vs.height}): 「${l.name}」 y ${Math.round(l.y)} — the height is fixed to the design dimensions` }))];
}
// ═══ hands end ═══════════════════════════════════════════════════════

// ── Step runner ──────────────────────────────────────────────────────
const sleep = nap;
const loc = (page, t) => page.locator(t).first();

async function settle(page, ms = 3000) {   // until the screen settles — the loading marker is gone and the body is the same twice in a row
  const t0 = Date.now(); let last = null;
  while (Date.now() - t0 < ms) {
    const s = await page.evaluate(inPageSrc).catch(() => null);
    if (s && !s.busy && s.textLen > 0) { const k = s.url + '|' + s.textLen + '|' + s.controls.enabled; if (k === last) return s; last = k; }
    await sleep(150);
  }
  return page.evaluate(inPageSrc).catch(() => null);
}

async function expectCond(page, e, timeout) {   // until all of {text,url,selector,absent,value:{target,equals}} are true
  const t0 = Date.now(); let why = '';
  while (Date.now() - t0 < timeout) {
    why = '';
    if (e.url && !page.url().includes(e.url)) why = `the URL does not contain "${e.url}" (now ${page.url()})`;
    if (!why && e.text && !(await page.getByText(e.text, { exact: false }).first().isVisible().catch(() => false))) why = `the text "${e.text}" is not visible`;
    if (!why && e.selector && !(await page.locator(e.selector).first().isVisible().catch(() => false))) why = `${e.selector} is not visible`;
    if (!why && e.absent && (await page.locator(e.absent).first().isVisible().catch(() => false))) why = `${e.absent} is still visible`;
    if (!why && e.value) { const v = await loc(page, e.value.target).inputValue().catch(() => null); if (v !== e.value.equals) why = `the value of ${e.value.target} is "${v}" (expected "${e.value.equals}")`; }
    if (!why) return null;
    await sleep(120);
  }
  return why;
}

// Runs only the forward steps of a flow (go · click · fill · type · press · select · check · wait · expect). screen · mistake are handled by the caller.
export async function runSteps(page, steps, o = {}) {
  const timeout = o.timeout || 8000; const base = o.base || '';
  for (let i = 0; i < steps.length; i++) {
    const s = steps[i];
    if (s.screen !== undefined || s.mistake !== undefined) continue;
    try {
      if (s.go !== undefined) await page.goto(new URL(s.go, base || page.url()).href, { waitUntil: 'load', timeout });
      else if (s.click !== undefined) await press(page, loc(page, s.click), { timeout });
      else if (s.fill !== undefined) await type(page, loc(page, s.fill), s.value, { timeout });   // fill = a person clicks the field and types (hands)
      else if (s.type !== undefined) await type(page, loc(page, s.type), s.value, { timeout, append: true, delay: 20 });
      else if (s.press !== undefined) await page.keyboard.press(s.press);
      else if (s.select !== undefined) await pick(page, loc(page, s.select), s.value, { timeout });
      else if (s.check !== undefined) await tick(page, loc(page, s.check), true, { timeout });
      else if (s.upload !== undefined) {   // upload a file · photo — straight into a file input, otherwise into the file chooser that opens on click. Paths are relative to the flow file
        const files = [].concat(s.files || []).map((f) => path.resolve(o.dir || process.cwd(), String(f)));
        if (!files.length) throw new Error('configuration error: upload needs files (paths of the files to upload)');
        await upload(page, loc(page, s.upload), files, { timeout });
      }
      else if (s.geo !== undefined) await page.context().setGeolocation({ accuracy: 10, ...s.geo });   // move the location — on top of the permission the flow's env.geolocation turned on
      else if (s.wait !== undefined) await loc(page, s.wait).waitFor({ state: 'visible', timeout });
      else if (s.waitMs !== undefined) await sleep(Number(s.waitMs));
      else if (s.expect !== undefined) { const w = await expectCond(page, s.expect, timeout); if (w) throw new Error(`not what was expected — ${w}`); }
      else throw new Error(`unknown step: ${JSON.stringify(s).slice(0, 80)}`);
    } catch (e) {
      const err = new Error(String(e.message).split('\n')[0]); err.stepIndex = i; err.step = s; throw err;
    }
    if (o.settle !== false) await settle(page, 1500).catch(() => {});
  }
}

// ── Mistake paths ────────────────────────────────────────────────────────
async function anyFeedback(page, targetSel) {   // is an error · a notice visible (role=alert · status · aria-invalid · a describedby text) — notices inside a webview (iframe) count too
  const top = await feedbackIn(page.mainFrame(), targetSel);
  for (const f of page.frames()) if (f !== page.mainFrame()) top.alerts.push(...(await feedbackIn(f, null)).alerts);
  return top;
}
async function textAnyFrame(page, text) {   // is the text visible in any frame
  for (const f of page.frames()) if (await f.getByText(text, { exact: false }).first().isVisible().catch(() => false)) return true;
  return false;
}
async function feedbackIn(frame, targetSel) {
  return frame.evaluate((ts) => {
    const vis = (e) => { const r = e.getBoundingClientRect(); const cs = getComputedStyle(e); return r.width > 0 && r.height > 0 && cs.visibility !== 'hidden' && cs.display !== 'none'; };
    const alerts = [...document.querySelectorAll('[role=alert],[role=status],[aria-live=assertive],[aria-live=polite],.error,[class*=error]')].filter((e) => vis(e) && (e.innerText || '').trim());
    const t = ts ? document.querySelector(ts) : null;
    const invalid = t && (t.getAttribute('aria-invalid') === 'true' || (t.validity && !t.validity.valid && t.willValidate && t.value !== ''));
    const by = t && (t.getAttribute('aria-describedby') || '').split(/\s+/).map((id) => document.getElementById(id)).find((x) => x && vis(x) && (x.innerText || '').trim());
    return { alerts: alerts.map((a) => a.innerText.trim().slice(0, 60)).slice(0, 3), invalid: !!invalid, describedby: by ? by.innerText.trim().slice(0, 60) : null };
  }, targetSel).catch(() => ({ alerts: [], invalid: false, describedby: null }));
}
const bodyKey = (page) => page.evaluate(() => (document.body.innerText || '').length + '|' + location.href + '|' + document.querySelectorAll('[role=alert],[role=status]').length).catch(() => '');

const MISTAKES = {
  // back: goes to the previous screen · that screen is not blank · (optional) the input is still there after going forward
  async back(ctx, m) {
    const { page } = ctx; const before = await page.evaluate(inPageSrc);
    if (!ctx.prev) return { ok: false, why: 'configuration error: the first screen has no back mistake path (there is no previous screen)' };
    if (m.via === 'button') {
      const b = before.back[0]; if (!b) return { ok: false, why: 'there is no back · close control on the screen, so it cannot be pressed' };
      await press(page, page.getByText(b, { exact: false }).first(), { timeout: 4000 }).catch(() => press(page, page.getByLabel(b).first(), { timeout: 2000 }));
    } else await page.goBack({ waitUntil: 'load', timeout: 6000 }).catch(() => {});
    const after = await settle(page, 2500);
    if (!after || after.url === before.url) return { ok: false, why: `the screen stays the same after pressing back (${before.url})` };
    if (ctx.prev.url && after.url !== ctx.prev.url) return { ok: false, why: `back went to ${after.url} instead of the previous screen (${ctx.prev.url})` };
    if (after.textLen === 0 || (after.controls.enabled === 0 && after.controls.disabled === 0)) return { ok: false, why: 'the screen reached by going back is blank (no content · no controls)' };
    // preserve: the input that was there when leaving must remain on the **previous screen** (the place just returned to) — the input just before leaving is read from the snaps taken at each step
    if (m.preserve) {
      const left = (ctx.snaps && ctx.snaps[ctx.prev.url]) || [];
      const lost0 = left.filter((b) => b.value && !after.inputs.find((a) => a.key === b.key && a.value === b.value));
      if (lost0.length) return { ok: false, why: `the input typed on the previous screen disappeared after coming back (${lost0.map((l) => l.key).join(', ')})` };
    }
    if (m.restore !== false) {
      await page.goForward({ waitUntil: 'load', timeout: 6000 }).catch(() => page.goto(before.url).catch(() => {}));
      const back2 = await settle(page, 2500);
      if (!back2 || back2.url !== before.url) return { ok: false, why: 'after going back and returning it is not the same screen' };
      if (m.preserve) {
        const lost = before.inputs.filter((b) => b.value && !back2.inputs.find((a) => a.key === b.key && a.value === b.value));
        if (lost.length) return { ok: false, why: `the input disappeared after going back and returning (${lost.map((l) => l.key).join(', ')})` };
      }
    }
    return { ok: true };
  },
  // reload: comes back to the same screen (or the declared screen) without going blank
  async reload(ctx, m) {
    const { page } = ctx; const before = await page.evaluate(inPageSrc);
    await page.reload({ waitUntil: 'load', timeout: 8000 }).catch(() => {});
    const after = await settle(page, 3000);
    if (!after || after.textLen === 0) return { ok: false, why: 'the screen went blank on reload' };
    if (m.expect) { const w = await expectCond(page, m.expect, 3000); return w ? { ok: false, why: `not the expected screen after reload — ${w}` } : { ok: true }; }
    if (after.url !== before.url) return { ok: false, why: `reload goes to a different screen (${after.url}) (it must be the same screen or be declared with expect)` };
    const d = classifyDeadEnd(after, { root: true });
    if (d && d.type !== 'no-way-back') return { ok: false, why: `a dead-end screen after reload — ${d.why}` };
    return { ok: true };
  },
  // offline: pressing must not get no response at all (it must announce the failure or show waiting)
  async offline(ctx, m) {
    const { page, context } = ctx; if (!m.trigger) return { ok: false, why: 'configuration error: offline needs a trigger (what to press)' };
    const k0 = await bodyKey(page); let pressFail = '';
    context._offline = true; await context.setOffline(true); // requests that fail while we cut the network on purpose, and their console errors, are not defects (requestfailed · console read this)
    try {
      await press(page, loc(page, m.trigger), { timeout: 4000 }).catch((e) => { if (e.hand && e.hand.kind !== 'hidden') pressFail = e.message; });
      if (pressFail) return { ok: false, why: `could not reach the control in the offline test — ${pressFail}` };
      await sleep(m.waitMs || 1200);
      const k1 = await bodyKey(page); const fb = await anyFeedback(page, null);
      const st = await page.evaluate(inPageSrc).catch(() => null);
      if (/^chrome-error:|^about:/.test(page.url())) return { ok: false, why: 'a browser error page appeared offline — the app does not handle failure' };
      if (k0 === k1 && !fb.alerts.length) return { ok: false, why: 'pressing offline gives no response at all — it neither announces the failure nor shows waiting' };
      if (st && st.controls.enabled === 0) return { ok: false, why: 'there is no control to use after the offline failure (no way to try again)' };
    } finally { await context.setOffline(false); context._offline = false; }
    return { ok: true };
  },
  // pressing twice: a change request (POST · PUT · PATCH · DELETE) must not go out twice to the same address
  async double(ctx, m) {
    const { page } = ctx; if (!m.target) return { ok: false, why: 'configuration error: double needs a target (what to press)' };
    const sent = new Map(); const on = (r) => { if (/^(POST|PUT|PATCH|DELETE)$/.test(r.method())) { const k = r.method() + ' ' + r.url().split('?')[0]; sent.set(k, (sent.get(k) || 0) + 1); } };
    page.on('request', on);
    try {
      const l = loc(page, m.target); const u0 = page.url();
      const pt = await press(page, l, { timeout: 4000 }); await sleep(60);
      if (page.url() === u0 && await l.isVisible().catch(() => false) && await l.isEnabled().catch(() => false)) await pressAt(page, pt).catch(() => {});   // the same point once more
      await sleep(m.waitMs || 800);
    } finally { page.off('request', on); }
    const dup = [...sent].filter(([, n]) => n >= 2);
    return dup.length ? { ok: false, why: `pressing twice sent the same request ${dup[0][1]} times — ${dup[0][0]}` } : { ok: true, note: sent.size ? undefined : 'there was no change request' };
  },
  // wrong value: an error is visible · the input remains · the screen does not advance (if submit is blocked, a reason must be visible)
  async wrong(ctx, m) {
    const { page } = ctx;
    if (m.steps !== undefined) {   // a non-text input (choice · slider · stepper · list) — the wrong action is done as forward steps and the judgement is the same (an error is visible and the screen does not advance)
      if (!Array.isArray(m.steps) || !m.steps.length) return { ok: false, why: 'configuration error: wrong has empty steps (write the wrong action as steps)' };
      const u0 = page.url();
      try { await runSteps(page, m.steps, { base: ctx.base, timeout: ctx.timeout, dir: ctx.dir }); } catch (e) { return { ok: false, why: `got stuck doing the wrong action — ${e.message}` }; }
      await sleep(m.waitMs || 700);
      if (!m.advances && page.url() !== u0) return { ok: false, why: `the screen advanced on a wrong action (${page.url()})` };
      const fb = await anyFeedback(page, null);
      const shown = m.expect ? await textAnyFrame(page, m.expect) : (fb.alerts.length > 0 || !!fb.describedby);
      return shown ? { ok: true } : { ok: false, why: m.expect ? `the expected error text "${m.expect}" is not visible for a wrong action` : 'no error is visible anywhere for a wrong action (no alert · no linked text — webview contents were checked too)' };
    }
    if (!m.target) return { ok: false, why: 'configuration error: wrong needs a target (the input) or steps (the wrong action)' };
    const u0 = page.url(); const t = loc(page, m.target);
    await type(page, t, m.value, { timeout: 4000 });
    if (m.submit) {
      const sb = loc(page, m.submit);
      if (await sb.isDisabled().catch(() => false)) {
        const st = await page.evaluate(inPageSrc); const fb = await anyFeedback(page, m.target);
        if (st.controls.disabledWithReason === 0 && !fb.alerts.length && !fb.describedby) return { ok: false, why: 'submit is disabled on a wrong value but no reason is visible' };
      } else await press(page, sb, { timeout: 4000 }).catch(() => {});
    } else await t.blur().catch(() => {});
    await sleep(m.waitMs || 700);
    if (!m.advances && page.url() !== u0) return { ok: false, why: `the screen advanced on a wrong value (${page.url()})` };
    const fb = await anyFeedback(page, m.target);
    // The error must be **visible text** — with only aria-invalid · a red border · the browser's default validation, the user does not know what is wrong
    const shown = m.expect ? await textAnyFrame(page, m.expect) : (fb.alerts.length > 0 || !!fb.describedby);
    if (!shown) return { ok: false, why: m.expect ? `the expected error text "${m.expect}" is not visible for a wrong value` : (fb.invalid ? 'no error text is visible (aria-invalid · color · the default validation display only — what is wrong must be shown in words)' : 'no error is visible anywhere for a wrong value (no alert · no linked text)') };
    if (m.retain !== false) { const v = await t.inputValue().catch(() => null); if (v !== null && v === '' && String(m.value ?? '') !== '') return { ok: false, why: 'the typed value was erased when the error appeared — it must be kept so it can be corrected' }; }
    return { ok: true };
  },
  // fix: the last character can be erased (Backspace) and entered again. The same for a code split into cells (PIN)
  async fix(ctx, m) {
    const { page } = ctx;
    if (m.steps !== undefined) {   // a non-text input — do the steps that change the choice; the changed result must be visible as expect says
      if (!Array.isArray(m.steps) || !m.steps.length || !m.expect || typeof m.expect !== 'object') return { ok: false, why: 'configuration error: fix needs both steps (the steps that change the choice) and expect (the changed result)' };
      try { await runSteps(page, m.steps, { base: ctx.base, timeout: ctx.timeout, dir: ctx.dir }); } catch (e) { return { ok: false, why: `got stuck changing the choice — ${e.message}` }; }
      const w = await expectCond(page, m.expect, 3000); return w ? { ok: false, why: `changed the choice but the result did not change — ${w}` } : { ok: true };
    }
    if (!m.target) return { ok: false, why: 'configuration error: fix needs a target (the input or the code cells) or steps+expect (changing the choice)' };
    const val = String(m.value ?? ''); const n = Math.max(1, Number(m.times || 1)); const cells = page.locator(m.target); const cnt = await cells.count();
    const filledOf = async () => (await cells.evaluateAll((els) => els.map((e) => e.value))).filter((v) => v !== '').length;
    if (cnt > 1) {
      await press(page, cells.first(), { timeout: 4000 }); await page.keyboard.type(val, { delay: 40 });
      const f0 = await filledOf(); if (f0 !== val.length) return { ok: false, why: `${val.length} characters were typed into the code cells but only ${f0} cells were filled` };
      for (let i = 0; i < n; i++) await page.keyboard.press('Backspace');
      const f1 = await filledOf(); if (f1 !== val.length - n) return { ok: false, why: `after ${n} Backspace presses there should be ${val.length - n} cells but there are ${f1} — the code cannot be corrected` };
      await page.keyboard.type(val.slice(-n), { delay: 40 });
      const f2 = await filledOf(); if (f2 !== val.length) return { ok: false, why: `after erasing and typing again there are ${f2} cells (there should be ${val.length})` };
      return { ok: true };
    }
    const t = cells.first(); await type(page, t, '', { timeout: 4000 }); await page.keyboard.type(val, { delay: 20 });
    const v0 = await t.inputValue(); if (v0 !== val && !m.formatted) return { ok: false, why: `${val.length} characters were typed but the value is "${v0}" (the input is cut or changed — if it has a format, formatted:true)` };
    for (let i = 0; i < n; i++) await page.keyboard.press('Backspace');
    const v1 = await t.inputValue(); if (v1.length >= v0.length) return { ok: false, why: `the value does not shrink on Backspace ("${v0}" → "${v1}") — it cannot be corrected` };
    await page.keyboard.type(val.slice(-n), { delay: 20 });
    const v2 = await t.inputValue(); if (v2.length < v0.length) return { ok: false, why: `the value is not restored by typing again after erasing ("${v2}")` };
    return { ok: true };
  },
  // leave and return: after typing, leaving and coming back gives the same screen and (if declared) the input remains
  async leave(ctx, m) {
    const { page } = ctx; const before = await page.evaluate(inPageSrc);
    if (m.target) await type(page, loc(page, m.target), m.value ?? 'x', { timeout: 4000 });
    const filled = await page.evaluate(inPageSrc);
    if (m.to) await page.goto(new URL(m.to, before.url).href, { waitUntil: 'load', timeout: 8000 }); else await page.goBack({ waitUntil: 'load', timeout: 6000 }).catch(() => {});
    await settle(page, 1500);
    if (m.to) await page.goBack({ waitUntil: 'load', timeout: 6000 }).catch(() => page.goto(before.url)); else await page.goForward({ waitUntil: 'load', timeout: 6000 }).catch(() => page.goto(before.url));
    const after = await settle(page, 2500);
    if (!after || after.url !== before.url) return { ok: false, why: `it is not the same screen after leaving and returning (${after && after.url})` };
    if (after.textLen === 0) return { ok: false, why: 'the screen went blank after leaving and returning' };
    if (m.preserve && m.target) { const lost = filled.inputs.filter((b) => b.value && !after.inputs.find((a) => a.key === b.key && a.value === b.value)); if (lost.length) return { ok: false, why: `the input disappeared after leaving and returning (${lost.map((l) => l.key).join(', ')})` }; }
    return { ok: true };
  },
  // permission denied: calling the function without permission gives a notice and another way remains (the context was opened with no permission given)
  async deny(ctx, m) {
    const { page } = ctx; if (!m.trigger) return { ok: false, why: 'configuration error: deny needs a trigger (the control that calls the function)' };
    await press(page, loc(page, m.trigger), { timeout: 4000 }).catch(() => {});
    await sleep(m.waitMs || 1500);
    const st = await page.evaluate(inPageSrc); const fb = await anyFeedback(page, null);
    const said = m.expect ? await page.getByText(m.expect, { exact: false }).first().isVisible().catch(() => false)
      : (fb.alerts.length > 0 || /권한|허용|설정|접근|허락|permission|denied|allow|access/i.test(st.textHead + ' ' + (await page.evaluate(() => document.body.innerText.slice(0, 600)))));
    if (!said) return { ok: false, why: 'permission was not granted but there is no notice (on denial · permanent denial there must be an explanation and another way)' };
    if (st.controls.enabled === 0) return { ok: false, why: 'there is no control to use after permission was denied' };
    return { ok: true };
  },
  // re-login: clearing the session goes to login · logging in again comes back
  async relogin(ctx, m) {
    const { page, context } = ctx; await context.clearCookies();
    await page.evaluate(() => { try { localStorage.clear(); sessionStorage.clear(); } catch { /* not accessible */ } }).catch(() => {});
    await page.reload({ waitUntil: 'load', timeout: 8000 }).catch(() => {});
    await settle(page, 2500);
    if (m.expect) { const w = await expectCond(page, m.expect, 3000); if (w) return { ok: false, why: `it does not go to the login screen after the session is cleared — ${w}` }; }
    if (Array.isArray(m.steps)) {
      try { await runSteps(page, m.steps, { base: ctx.base, timeout: ctx.timeout, dir: ctx.dir }); } catch (e) { return { ok: false, why: `the way to log in again is blocked — ${e.message}` }; }
      if (m.expectAfter) { const w = await expectCond(page, m.expectAfter, 4000); if (w) return { ok: false, why: `it does not come back after logging in again — ${w}` }; }
    }
    return { ok: true };
  },
};

// ── Re-entering (automatic at the end of every flow) ─────────────────────────────
// Three things a person does after finishing a flow — reload · go back · reopen the app (a new tab of the same session with --base). Two judgments:
// it is not a blank screen (no text · no controls) · what the flow confirmed "gone" (expect.absent — what it said to see again later is left out) does not show up again.
// This catches a skipped tutorial · a finished onboarding · a deleted item coming back to life when re-entered (run11: after finishing, going back showed the tutorial again).
const selKey = (v) => String(v).replace(/^text=/, '').replace(/^"(.*)"$/, '$1');
async function reenter(cx, steps, last) {
  const gone = new Map();
  for (const s of steps) {
    if (s.expect && s.expect.absent) gone.set(selKey(s.expect.absent), { sel: s.expect.absent, ret: s.expect.returns });
    for (const v of [s.expect && s.expect.text, s.expect && s.expect.selector, s.wait]) if (v) gone.delete(selKey(v));
  }
  // what the plan says comes back (a lock on every app open, …) is expect.returns {on:[reload|back|reopen…], why:<basis>} — skipped only on that re-entry, with the basis kept
  const judge = async (page, via) => {
    const st = await settle(page, 2500);
    const rec = { kind: `reenter:${via}`, step: null, screen: last && last.id, ok: true, why: '' };
    for (const [k, g] of gone) if (g.ret && !(Array.isArray(g.ret.on) && g.ret.on.length && String(g.ret.why || '').trim())) return { ...rec, ok: false, why: `configuration error: expect.returns of "${k}" needs both on (reload · back · reopen) and why (the plan's basis)` };
    if (!st || st.textLen === 0 || (st.controls && st.controls.enabled === 0 && st.controls.disabled === 0)) return { ...rec, ok: false, why: `after finishing, ${via} shows a blank screen (${page.url()}) — no text and no controls` };
    for (const [k, g] of gone) if (await page.locator(g.sel).first().isVisible().catch(() => false)) {
      if (g.ret && g.ret.on.includes(via)) { rec.note = `"${k}" shows again — the plan says so: ${g.ret.why}`; continue; }
      return { ...rec, ok: false, why: `after finishing, ${via} shows "${k}", which the flow made disappear, again (${page.url()}) — the finished state was not kept on the server · in storage, or the finished screen is still in the history` };
    }
    return rec;
  };
  const out = []; const { page } = cx;
  // back comes first — once a reload locks the app again (a lock on every app open), a back after it would see the locked app
  const at = page.url();
  await page.goBack({ waitUntil: 'load', timeout: 6000 }).catch(() => {});
  if (/^(https?|file):/.test(page.url())) out.push(await judge(page, 'back')); else out.push({ kind: 'reenter:back', step: null, screen: last && last.id, ok: true, why: '', note: 'left the app' });
  await page.goto(at, { waitUntil: 'load', timeout: 8000 }).catch(() => {}); // load the finished address from scratch = a reload
  out.push(await judge(page, 'reload'));
  if (cx.base && /^(https?|file):/.test(cx.base)) {
    const p2 = await cx.context.newPage();
    try { await p2.goto(cx.base, { waitUntil: 'load', timeout: 8000 }).catch(() => {}); out.push(await judge(p2, 'reopen')); } finally { await p2.close().catch(() => {}); }
  }
  return out;
}

// ── Running a flow ────────────────────────────────────────────────────────
async function runFlow(browser, flow, o, deviceOpts, fakeBrowser) {
  // Flow environment (env) — location · permissions · fake camera/microphone (devices:"fake") · virtual biometric authenticator (authenticator). Fake devices and the authenticator are Chromium-only, so on another engine only that flow runs in Chromium + the device profile, and a memo is left
  const env = flow.env || {}; const needsCr = env.devices === 'fake' || !!env.authenticator || !!env.video; let note = null;
  // env.video — the video the camera sees (.y4m · .mjpeg, a path relative to the flow file). Tests states the fake camera's test pattern cannot reach, such as a recording that starts only when a face · a pulse wave is present
  if (needsCr) { browser = await fakeBrowser(env.video ? path.resolve(o.dir || process.cwd(), String(env.video)) : null); if (o.engine !== 'chromium') note = `unverified: this flow (fake devices · authenticator) is Chromium-only, so it ran in Chromium with the device profile instead of ${o.engine}`; }
  const perms = [...new Set([...(env.permissions || []), ...(env.geolocation ? ['geolocation'] : [])])];
  const ctx = await browser.newContext({ ...(deviceOpts || {}), viewport: (deviceOpts || o.platform) ? VIEWPORT : VIEWPORT_DESKTOP, ...(o.state ? { storageState: o.state } : {}), ...(env.geolocation ? { geolocation: { accuracy: 10, ...env.geolocation } } : {}), ...(perms.length ? { permissions: perms } : {}) });
  const page = await ctx.newPage();
  if (env.authenticator) { const cdp = await ctx.newCDPSession(page); await cdp.send('WebAuthn.enable'); await cdp.send('WebAuthn.addVirtualAuthenticator', { options: { protocol: 'ctap2', transport: 'internal', hasResidentKey: true, hasUserVerification: true, isUserVerified: true, automaticPresenceSimulation: true } }); }
  const rt = { console: [], page: [], failed: [] }; let curStep = -1; const seen = new Set();
  const ignore = o.ignore ? new RegExp(o.ignore) : null;
  const allow = (o.allowStatus || []);
  const add = (k, key, v) => { if (seen.has(k + key)) return; seen.add(k + key); rt[k].push({ ...v, step: curStep }); };
  page.on('console', (m) => { if (m.type() === 'error') { const t = m.text(); const st = /status of (\d{3})/.exec(t); const allowedLoad = /Failed to load resource/.test(t) && st && allow.some((a) => a.code === Number(st[1]));   // the browser writes the response code into the console again — a declared, intended response is dropped there too
    if (!(ignore && ignore.test(t)) && !/favicon/.test(t) && !allowedLoad && !(ctx._offline && /ERR_INTERNET_DISCONNECTED/.test(t))) add('console', t, { text: t.slice(0, 200) }); } });
  page.on('pageerror', (e) => add('page', String(e.message), { text: String(e.message).slice(0, 200) }));
  page.on('response', (r) => { const s = r.status(); if (s >= 400 && !/favicon/.test(r.url()) && !allow.some((a) => a.code === s && (!a.prefix || new URL(r.url()).pathname.startsWith(a.prefix)))) add('failed', r.url(), { url: r.url().slice(0, 160), status: s }); });
  page.on('requestfailed', (r) => { const f = r.failure()?.errorText || ''; if (/favicon/.test(r.url()) || /ERR_ABORTED/.test(f)) return; if (ctx._offline) return; add('failed', r.url(), { url: r.url().slice(0, 160), status: f }); });

  // What one human press sent — a rejection (4xx · 5xx, even when --allow-status makes it an "intended response") · a mutating request. The input of the automatic judgments (out.auto)
  let act = null; const api = (q) => /^(fetch|xhr)$/.test(q.resourceType()); const pathOf = (u) => { try { return new URL(u).pathname; } catch { return u.slice(0, 80); } };
  page.on('response', (r) => { if (act && api(r.request()) && r.status() >= 400) act.rejected.push(`${r.status()} ${r.request().method()} ${pathOf(r.url())}`); });
  page.on('request', (q) => { if (act && api(q) && /^(POST|PUT|PATCH|DELETE)$/.test(q.method())) act.mutated.push(`${q.method()} ${pathOf(q.url())}`); });
  const out = { id: flow.id, name: flow.name || flow.id, prd: flow.prd || [], screens: [], mistakes: [], auto: [], runtime: rt, stepFail: null, undecidable: null, userAgent: null, note };
  const needsSecure = !!(env.geolocation || (env.permissions || []).length || env.devices || env.authenticator || (flow.steps || []).some((s) => s.geo !== undefined));
  let insecure = null, mutClick = null;
  const steps = flow.steps || []; const shotDir = path.join(o.out, flow.id); fs.mkdirSync(shotDir, { recursive: true });
  const cx = { page, context: ctx, base: o.base, dir: o.dir, timeout: (o.timeout || 8) * 1000, prev: null, snaps: {} };
  let prevScreen = null;
  try {
    out.userAgent = await page.evaluate(() => navigator.userAgent).catch(() => null);
    out.viewport = page.viewportSize();
    for (let i = 0; i < steps.length; i++) {
      const s = steps[i]; curStep = i;
      if (s.screen !== undefined) {
        const st = await settle(page, 4000) || {};
        const root = s.root !== undefined ? !!s.root : out.screens.length === 0;
        const dead = st.controls ? classifyDeadEnd(st, { root }) : { type: 'no-state', why: 'could not read the screen state' };
        const shot = path.join(shotDir, `${String(out.screens.length + 1).padStart(2, '0')}-${String(s.screen).replace(/[^\p{L}\p{N}_-]+/gu, '_').slice(0, 40)}.png`);
        await page.screenshot({ path: shot }).catch(() => {});
        // does the hand reach it — at the current height and a lower one (mobile 667 · desktop 600). A control a person clearly cannot reach is the fourth dead-end type, unreachable (deadEndOk does not waive it)
        let reachDead = null, reachWarn = 0;
        if (st.controls) { try { const items = await reachSweep(page); const ev = items.filter((x) => x.evident); reachWarn = items.length - ev.length; if (ev.length) reachDead = { type: 'unreachable', why: ev.slice(0, 3).map((x) => x.why).join(' / ') }; } catch { /* undecidable — not counted as a dead-end screen */ } }
        const rec = { id: s.screen, step: i, url: st.url, root, shot, dead: reachDead || (dead && !s.deadEndOk ? dead : null), reachWarn, waived: dead && s.deadEndOk ? { type: dead.type, reason: String(s.deadEndOk) } : null, sweep: s.sweep !== false, controls: st.controls, back: st.back };
        out.screens.push(rec); cx.prev = prevScreen; prevScreen = rec;
        if (!insecure && await page.evaluate(() => isSecureContext).catch(() => true) === false) insecure = st.url || page.url();
        continue;
      }
      if (s.mistake !== undefined) {
        const fn = MISTAKES[s.mistake]; const rec = { kind: s.mistake, step: i, screen: prevScreen && prevScreen.id, field: s.field || null, ok: false, why: '' };
        if (!fn) { rec.why = `configuration error: unknown mistake path "${s.mistake}" (${Object.keys(MISTAKES).join(' · ')})`; }
        else { try { const r = await fn(cx, s); rec.ok = r.ok; rec.why = r.why || ''; if (r.note) rec.note = r.note; } catch (e) { rec.why = `got stuck while performing the mistake path — ${String(e.message).split('\n')[0]}`; } }
        out.mistakes.push(rec); await ctx.setOffline(false).catch(() => {});
        continue;
      }
      // snapshot the input per screen (URL) before leaving — preserve of back compares the input of the previous screen
      try { const s0 = await page.evaluate(inPageSrc); if (s0 && s0.inputs.some((x) => x.value)) cx.snaps[s0.url] = s0.inputs; } catch { /* mid screen transition */ }
      const hand = s.click ?? s.press ?? s.check ?? s.select; const k0 = hand !== undefined ? await bodyKey(page) : null;
      act = hand !== undefined ? { rejected: [], mutated: [] } : null;
      try { await runSteps(page, [s], { base: o.base, timeout: cx.timeout, dir: o.dir }); }
      catch (e) { act = null; out.stepFail = { step: i, action: JSON.stringify(s).slice(0, 100), why: e.message }; break; }
      if (act) {   // judged by the screen — if the server rejected but the screen a person sees stays the same (text · address · alerts are the same), neither the failure nor the next thing to do can be known
        if (act.rejected.length && await bodyKey(page) === k0) out.auto.push({ kind: 'silent-reject', step: i, screen: prevScreen && prevScreen.id, ok: false, why: `after pressing "${hand}" the server rejected it (${act.rejected[0]}) but nothing changed on the screen — show an error · guidance, or move the screen on (a response let through by --allow-status still needs a screen reaction)` });
        if (act.mutated.length && !mutClick) mutClick = { hand, req: act.mutated[0] };
        act = null;
      }
    }
    if (!out.stepFail && out.screens.length) {
      // Pressing twice — a human press sent a mutating request but the flow has no double that tested it, so it was not tested (the flow chooses which press to test).
      // A double put on a press that sent no mutating request (note: there was no change request) is not a test — it was a gap filled by a single step anywhere in the flow (run11 re-audit)
      if (mutClick && !out.mistakes.some((m) => m.kind === 'double' && !m.note)) out.auto.push({ kind: 'double', step: null, screen: prevScreen && prevScreen.id, ok: false, why: `"${mutClick.hand}" sent a mutating request (${mutClick.req}) but this flow has no press-twice test — put {"mistake":"double","target":…} at that press` });
      out.auto.push(...await reenter(cx, steps, prevScreen));
    }
    if (insecure && needsSecure) out.undecidable = `it ran on an address that is not a secure connection (${insecure}) — location · camera · biometrics behave like the real service only on https or localhost. Run it again on that address`;
  } finally {
    // one screen sheet — the input of the model's evaluation (once per flow)
    out.contact = await contactSheet(browser, out.screens, path.join(shotDir, 'contact.png'));
    await ctx.close();
  }
  return out;
}

async function contactSheet(browser, screens, file) {
  const shots = screens.filter((s) => fs.existsSync(s.shot)); if (!shots.length) return null;
  const ctx = await browser.newContext({ viewport: { width: 1200, height: 800 } });
  try {
    const pg = await ctx.newPage(); const cell = 220;
    const cells = shots.map((s, i) => `<div class="c"><b>${i + 1}. ${String(s.id).replace(/[<&]/g, '')}${s.dead ? ' ⚠ ' + s.dead.type : ''}</b><img src="data:image/png;base64,${fs.readFileSync(s.shot).toString('base64')}"></div>`).join('');
    await pg.setContent(`<!doctype html><meta charset="utf-8"><style>body{margin:0;background:#777;font:12px sans-serif;color:#fff}.g{display:flex;flex-wrap:wrap;gap:8px;padding:8px}.c{width:${cell}px}.c b{display:block;background:#222;padding:3px 5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}img{display:block;width:${cell}px;height:auto}</style><div class="g">${cells}</div>`);
    await pg.waitForFunction(() => [...document.images].every((i) => i.complete), { timeout: 8000 }).catch(() => {});
    await pg.screenshot({ path: file, fullPage: true }); return file;
  } catch { return null; } finally { await ctx.close(); }
}

// ── Direct run ────────────────────────────────────────────────────────
async function main() {
  const a = process.argv[2] || '{}';   // the config also comes as a file path (@file) — with many flows it exceeds the argument length limit (Linux 128KiB) (run10)
  const o = JSON.parse(a.startsWith('@') ? fs.readFileSync(a.slice(1), 'utf8') : a); o.engine = o.engine === 'webkit' ? 'webkit' : 'chromium';
  const bail = (reason, hint) => { process.stdout.write(JSON.stringify({ undecidable: reason, hint: hint || null }) + '\n'); process.exit(2); };
  const ENGINE = o.engine === 'webkit' ? 'webkit' : 'chromium';
  const roots = [['cwd', process.cwd()]]; if (o.toolsDir) roots.push(['tools', o.toolsDir]);
  // Collect every candidate (cwd → tools directory) — if the earlier playwright lacks that engine's binary, launch with the next one (same as ui-probe)
  const cands = []; const errs = [];
  for (const [label, root] of roots) {
    const req = createRequire(path.join(root, 'usage-test.resolve.cjs'));
    for (const n of ['playwright', 'playwright-core', '@playwright/test']) {
      try { const m = await import(pathToFileURL(req.resolve(n)).href); const e = m[ENGINE] || m.default?.[ENGINE]; if (e) { cands.push({ eng: e, cr: m.chromium || m.default?.chromium, devices: m.devices || m.default?.devices || {}, from: `${label}:${n}` }); break; } } catch (e) { errs.push(`${label}/${n}: ${e.code || e.message}`); }
    }
  }
  if (!cands.length) bail('playwright could not be found', `npm i -D playwright && npx playwright install ${ENGINE}\n(${errs.join(' / ')})`);
  let browser = null, devices = {}, cr = null; const lerrs = [];
  for (const c of cands) { try { browser = await c.eng.launch({ headless: true }); devices = c.devices; cr = c.cr; break; } catch (e) { lerrs.push(`${c.from}: ${String(e.message).split('\n')[0]}`); } }
  // The fake-device Chromium is launched only when the first flow that needs it comes up — kept separate so another flow's permission-denial (deny) test is not overridden by auto-grant
  const fakes = new Map();   // one per video file (the camera input is a launch argument, so it is per browser)
  const fakeBrowser = async (video) => { const k = video || ''; if (!fakes.has(k)) fakes.set(k, await cr.launch({ headless: true, args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', ...(video ? [`--use-file-for-fake-video-capture=${video}`] : [])] })); return fakes.get(k); };
  const closeFakes = async () => { for (const b of fakes.values()) await b.close().catch(() => {}); };
  if (!browser) bail(`${ENGINE} could not be launched`, `npx playwright install ${ENGINE}\n(${lerrs.join(' / ')})`);
  let deviceOpts = null, deviceName = null;
  if (o.platform === 'ios' || o.platform === 'android') {
    for (const n of DEVICE_NAMES[o.platform]) if (devices[n]) { const { defaultBrowserType, viewport, screen, ...rest } = devices[n]; deviceOpts = { ...rest, deviceScaleFactor: Math.min(rest.deviceScaleFactor || 1, 2) }; deviceName = n; break; }
  }
  fs.mkdirSync(o.out, { recursive: true });
  const results = [];
  try { for (const f of o.flows) results.push(await runFlow(browser, f, o, deviceOpts, fakeBrowser)); }
  catch (e) { await browser.close(); await closeFakes(); bail(e.message); }
  await browser.close(); await closeFakes();
  process.stdout.write(JSON.stringify({ undecidable: null, engine: ENGINE, platform: o.platform || 'desktop', device: deviceName, viewport: o.platform ? VIEWPORT : VIEWPORT_DESKTOP, flows: results }) + '\n');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) await main();
