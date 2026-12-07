// skills/ui-ux-design/scripts/ui-probe.browser.mjs
//
// The execution half of ui-probe.sh. Opens the browser once and gathers **recon and evidence in the same pass**,
// then prints one JSON blob to stdout. Human-readable formatting, verdicts and exit codes are the caller's (bash) job.
//
// Never call this directly — the contract (--help, 0/1/2, three-state) is owned by ui-probe.sh.
//
// Argument: argv[2] = config JSON (built by ui-probe.sh)
// Exit codes: 0 = collection succeeded (regardless of defects) · 2 = undecidable (no browser, connection failed)

import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import path from 'node:path';

const CFG = JSON.parse(process.argv[2] || '{}');

const VIEWPORTS = {
  mobile: { width: 390, height: 844, isMobile: true },
  tablet: { width: 768, height: 1024, isMobile: true },
  desktop: { width: 1440, height: 900, isMobile: false },
};

function bail(reason, hint) {
  process.stdout.write(JSON.stringify({ undecidable: reason, hint: hint || null }) + '\n');
  process.exit(2);
}

// -- resolving playwright ------------------------------------------------
// An ESM import resolves **relative to this file**. This file lives inside the plugin cache and
// has no node_modules. It has to use the consumer project's install, so resolve relative to cwd.
// Resolution order: (1) cwd (the project's own install) (2) the harness tools directory (CFG.toolsDir — what ui-probe.sh installed by itself).
// **Every** candidate is collected: (1) may have playwright but not its chromium revision, and then (2)'s can launch.
async function loadCandidates() {
  const roots = [['cwd', process.cwd()]];
  if (CFG.toolsDir) roots.push(['tools', CFG.toolsDir]);
  const found = [];
  const errs = [];
  for (const [label, root] of roots) {
    const req = createRequire(path.join(root, 'ui-probe.resolve.cjs'));
    for (const name of ['playwright', 'playwright-core', '@playwright/test']) {
      try {
        const mod = await import(pathToFileURL(req.resolve(name)).href);
        const chromium = (mod.chromium || mod.default?.chromium);
        if (chromium) { found.push({ chromium, from: `${label}:${name}` }); break; }
      } catch (e) { errs.push(`${label}/${name}: ${e.code || e.message}`); }
    }
  }
  if (found.length === 0) {
    bail(
      'playwright could not be found',
      `Install it in this project: npm i -D playwright && npx playwright install chromium\n(paths checked: ${errs.join(' / ')})`
    );
  }
  return found;
}

