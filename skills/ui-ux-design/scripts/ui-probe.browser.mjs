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
import * as Hands from './usage-test.browser.mjs';   // hands — every action of this runner (press · type · scroll) is done only the way a person can

const CFG = JSON.parse(process.argv[2] || '{}');
// Run engine — chromium by default (same as before). If the target platform is iOS, webkit + the iPhone device description; if Android, chromium + the Android device description (--platform of ui-probe.sh)
const ENGINE = CFG.engine === 'webkit' ? 'webkit' : 'chromium';
const PLATFORM = CFG.platform === 'ios' || CFG.platform === 'android' ? CFG.platform : null;
// Device description (playwright devices) candidates — the first one that exists is used (the names differ between versions)
const DEVICE_NAMES = {
  ios: { mobile: ['iPhone 15', 'iPhone 14', 'iPhone 13'], tablet: ['iPad (gen 11)', 'iPad (gen 7)', 'iPad Pro 11'] },
  android: { mobile: ['Pixel 7', 'Pixel 5'], tablet: ['Galaxy Tab S4', 'Galaxy Tab S9'] },
};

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
        const eng = (mod[ENGINE] || mod.default?.[ENGINE]);
        if (eng) { found.push({ chromium: eng, devices: (mod.devices || mod.default?.devices || {}), from: `${label}:${name}` }); break; }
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
    // document.fonts does not know local fonts, and the check of fonts returns true when there is no @font-face, so both miss this case.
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
  //    With the page scrolled to the end (the caller drags it down like a person before calling — if it cannot, it stays put), count elements that overlap a position: fixed|sticky element and are not descendants of that bar.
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
    const frame = page.locator(`[data-probe-frame="${f.i}"]`).first(); const dead = []; let pressed = 0, unreach = null;
    for (const [where, x, y] of [['left', 0.1, 0.5], ['label text spot', 0.3, 0.35], ['center', 0.5, 0.5], ['top', 0.5, 0.2], ['bottom', 0.5, 0.82], ['right', 0.93, 0.5]]) {
      await page.evaluate(() => { if (document.activeElement && document.activeElement !== document.body) document.activeElement.blur(); });
      const rr = await Hands.reach(page, frame, { timeout: 1500 });
      if (!rr.ok && rr.kind === 'unreachable') { unreach = rr; break; }   // an input a person cannot reach — a defect, not "unmeasured"
      const b = await frame.boundingBox().catch(() => null); if (!b) break;
      const px = b.x + b.width * x, py = b.y + b.height * y;
      // If another control inside the frame (an eye · a clear button) or something outside it (a fixed bar) is at that point, it is not this input's share
      const mine = await page.evaluate(([X, Y, i]) => { const t = document.elementFromPoint(X, Y); const fr = document.querySelector(`[data-probe-frame="${i}"]`); if (!t || !fr || !(fr === t || fr.contains(t))) return false;
        const o = t.closest('button,a[href],select,textarea,input,[role=button],[role=link],[role=combobox]'); return !o || o.getAttribute('data-probe-field') === String(i) || !fr.contains(o); }, [px, py, f.i]);
      if (!mine) continue;
      pressed++; const before = await state(); await Hands.pressAt(page, { x: px, y: py }); await page.waitForTimeout(60);
      if (page.url() !== start) { res.stopped = `pressing "${f.name}" navigated away -- the remaining inputs were not measured`; return res; }
      const hit = await page.evaluate((i) => { const a = document.activeElement; const fr = document.querySelector(`[data-probe-frame="${i}"]`); if (!a || a === document.body) return false; if (a.getAttribute('data-probe-field') === String(i) || (fr && fr.contains(a) && a !== fr)) return true;
        // a code-cell group (PIN · OTP) normally moves focus to the first empty cell when pressed — if it moved to a sibling input inside the same parent, it responded (WebKit always shows this move)
        const me = document.querySelector(`[data-probe-field="${i}"]`); return !!me && a.tagName === 'INPUT' && a !== me && a.parentElement === me.parentElement && a.parentElement.querySelectorAll('input').length >= 4; }, f.i);
      const after = await state();
      if (after.d > before.d) { await page.keyboard.press('Escape'); await page.waitForTimeout(80); if ((await state()).d > before.d) { res.checked++; res.stopped = `the picker opened by "${f.name}" does not close with Escape -- the remaining inputs were not measured`; return res; } }
      else if (!hit) dead.push(where);
    }
    if (unreach) { res.checked++; res.defects.push({ kind: 'unreachable', name: f.name, viewport: vpName, why: unreach.why }); continue; }
    if (!pressed) { covered.push(f.name); continue; }   // if it could not be pressed even once it is not a pass but unmeasured (covered by a modal or banner)
    res.checked++;
    if (dead.length) res.defects.push({ kind: 'dead-frame', name: f.name, viewport: vpName, why: `the real input inside the ${f.frameH}px frame is ${f.inputH}px -- spots that do nothing when pressed: ${dead.join(' · ')}` });
    if (f.icons) res.warnings.push({ kind: 'icon', name: f.name, viewport: vpName, why: `${f.icons} trailing icon(s) inside the frame are not controls -- an icon that has something to do when pressed (open a picker · show · clear) must be a button` });
  }
  for (const t of found.twins) {
    const el = page.locator(`[data-probe-twin="${t.i}"]`).first(); const rr = await Hands.reach(page, el, { timeout: 1500 });
    if (!rr.ok && rr.kind === 'unreachable') { res.checked++; res.defects.push({ kind: 'unreachable', name: t.name, viewport: vpName, why: rr.why }); continue; }
    const b = await el.boundingBox().catch(() => null); if (!b) continue;
    // Background changes such as the blur validation of the previous input or a clock do not count as a response -- clear the focus first and compare with the amount of change over the same time before pressing
    await page.evaluate(() => { if (document.activeElement && document.activeElement !== document.body) document.activeElement.blur(); });
    await page.waitForTimeout(350);
    await page.evaluate(() => { window.__probeM = 0; window.__probeO = new MutationObserver((l) => { window.__probeM += l.length; }); window.__probeO.observe(document.body, { subtree: true, childList: true, attributes: true, characterData: true }); });
    await page.waitForTimeout(350);
    const idle = await page.evaluate(() => { const n = window.__probeM; window.__probeM = 0; return n; });
    await Hands.pressAt(page, { x: b.x + b.width / 2, y: b.y + b.height / 2 }); await page.waitForTimeout(350);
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

// ── Interaction sweep (on by default · off with --interaction off) ──────────────────────────────────
// Checks by value whether a screen drawn the same as the design **works**. It causes no submit or navigation (Enter is not pressed).
//   I1 (defect)  a limited-type input (tel·number·email · numeric/tel/decimal inputmode · one-time-code/tel* autocomplete) accepts 300 characters as is, and
//              within 500ms of blur there is none of aria-invalid · a linked error message · a nearby role=alert — no length limit and no immediate alert. The value is restored.
//   I2 (WARN)  a visible disabled primary button (submit) has no reason — neither an aria-describedby text nor a visible error · hint text inside the same form.
//   I3 (WARN)  after a code group (4~8 sibling maxlength=1 inputs · or a maxlength 4~8 numeric input split into cells) is filled to the end, pressing it must clear it.
//              A single input being selected as a whole also counts as re-enterable (typing overwrites it). If the screen moves while filling, it is left undecidable and I3 for that screen stops.
function inPageSweepFind() {
  const shown = (e) => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width >= 4 && r.height >= 4 && s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0'; };
  const label = (e) => (e.getAttribute('aria-label') || (e.labels && e.labels[0] && e.labels[0].innerText) || e.placeholder || e.name || e.id || (e.innerText || '').trim() || e.tagName.toLowerCase()).replace(/\s+/g, ' ').slice(0, 50);
  const txt = (e) => (e && shown(e) ? (e.innerText || e.textContent || '').trim() : '');
  const ids = (e, attr) => (e.getAttribute(attr) || '').split(/\s+/).filter(Boolean).map((id) => document.getElementById(id)).filter(Boolean);
  const out = { i1: [], i2: [], i3: [] };
  const inputs = Array.from(document.querySelectorAll('input')).filter((e) => !['hidden', 'radio', 'checkbox', 'file', 'range', 'submit', 'button', 'reset', 'image', 'color', 'password'].includes(e.type) && shown(e) && !e.disabled && !e.readOnly);
  inputs.forEach((e, k) => {   // I1
    const im = (e.getAttribute('inputmode') || '').toLowerCase(); const ac = (e.getAttribute('autocomplete') || '').toLowerCase();
    const constrained = ['tel', 'number', 'email'].includes(e.type) || ['numeric', 'tel', 'decimal'].includes(im) || ac === 'one-time-code' || /(^|\s)tel/.test(ac);
    if (!constrained || (e.maxLength >= 0 && e.maxLength < 300) || out.i1.length >= 6) return;
    e.setAttribute('data-probe-sweep', 'i1-' + k);
    out.i1.push({ k, name: label(e), email: e.type === 'email', before: ids(e, 'aria-describedby').map(txt).filter(Boolean).join('|') });
  });
  Array.from(document.querySelectorAll('button,input[type=submit],[role=button]')).forEach((b, k) => {   // I2
    if (out.i2.length >= 6 || !shown(b)) return;
    if (!(b.disabled || b.getAttribute('aria-disabled') === 'true')) return;
    const inForm = !!b.closest('form'); const t = (b.getAttribute('type') || '').toLowerCase();
    const primary = t === 'submit' || (inForm && b.tagName === 'BUTTON' && !['button', 'reset'].includes(t)) || /primary|submit|cta|confirm/i.test(b.className + ' ' + b.id);
    if (!primary) return;
    if (ids(b, 'aria-describedby').some((x) => txt(x)) || (b.getAttribute('title') || '').trim()) return;
    const scope = b.closest('form') || (b.parentElement && b.parentElement.parentElement) || document.body;
    const hint = Array.from(scope.querySelectorAll('[role=alert],[role=status],[aria-live],[class*=error i],[class*=hint i],[class*=help i],[class*=message i],[class*=invalid i],[id*=error i],[id*=hint i],[id*=help i],small')).some((x) => x !== b && !b.contains(x) && txt(x).length > 0);
    if (hint) return;
    out.i2.push({ k, name: label(b) });
  });
  const seen = new Set();   // I3
  inputs.forEach((e) => {
    const p = e.parentElement; if (!p || seen.has(p)) return;
    const sib = Array.from(p.querySelectorAll('input')).filter((x) => x.maxLength === 1 && shown(x) && !x.disabled && !x.readOnly && !['hidden', 'password', 'checkbox', 'radio'].includes(x.type));
    if (sib.length >= 4 && sib.length <= 8 && e.maxLength === 1) {
      seen.add(p); p.setAttribute('data-probe-sweep', 'i3-' + out.i3.length);
      out.i3.push({ k: out.i3.length, kind: 'cells', n: sib.length, name: label(sib[0]) });
    }
  });
  inputs.forEach((e) => {
    const ml = e.maxLength; if (!(ml >= 4 && ml <= 8)) return;
    const im = (e.getAttribute('inputmode') || '').toLowerCase(); const ac = (e.getAttribute('autocomplete') || '').toLowerCase();
    if (!(['numeric', 'tel', 'decimal'].includes(im) || ac === 'one-time-code')) return;
    for (let c = e.parentElement, d = 0; c && d < 3; c = c.parentElement, d++) {   // it looks split into cells: the nearest ancestor holds at least maxlength cells of the same width
      const boxes = Array.from(c.querySelectorAll('div,span,li,p')).filter((x) => !x.contains(e) && !x.querySelector('input') && shown(x));
      const byW = {}; boxes.forEach((x) => { const w = Math.round(x.getBoundingClientRect().width / 2); byW[w] = (byW[w] || 0) + 1; });
      if (Object.values(byW).some((n) => n >= ml && n <= ml * 2)) {
        e.setAttribute('data-probe-sweep', 'i3-' + out.i3.length);
        out.i3.push({ k: out.i3.length, kind: 'single', n: ml, name: label(e) }); break;
      }
    }
  });
  return out;
}
async function auditSweep(page, vpName) {
  const res = [];
  const start = page.url();
  const found = await page.evaluate(`(${inPageSweepFind.toString()})()`);
  const feedback = (key, before) => page.evaluate(([sel, before0]) => {
    const e = document.querySelector(`[data-probe-sweep="${sel}"]`); if (!e) return true;
    const shown = (x) => { const r = x.getBoundingClientRect(); const s = getComputedStyle(x); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; };
    const txt = (x) => (x && shown(x) ? (x.innerText || x.textContent || '').trim() : '');
    if (e.getAttribute('aria-invalid') === 'true') return true;
    const linked = (a) => (e.getAttribute(a) || '').split(/\s+/).filter(Boolean).map((id) => txt(document.getElementById(id))).filter(Boolean);
    if (linked('aria-errormessage').length) return true;
    const d = linked('aria-describedby').join('|'); if (d && d !== before0) return true;
    for (let c = e.parentElement, n = 0; c && n < 3 && c !== document.body; c = c.parentElement, n++) {
      if (Array.from(c.querySelectorAll('[role=alert]')).some((a) => txt(a))) return true;
    }
    return false;
  }, [key, before]);
  for (const f of found.i1) {   // I1
    const loc = page.locator(`[data-probe-sweep="i1-${f.k}"]`).first();
    try {
      const orig = await loc.inputValue({ timeout: 1000 });
      await Hands.paste(page, loc, f.email ? 'a'.repeat(288) + '@example.com' : '1'.repeat(300), { timeout: 2000 });   // a person pastes 300 characters too
      const kept = (await loc.inputValue({ timeout: 1000 })).length;
      await loc.blur({ timeout: 1000 }).catch(() => {});
      await page.waitForTimeout(500);
      const fb = kept >= 300 ? await feedback(`i1-${f.k}`, f.before) : true;
      await Hands.type(page, loc, orig, { timeout: 2000 }).catch(() => {});
      await loc.blur({ timeout: 1000 }).catch(() => {});
      if (page.url() !== start) { res.push({ id: 'I1', level: 'undecidable', viewport: vpName, name: f.name, why: 'the screen moved while typing — the rest of the sweep stopped' }); return res; }
      if (kept >= 300 && !fb) res.push({ id: 'I1', level: 'defect', viewport: vpName, name: f.name, why: 'no length limit and no immediate alert — it accepts 300 characters as is and within 500ms of blur there is no aria-invalid · linked error message · role=alert' });
    } catch (e) { res.push({ id: 'I1', level: 'undecidable', viewport: vpName, name: f.name, why: String(e.message).split('\n')[0] }); }
  }
  for (const b of found.i2) res.push({ id: 'I2', level: 'warn', viewport: vpName, name: b.name, why: 'disabled with no visible reason — the disabled submit button has neither an aria-describedby text nor a visible error · hint text inside the same form' });   // I2
  for (const g of found.i3) {   // I3
    try {
      const root = page.locator(`[data-probe-sweep="i3-${g.k}"]`).first();
      const cells = g.kind === 'cells' ? root.locator('input[maxlength="1"]') : root;
      const n = g.kind === 'cells' ? await cells.count() : 1;
      await Hands.press(page, cells.first(), { timeout: 2000 });
      await page.keyboard.type('12345678'.slice(0, g.n), { delay: 30 });
      await page.waitForTimeout(150);
      const vals = async () => { const o = []; for (let i = 0; i < n; i++) o.push(await cells.nth(i).inputValue({ timeout: 1000 })); return o.join(''); };
      if (page.url() !== start) { res.push({ id: 'I3', level: 'undecidable', viewport: vpName, name: g.name, why: 'the screen moved when the code was filled (auto submit) — I3 for this screen stopped' }); await page.goBack().catch(() => {}); return res; }
      const filled = await vals();
      if (filled.length < g.n) { res.push({ id: 'I3', level: 'undecidable', viewport: vpName, name: g.name, why: `not filled to the end (${filled.length}/${g.n}) — no verdict` }); continue; }
      await Hands.press(page, cells.first(), { timeout: 2000 }); await page.waitForTimeout(150);
      if (page.url() !== start) { res.push({ id: 'I3', level: 'undecidable', viewport: vpName, name: g.name, why: 'the screen moved when the group was pressed — I3 for this screen stopped' }); await page.goBack().catch(() => {}); return res; }
      const after = await vals();
      const sel = g.kind === 'single' ? await cells.first().evaluate((el) => !!el.value && el.selectionStart === 0 && el.selectionEnd === el.value.length).catch(() => false) : false;
      if (after.length > 0 && !sel) res.push({ id: 'I3', level: 'warn', viewport: vpName, name: g.name, why: 'a filled code cell cannot be entered again after pressing it — after it is completely filled, pressing it must clear it or let you overwrite from the start' });
      for (let i = 0; i < n; i++) await Hands.type(page, cells.nth(i), '', { timeout: 1000 }).catch(() => {});
    } catch (e) { res.push({ id: 'I3', level: 'undecidable', viewport: vpName, name: g.name, why: String(e.message).split('\n')[0] }); }
  }
  return res;
}

// I4 (defect) on mobile (width < 600), if input text is under 16px, iOS zooms the screen in on focus and does not zoom back out.
// any input that can receive focus is counted, including transparent · off-screen · 1px-hidden ones (the hidden input of a code group is an example) — read-only · disabled · display:none · visibility:hidden cannot receive focus and are left out.
async function auditFontSize(page, vpName) {
  const hits = await page.evaluate(() => {
    const out = [];
    for (const e of document.querySelectorAll('input,textarea,select')) {
      if (e.tagName === 'INPUT' && ['hidden', 'checkbox', 'radio', 'range', 'file', 'submit', 'button', 'reset', 'image', 'color'].includes(e.type)) continue;
      if (e.disabled || e.readOnly) continue;
      const s = getComputedStyle(e); if (s.display === 'none' || s.visibility === 'hidden') continue;
      if (e.closest('[hidden],[inert]')) continue;
      const px = parseFloat(s.fontSize); if (!(px < 16)) continue;
      out.push({ name: (e.getAttribute('aria-label') || (e.labels && e.labels[0] && e.labels[0].innerText) || e.placeholder || e.name || e.id || e.tagName.toLowerCase()).replace(/\s+/g, ' ').slice(0, 50), px });
    }
    return out.slice(0, 10);
  });
  return hits.map((h) => ({ id: 'I4', level: 'defect', viewport: vpName, name: h.name, why: `input text under 16px (${h.px}px) — iOS zooms the screen in when typing and does not zoom back out` }));
}

// I5 (WARN) a visible modal · sheet (role=dialog · aria-modal · <dialog open>) has no way to close — no accessible close element, and it does not close on Escape either.
// Escape is pressed only when there is no close element, and if it closed, that passes (it is not reopened) — so this runs at the very end of the sweep.
async function auditModal(page, vpName) {
  const res = [];
  const sel = '[role=dialog],[aria-modal=true],dialog[open]';
  const found = await page.evaluate((q) => {
    const shown = (e) => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width > 20 && r.height > 20 && s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0'; };
    const CLOSE = /close|닫기|닫음|✕|✖|×|^\s*x\s*$|cancel|취소|dismiss/i;
    const out = [];
    Array.from(document.querySelectorAll(q)).filter(shown).slice(0, 3).forEach((m, i) => {
      const hasClose = Array.from(m.querySelectorAll('button,[role=button],a[href],input[type=button]')).some((b) => CLOSE.test([b.getAttribute('aria-label'), b.getAttribute('title'), b.innerText, b.value].filter(Boolean).join(' ')));
      m.setAttribute('data-probe-modal', String(i));
      out.push({ i, hasClose, name: (m.getAttribute('aria-label') || (m.querySelector('h1,h2,h3,[role=heading]') || {}).innerText || m.id || 'dialog').replace(/\s+/g, ' ').slice(0, 50) });
    });
    return out;
  }, sel);
  const open = found.filter((m) => !m.hasClose);
  if (!open.length) return res;
  await page.keyboard.press('Escape'); await page.waitForTimeout(250);
  for (const m of open) {
    const still = await page.evaluate((i) => { const e = document.querySelector(`[data-probe-modal="${i}"]`); if (!e || !e.isConnected) return false; const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width > 20 && r.height > 20 && s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0' && (e.tagName !== 'DIALOG' || e.open); }, m.i);
    if (still) res.push({ id: 'I5', level: 'warn', viewport: vpName, name: m.name, why: 'modal with no way to close — no close · cancel button (with an accessible name) and it does not close on Escape either' });
  }
  return res;
}

// I7 (WARN) the sub-screen has no visible way back — a tab root (a visible tab · navigation link points at the current path) and the first screen (path /) are left out. file:// only when there is a header.
//   a way back = among the visible buttons · links in the top 30% of the screen, one whose name (aria-label · title · text · class · data-testid) is of the back · previous · close · ← family.
//   A web app (added to the home screen · a webview) has no browser back button, so if the app gives no back button the user is trapped.
async function auditBack(page, vpName) {
  const r = await page.evaluate(() => {
    const shown = (e) => { const b = e.getBoundingClientRect(); const s = getComputedStyle(e); return b.width > 4 && b.height > 4 && s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0'; };
    const here = location.pathname.replace(/\/+$/, '') || '/';
    if (here === '/' || /\/index\.html?$/.test(here)) return { skip: 'root' };
    // file:// is a standalone document with no app navigation — judged only when it looks like an app screen with a header (header · banner)
    if (location.protocol === 'file:' && !Array.from(document.querySelectorAll('header,[role=banner]')).some(shown)) return { skip: 'document' };
    if (Array.from(document.querySelectorAll('[role=dialog],[aria-modal=true],dialog[open]')).some(shown)) return { skip: 'modal' };
    const navLinks = Array.from(document.querySelectorAll('nav a[href],[role=tablist] a[href],[role=tablist] [role=tab],footer nav a[href]')).filter(shown);
    if (navLinks.some((a) => { try { return (new URL(a.getAttribute('href') || '', location.href).pathname.replace(/\/+$/, '') || '/') === here; } catch { return false; } } )) return { skip: 'tab-root' };
    const BACK = /(^|[^a-z])(back|go[- ]?back|previous|prev)([^a-z]|$)|뒤로|이전|kembali|닫기|close|chevron[-_]?left|arrow[-_]?left|←|‹|〈|＜/i;
    const top = innerHeight * 0.3;
    const has = Array.from(document.querySelectorAll('button,a[href],[role=button],[role=link]')).filter(shown).some((e) => {
      if (e.getBoundingClientRect().top > top) return false;
      const svgName = Array.from(e.querySelectorAll('svg [aria-label],svg title,img[alt]')).map((x) => x.getAttribute('aria-label') || x.getAttribute('alt') || x.textContent).join(' ');
      const nm = [e.getAttribute('aria-label'), e.getAttribute('title'), e.innerText, String(e.className || ''), e.getAttribute('data-testid'), svgName].filter(Boolean).join(' ');
      return BACK.test(nm);
    });
    return { has, here };
  });
  if (r.skip || r.has) return [];
  return [{ id: 'I7', level: 'warn', viewport: vpName, name: r.here, why: 'the sub-screen has no visible way back — a screen that is not a tab root needs a back button in the header (a web app · webview has no browser back)' }];
}

// I6 (defect) proof of a real device function — the page called getUserMedia (addInitScript counts the calls) but there is no real stream in the camera slot.
//   Pass: among the visible <video>, one has a MediaStream as srcObject and a live video track. Defect "a recording or picture used where the device function belongs": there are visible videos but none is a stream (a src file), or,
//   (when opened with --devices fake) there is only a visible <img> and no video. No verdict if there was no call. The evidence is result.device — the track label tells the test pattern the environment put in (fake_device) from a stream the app made.
async function auditDevice(page, vpName) {
  await page.waitForTimeout(400);
  const d = await page.evaluate(() => {
    const shown = (e) => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width >= 40 && r.height >= 40 && s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0'; };
    const vids = Array.from(document.querySelectorAll('video')).filter(shown);
    const info = vids.map((v) => { const so = v.srcObject; const st = typeof MediaStream !== 'undefined' && so instanceof MediaStream; const tr = st ? so.getVideoTracks() : []; return { stream: st, live: tr.some((t) => t.readyState === 'live'), labels: tr.map((t) => t.label).slice(0, 2), src: st ? '' : String(v.currentSrc || v.getAttribute('src') || '').slice(0, 80) }; });
    return { getUserMediaCalls: window.__probeGUM || 0, videos: info.length, liveVideo: info.filter((x) => x.live).length, nonStream: info.filter((x) => !x.stream).length, labels: info.flatMap((x) => x.labels), sources: info.filter((x) => !x.stream).map((x) => x.src), images: Array.from(document.querySelectorAll('img')).filter(shown).length };
  });
  result.device = { ...d, devicesFake: FAKE_DEVICES };
  if (!d.getUserMediaCalls || d.liveVideo > 0) return [];
  if (d.nonStream > 0 || (FAKE_DEVICES && d.videos === 0 && d.images > 0)) {
    return [{ id: 'I6', level: 'defect', viewport: vpName, name: d.nonStream ? `video ${d.sources[0] || '(no src)'}` : 'camera slot image', why: `a recording or picture used where the device function belongs — getUserMedia was called ${d.getUserMediaCalls} times but no video has a live MediaStream attached (${d.nonStream ? d.nonStream + ' non-stream video(s)' : d.images + ' img(s) with no video'})` }];
  }
  return [];
}

// I8 (WARN) mixed display languages — the visible label · button · heading phrases of one screen are mixed across two or more languages (Indonesian and English labels in one form).
//   Baseline language: --display-lang (the PRD's "Display language:" line) → <html lang> → the majority language of the screen. If the scripts differ (Hangul · kana · Han · Cyrillic · Arabic · Thai · Devanagari) they are told apart by character,
//   and Latin-script languages among themselves by per-language function words · lists of common UI vocabulary (LANG_WORDS below) — a word that spans several languages drops out of the list (automatically).
//   Not counted: a one-word Latin label · proper nouns · brands · numbers · units (if not in the lists, the language is unknown = left out of the verdict). With fewer than 2 distinct phrases in other languages there is no verdict.
const LANG_WORDS = {
  en: 'the and or of to for with your you please enter name full phone number password confirm sign log save next back cancel continue submit address date birth gender select choose forgot create account already have verify code resend send upload photo my new edit delete search welcome not this are'.split(' '),
  id: 'yang dan atau untuk dengan dari pada ini itu tidak akan anda saya nama lengkap nomor telepon kata sandi masuk daftar simpan lanjut lanjutkan kembali batal alamat tanggal lahir jenis kelamin pilih silakan masukkan kirim ulang kode verifikasi belum sudah punya akun lupa buat baru ubah hapus cari selamat datang'.split(' '),
  es: 'el los las para con tu su por favor ingresa ingrese nombre completo teléfono número contraseña confirmar iniciar sesión cerrar guardar siguiente atrás cancelar continuar enviar dirección fecha nacimiento género seleccionar olvidaste crear cuenta ya tienes verificar código reenviar nuevo editar eliminar buscar bienvenido'.split(' '),
  fr: 'le les et pour avec votre vos veuillez saisir entrer nom prénom complet téléphone numéro mot passe confirmer connexion connecter déconnexion enregistrer suivant retour annuler continuer envoyer adresse naissance sélectionner oublié créer compte déjà avez vérifier renvoyer nouveau modifier supprimer rechercher bienvenue'.split(' '),
  de: 'der die das und oder für mit ihr ihre bitte eingeben vollständiger telefon nummer passwort bestätigen anmelden abmelden speichern weiter zurück abbrechen fortfahren senden geburtsdatum datum geschlecht auswählen vergessen erstellen konto bereits haben überprüfen neu bearbeiten löschen suchen willkommen registrieren'.split(' '),
  pt: 'os as seu sua digite nome completo telefone senha entrar sair salvar próximo voltar endereço data nascimento gênero selecionar esqueceu criar conta já tem reenviar novo editar excluir pesquisar cadastrar'.split(' '),
};
const WORD_LANG = (() => {
  const m = new Map();
  for (const [l, ws] of Object.entries(LANG_WORDS)) for (const w of ws) m.set(w, m.has(w) ? null : l);   // a word that spans two languages is null — not counted
  return m;
})();
const LANG_ALIASES = {
  id: ['id', 'indonesian', 'indonesia', 'bahasa', 'bahasa indonesia', '인도네시아어', '인도네시아'], en: ['en', 'english', '영어'], ko: ['ko', 'kr', 'korean', 'korea', '한국어', '한글'],
  ja: ['ja', 'jp', 'japanese', '일본어', '日本語'], zh: ['zh', 'cn', 'chinese', '중국어', '中文'], es: ['es', 'spanish', 'español', '스페인어'], fr: ['fr', 'french', 'français', '프랑스어'],
  de: ['de', 'german', 'deutsch', '독일어'], pt: ['pt', 'portuguese', 'português', '포르투갈어'], ru: ['ru', 'russian', '러시아어'], ar: ['ar', 'arabic', '아랍어'], th: ['th', 'thai', '태국어'], hi: ['hi', 'hindi', '힌디어'], vi: ['vi', 'vietnamese', '베트남어'],
};
function normLang(s) {
  const t = String(s || '').trim().toLowerCase().replace(/^["'`]|["'`]$/g, '');
  if (!t) return null;
  for (const [c, names] of Object.entries(LANG_ALIASES)) if (names.includes(t)) return c;
  const m = t.match(/^([a-z]{2})([-_]|$)/);
  if (m) { for (const c of Object.keys(LANG_ALIASES)) if (c === m[1]) return c; }
  for (const [c, names] of Object.entries(LANG_ALIASES)) if (names.some((n) => n.length > 3 && t.includes(n))) return c;   // a description such as "Indonesian (Bahasa Indonesia)"
  return null;
}
function phraseLang(text) {   // phrase → language code (ko · ja · han · ru · ar · th · hi · en · id …) or null (left out of the verdict)
  const cnt = { ko: 0, ja: 0, han: 0, ru: 0, ar: 0, th: 0, hi: 0, latin: 0 };
  for (const ch of text) {
    if (/\p{Script=Hangul}/u.test(ch)) cnt.ko++; else if (/[\p{Script=Hiragana}\p{Script=Katakana}]/u.test(ch)) cnt.ja++; else if (/\p{Script=Han}/u.test(ch)) cnt.han++;
    else if (/\p{Script=Cyrillic}/u.test(ch)) cnt.ru++; else if (/\p{Script=Arabic}/u.test(ch)) cnt.ar++; else if (/\p{Script=Thai}/u.test(ch)) cnt.th++; else if (/\p{Script=Devanagari}/u.test(ch)) cnt.hi++; else if (/\p{Script=Latin}/u.test(ch)) cnt.latin++;
  }
  const top = Object.entries(cnt).sort((a, b) => b[1] - a[1])[0];
  if (!top || top[1] === 0) return null;
  if (top[0] !== 'latin') return top[0];
  const toks = text.toLowerCase().match(/\p{L}+/gu) || [];
  if (toks.length < 2) return null;   // a one-word label is not counted
  const sc = {}; for (const t of toks) { const l = WORD_LANG.get(t); if (l) sc[l] = (sc[l] || 0) + 1; }
  const r = Object.entries(sc).sort((a, b) => b[1] - a[1]);
  if (!r.length || (r[1] && r[1][1] === r[0][1])) return null;
  return r[0][0];
}
const sameLang = (exp, l) => l === exp || (l === 'han' && ['ja', 'zh', 'ko'].includes(exp));
async function auditLang(page, vpName) {
  const d = await page.evaluate(() => {
    const shown = (e) => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width > 4 && r.height > 4 && s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0'; };
    const seen = new Set(); const texts = [];
    for (const e of document.querySelectorAll('label,legend,h1,h2,h3,h4,button,[role=button],[role=tab],th,input[type=submit],input[type=button]')) {
      if (texts.length >= 300 || !shown(e) || e.closest('[translate=no],.notranslate')) continue;
      const t = ((e.tagName === 'INPUT' ? e.value : e.innerText) || '').replace(/\s+/g, ' ').trim();
      if (!t || t.length > 80 || seen.has(t.toLowerCase())) continue;
      seen.add(t.toLowerCase()); texts.push(t);
    }
    return { texts, htmlLang: document.documentElement.getAttribute('lang') || '' };
  });
  const cls = d.texts.map((t) => ({ t, l: phraseLang(t) })).filter((x) => x.l);
  let exp = normLang(CFG.displayLang), src = exp ? `--display-lang ${CFG.displayLang}` : '';
  if (!exp) { exp = normLang(d.htmlLang); if (exp) src = `<html lang="${d.htmlLang}">`; }
  if (!exp) {   // majority language of the screen — Han is merged toward the kana · Hangul of the same screen. A verdict only when the majority is clear (majority > minority ≥ 2)
    const c = {}; const hasKana = cls.some((x) => x.l === 'ja'); const hasHan = cls.some((x) => x.l === 'ko');
    for (const x of cls) { const l = x.l === 'han' ? (hasKana ? 'ja' : hasHan ? 'ko' : 'han') : x.l; c[l] = (c[l] || 0) + 1; x.l = l; }
    const r = Object.entries(c).sort((a, b) => b[1] - a[1]);
    if (r.length < 2 || r[1][1] < 2 || r[0][1] <= r[1][1]) return [];
    exp = r[0][0]; src = `majority language of the screen (${r[0][1]})`;
  }
  const foreign = cls.filter((x) => !sameLang(exp, x.l));
  if (foreign.length < 2) return [];
  const by = {}; for (const x of foreign) (by[x.l] ||= []).push(x.t);
  const names = Object.entries(by).map(([l, a]) => `${l} (${a.length})`).join(' · ');
  const sample = foreign.slice(0, 4).map((x) => `「${x.t.slice(0, 30)}」`).join('');
  return [{ id: 'I8', level: 'warn', viewport: vpName, name: names, why: `mixed display languages — baseline ${exp}(${src}) but ${foreign.length} phrases in other languages: ${sample}` }];
}

// I10 (WARN) structure differences of same-name inputs between screens — across several screens (more can be opened with --also-url), inputs with the same label (normalized) · the same autocomplete/type have a different structure per screen.
//   Structure = prefix composition (none · country select+input · fixed prefix+input) · maxlength · inputmode. With only one screen there is no verdict.
function inPageInputSig() {
  const shown = (e) => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width > 4 && r.height > 4 && s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0'; };
  const norm = (s) => String(s || '').toLowerCase().replace(/[*:：]/g, ' ').replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
  const SKIP = ['hidden', 'checkbox', 'radio', 'file', 'range', 'submit', 'button', 'reset', 'image', 'color'];
  const out = []; const keys = new Set();
  for (const e of document.querySelectorAll('input')) {
    if (SKIP.includes(e.type) || e.disabled || !shown(e)) continue;
    const lab = norm(e.getAttribute('aria-label') || (e.labels && e.labels[0] ? e.labels[0].innerText : '') || e.getAttribute('placeholder'));
    if (lab.length < 2) continue;
    const ac = (e.getAttribute('autocomplete') || '').toLowerCase().split(/\s+/).filter((x) => x && !['on', 'off'].includes(x)).pop() || '';
    const key = lab + '|' + (ac || e.type);
    if (keys.has(key)) continue; keys.add(key);
    let prefix = 'none';
    for (let p = e.parentElement, d = 0; p && d < 3 && prefix === 'none' && p !== document.body; p = p.parentElement, d++) {
      if (Array.from(p.querySelectorAll('input,textarea')).filter((x) => x !== e && !SKIP.includes(x.type) && shown(x)).length > 0) break;
      for (const x of p.querySelectorAll('select,button,[role=combobox],[role=button],[aria-haspopup],span,div,p,b,strong')) {
        if (x === e || x.contains(e) || !shown(x)) continue;
        const t = (x.innerText || x.textContent || '').replace(/\s+/g, ' ').trim();
        if (x.tagName === 'SELECT') { if (Array.from(x.options).some((o) => /\+\s?\d{1,4}/.test(o.text))) { prefix = 'country-select'; break; } continue; }
        const interactive = x.matches('button,[role=combobox],[role=button],[aria-haspopup]');
        if (interactive ? /\+\s?\d{1,4}/.test(t) : (x.children.length === 0 && /^[^\p{L}\p{N}+]*\+\s?\d{1,4}\s*$/u.test(t))) { prefix = interactive ? 'country-select' : 'fixed-prefix'; break; }
      }
    }
    out.push({ key, label: lab, prefix, maxlength: e.maxLength >= 0 && e.maxLength < 524288 ? e.maxLength : -1, inputmode: (e.getAttribute('inputmode') || '').toLowerCase() });
  }
  return out;
}
const PFX_NAME = { none: 'no prefix', 'country-select': 'country select+input', 'fixed-prefix': 'fixed prefix+input' };
function auditSigs(screens) {   // [{screen, sigs}] → I10 items
  if (screens.length < 2) return [];
  const by = new Map();
  for (const s of screens) for (const g of s.sigs) { if (!by.has(g.key)) by.set(g.key, []); by.get(g.key).push({ screen: s.screen, ...g }); }
  const res = [];
  for (const [, arr] of by) {
    if (arr.length < 2) continue;
    const desc = (g) => `${PFX_NAME[g.prefix]} · maxlength ${g.maxlength < 0 ? 'none' : g.maxlength} · inputmode ${g.inputmode || 'none'}`;
    if (new Set(arr.map((g) => `${g.prefix}|${g.maxlength}|${g.inputmode}`)).size === 1) continue;
    res.push({ id: 'I10', level: 'warn', viewport: 'first', name: arr[0].label, why: `the structure of same-name inputs differs between screens — ${arr.map((g) => `${g.screen}: ${desc(g)}`).join(' / ')}` });
  }
  return res.slice(0, 8);
}
const screenName = (u) => { try { const x = new URL(u); return (x.pathname.split('/').filter(Boolean).pop() || '/') + x.hash; } catch { return String(u).slice(0, 40); } };

// I9 (defect) duplicate submit — pressing an active submit button (type=submit · a primary button in a form) twice quickly sends the same change request (POST/PUT/PATCH/DELETE · same URL) 2 or more times.
//   Safety: while this sweep runs, every change request is intercepted and only the response is imitated (nothing goes to a real server · a document navigation is blocked with a 204). Disabled buttons · forms that cannot pass validation are skipped (required fields are filled with a value per type).
//   The screen changes, so this runs at the very end of the sweep.
async function auditDupSubmit(page, vpName) {
  const cands = await page.evaluate(() => {
    const shown = (e) => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width > 4 && r.height > 4 && s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0'; };
    const out = [];
    for (const f of Array.from(document.forms).slice(0, 4)) {
      const bs = Array.from(f.querySelectorAll('button,input[type=submit]')).filter((b) => !['button', 'reset'].includes((b.getAttribute('type') || '').toLowerCase()) && shown(b));
      const b = bs.find((x) => (x.getAttribute('type') || '').toLowerCase() === 'submit') || bs[bs.length - 1];
      if (!b) continue;
      if (b.disabled || b.getAttribute('aria-disabled') === 'true') continue;   // skipped when it cannot be pressed
      b.setAttribute('data-probe-sweep', 'i9-' + out.length); f.setAttribute('data-probe-form', String(out.length));
      out.push({ k: out.length, name: (b.getAttribute('aria-label') || b.value || b.innerText || b.id || 'submit').replace(/\s+/g, ' ').trim().slice(0, 50) });
    }
    return out;
  });
  if (!cands.length) return [];
  const start = page.url(); const hits = new Map(); let armed = false;
  await page.route('**/*', (route) => {
    const rq = route.request(); const m = rq.method();
    if (armed && rq.resourceType() === 'document' && rq.isNavigationRequest()) return route.fulfill({ status: 204 });   // form navigation · address navigation is blocked (the screen is not left)
    if (m === 'GET' || m === 'HEAD' || m === 'OPTIONS') return route.continue().catch(() => {});
    if (armed) { const k = `${m} ${rq.url().split('#')[0]}`; hits.set(k, (hits.get(k) || 0) + 1); }
    return route.fulfill({ status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: '{}' });
  });
  const res = [];
  try {
    for (const c of cands.slice(0, 2)) {
      if (page.url() !== start) break;
      try {
        // a field that cannot pass validation is filled by a person with a value per type (generic · not forced) — if it still cannot pass, it is skipped
        const need = await page.evaluate((k) => {
          const f = document.querySelector(`[data-probe-form="${k}"]`); const b = document.querySelector(`[data-probe-sweep="i9-${k}"]`);
          if (!f || !b || b.disabled) return null;
          return Array.from(f.elements).filter((e) => e.willValidate && !e.validity.valid).slice(0, 12).map((e, j) => { e.setAttribute('data-probe-i9f', `${k}-${j}`); return { j, tag: e.tagName, type: e.type, min: e.min, opt: e.tagName === 'SELECT' ? ((Array.from(e.options).find((x) => x.value) || {}).value ?? null) : null }; });
        }, c.k);
        const VAL = { email: 'test@example.com', tel: '08123456789', number: '1', url: 'https://example.com', date: '2000-01-01', password: 'Passw0rd!a1' };
        for (const n of need || []) {
          const fl = page.locator(`[data-probe-i9f="${c.k}-${n.j}"]`).first();
          try {
            if (n.type === 'checkbox' || n.type === 'radio') await Hands.tick(page, fl, true, { timeout: 1500 });
            else if (n.tag === 'SELECT') { if (n.opt !== null) await Hands.pick(page, fl, n.opt, { timeout: 1500 }); }
            else await Hands.type(page, fl, n.type === 'number' && n.min ? n.min : VAL[n.type] || 'test', { timeout: 1500 });
          } catch { /* a field a person cannot fill — the check below decides */ }
        }
        const ok = need && await page.evaluate((k) => { const f = document.querySelector(`[data-probe-form="${k}"]`); const b = document.querySelector(`[data-probe-sweep="i9-${k}"]`); return f && b && f.checkValidity() && !b.disabled ? 'go' : 'skip'; }, c.k);
        if (ok !== 'go') continue;
        hits.clear(); armed = true;
        const sb = page.locator(`[data-probe-sweep="i9-${c.k}"]`).first(); const pt = await Hands.press(page, sb, { timeout: 2000 }); await Hands.pressAt(page, pt);   // the same point twice, quickly
        await page.waitForTimeout(700); armed = false;
        const dup = Array.from(hits.entries()).filter(([, n]) => n >= 2).sort((a, b) => b[1] - a[1])[0];
        if (dup) res.push({ id: 'I9', level: 'defect', viewport: vpName, name: c.name, why: `duplicate submit — pressing an active submit button twice quickly sent the same change request ${dup[1]} times (${dup[0].slice(0, 100)}) — lock the button at once or prevent duplicate requests (nothing was sent to a real server · the response was only imitated)` });
      } catch (e) { armed = false; res.push({ id: 'I9', level: 'undecidable', viewport: vpName, name: c.name, why: String(e.message).split('\n')[0] }); }
    }
  } finally { armed = false; await page.unroute('**/*').catch(() => {}); }
  return res;
}

// I11 (WARN) bottom fixed element · safe area — on mobile (width < 600) there is an interactive element (button · link · input · tab) stuck to the very bottom of the viewport (within 16px) by position fixed/sticky, but
//   no declaration of that element · an ancestor · a descendant has env(safe-area-inset-bottom) (or constant()) → the iOS home indicator · Safari's floating bottom toolbar cover it, so pressing looks unresponsive (fine in emulation).
//   Whether env() is used cannot be known from the computed style, so a declaration matching the element is searched for in inline style and readable stylesheet rules (including inside @media · @supports). If there is an unreadable stylesheet (cross-origin), it is written in the reason. Always a WARN.
async function auditSafeArea(page, vpName) {
  const hits = await page.evaluate(() => {
    const shown = (e) => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width > 4 && r.height > 4 && s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0'; };
    const ENV = /safe-area-inset-bottom/i; const CONST = /constant\(/i;
    let unreadable = 0; const rules = [];
    const walk = (list) => { for (const r of Array.from(list || [])) { if (r.cssRules && !r.selectorText) walk(r.cssRules); else if (r.selectorText && r.cssText && (ENV.test(r.cssText) || CONST.test(r.cssText))) rules.push(r.selectorText); } };
    for (const sh of Array.from(document.styleSheets)) { try { walk(sh.cssRules); } catch { unreadable++; } }
    const uses = (e) => ((e.getAttribute('style') || '') && (ENV.test(e.getAttribute('style')) || CONST.test(e.getAttribute('style')))) || rules.some((sel) => { try { return e.matches(sel); } catch { return false; } });
    const OPER = 'button,a[href],input:not([type=hidden]),select,textarea,[role=button],[role=tab],[role=link]';
    const cover = /viewport-fit\s*=\s*cover/i.test((document.querySelector('meta[name=viewport]') || {}).content || '');
    const out = [];
    for (const e of document.querySelectorAll('body *')) {
      if (out.length >= 5) break;
      const s = getComputedStyle(e); if (s.position !== 'fixed' && s.position !== 'sticky') continue;
      if (!shown(e)) continue;
      const r = e.getBoundingClientRect(); const gap = innerHeight - r.bottom;
      if (gap > 16 || r.bottom < innerHeight * 0.5 || r.top > innerHeight) continue;   // only those in the lower half · stuck to the very bottom (sticky only if stuck right now)
      if (!(e.matches(OPER) || e.querySelector(OPER))) continue;
      let safe = false; for (let a = e; a && a !== document.documentElement; a = a.parentElement) if (uses(a)) { safe = true; break; }
      if (!safe) safe = Array.from(e.querySelectorAll('*')).some(uses);
      if (safe) continue;
      out.push({ name: (e.getAttribute('aria-label') || e.id || (e.innerText || '').replace(/\s+/g, ' ').trim() || e.tagName.toLowerCase()).slice(0, 40), gap: Math.round(gap), cover, unreadable });
    }
    return out;
  });
  return hits.map((h) => ({ id: 'I11', level: 'warn', viewport: vpName, name: h.name, why: `no safe-area padding on the bottom fixed element — a control stuck ${h.gap}px from the bottom has no env(safe-area-inset-bottom) (the home indicator · Safari's bottom toolbar cover it, so pressing looks unresponsive${h.cover ? ' · viewport-fit=cover, so the inset really exists' : ''}${h.unreadable ? ` · ${h.unreadable} unreadable stylesheet(s)` : ''})` }));
}

// I12 (a defect if clear-cut · otherwise WARN) unreachable controls — can a person reach a control beyond the fold (below · above)? At the current height (mobile 844) and a lower one (mobile 667 · otherwise 600) it is **actually dragged with the wheel · a finger drag** (hands).
//   Defect = it is confirmed that the screen does not move at all when dragged, because there is no scroll area or it is locked (body overflow hidden · a clipped root · fixed height) (fixed elements are left out). Moving but never getting in is a WARN.
//   If it is unreachable only at the lower height, "the height is fixed to the design dimensions" — a design frame's dimensions are the size of the picture, not the size of the device.
async function auditReach(page, vpName) {
  return (await Hands.reachSweep(page)).map((x) => ({ id: 'I12', level: x.evident ? 'defect' : 'warn', viewport: vpName, name: x.name, why: x.why }));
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
// the fake-stream flags are Chromium-only — in webkit they are not switched on and that fact is left in the evidence (pretending they are on would make I6 fire falsely)
const FAKE_DEVICES = CFG.devices === 'fake' && ENGINE === 'chromium';
const FAKE_SKIPPED = CFG.devices === 'fake' && ENGINE !== 'chromium';
if (FAKE_DEVICES) launchArgs.push('--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream');
let setup = null;
if (CFG.setup) {
  try { setup = (await import(pathToFileURL(path.resolve(CFG.setup)).href)).default; } catch (e) { bail(`cannot read the setup script: ${String(e.message).split('\n')[0]}`, CFG.setup); }
  if (typeof setup !== 'function') bail('the setup script does not export a function', 'export default async (page, { url }) => { … }');
}
const launchErrs = [];
let deviceCatalog = {};
for (const c of candidates) {
  try { browser = await c.chromium.launch(ENGINE === 'webkit' ? { headless: true } : { headless: true, args: launchArgs }); from = c.from; deviceCatalog = c.devices || {}; break; }
  catch (e) { launchErrs.push(`${c.from}: ${e.message.split('\n')[0]}`); }
}
if (!browser) {
  if (ENGINE === 'webkit') bail(
    'webkit could not be launched',
    `Install the browser binary: npx playwright install webkit  (on Linux: npx playwright install --with-deps webkit)\n(${launchErrs.join(' / ')})`
  );
  bail(
    'chromium could not be launched',
    `Install the browser binary: npx playwright install chromium\n(${launchErrs.join(' / ')})`
  );
}
// Device description — used on the mobile viewport. The viewport size keeps this runner's 390x844 (the width verdict of I4 · I11 and the side-by-side view use the same width)
function deviceFor(vpName) {
  if (!PLATFORM) return null;
  const kind = vpName === 'tablet' ? 'tablet' : vpName === 'mobile' ? 'mobile' : null;
  if (!kind) return null;
  for (const n of DEVICE_NAMES[PLATFORM][kind]) {
    const d = deviceCatalog[n];
    if (d) { const { defaultBrowserType, viewport, screen, ...rest } = d; return { name: n, opts: { ...rest, deviceScaleFactor: Math.min(rest.deviceScaleFactor || 1, 2) } }; }
  }
  return null;
}

const timeout = (CFG.timeout || 15) * 1000;
// --allow-status: rule {code, prefix}. With a path prefix (`404:/api/`) it applies only to responses under that path, without one only to responses other than image · font · script · style · media requests
// (a 404 for a missing asset is not hidden by one declaration). The old format with only a number is accepted too
const ALLOW_RULES = (CFG.allowStatus || []).map((a) => (typeof a === 'number' ? { code: a, prefix: null } : { code: Number(a.code), prefix: a.prefix || null }));
const ASSET_TYPES = new Set(['image', 'font', 'script', 'stylesheet', 'media']);
const statusAllowed = (r, s) => ALLOW_RULES.some((a) => {
  if (a.code !== s) return false;
  if (a.prefix) { let p = ''; try { p = new URL(r.url()).pathname; } catch { return false; } return p.startsWith(a.prefix.startsWith('/') ? a.prefix : '/' + a.prefix); }
  return !ASSET_TYPES.has(r.request().resourceType());
});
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
  platform: { requested: PLATFORM, engine: ENGINE, devices: {}, userAgent: null, notes: [] },   // H3: which runtime it was measured in (device description · engine · what could not be done)
  device: null,   // I6 evidence: { getUserMediaCalls, liveVideo, videos, nonStream, labels, sources, images, devicesFake }
  screenshots: [],
  reducedMotion: null,
};

// Fold by text so the same defect is not reported once per viewport.
const screenSigs = [];   // I10: input structure per screen
const seen = new Set();
const push = (bucket, key, obj) => {
  if (seen.has(key)) return;
  seen.add(key);
  result.runtime[bucket].push(obj);
};


// ── side by side: the implementation screenshot (left) + the design preview (right), at the same width ──
// No pixel-diff verdict is made — differences in data · font rendering are a source of false positives. The composite is evidence the reviewer looks at **with their eyes**.
// Both images are fitted to the width of the implementation screenshot, placed on the same row and aligned at the top (heights follow each one's ratio).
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
  let sweepHere = false;
  const vp = VIEWPORTS[vpName];
  const dev = deviceFor(vpName);
  if (dev) result.platform.devices[vpName] = dev.name;
  else if (PLATFORM && vp.isMobile) (result.platform.notes ||= []).push(`${vpName}: the device description was not found, so only the size was matched`);
  const ctx = await browser.newContext({
    ...(dev ? dev.opts : {}),
    viewport: { width: vp.width, height: vp.height },
    isMobile: dev ? !!dev.opts.isMobile : false, // without a device description, deviceScaleFactor/touch emulation is off — it distorts font measurement
    ...(opts.reducedMotion ? { reducedMotion: 'reduce' } : {}),
    ...(CFG.state ? { storageState: CFG.state } : {}),
    ...(FAKE_DEVICES ? { geolocation: { latitude: 37.5665, longitude: 126.978, accuracy: 10 }, permissions: ['geolocation'] } : {}),
  });
  if (CFG.sweep !== false) await ctx.addInitScript(() => {   // I6: counts calls to the device API (does not change behaviour)
    try { const md = navigator.mediaDevices; if (md && md.getUserMedia) { const g = md.getUserMedia.bind(md); window.__probeGUM = 0; md.getUserMedia = (...a) => { window.__probeGUM++; return g(...a); }; } } catch { /* without a secure context there is no mediaDevices */ }
  });
  const page = await ctx.newPage();
  if (!result.platform.userAgent) result.platform.userAgent = await page.evaluate(() => navigator.userAgent).catch(() => null);
  if (FAKE_SKIPPED && !result.platform.notes.some((n) => n.startsWith('fake devices'))) result.platform.notes.push('fake devices (--devices fake) are Chromium-only, so they were not switched on in this run (webkit) — measure I6 for screens that call the camera · location separately with --platform android or --engine chromium');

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
    if (statusAllowed(r, s)) return;   // --allow-status: an intended response declared by the contract (without a prefix it does not apply to asset requests)
    if (ignore && ignore.test(r.url())) return;
    if (/favicon\.ico(\?|$)/.test(r.url())) return;
    push('failedRequests', 'r:' + r.url(), { url: r.url().slice(0, 200), status: s, viewport: vpName });
  });
  // ERR_ABORTED is exempted only when a main-frame navigation (a document navigation request or a path change inside the same document) came **after** that request — a request cancelled without a navigation counts as a defect.
  // A navigation request happens before the cancellation, so the verdict is made when this viewport's measurement ends (abortedPending). The navigation of the first visit (goto) is not counted
  const reqStart = new Map(); const navTs = []; const abortedPending = []; let armed = false;
  page.on('request', (r) => {
    const t = Date.now(); reqStart.set(r, t);
    if (armed && r.isNavigationRequest() && r.frame() === page.mainFrame()) navTs.push(t);
  });
  page.on('framenavigated', (f) => { if (armed && f === page.mainFrame()) navTs.push(Date.now()); });
  page.on('requestfailed', (r) => {
    const u = r.url();
    if (ignore && ignore.test(u)) return;
    if (/favicon\.ico(\?|$)/.test(u)) return;
    if (/ERR_ABORTED/.test(r.failure()?.errorText || '')) { abortedPending.push({ url: u, start: reqStart.get(r) ?? 0, text: r.failure()?.errorText }); return; }
    push('failedRequests', 'r:' + u, {
      url: u.slice(0, 200),
      status: r.failure()?.errorText || 'failed',
      viewport: vpName,
    });
  });

  try {
    await page.goto(CFG.url, { waitUntil: 'load', timeout });
    armed = true;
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

  // drag to the end to measure what a fixed bar covers — if a person cannot drag down (scroll locked), measure in place
  const scrolled = opts.reducedMotion ? 0 : await Hands.scrollEnd(page).catch(() => 0);
  const collected = await page.evaluate(
    `(${inPageCollect.toString()})(${JSON.stringify({ quality: CFG.quality, recon: CFG.recon, isMobile: vp.isMobile })})`
  );
  if (scrolled) await Hands.scrollEnd(page, { dir: -1 }).catch(() => 0);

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
      if (CFG.compare && !result.compare) {
        await composite(p, vpName);
        // the address the picture was taken at (after redirects · --setup) — conformance checks it against the row's route
        (await import('node:fs')).writeFileSync(path.join(CFG.out, 'landed-url.txt'), page.url());
      }
    }
    if (!result.interaction) {
      const urlBefore = page.url();
      try { result.interaction = await auditInteraction(page, vpName); }
      catch (e) { result.interaction = { checked: 0, defects: [], warnings: [], stopped: `could not finish the control measurement -- ${String(e.message).split('\n')[0]}` }; }
      // interaction sweep — not done on this page if the control measurement moved the screen. The result is interaction.sweep (with --interaction off the key itself is absent)
      if (CFG.sweep !== false && page.url() === urlBefore) {
        sweepHere = true;
        try { result.interaction.sweep = await auditSweep(page, vpName); }
        catch (e) { result.interaction.sweep = [{ id: 'sweep', level: 'undecidable', viewport: vpName, name: '', why: String(e.message).split('\n')[0] }]; }
      }
    }
  }

  if (!opts.reducedMotion && CFG.sweep !== false && vp.width < 600 && result.interaction) {
    try { (result.interaction.sweep ||= []).push(...await auditFontSize(page, vpName)); }
    catch (e) { (result.interaction.sweep ||= []).push({ id: 'I4', level: 'undecidable', viewport: vpName, name: '', why: String(e.message).split('\n')[0] }); }
  }
  if (sweepHere) {
    try { result.interaction.sweep.push(...await auditDevice(page, vpName)); }
    catch (e) { result.interaction.sweep.push({ id: 'I6', level: 'undecidable', viewport: vpName, name: '', why: String(e.message).split('\n')[0] }); }
  }
  if (sweepHere) {
    try { result.interaction.sweep.push(...await auditBack(page, vpName)); }
    catch (e) { result.interaction.sweep.push({ id: 'I7', level: 'undecidable', viewport: vpName, name: '', why: String(e.message).split('\n')[0] }); }
  }
  if (sweepHere) {
    try { result.interaction.sweep.push(...await auditLang(page, vpName)); }
    catch (e) { result.interaction.sweep.push({ id: 'I8', level: 'undecidable', viewport: vpName, name: '', why: String(e.message).split('\n')[0] }); }
    try { screenSigs.push({ screen: screenName(page.url()), sigs: await page.evaluate(`(${inPageInputSig.toString()})()`) }); }   // I10 material — the verdict is made after all screens have been seen
    catch { /* if the material cannot be collected, I10 skips that screen */ }
  }
  if (sweepHere) {   // I5 is last — Escape can change the screen state
    try { result.interaction.sweep.push(...await auditModal(page, vpName)); }
    catch (e) { result.interaction.sweep.push({ id: 'I5', level: 'undecidable', viewport: vpName, name: '', why: String(e.message).split('\n')[0] }); }
  }
  if (sweepHere && vp.width < 600) {
    try { result.interaction.sweep.push(...await auditSafeArea(page, vpName)); }
    catch (e) { result.interaction.sweep.push({ id: 'I11', level: 'undecidable', viewport: vpName, name: '', why: String(e.message).split('\n')[0] }); }
  }
  if (sweepHere) {   // I12 — drag at two heights (the height is restored afterwards)
    try { result.interaction.sweep.push(...await auditReach(page, vpName)); }
    catch (e) { result.interaction.sweep.push({ id: 'I12', level: 'undecidable', viewport: vpName, name: '', why: String(e.message).split('\n')[0] }); }
  }
  if (sweepHere) {   // I9 comes after that — a submit changes the screen state (change requests are intercepted and only the response is imitated)
    try { result.interaction.sweep.push(...await auditDupSubmit(page, vpName)); }
    catch (e) { result.interaction.sweep.push({ id: 'I9', level: 'undecidable', viewport: vpName, name: '', why: String(e.message).split('\n')[0] }); }
  }

  for (const a of abortedPending) {   // a cancelled request — if a page navigation came after it, the navigation cancelled it
    if (navTs.some((t) => t >= a.start)) continue;
    push('failedRequests', 'r:' + a.url, { url: a.url.slice(0, 200), status: a.text || 'net::ERR_ABORTED', viewport: vpName });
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
  // I10 — collect the input structure of the extra screens to open (--also-url), and after seeing all screens compare same-name inputs with each other. With only one screen there is no verdict
  if (CFG.sweep !== false && result.interaction?.sweep) {
    for (const u of (CFG.alsoUrls || []).slice(0, 8)) {
      const vp = VIEWPORTS[CFG.viewports.find((v) => VIEWPORTS[v])] || VIEWPORTS.mobile;
      const ctx = await browser.newContext({ viewport: { width: vp.width, height: vp.height }, ...(CFG.state ? { storageState: CFG.state } : {}) });
      try {
        const pg = await ctx.newPage();
        await pg.goto(u, { waitUntil: 'load', timeout });
        await pg.waitForFunction(() => document.body && (document.body.innerText || '').trim().length > 0, { timeout }).catch(() => {});
        screenSigs.push({ screen: screenName(pg.url()), sigs: await pg.evaluate(`(${inPageInputSig.toString()})()`) });
      } catch (e) { result.interaction.sweep.push({ id: 'I10', level: 'undecidable', viewport: 'first', name: screenName(u), why: `could not open the extra screen — ${String(e.message).split('\n')[0]}` }); }
      finally { await ctx.close(); }
    }
    result.interaction.sweep.push(...auditSigs(screenSigs));
  }
} catch (e) {
  await browser.close();
  bail(e.message, null);
}

await browser.close();
process.stdout.write(JSON.stringify(result) + '\n');
