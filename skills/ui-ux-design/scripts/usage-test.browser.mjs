// skills/ui-ux-design/scripts/usage-test.browser.mjs — the usage test runner (H4)
//
// Called by usage-test.sh. It follows a flow (a JSON list of steps) in a real browser **like a user, from start to end**, and
//   (1) measures the dead-end state of each screen (no controls · only disabled controls with no reason are left · no way back)
//   (2) takes the mistake paths (back · reload · offline · pressing twice · a wrong value · fixing · leaving and returning · permission denied · re-login)
//   (3) collects console errors · uncaught exceptions · failed requests throughout the flow
// The result is one JSON blob on stdout. Another file can use only the step runner with `import { runSteps }` (ui-probe's --setup uses it to get to a screen).
//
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

// ── Step runner ──────────────────────────────────────────────────────
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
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
      else if (s.click !== undefined) await loc(page, s.click).click({ timeout });
      else if (s.fill !== undefined) await loc(page, s.fill).fill(String(s.value ?? ''), { timeout });
      else if (s.type !== undefined) { const l = loc(page, s.type); await l.click({ timeout }); await page.keyboard.type(String(s.value ?? ''), { delay: 20 }); }
      else if (s.press !== undefined) await page.keyboard.press(s.press);
      else if (s.select !== undefined) await loc(page, s.select).selectOption(String(s.value ?? ''), { timeout });
      else if (s.check !== undefined) await loc(page, s.check).check({ timeout });
      else if (s.upload !== undefined) {   // upload a file · photo — straight into a file input, otherwise into the file chooser that opens on click. Paths are relative to the flow file
        const files = [].concat(s.files || []).map((f) => path.resolve(o.dir || process.cwd(), String(f))); const l = loc(page, s.upload);
        if (!files.length) throw new Error('configuration error: upload needs files (paths of the files to upload)');
        if (await l.evaluate((e) => e.tagName === 'INPUT' && e.type === 'file', null, { timeout }).catch(() => false)) await l.setInputFiles(files, { timeout });
        else { const [fc] = await Promise.all([page.waitForEvent('filechooser', { timeout }), l.click({ timeout })]); await fc.setFiles(files); }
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
      await page.getByText(b, { exact: false }).first().click({ timeout: 4000 }).catch(() => page.getByLabel(b).first().click({ timeout: 2000 }));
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
    const k0 = await bodyKey(page);
    await context.setOffline(true);
    try {
      await loc(page, m.trigger).click({ timeout: 4000 }).catch(() => {});
      await sleep(m.waitMs || 1200);
      const k1 = await bodyKey(page); const fb = await anyFeedback(page, null);
      const st = await page.evaluate(inPageSrc).catch(() => null);
      if (/^chrome-error:|^about:/.test(page.url())) return { ok: false, why: 'a browser error page appeared offline — the app does not handle failure' };
      if (k0 === k1 && !fb.alerts.length) return { ok: false, why: 'pressing offline gives no response at all — it neither announces the failure nor shows waiting' };
      if (st && st.controls.enabled === 0) return { ok: false, why: 'there is no control to use after the offline failure (no way to try again)' };
    } finally { await context.setOffline(false); }
    return { ok: true };
  },
  // pressing twice: a change request (POST · PUT · PATCH · DELETE) must not go out twice to the same address
  async double(ctx, m) {
    const { page } = ctx; if (!m.target) return { ok: false, why: 'configuration error: double needs a target (what to press)' };
    const sent = new Map(); const on = (r) => { if (/^(POST|PUT|PATCH|DELETE)$/.test(r.method())) { const k = r.method() + ' ' + r.url().split('?')[0]; sent.set(k, (sent.get(k) || 0) + 1); } };
    page.on('request', on);
    try {
      const l = loc(page, m.target); const u0 = page.url();
      await l.click({ timeout: 4000 }); await sleep(60);
      if (page.url() === u0 && await l.isVisible().catch(() => false) && await l.isEnabled().catch(() => false)) await l.click({ timeout: 800 }).catch(() => {});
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
    await t.fill(String(m.value ?? ''), { timeout: 4000 });
    if (m.submit) {
      const sb = loc(page, m.submit);
      if (await sb.isDisabled().catch(() => false)) {
        const st = await page.evaluate(inPageSrc); const fb = await anyFeedback(page, m.target);
        if (st.controls.disabledWithReason === 0 && !fb.alerts.length && !fb.describedby) return { ok: false, why: 'submit is disabled on a wrong value but no reason is visible' };
      } else await sb.click({ timeout: 4000 }).catch(() => {});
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
      await cells.first().click({ timeout: 4000 }); await page.keyboard.type(val, { delay: 40 });
      const f0 = await filledOf(); if (f0 !== val.length) return { ok: false, why: `${val.length} characters were typed into the code cells but only ${f0} cells were filled` };
      for (let i = 0; i < n; i++) await page.keyboard.press('Backspace');
      const f1 = await filledOf(); if (f1 !== val.length - n) return { ok: false, why: `after ${n} Backspace presses there should be ${val.length - n} cells but there are ${f1} — the code cannot be corrected` };
      await page.keyboard.type(val.slice(-n), { delay: 40 });
      const f2 = await filledOf(); if (f2 !== val.length) return { ok: false, why: `after erasing and typing again there are ${f2} cells (there should be ${val.length})` };
      return { ok: true };
    }
    const t = cells.first(); await t.fill(''); await t.click({ timeout: 4000 }); await page.keyboard.type(val, { delay: 20 });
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
    if (m.target) await loc(page, m.target).fill(String(m.value ?? 'x'), { timeout: 4000 });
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
    await loc(page, m.trigger).click({ timeout: 4000 }).catch(() => {});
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

// ── Running a flow ────────────────────────────────────────────────────────
async function runFlow(browser, flow, o, deviceOpts, fakeBrowser) {
  // Flow environment (env) — location · permissions · fake camera/microphone (devices:"fake") · virtual biometric authenticator (authenticator). Fake devices and the authenticator are Chromium-only, so on another engine only that flow runs in Chromium + the device profile, and a memo is left
  const env = flow.env || {}; const needsCr = env.devices === 'fake' || !!env.authenticator; let note = null;
  if (needsCr) { browser = await fakeBrowser(); if (o.engine !== 'chromium') note = `unverified: this flow (fake devices · authenticator) is Chromium-only, so it ran in Chromium with the device profile instead of ${o.engine}`; }
  const perms = [...new Set([...(env.permissions || []), ...(env.geolocation ? ['geolocation'] : [])])];
  const ctx = await browser.newContext({ ...(deviceOpts || {}), viewport: (deviceOpts || o.platform) ? VIEWPORT : VIEWPORT_DESKTOP, ...(o.state ? { storageState: o.state } : {}), ...(env.geolocation ? { geolocation: { accuracy: 10, ...env.geolocation } } : {}), ...(perms.length ? { permissions: perms } : {}) });
  const page = await ctx.newPage();
  if (env.authenticator) { const cdp = await ctx.newCDPSession(page); await cdp.send('WebAuthn.enable'); await cdp.send('WebAuthn.addVirtualAuthenticator', { options: { protocol: 'ctap2', transport: 'internal', hasResidentKey: true, hasUserVerification: true, isUserVerified: true, automaticPresenceSimulation: true } }); }
  const rt = { console: [], page: [], failed: [] }; let curStep = -1; const seen = new Set();
  const ignore = o.ignore ? new RegExp(o.ignore) : null;
  const allow = (o.allowStatus || []);
  const add = (k, key, v) => { if (seen.has(k + key)) return; seen.add(k + key); rt[k].push({ ...v, step: curStep }); };
  page.on('console', (m) => { if (m.type() === 'error') { const t = m.text(); const st = /status of (\d{3})/.exec(t); const allowedLoad = /Failed to load resource/.test(t) && st && allow.some((a) => a.code === Number(st[1]));   // the browser writes the response code into the console again — a declared, intended response is dropped there too
    if (!(ignore && ignore.test(t)) && !/favicon/.test(t) && !allowedLoad) add('console', t, { text: t.slice(0, 200) }); } });
  page.on('pageerror', (e) => add('page', String(e.message), { text: String(e.message).slice(0, 200) }));
  page.on('response', (r) => { const s = r.status(); if (s >= 400 && !/favicon/.test(r.url()) && !allow.some((a) => a.code === s && (!a.prefix || new URL(r.url()).pathname.startsWith(a.prefix)))) add('failed', r.url(), { url: r.url().slice(0, 160), status: s }); });
  page.on('requestfailed', (r) => { const f = r.failure()?.errorText || ''; if (/favicon/.test(r.url()) || /ERR_ABORTED/.test(f)) return; if (ctx._offline) return; add('failed', r.url(), { url: r.url().slice(0, 160), status: f }); });

  const out = { id: flow.id, name: flow.name || flow.id, prd: flow.prd || [], screens: [], mistakes: [], runtime: rt, stepFail: null, userAgent: null, note };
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
        const rec = { id: s.screen, step: i, url: st.url, root, shot, dead: dead && !s.deadEndOk ? dead : null, waived: dead && s.deadEndOk ? { type: dead.type, reason: String(s.deadEndOk) } : null, sweep: s.sweep !== false, controls: st.controls, back: st.back };
        out.screens.push(rec); cx.prev = prevScreen; prevScreen = rec;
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
      try { await runSteps(page, [s], { base: o.base, timeout: cx.timeout, dir: o.dir }); }
      catch (e) { out.stepFail = { step: i, action: JSON.stringify(s).slice(0, 100), why: e.message }; break; }
    }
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
  let browser = null, devices = {}, cr = null, fake = null; const lerrs = [];
  for (const c of cands) { try { browser = await c.eng.launch({ headless: true }); devices = c.devices; cr = c.cr; break; } catch (e) { lerrs.push(`${c.from}: ${String(e.message).split('\n')[0]}`); } }
  // The fake-device Chromium is launched only when the first flow that needs it comes up — kept separate so another flow's permission-denial (deny) test is not overridden by auto-grant
  const fakeBrowser = async () => fake || (fake = await cr.launch({ headless: true, args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream'] }));
  if (!browser) bail(`${ENGINE} could not be launched`, `npx playwright install ${ENGINE}\n(${lerrs.join(' / ')})`);
  let deviceOpts = null, deviceName = null;
  if (o.platform === 'ios' || o.platform === 'android') {
    for (const n of DEVICE_NAMES[o.platform]) if (devices[n]) { const { defaultBrowserType, viewport, screen, ...rest } = devices[n]; deviceOpts = { ...rest, deviceScaleFactor: Math.min(rest.deviceScaleFactor || 1, 2) }; deviceName = n; break; }
  }
  fs.mkdirSync(o.out, { recursive: true });
  const results = [];
  try { for (const f of o.flows) results.push(await runFlow(browser, f, o, deviceOpts, fakeBrowser)); }
  catch (e) { await browser.close(); if (fake) await fake.close(); bail(e.message); }
  await browser.close(); if (fake) await fake.close();
  process.stdout.write(JSON.stringify({ undecidable: null, engine: ENGINE, platform: o.platform || 'desktop', device: deviceName, viewport: o.platform ? VIEWPORT : VIEWPORT_DESKTOP, flows: results }) + '\n');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) await main();