// -- the collector that runs inside the page ------------------------------
// Passed as a string and executed with page.evaluate. Everything it references is a browser global.
function inPageCollect(opts) {
  // Inventory ceiling. Keeping the default small is the point — this output goes into the model's context.
  // Widen it with --recon only when you actually need to find a selector.
  const CAP = opts.recon ? 40 : 8;
  const vis = (el) => {
    const r = el.getBoundingClientRect();
    if (r.width === 0 || r.height === 0) return false;
    const s = getComputedStyle(el);
    return s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0';
  };
  const name = (el) =>
    (el.getAttribute('aria-label') ||
      el.getAttribute('placeholder') ||
      (el.innerText || '').trim().split('\n')[0] ||
      el.getAttribute('name') ||
      el.getAttribute('title') ||
      el.value ||
      '').slice(0, 60);
  const hint = (el) => {
    if (el.getAttribute('data-testid')) return `[data-testid="${el.getAttribute('data-testid')}"]`;
    if (el.id) return `#${el.id}`;
    if (el.getAttribute('aria-label')) return `[aria-label="${el.getAttribute('aria-label')}"]`;
    const t = name(el);
    return t ? `text=${t}` : el.tagName.toLowerCase();
  };

  // -- recon: inventory of interactive elements --
  const grab = (sel) => Array.from(document.querySelectorAll(sel)).filter(vis);
  const buttons = grab('button, [role="button"], input[type="submit"], input[type="button"]');
  const links = grab('a[href]');
  const inputs = grab('input:not([type="hidden"]):not([type="submit"]):not([type="button"]), textarea, select');
  const pack = (els) => ({
    total: els.length,
    items: els.slice(0, CAP).map((el) => ({ name: name(el), hint: hint(el) })),
  });
  const recon = { buttons: pack(buttons), links: pack(links), inputs: pack(inputs) };

  // -- assets: broken images (a defect) — if loading finished and the natural size is 0, the file is missing or malformed.
  //    (OT26 2026-12: one deliverable shipped broken glyphs and empty images where icons belonged — the build passed)
  const brokenImages = Array.from(document.images)
    .filter((im) => im.complete && im.naturalWidth === 0 && vis(im))
    .map((im) => ({ src: (im.currentSrc || im.src || '').slice(-120), alt: (im.alt || '').slice(0, 40) }));
  // -- assets: fonts that failed to load (a defect) — if a declared @font-face never arrived, a system font silently replaces it and the design token evaporates.
  const failedFonts = [];
  try {
    const loaded = new Set();
    document.fonts.forEach((f) => { if (f.status === 'error') failedFonts.push({ family: f.family.replace(/["']/g, ''), weight: f.weight, why: 'load error' }); if (f.status === 'loaded') loaded.add(f.family.replace(/["']/g, '').toLowerCase()); });
    // A font that is declared but never loaded — if the first computed font-family value of the body or a heading is a web font name that
    // document.fonts never loaded, the browser silently paints with the next fallback (OT26 run4 2026-12: font-family: Poppins declared, no @font-face -> system font)
    const GENERIC = /^(serif|sans-serif|monospace|cursive|fantasy|system-ui|ui-sans-serif|ui-serif|ui-monospace|ui-rounded|-apple-system|blinkmacsystemfont|inherit|initial|emoji|math|fangsong)$/;
    // Is it actually painted — a local font and a web font are checked the same way: if the width measured with that family equals the width
    // measured with the monospace AND serif fallbacks, the family does not exist in this environment (the browser painted a fallback).
    // document.fonts does not know local fonts, and fonts.check() returns true when there is no @font-face, so both miss this case.
    const available = (fam) => {
      const mk = (ff) => { const sp = document.createElement('span'); sp.textContent = 'mmmmmmmmmmlliWW@'; sp.style.cssText = `position:absolute;left:-9999px;top:0;font-size:72px;white-space:nowrap;font-family:${ff}`; document.body.appendChild(sp); const w = sp.getBoundingClientRect().width; sp.remove(); return w; };
      const q = `"${fam.replace(/"/g, '')}"`;
      return mk(`${q}, monospace`) !== mk('monospace') || mk(`${q}, serif`) !== mk('serif');
    };
    const seenFam = new Set();
    for (const el of [document.body, ...Array.from(document.querySelectorAll('h1, h2, p, button')).slice(0, 30)]) {
      if (!el) continue;
      const first = (getComputedStyle(el).fontFamily || '').split(',')[0].trim().replace(/["']/g, '');
      const key = first.toLowerCase();
      if (!first || GENERIC.test(key) || seenFam.has(key)) continue;
      seenFam.add(key);
      if (!loaded.has(key) && !available(first)) failedFonts.push({ family: first, weight: '', why: 'declared but not available — never loaded (no @font-face / font link) and not installed' });
    }
  } catch { /* unsupported */ }

  // -- layout: interactive and heading elements hidden behind a fixed bar (bottom nav, header) (WARN).
  //    With the page scrolled to the end, count elements that overlap a position: fixed|sticky element and are not descendants of that bar.
  //    (OT26 2026-12: one deliverable's step-checkpoint card was hidden behind the bottom nav and never visible)
  const occluded = [];
  try {
    const vh = window.innerHeight;
    const bars = Array.from(document.querySelectorAll('*')).filter((el) => {
      const st = getComputedStyle(el);
      if (st.position !== 'fixed' && st.position !== 'sticky') return false;
      const r = el.getBoundingClientRect();
      return vis(el) && r.height > 24 && r.height < vh * 0.5 && r.width > window.innerWidth * 0.5;
    });
    if (bars.length) {
      window.scrollTo(0, document.documentElement.scrollHeight);
      const cands = Array.from(document.querySelectorAll('button, a[href], input, select, textarea, h1, h2, h3, [role="button"]')).filter(vis);
      for (const bar of bars) {
        const b = bar.getBoundingClientRect();
        for (const el of cands) {
          if (bar.contains(el) || el.contains(bar)) continue;
          const r = el.getBoundingClientRect();
          const ov = Math.min(r.bottom, b.bottom) - Math.max(r.top, b.top);
          if (ov > Math.min(r.height, b.height) * 0.3 && r.right > b.left && r.left < b.right) {
            // Is the bar painted above the element (on overlap the bar is usually on top) — if the topmost element at the element's center is inside the bar, it is hidden
            const top = document.elementFromPoint(Math.min(window.innerWidth - 1, r.left + r.width / 2), Math.max(0, Math.min(vh - 1, r.top + r.height / 2)));
            if (top && bar.contains(top) && !el.contains(top)) occluded.push({ name: name(el), hint: hint(el), by: hint(bar) });
          }
        }
      }
      window.scrollTo(0, 0);
    }
  } catch { /* layout verdict impossible — leave it empty */ }
  const extra = { assets: { brokenImages: brokenImages.slice(0, 10), failedFonts: failedFonts.slice(0, 10) }, layout: { occluded: occluded.slice(0, 8), total: occluded.length } };

  if (!opts.quality) return { recon, quality: null, ...extra };

  // -- measured quality (all of it is a WARN axis — a false positive must not escalate into a block) --
  const q = {};

  // 1) 44px touch targets — only meaningful in a mobile viewport.
  //    An inline link inside a paragraph structurally cannot be 44px -> exclude anchors with display:inline.
  if (opts.isMobile) {
    const targets = [...buttons, ...links, ...inputs].filter((el) => {
      if (el.disabled || el.getAttribute('aria-disabled') === 'true') return false;
      if (el.tagName === 'A' && getComputedStyle(el).display === 'inline') return false;
      return true;
    });
    const bad = targets
      .map((el) => ({ el, r: el.getBoundingClientRect() }))
      .filter(({ r }) => r.width < 44 || r.height < 44)
      .map(({ el, r }) => ({ name: name(el), hint: hint(el), w: Math.round(r.width), h: Math.round(r.height) }));
    q.touchTargets = { checked: targets.length, violations: bad.slice(0, 5), total: bad.length };
  }

  // 2) 16px body text — look at the **median**, not at individual elements. One caption or footnote must not raise a warning.
  const paras = grab('p, li').filter((el) => (el.innerText || '').trim().length > 20);
  if (paras.length) {
    const sizes = paras.map((el) => parseFloat(getComputedStyle(el).fontSize)).sort((a, b) => a - b);
    const median = sizes[Math.floor(sizes.length / 2)];
    q.bodyFontSize = { median: Math.round(median * 10) / 10, sampled: sizes.length, ok: median >= 16 };
  }

  // 3) cursor:pointer on interactive elements — exclude disabled ones (not-allowed is correct there).
  const clickable = [...buttons, ...links].filter(
    (el) => !el.disabled && el.getAttribute('aria-disabled') !== 'true'
  );
  const noPointer = clickable
    .filter((el) => getComputedStyle(el).cursor !== 'pointer')
    .map((el) => ({ name: name(el), hint: hint(el), cursor: getComputedStyle(el).cursor }));
  q.cursor = { checked: clickable.length, violations: noPointer.slice(0, 5), total: noPointer.length };

  // 4) 4.5:1 contrast ratio — remove the sources of false positives first.
  //    If an ancestor carries a background image or gradient the computed value is not the real background, so **skip it.**
  const lum = (rgb) => {
    const c = rgb.map((v) => {
      const s = v / 255;
      return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
    });
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
  };
  const parse = (s) => {
    const m = (s || '').match(/rgba?\(([^)]+)\)/);
    if (!m) return null;
    const p = m[1].split(',').map((x) => parseFloat(x));
    return { rgb: [p[0], p[1], p[2]], a: p.length > 3 ? p[3] : 1 };
  };
  const bgOf = (el) => {
    let cur = el;
    while (cur && cur !== document.documentElement.parentNode) {
      const s = getComputedStyle(cur);
      if (s.backgroundImage && s.backgroundImage !== 'none') return null; // undecidable
      const b = parse(s.backgroundColor);
      if (b && b.a > 0.95) return b.rgb;
      cur = cur.parentElement;
    }
    return [255, 255, 255];
  };
  const texts = Array.from(document.querySelectorAll('p, li, span, a, h1, h2, h3, h4, h5, h6, button, label, td'))
    .filter(vis)
    .filter((el) => Array.from(el.childNodes).some((n) => n.nodeType === 3 && n.textContent.trim().length > 1));
  const cbad = [];
  let cchecked = 0;
  for (const el of texts.slice(0, 400)) {
    const s = getComputedStyle(el);
    const fg = parse(s.color);
    const bg = bgOf(el);
    if (!fg || !bg || fg.a < 0.95) continue;
    cchecked++;
    const size = parseFloat(s.fontSize);
    const bold = parseInt(s.fontWeight, 10) >= 700;
    const need = size >= 24 || (size >= 18.66 && bold) ? 3 : 4.5;
    const l1 = lum(fg.rgb), l2 = lum(bg);
    const ratio = (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
    if (ratio < need) {
      cbad.push({ name: name(el), hint: hint(el), ratio: Math.round(ratio * 100) / 100, need });
    }
  }
  q.contrast = { checked: cchecked, violations: cbad.slice(0, 5), total: cbad.length };

  return { recon, quality: q, ...extra };
}

// -- in page: wrongly placed images ---------------------------------------
// A broken image (naturalWidth 0) is caught only when the file is missing. A **picture that loads fine but is wrong** is not caught -- a whole sheet pressed
// into an icon slot, an 8px glyph stretched to 24px, a square original squashed to 3:1: the tests all pass on those screens.
// The machine screens candidates first by comparing the drawn size with the natural size. The verdict is the viewer's (reviewer · person) -- this only builds candidates.
//
// Thresholds -- this probe draws at deviceScaleFactor 1. So even a normal asset has a natural size that is a multiple of the drawn size:
//   2x asset = 2 times, 3x asset = 3 times. A downscale factor (= 1 / shrink ratio) above 3 is not explained by DPR.
//   - distorted (defect) : with object-fit fill (the default) or a two-value background-size, the width and height scales differ by more than 10% and the difference exceeds 2px.
//                          The 2px margin belongs to rounding and fractional-px layout.
//   - sheet (defect)     : the drawn box is small (long side <= 96px = icon or button size), the downscale factor is >= 16, and either the original's aspect differs from the box
//                          by more than 1.5x (= the shape of a sheet holding several pieces) or it is 4MP or more. 16x is more than 5 times the headroom of a 3x asset.
//                          A large logo with the same aspect (e.g. 1024^2 -> 40px) is waste, not misplacement, so it stays a WARN only.
//   - sheet suspect (WARN): the same small box with a downscale factor > 4 (a 3x asset + headroom).
//   - upscaled (WARN)    : a raster stretched by more than 1.5x (it blurs). An 8px arrow used at 24px is 3x. **SVG is out of scope.**
//   - cropped (WARN)     : cover cut off more than half of the original's area. A hero photo is legitimately cropped, hence a WARN.
// SVG has no resolution, so it is excluded from every upscale, sheet and distortion verdict (preserveAspectRatio keeps the ratio).
async function inPageImageAudit() {
  const SMALL_BOX = 96, DIST_TOL = 0.10, DIST_PX = 2, SHEET_DEF = 16, SHEET_WARN = 4, ASPECT_X = 1.5, BIG_MP = 4e6, UP_WARN = 1.5, CROP_VISIBLE = 0.5;
  const isSvg = (src) => /\.svg(\?|#|$)/i.test(src) || /^data:image\/svg/i.test(src);
  const vis = (el) => {
    const r = el.getBoundingClientRect();
    if (r.width < 4 || r.height < 4) return false;
    const s = getComputedStyle(el);
    return s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0';
  };
  const hintOf = (el) => el.getAttribute('data-testid') ? `[data-testid="${el.getAttribute('data-testid')}"]` : el.id ? `#${el.id}` : (el.tagName.toLowerCase() + (typeof el.className === 'string' && el.className.trim() ? '.' + el.className.trim().split(/\s+/)[0] : ''));
  const items = [];
  for (const im of Array.from(document.images)) {
    const src = im.currentSrc || im.src || '';
    if (!im.complete || !im.naturalWidth || !vis(im) || isSvg(src)) continue;
    const c = getComputedStyle(im), r = im.getBoundingClientRect();
    const px = (k) => parseFloat(c[k]) || 0;
    const cw = r.width - px('paddingLeft') - px('paddingRight') - px('borderLeftWidth') - px('borderRightWidth');
    const ch = r.height - px('paddingTop') - px('paddingBottom') - px('borderTopWidth') - px('borderBottomWidth');
    if (cw < 4 || ch < 4) continue;
    items.push({ via: 'img', el: im, src, nw: im.naturalWidth, nh: im.naturalHeight, cw, ch, fit: c.objectFit || 'fill' });
  }
  // CSS backgrounds -- only the url() of the first layer is looked at (gradients and multiple layers are not judged).
  const bgEls = [];
  for (const el of Array.from(document.querySelectorAll('body *'))) {
    if (el.tagName === 'IMG' || bgEls.length >= 40) continue;
    const bi = getComputedStyle(el).backgroundImage;
    if (bi && /^url\(/.test(bi) && vis(el)) bgEls.push(el);
  }
  const loadNat = (url) => new Promise((res) => {
    const i = new Image(); const t = setTimeout(() => res(null), 3000);
    i.onload = () => { clearTimeout(t); res({ w: i.naturalWidth, h: i.naturalHeight }); };
    i.onerror = () => { clearTimeout(t); res(null); };
    i.src = url;
  });
  for (const el of bgEls) {
    const c = getComputedStyle(el);
    const m = c.backgroundImage.match(/^url\(["']?(.*?)["']?\)/); if (!m || isSvg(m[1])) continue;
    const nat = await loadNat(m[1]); if (!nat || !nat.w) continue;
    const cw = el.clientWidth, ch = el.clientHeight; if (cw < 4 || ch < 4) continue;
    items.push({ via: 'background', el, src: m[1], nw: nat.w, nh: nat.h, cw, ch, bgSize: (c.backgroundSize || 'auto').split(',')[0].trim() });
  }

  const defects = [], warnings = [];
  const label = (it, extra) => ({
    via: it.via, hint: hintOf(it.el), src: it.src.slice(-80),
    drawn: `${Math.round(it.dw)}x${Math.round(it.dh)}`, box: `${Math.round(it.cw)}x${Math.round(it.ch)}`, natural: `${it.nw}x${it.nh}`, ...extra,
  });
  for (const it of items) {
    // The size at which the whole image is drawn (dw x dh) -- a cover that overflows the box is left as it is.
    const fitS = { contain: Math.min(it.cw / it.nw, it.ch / it.nh), cover: Math.max(it.cw / it.nw, it.ch / it.nh) };
    let dw, dh, cover = false;
    if (it.via === 'img') {
      const f = it.fit.split(' ')[0];
      if (f === 'contain') { dw = it.nw * fitS.contain; dh = it.nh * fitS.contain; }
      else if (f === 'cover') { dw = it.nw * fitS.cover; dh = it.nh * fitS.cover; cover = true; }
      else if (f === 'none') { dw = it.nw; dh = it.nh; }
      else if (f === 'scale-down') { const s = Math.min(1, fitS.contain); dw = it.nw * s; dh = it.nh * s; }
      else { dw = it.cw; dh = it.ch; }
    } else {
      const b = it.bgSize;
      if (b === 'cover') { dw = it.nw * fitS.cover; dh = it.nh * fitS.cover; cover = true; }
      else if (b === 'contain') { dw = it.nw * fitS.contain; dh = it.nh * fitS.contain; }
      else {
        const t = b.split(/\s+/), one = (v, whole) => (!v || v === 'auto') ? null : v.endsWith('%') ? whole * parseFloat(v) / 100 : parseFloat(v);
        let w = one(t[0], it.cw), h = one(t[1] || 'auto', it.ch);
        if (w == null && h == null) { w = it.nw; h = it.nh; } else if (w == null) w = h * it.nw / it.nh; else if (h == null) h = w * it.nh / it.nw;
        dw = w; dh = h;
      }
    }
    it.dw = dw; it.dh = dh;
    const sx = dw / it.nw, sy = dh / it.nh;
    // Distortion -- the width and height scales differ.
    const skew = Math.max(sx, sy) / Math.min(sx, sy) - 1;
    const offPx = Math.min(Math.abs(dw - it.nw * sy), Math.abs(dh - it.nh * sx));
    if (skew > DIST_TOL && offPx > DIST_PX) {
      defects.push(label(it, { kind: 'distorted', why: `drawn aspect ${(dw / dh).toFixed(2)} != original aspect ${(it.nw / it.nh).toFixed(2)} (${Math.round(skew * 100)}% off) -- stretched or squashed` }));
      // A distorted sheet also gets the sheet verdict -- the same picture is wrong for two reasons, and the names must differ per reason so the place to fix is visible.
    }
    // Sheet or oversized original -- a much larger original in a small box.
    const down = 1 / Math.min(sx, sy);
    const small = Math.max(it.cw, it.ch) <= SMALL_BOX;
    if (small && down > SHEET_WARN) {
      const aspectGap = Math.max((it.nw / it.nh) / (it.cw / it.ch), (it.cw / it.ch) / (it.nw / it.nh));
      const sheetLike = aspectGap >= ASPECT_X || it.nw * it.nh >= BIG_MP;
      if (down >= SHEET_DEF && sheetLike) {
        defects.push(label(it, { kind: 'sheet', why: `the original is ${Math.round(down)}x larger and piece-shaped -- a sheet or large original was put whole into a small box. Use the piece you need (crop)` }));
      } else {
        warnings.push(label(it, { kind: 'oversized', why: `the original is ${Math.round(down)}x larger than this small box -- check whether it is a sheet or not a piece, and whether 2x/3x assets explain it` }));
      }
      continue;
    }
    if (Math.max(sx, sy) > UP_WARN) {
      warnings.push(label(it, { kind: 'upscaled', why: `stretched ${(Math.max(sx, sy)).toFixed(1)}x beyond the original so it blurs -- use a larger asset, or check whether the design drew a small glyph at this size` }));
    }
    if (cover) {
      const visible = Math.min(dw, it.cw) * Math.min(dh, it.ch) / (dw * dh);
      if (visible < CROP_VISIBLE) warnings.push(label(it, { kind: 'cropped', why: `cover cut off ${Math.round((1 - visible) * 100)}% of the original -- check that the crop is intended` }));
    }
  }
  return { checked: items.length, defects: defects.slice(0, 10), warnings: warnings.slice(0, 10), total: defects.length, warnTotal: warnings.length };
}

// -- control measurement -- really press, with the mouse, the places a user presses ------------
// A screen can look right and its tests pass and still not be clickable: component tests have no layout, and the fill / label selection of browser tests never goes through the place that gets pressed
// (measured 2026-12: in an app with some 1,700 passing tests, 14 of 24 inputs had spots that did nothing when clicked -- the input inside a 60px frame was 21px).
// It looks at three things. It knows no product, language or field kind -- it uses only the shape "a frame that looks like one input field to the user".
//   dead-frame      wherever you press inside the visible frame around an input, that input (or its picker) must open
//   dead-lookalike  a frame with the same look (height · border · corner · background) as a working input field, containing a picture or icon and even a **cue that it can be pressed**, yet pressing does nothing.
//                   cue = on the same row as an input field · a hand cursor · the name of an expand icon. With no cue it may be an info row, so it is a WARN (designs where cards and inputs share tokens are common)
//   icon (WARN)     a trailing icon inside the frame is not a control -- it may be a status mark, so it does not block
// It runs **after** the screenshot is taken. Buttons are not pressed (side effects such as delete · submit) -- what a button does is proven by a journey test.
function inPageFields() {
  const TEXTUAL = (e) => e.tagName !== 'INPUT' || !['hidden', 'radio', 'checkbox', 'file', 'range', 'submit', 'button', 'reset', 'image', 'color'].includes(e.type);
  const OPER = 'button,a[href],select,textarea,input,summary,[role=button],[role=link],[role=combobox],[role=listbox],[role=tab],[role=switch],[role=checkbox],[role=radio],[tabindex]:not([tabindex="-1"])';
  const shown = (e) => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width >= 8 && r.height >= 8 && s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0'; };
  const label = (e) => (e.getAttribute('aria-label') || (e.labels && e.labels[0] && e.labels[0].innerText) || e.placeholder || e.name || (e.innerText || '').trim() || e.tagName.toLowerCase()).replace(/\s+/g, ' ').slice(0, 50);
  const boxed = (e) => { const s = getComputedStyle(e); return parseFloat(s.borderTopWidth) > 0 && s.borderTopStyle !== 'none' && parseFloat(s.borderBottomWidth) > 0; };
  const filled = (e) => { const bg = getComputedStyle(e).backgroundColor; const up = e.parentElement && getComputedStyle(e.parentElement).backgroundColor; return bg !== 'rgba(0, 0, 0, 0)' && bg !== 'transparent' && bg !== up; };
  const sig = (e) => { const s = getComputedStyle(e); return [Math.round(e.getBoundingClientRect().height / 2), s.borderTopWidth, s.borderTopLeftRadius, s.backgroundColor].join('|'); };
  const all = Array.from(document.querySelectorAll('input,textarea,select')).filter((e) => TEXTUAL(e) && shown(e) && !e.disabled);
  const sigs = new Set(); const out = [];
  all.forEach((e, i) => {
    const eh = e.getBoundingClientRect().height; let frame = e;
    if (!boxed(e)) for (let k = e.parentElement, d = 0; k && d < 4; k = k.parentElement, d++) {
      if (k.getBoundingClientRect().height > Math.max(110, eh * 1.6) || ['FORM', 'BODY', 'MAIN', 'SECTION'].includes(k.tagName)) break;
      if (Array.from(k.querySelectorAll('input,textarea,select')).filter((x) => TEXTUAL(x) && shown(x)).length > 1) break;
      if (boxed(k) || filled(k)) { frame = k; break; }
    }
    sigs.add(sig(frame));
    if (e.readOnly || e.getAttribute('aria-readonly') === 'true' || e.getAttribute('aria-disabled') === 'true') return;
    e.setAttribute('data-probe-field', i); frame.setAttribute('data-probe-frame', i);
    const fr = frame.getBoundingClientRect();
    const icons = frame === e || e.tagName === 'SELECT' ? 0 :   // the arrow of a select is decoration -- pressing it opens the select
      Array.from(frame.querySelectorAll('img,svg')).filter((g) => { const r = g.getBoundingClientRect(); const own = g.closest(OPER); return shown(g) && r.width <= 40 && r.height <= 40 && r.left > fr.left + fr.width * 0.6 && !(own && frame.contains(own)); }).length;
    out.push({ i, name: label(e), inputH: Math.round(eh), frameH: Math.round(fr.height), icons });
  });
  // Lookalikes: the same frame as a working input field, but no control inside or outside it
  const twins = [];
  if (out.length) for (const e of Array.from(document.querySelectorAll('div,span,li,p'))) {
    if (twins.length >= 10 || !boxed(e) || !shown(e) || !sigs.has(sig(e))) continue;
    if (e.querySelector(OPER) || e.closest(OPER) || e.closest('label,[aria-disabled=true],[aria-readonly=true]') || !e.querySelector('img,svg')) continue;
    const r = e.getBoundingClientRect();
    const beside = Array.from(document.querySelectorAll('[data-probe-frame]')).some((f) => { const q = f.getBoundingClientRect(); return Math.abs(q.top - r.top) <= 3 && (q.left >= r.right - 1 || q.right <= r.left + 1) && Math.min(Math.abs(q.left - r.right), Math.abs(r.left - q.right)) <= 32; });
    const named = Array.from(e.querySelectorAll('img,svg,use,i')).some((g) => /chevron|caret|dropdown|expand|arrow-?down|calendar|picker/i.test([g.getAttribute('src'), g.getAttribute('href'), g.getAttribute('class'), g.getAttribute('data-icon'), g.id].join(' ')));
    e.setAttribute('data-probe-twin', twins.length); twins.push({ i: twins.length, name: label(e), cue: beside ? 'it is on the same row as an input field' : named ? 'it has an expand icon' : getComputedStyle(e).cursor === 'pointer' ? 'it has a hand cursor' : '' });
  }
  return { fields: out.slice(0, 30), twins, total: out.length };
}
async function auditInteraction(page, vpName) {
  const res = { checked: 0, defects: [], warnings: [], stopped: null };
  const covered = [];
  const found = await page.evaluate(`(${inPageFields.toString()})()`);
  const start = page.url();
  const state = () => page.evaluate(() => ({ d: document.querySelectorAll('[role=dialog],[role=listbox],[role=menu],[role=grid],dialog[open],[popover]:popover-open').length }));
  for (const f of found.fields) {
    const frame = page.locator(`[data-probe-frame="${f.i}"]`).first(); const dead = []; let pressed = 0;
    for (const [where, x, y] of [['left', 0.1, 0.5], ['label text spot', 0.3, 0.35], ['center', 0.5, 0.5], ['top', 0.5, 0.2], ['bottom', 0.5, 0.82], ['right', 0.93, 0.5]]) {
      await page.evaluate(() => { if (document.activeElement && document.activeElement !== document.body) document.activeElement.blur(); });
      await frame.scrollIntoViewIfNeeded({ timeout: 1500 }).catch(() => {});
      const b = await frame.boundingBox().catch(() => null); if (!b) break;
      const px = b.x + b.width * x, py = b.y + b.height * y;
      // If another control inside the frame (an eye · a clear button) or something outside it (a fixed bar) is at that point, it is not this input's share
      const mine = await page.evaluate(([X, Y, i]) => { const t = document.elementFromPoint(X, Y); const fr = document.querySelector(`[data-probe-frame="${i}"]`); if (!t || !fr || !(fr === t || fr.contains(t))) return false;
        const o = t.closest('button,a[href],select,textarea,input,[role=button],[role=link],[role=combobox]'); return !o || o.getAttribute('data-probe-field') === String(i) || !fr.contains(o); }, [px, py, f.i]);
      if (!mine) continue;
      pressed++; const before = await state(); await page.mouse.click(px, py); await page.waitForTimeout(60);
      if (page.url() !== start) { res.stopped = `pressing "${f.name}" navigated away -- the remaining inputs were not measured`; return res; }
      const hit = await page.evaluate((i) => { const a = document.activeElement; const fr = document.querySelector(`[data-probe-frame="${i}"]`); return !!a && a !== document.body && (a.getAttribute('data-probe-field') === String(i) || (fr && fr.contains(a) && a !== fr)); }, f.i);
      const after = await state();
      if (after.d > before.d) { await page.keyboard.press('Escape'); await page.waitForTimeout(80); if ((await state()).d > before.d) { res.checked++; res.stopped = `the picker opened by "${f.name}" does not close with Escape -- the remaining inputs were not measured`; return res; } }
      else if (!hit) dead.push(where);
    }
    if (!pressed) { covered.push(f.name); continue; }   // if it could not be pressed even once it is not a pass but unmeasured (covered by a modal or banner)
    res.checked++;
    if (dead.length) res.defects.push({ kind: 'dead-frame', name: f.name, viewport: vpName, why: `the real input inside the ${f.frameH}px frame is ${f.inputH}px -- spots that do nothing when pressed: ${dead.join(' · ')}` });
    if (f.icons) res.warnings.push({ kind: 'icon', name: f.name, viewport: vpName, why: `${f.icons} trailing icon(s) inside the frame are not controls -- an icon that has something to do when pressed (open a picker · show · clear) must be a button` });
  }
  for (const t of found.twins) {
    const el = page.locator(`[data-probe-twin="${t.i}"]`).first(); await el.scrollIntoViewIfNeeded({ timeout: 1500 }).catch(() => {});
    const b = await el.boundingBox().catch(() => null); if (!b) continue;
    // Background changes such as the blur validation of the previous input or a clock do not count as a response -- clear the focus first and compare with the amount of change over the same time before pressing
    await page.evaluate(() => { if (document.activeElement && document.activeElement !== document.body) document.activeElement.blur(); });
    await page.waitForTimeout(350);
    await page.evaluate(() => { window.__probeM = 0; window.__probeO = new MutationObserver((l) => { window.__probeM += l.length; }); window.__probeO.observe(document.body, { subtree: true, childList: true, attributes: true, characterData: true }); });
    await page.waitForTimeout(350);
    const idle = await page.evaluate(() => { const n = window.__probeM; window.__probeM = 0; return n; });
    await page.mouse.click(b.x + b.width / 2, b.y + b.height / 2); await page.waitForTimeout(350);
    if (page.url() !== start) { res.stopped = `pressing "${t.name}" navigated away`; return res; }
    const moved = await page.evaluate((n0) => { const n = window.__probeM; window.__probeO.disconnect(); return n > n0 || (document.activeElement && document.activeElement !== document.body); }, idle);
    res.checked++;
    if (!moved) (t.cue ? res.defects : res.warnings).push({ kind: 'dead-lookalike', name: t.name, viewport: vpName, why: `same frame as a working input field but pressing it does nothing${t.cue ? ` (${t.cue})` : ''} -- if it is a place to choose, open a picker; if there is nothing to choose, make it stop looking like an input field` });
  }
  const left = [];
  if (covered.length) left.push(`${covered.length} input(s) covered by something else and could not be pressed (${covered.slice(0, 4).join(' · ')}) -- measure again with the covering thing closed (--setup)`);
  if (found.total > found.fields.length) left.push(`only the first ${found.fields.length} of ${found.total} inputs were measured`);
  if (left.length) res.stopped = left.join(' · ');
  return res;
}

// -- run -----------------------------------------------------------------
const candidates = await loadCandidates();
let from = candidates[0].from;

let browser;
// Reproducing a secure context — if the verification environment is an http host, secure-context-only APIs such as crypto.subtle and geolocation are absent,
// so code that is fine in production (https) breaks only in verification. The runner reproduces the condition instead of the product code carrying a bypass (--insecure-origin-ok).
const launchArgs = [];
if (CFG.insecureOriginOk) {
  try { const o = new URL(CFG.url); if (o.protocol === 'http:') launchArgs.push(`--unsafely-treat-insecure-origin-as-secure=${o.origin}`); } catch { /* file:// etc. */ }
}
// Fake devices (--devices fake) -- opens a screen that really calls the camera · microphone · location in an environment with no device. "The test environment has no camera" is not a reason to swap the function for a picture or a file picker.
const FAKE_DEVICES = CFG.devices === 'fake';
if (FAKE_DEVICES) launchArgs.push('--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream');
let setup = null;
if (CFG.setup) {
  try { setup = (await import(pathToFileURL(path.resolve(CFG.setup)).href)).default; } catch (e) { bail(`cannot read the setup script: ${String(e.message).split('\n')[0]}`, CFG.setup); }
  if (typeof setup !== 'function') bail('the setup script does not export a function', 'export default async (page, { url }) => { … }');
}
const launchErrs = [];
for (const c of candidates) {
  try { browser = await c.chromium.launch({ headless: true, args: launchArgs }); from = c.from; break; }
  catch (e) { launchErrs.push(`${c.from}: ${e.message.split('\n')[0]}`); }
}
if (!browser) {
  bail(
    'chromium could not be launched',
    `Install the browser binary: npx playwright install chromium\n(${launchErrs.join(' / ')})`
  );
}

const timeout = (CFG.timeout || 15) * 1000;
const ignore = CFG.ignore ? new RegExp(CFG.ignore) : null;
const result = {
  undecidable: null,
  url: CFG.url,
  playwrightFrom: from,
  wait: { strategy: null, warning: null },
  runtime: { consoleErrors: [], pageErrors: [], failedRequests: [] },
  // assets (defect axis): broken images · fonts that failed to load. layout (WARN axis): elements hidden behind a fixed bar.
  assets: { brokenImages: [], failedFonts: [], wrongImages: [], imageWarnings: [], imagesChecked: 0 },
  compare: null,
  layout: { occluded: [] },
  // control (defect axis): input frames that do nothing when pressed · things that look like an input field but are dead. Measured once, on the first viewport
  interaction: null,
  quality: null,
  recon: null,
  screenshots: [],
  reducedMotion: null,
};

// Fold by text so the same defect is not reported once per viewport.
const seen = new Set();
const push = (bucket, key, obj) => {
  if (seen.has(key)) return;
  seen.add(key);
  result.runtime[bucket].push(obj);
};

// -- side by side: implementation screenshot (left) + design preview (right), same width --
// No pixel-diff verdict -- data and font rendering differ, so it is a source of false positives. The composite is evidence the reviewer looks at **with their eyes**.
// The two images are put in the same row at the width of the implementation screenshot, top-aligned (heights follow each image's own ratio).
async function composite(shotPath, vpName) {
  const fs = await import('node:fs');
  if (!fs.existsSync(CFG.compare)) { result.compare = { skipped: `the design preview does not exist: ${CFG.compare}` }; return; }
  const ext = path.extname(CFG.compare).toLowerCase().replace('.', '');
  const mime = ext === 'jpg' ? 'jpeg' : (ext || 'png');
  const b64 = (f) => fs.readFileSync(f).toString('base64');
  const ctx = await browser.newContext({ viewport: { width: 800, height: 600 } });
  try {
    const pg = await ctx.newPage();
    const W = VIEWPORTS[vpName].width;
    await pg.setContent(`<!doctype html><meta charset="utf-8"><style>
      body{margin:0;background:#888;font:12px monospace;color:#fff}
      .row{display:flex;gap:12px;align-items:flex-start;padding:0}
      .col{width:${W}px}.col b{display:block;background:#222;padding:4px 6px}
      img{display:block;width:${W}px;height:auto}</style>
      <div class="row">
        <div class="col"><b>IMPLEMENTATION (${vpName} ${W}px)</b><img src="data:image/png;base64,${b64(shotPath)}"></div>
        <div class="col"><b>DESIGN PREVIEW</b><img src="data:image/${mime};base64,${b64(CFG.compare)}"></div>
      </div>`);
    await pg.waitForFunction(() => Array.from(document.images).every((i) => i.complete && i.naturalWidth > 0), { timeout: 10000 });
    const out = path.join(CFG.out, `compare-${vpName}.png`);
    await pg.screenshot({ path: out, fullPage: true });
    result.compare = { path: out, viewport: vpName, preview: CFG.compare };
  } catch (e) {
    result.compare = { skipped: `composite failed -- ${String(e.message).split('\n')[0]}` };
  } finally { await ctx.close(); }
}

async function visit(vpName, opts = {}) {
  const vp = VIEWPORTS[vpName];
  const ctx = await browser.newContext({
    viewport: { width: vp.width, height: vp.height },
    isMobile: false, // deviceScaleFactor/touch emulation distorts the font measurements
    ...(opts.reducedMotion ? { reducedMotion: 'reduce' } : {}),
    ...(CFG.state ? { storageState: CFG.state } : {}),
    ...(FAKE_DEVICES ? { geolocation: { latitude: 37.5665, longitude: 126.978, accuracy: 10 }, permissions: ['geolocation'] } : {}),
  });
  const page = await ctx.newPage();

  page.on('console', (m) => {
    if (m.type() !== 'error') return;
    const t = m.text();
    if (ignore && ignore.test(t)) return;
    // A failed resource load is also printed to the console by the browser. failedRequests reports the same
    // fact more precisely, with URL and status, so it is not counted twice here.
    if (/^Failed to load resource/.test(t)) return;
    push('consoleErrors', 'c:' + t, { text: t.slice(0, 300), viewport: vpName });
  });
  page.on('pageerror', (e) => {
    const t = e.message || String(e);
    push('pageErrors', 'p:' + t, { text: t.slice(0, 300), viewport: vpName });
  });
  page.on('response', (r) => {
    const s = r.status();
    if (s < 400) return;
    if (ignore && ignore.test(r.url())) return;
    if (/favicon\.ico(\?|$)/.test(r.url())) return;
    push('failedRequests', 'r:' + r.url(), { url: r.url().slice(0, 200), status: s, viewport: vpName });
  });
  page.on('requestfailed', (r) => {
    const u = r.url();
    if (ignore && ignore.test(u)) return;
    if (/favicon\.ico(\?|$)/.test(u)) return;
    push('failedRequests', 'r:' + u, {
      url: u.slice(0, 200),
      status: r.failure()?.errorText || 'failed',
      viewport: vpName,
    });
  });

  try {
    await page.goto(CFG.url, { waitUntil: 'load', timeout });
  } catch (e) {
    await ctx.close();
    throw new Error(`connection failed — ${e.message.split("\n")[0]}`);
  }

  // setup -- go, as a user would, to a state a URL alone cannot reach (after login · a sheet · a modal). If it fails, that screen was not seen (undecidable)
  if (setup) {
    try { await setup(page, { url: CFG.url, viewport: vpName }); }
    catch (e) { await ctx.close(); throw new Error(`setup script failed -- ${String(e.message).split('\n')[0]}`); }
  }

  // -- waiting discipline --
  // Visibility-based waiting comes first. networkidle is an API Playwright discourages, and it
  // never settles in polling, SSE or websocket apps. Fixed waits are not used.
  if (CFG.ready) {
    await page.locator(CFG.ready).first().waitFor({ state: 'visible', timeout });
    result.wait.strategy = `visible: ${CFG.ready}`;
  } else {
    // The stand-in when --ready is absent: wait until the body has content. Gets past an empty #root in an SPA.
    try {
      await page.waitForFunction(
        () => document.body && ((document.body.innerText || '').trim().length > 0 ||
          document.body.querySelector('img, svg, canvas, video')),
        { timeout }
      );
    } catch { /* if content never appears, it is observed as-is below */ }
    result.wait.strategy = 'load + body content appeared';
    result.wait.warning = 'passing --ready <selector> is far more reliable — this is a stand-in wait';
  }

  const collected = await page.evaluate(
    `(${inPageCollect.toString()})(${JSON.stringify({ quality: CFG.quality, recon: CFG.recon, isMobile: vp.isMobile })})`
  );

  if (opts.reducedMotion) {
    result.reducedMotion = await page.evaluate(() =>
      document.getAnimations()
        .filter((a) => a.playState === 'running' && (a.effect?.getTiming?.().duration || 0) > 0).length
    );
  } else {
    if (!result.recon) result.recon = collected.recon;
    if (collected.quality) result.quality = { ...(result.quality || {}), ...collected.quality };
    for (const im of (collected.assets?.brokenImages || [])) { const k = 'img:' + im.src; if (!seen.has(k)) { seen.add(k); result.assets.brokenImages.push({ ...im, viewport: vpName }); } }
    const ia = await page.evaluate(`(${inPageImageAudit.toString()})()`).catch(() => null);
    if (ia) {
      result.assets.imagesChecked = Math.max(result.assets.imagesChecked, ia.checked);
      for (const d of ia.defects) { const k = 'wrong:' + d.kind + d.src + d.hint; if (!seen.has(k)) { seen.add(k); result.assets.wrongImages.push({ ...d, viewport: vpName }); } }
      for (const d of ia.warnings) { const k = 'iw:' + d.kind + d.src + d.hint; if (!seen.has(k)) { seen.add(k); result.assets.imageWarnings.push({ ...d, viewport: vpName }); } }
    }
    for (const f of (collected.assets?.failedFonts || [])) { const k = 'font:' + f.family + f.weight; if (!seen.has(k)) { seen.add(k); result.assets.failedFonts.push({ ...f, viewport: vpName }); } }
    for (const o of (collected.layout?.occluded || [])) { const k = 'occ:' + vpName + o.hint; if (!seen.has(k)) { seen.add(k); result.layout.occluded.push({ ...o, viewport: vpName }); } }

    if (CFG.out) {
      const p = path.join(CFG.out, `${vpName}.png`);
      await page.screenshot({ path: p, fullPage: true });
      result.screenshots.push({ viewport: vpName, path: p });
      if (CFG.compare && !result.compare) await composite(p, vpName);
    }
    if (!result.interaction) {
      try { result.interaction = await auditInteraction(page, vpName); }
      catch (e) { result.interaction = { checked: 0, defects: [], warnings: [], stopped: `could not finish the control measurement -- ${String(e.message).split('\n')[0]}` }; }
    }
  }

  await ctx.close();
}

try {
  for (const v of CFG.viewports) {
    if (!VIEWPORTS[v]) continue;
    await visit(v);
    if (setup) break;   // do not repeat the setup (sign-up · recording) per viewport -- only the first viewport is measured
  }
  // prefers-reduced-motion needs its own context — look at it once, on desktop.
  // Skipped when there is a setup script -- so that a setup such as sign-up or recording is not triggered once more (never measured = null).
  if (CFG.quality && !setup) await visit('desktop', { reducedMotion: true });
} catch (e) {
  await browser.close();
  bail(e.message, null);
}

await browser.close();
process.stdout.write(JSON.stringify(result) + '\n');
