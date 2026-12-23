#!/usr/bin/env python3
"""figma_bundle.py — turns a Figma file into a design bundle an AI can use directly for implementation.

  figma_bundle.py probe  --url <figma URL>                 check token/access + list pages (screen counts)
  figma_bundle.py fetch  --url <figma URL> --out <bundle> [--pages 8:880,13:5459] [--resume]
                                                           download raw JSON, images, renders, icon SVGs and individual image crops to disk via REST
  figma_bundle.py fetch-urls --list <urls.json> --out <bundle>  (MCP fallback) download and save a list of temporary URLs
  figma_bundle.py build  --out <bundle>                      raw/ → tokens·components·screens·conflicts (input conflicts table)·manifest·README
  figma_bundle.py check  --out <bundle>                      completeness check (0 pass · 1 defects · 2 cannot decide)
  figma_bundle.py looks  --out <bundle>                      only the number of library part looks without a picture (0 none · 1 some · 2 cannot decide) — for the update check
  figma_bundle.py --self-test                              self-verify build and check against a fixture

The token is read only from the FIGMA_TOKEN environment variable or ~/.config/figma/token (a read-only personal access token). It is never written to output or logs.
Uses only the python3 standard library — consumer projects are not asked to pip install anything.

Exit codes: 0 success · 1 defect (check) or request failure · 2 cannot decide (no token · no input · offline)
"""
import argparse, colorsys, hashlib, json, os, re, shutil, sys, tempfile, time, urllib.error, urllib.parse, urllib.request
from collections import Counter, defaultdict

API = "https://api.figma.com/v1"
RENDER_BATCH = 10      # requesting 40 images at once for a large screen (393×852 @2x, many images) made Figma drop the connection with no response (measured) — on failure, split in half
TOKEN_COVERAGE = 0.95  # tokens are the values up to 95% cumulative usage. The remaining tail is one-off values — flagged to be snapped to the nearest token
# A file drawn without a token system ends up with 133 colors and 178 fonts at 95% cumulative coverage (a measured case) — that is drift, not tokens.
# So each kind gets a cap. The values come from the usual scale of real design systems (a palette of about 20 colors, a type scale of about 10 steps).
TOKEN_CAP = {"color": 24, "text-color": 12, "stroke": 8, "font": 16, "radius": 8, "spacing": 12, "shadow": 6, "gradient": 6}
COLOR_MERGE = 10       # an RGB distance of 10 or less merges into the same color — hand drift the eye cannot tell apart, like #F27321/#F26C1D
CANDIDATE_MIN = 3      # the same non-component structure appearing 3 or more times is a candidate (2 is often a coincidence)
ICON_MAX = 48          # only icon-like instances at or below this size (px) are extracted as SVG — anything larger is treated as an illustration
GENERIC = re.compile(r"^(Component|Frame|Group|Rectangle|Instance|Property \d)\b|^\d+$", re.I)
AUTO_NAME = re.compile(r"^(Group|Rectangle|Frame|Ellipse|Vector|Line|Union|Subtract|Intersect|Polygon|Star|image|ChatGPT Image|Screenshot)\b", re.I)


def die(msg, code=1):
    print(f"✗ {msg}", file=sys.stderr)
    sys.exit(code)


# ── input ─────────────────────────────────────────────────────────────
def parse_url(url):
    m = re.search(r"figma\.com/(design|file|board|slides|make)/([0-9A-Za-z]{22,128})(?:/branch/([0-9A-Za-z]+))?", url or "")
    if not m:
        die("Not a Figma URL — it must look like https://www.figma.com/design/<fileKey>/...", 2)
    if m.group(1) != "design" and m.group(1) != "file":
        die(f"{m.group(1)} files are not supported — only Design files have screens and components", 2)
    q = urllib.parse.parse_qs(urllib.parse.urlparse(url).query)
    node = (q.get("node-id") or [None])[0]
    return (m.group(3) or m.group(2)), (node.replace("-", ":") if node else None)


TOKEN_FILE = os.path.expanduser("~/.config/figma/token")   # outside the project — a place that cannot be committed


def token():
    """~/.config/figma/token → FIGMA_TOKEN env var, in that order. Only this script reads the file, but every later command
    inherits an environment variable, so one command that prints the environment leaks it into the transcript (observed) —
    hence the file first and a warning for the env var."""
    t = open(TOKEN_FILE).read().strip() if os.path.exists(TOKEN_FILE) else ""
    if not t:
        t = os.environ.get("FIGMA_TOKEN", "").strip()
        if t:
            print(f"warn — read the token from the FIGMA_TOKEN env var. Every later command inherits it: move it to {TOKEN_FILE} (600) and unset the variable", file=sys.stderr)
    if not t:
        print("no-token — no Figma token. Take the fallback (MCP) path, or have the user place a token themselves:\n"
              "  Figma → Settings → Security → Personal access tokens → File content: Read-only\n"
              f"  In a terminal: mkdir -p ~/.config/figma && (read -rs T && printf %s \"$T\" > {TOKEN_FILE}) && chmod 600 {TOKEN_FILE}\n"
              "  (never write the token in chat, project files, or command-line arguments)", file=sys.stderr)
        sys.exit(2)
    return t


def api(path, tok, params=None, tries=4, soft=False):
    url = f"{API}{path}" + ("?" + urllib.parse.urlencode(params) if params else "")
    for i in range(tries):
        req = urllib.request.Request(url, headers={"X-Figma-Token": tok})
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            if e.code == 429 and i < tries - 1:
                wait = int(e.headers.get("Retry-After", "0") or 0) or 2 ** (i + 2)
                print(f"  … rate limit (429) — retrying in {wait}s", file=sys.stderr)
                time.sleep(min(wait, 120))
                continue
            if soft and e.code >= 500:
                return None
            body = e.read().decode("utf-8", "replace")[:300]
            hint = {403: "check the token permission (File content: Read) or the file sharing permission",
                    404: "the file key is wrong or this token's account cannot see the file"}.get(e.code, "")
            die(f"Figma API {e.code} {path} — {hint} {body}")
        except (urllib.error.URLError, ConnectionError, TimeoutError, OSError) as e:
            # when a render is heavy the server drops the connection with no response (RemoteDisconnected) — treat it as a transient error and retry
            if i < tries - 1:
                print(f"  … connection error ({type(e).__name__}) — retrying in {2 ** (i + 2)}s", file=sys.stderr)
                time.sleep(2 ** (i + 2)); continue
            if soft:
                return None
            die(f"network error — if offline, cannot decide: {getattr(e, 'reason', e)}", 2)


def download(url, dest):
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    for i in range(3):
        try:
            with urllib.request.urlopen(url, timeout=120) as r, open(dest, "wb") as f:
                shutil.copyfileobj(r, f)
            return True
        except Exception as e:  # temporary URL expired or transient error — retry, then report the failure as a list
            if i == 2:
                print(f"  ! download failed {os.path.basename(dest)}: {e}", file=sys.stderr)
    return False


def sniff_ext(path):
    with open(path, "rb") as f:
        h = f.read(12)
    if h.startswith(b"\x89PNG"): return "png"
    if h[:3] == b"\xff\xd8\xff": return "jpg"
    if h[:4] == b"GIF8": return "gif"
    if h[:4] == b"RIFF" and h[8:12] == b"WEBP": return "webp"
    if h.lstrip().startswith(b"<"): return "svg"
    return "bin"


# ── tree utilities ──────────────────────────────────────────────────
def walk(n, fn, depth=0, parent=None):
    if n.get("visible") is False:
        return
    fn(n, depth, parent)
    for c in n.get("children", []) or []:
        walk(c, fn, depth + 1, n)


def screens_of(canvas):
    """A FRAME directly under a page (or SECTION) is a screen — any other top-level node is a note or reference material on the board."""
    out = []
    for n in canvas.get("children", []):
        if n.get("visible") is False:
            continue
        if n["type"] == "SECTION":
            out += [(c, n.get("name")) for c in n.get("children", []) if c["type"] == "FRAME" and c.get("visible") is not False]
        elif n["type"] == "FRAME":
            out.append((n, None))
    return out


def hexc(c, opacity=1.0):
    a = c.get("a", 1) * (opacity if opacity is not None else 1)
    h = "#" + "".join(f"{round(c[k] * 255):02X}" for k in "rgb")
    return h if a >= 0.995 else f"{h}/{round(a * 100)}"


def slug(s, fallback="x"):
    s = re.sub(r"[^0-9A-Za-z가-힣]+", "-", (s or "").strip()).strip("-").lower()
    return s[:60] or fallback


def font_key(st):
    """A type token's identity is font family, weight, and size. Adding line height and letter spacing splits a hand-drawn file into hundreds of combinations (measured: 360)."""
    return f"{st.get('fontFamily')}|{st.get('fontWeight')}|{round(st.get('fontSize', 0), 1)}"


def font_detail(st):
    lh = st.get("lineHeightPx")
    lh = "auto" if st.get("lineHeightUnit") == "INTRINSIC_%" or lh is None else round(lh, 1)
    return f"lh {lh} ls {round(st.get('letterSpacing', 0), 2)}"


def sig(n, d=0):
    """Structural signature — only type, auto-layout direction, and child structure. Text and color are left out (to group the same button that differs only in its label)."""
    kids = [c for c in n.get("children", []) or [] if c.get("visible") is not False]
    if d > 3 or not kids or n["type"] == "INSTANCE":
        return n["type"][0] + (":" + n.get("componentId", "") if n["type"] == "INSTANCE" else "")
    lm = n.get("layoutMode")
    return n["type"][0] + (lm[0] if lm and lm != "NONE" else "") + "(" + ",".join(sig(c, d + 1) for c in kids) + ")"


VECTORS = ("VECTOR", "BOOLEAN_OPERATION", "STAR", "POLYGON", "LINE", "ELLIPSE", "REGULAR_POLYGON")


def vector_only(n):
    kids = [c for c in n.get("children", []) or [] if c.get("visible") is not False]
    return bool(kids) and all(c["type"] in VECTORS or (c["type"] in ("FRAME", "GROUP") and vector_only(c)) for c in kids)


def paint_sig(n):
    """The solid colors a node actually paints on screen — fills · strokes (visible ones only, children included). An overridden color is in here."""
    out = set()
    def go(x):
        if x.get("visible") is False: return
        for p in (x.get("fills") or []) + (x.get("strokes") or []):
            if p.get("visible") is not False and p.get("type") == "SOLID" and p.get("color"):
                c = p["color"]; out.add("".join("%02x" % round(255 * v) for v in (c.get("r", 0), c.get("g", 0), c.get("b", 0), p.get("opacity", 1) * c.get("a", 1))))
        for ch in x.get("children") or []: go(ch)
    go(n)
    return h8(",".join(sorted(out))) if out else "-"


def icon_key(n):
    """The same name · size · **color actually painted** is one icon. Without the color, places that use the same shape in a different color get merged into the first color,
    and the screen document points at a picture different from what the screen shows (2026-12: a green dot on the screen, an orange dot in the document)."""
    bb = n.get("absoluteBoundingBox") or {}
    return f"vec:{n.get('name')}:{round(bb.get('width', 0))}x{round(bb.get('height', 0))}:{paint_sig(n)}"


def h8(s):
    return hashlib.sha1(s.encode()).hexdigest()[:8]


# ── the drawn look of library parts ─────────────────────────────────────────
# A part taken from another file (a shared library) has no original (COMPONENT) in this file, so it is not among the component renders. It shows
# in the screen preview, but the bundle holds no single picture the builder can use — run11: the sitting Hani (HaniAvatar `Sit hani`, 91 places) was
# not in the bundle and 7 room screens stayed "original asset needed" (the build stage has no Figma access). Each place larger than an icon gets
# one picture **as drawn there** (overridden clothes · pictures included) — once per distinct look. A library part inside a library part is already
# in the outer picture and is not fetched separately.
def look_key(n):
    """The key of the look a place actually drew — part id + type · size · pictures · solid colors · text · nested parts of its visible descendants."""
    parts = []
    def go(x):
        if x.get("visible") is False: return
        bb = x.get("absoluteBoundingBox") or {}
        paints = [p.get("imageRef") or ("".join("%02x" % round(255 * v) for v in (p["color"].get("r", 0), p["color"].get("g", 0), p["color"].get("b", 0))) if p.get("color") else p.get("type"))
                  for p in (x.get("fills") or []) + (x.get("strokes") or []) if p.get("visible") is not False]
        parts.append([x["type"][0], round(bb.get("width", 0)), round(bb.get("height", 0)), paints, x.get("characters") or "", x.get("componentId") or ""])
        for c in x.get("children") or []: go(c)
    go(n)
    return f"inst:{n.get('componentId')}:{h8(json.dumps(parts))}"


def library_looks(doc, comp_meta):
    """{look key: representative place id} — places where a library (remote) part is larger than an icon. fetch downloads them and build finds them by the same key."""
    looks = {}
    def go(n, inside):
        if n.get("visible") is False: return
        if n["type"] == "INSTANCE" and not inside and (comp_meta.get(n.get("componentId")) or {}).get("remote"):
            bb = n.get("absoluteBoundingBox") or {}
            if bb.get("width", 0) > ICON_MAX or bb.get("height", 0) > ICON_MAX:
                looks.setdefault(look_key(n), n["id"]); inside = True
        for c in n.get("children") or []: go(c, inside)
    go(doc, False)
    return looks

def is_picture(n):
    """Is it a part used as a picture — no text and an image inside (a character, an illustration). Parts made of text and shapes (status bar, menu, input) are built in code."""
    def has(x, pred):
        if x.get("visible") is False: return False
        return pred(x) or any(has(c, pred) for c in x.get("children") or [])
    return not has(n, lambda x: x["type"] == "TEXT") and has(n, lambda x: any(p.get("type") == "IMAGE" and p.get("visible") is not False for p in x.get("fills") or []))

def missing_looks(out, doc):
    """[(look key, example place id, part name)] — placed library parts whose picture is not in the bundle. A bundle an older extractor fetched has all of them here."""
    rp = os.path.join(out, "raw", "fetch-report.json")
    have = (json.load(open(rp)) if os.path.exists(rp) else {}).get("libraryLooks") or {}
    cm = doc.get("components", {})
    return [(k, nid, (cm.get(k[5:k.rindex(":")]) or {}).get("name", "")) for k, nid in library_looks(doc["document"], cm).items()
            if not (have.get(k) and os.path.exists(os.path.join(out, "assets", "instances", have[k].replace(":", "-") + ".png")))]


# ── image crops (individual pieces) ─────────────────────────────────────
# Some nodes show only a part of a large image the design uploaded (a sprite sheet). If you export the whole sheet and the line only says
# `image <sheet> (stretch)`, whoever builds the screen squeezes the entire sheet into a small box (measured: 2,185 of 9,418 image fills · 148 sheets).
# Basis: REST Paint — imageTransform comes only when scaleMode is STRETCH ("Affine transform applied to the image, only present if
#   scaleMode is STRETCH"): https://developers.figma.com/docs/rest-api/file-property-types/ (#paint-type)
#   The Plugin API calls the same mode CROP: https://developers.figma.com/docs/plugins/api/Paint/ (extract-page.js carries it as STRETCH).
#   The direction of the matrix is not written in the docs — read it by convention (node normalized coordinates -> image normalized coordinates): the
#   bounds of the node's four corners after the transform are the piece visible in the image (a = width ratio · tx = left start). Rotation and flips are handled by the bounding box. Values outside [0,1] are clamped.
#   FILL·FIT·TILE have no imageTransform — they are automatic fits to the node's aspect ratio, not pieces of a sheet, so they are out of scope.
CROP_FULL = 0.95       # if both width and height show 95% or more of the original it is a whole-image use — a few % of edge trimming is not a crop
CROP_PREC = 3          # decimal places of the crop rectangle — so one piece does not split into hundreds from floating-point error (0.001 = 2px on a 2000px sheet)
CROP_RENDER_NAME = "images/crops"


def crop_rect(p):
    """If a visible IMAGE fill shows only part of the original, {x,y,w,h (0..1 of the original),rot}; otherwise None."""
    if p.get("type") != "IMAGE" or not p.get("imageRef") or p.get("visible") is False: return None
    t = p.get("imageTransform")
    if p.get("scaleMode") not in ("STRETCH", "CROP") or not (isinstance(t, list) and len(t) == 2 and all(isinstance(r, list) and len(r) == 3 for r in t)): return None
    try: (a, b, tx), (c, d, ty) = [[float(v) for v in r] for r in t]
    except (TypeError, ValueError): return None
    pts = [(a * u + b * v + tx, c * u + d * v + ty) for u in (0, 1) for v in (0, 1)]
    x0, x1 = max(0.0, min(q[0] for q in pts)), min(1.0, max(q[0] for q in pts))
    y0, y1 = max(0.0, min(q[1] for q in pts)), min(1.0, max(q[1] for q in pts))
    w, h = x1 - x0, y1 - y0
    if w <= 0 or h <= 0 or (w >= CROP_FULL and h >= CROP_FULL): return None
    return {"x": round(x0, CROP_PREC), "y": round(y0, CROP_PREC), "w": round(w, CROP_PREC), "h": round(h, CROP_PREC), "rot": abs(b) > 1e-3 or abs(c) > 1e-3}


def crop_ident(n, p):
    """(crop key, rectangle, node aspect ratio) — the key is the source + the rounded rectangle + the node aspect ratio. A piece used in hundreds of places is exported once."""
    r = crop_rect(p)
    if not r: return None
    bb = n.get("absoluteBoundingBox") or {}
    asp = round(bb["width"] / bb["height"], 2) if bb.get("width") and bb.get("height") else 0
    return f"c{p['imageRef'][:10]}-{h8(json.dumps([r['x'], r['y'], r['w'], r['h'], asp]))[:6]}", r, asp


def crop_safe(n, p):
    """Is the node's render itself the individual image — only for a leaf node whose only visible fill is this one image and where nothing gets baked into the render.
    With children, other fills, strokes, effects, opacity, rotation, a mask or a blend mode, those get baked into the render and would be applied once more in code — then it is not rendered."""
    if any(c.get("visible") is not False for c in n.get("children") or []): return False
    fills = [q for q in n.get("fills") or [] if q.get("visible") is not False]
    if len(fills) != 1 or fills[0] is not p or n["type"] == "TEXT": return False
    if any(s.get("visible") is not False for s in n.get("strokes") or []): return False
    if any(e.get("visible") is not False for e in n.get("effects") or []): return False
    if n.get("opacity", 1) < 1 or n.get("rotation") or n.get("isMask") or n.get("blendMode") not in (None, "NORMAL", "PASS_THROUGH"): return False
    if p.get("opacity", 1) < 1 or p.get("filters") or p.get("blendMode") not in (None, "NORMAL"): return False
    bb = n.get("absoluteBoundingBox") or {}
    return bb.get("width", 0) > 0 and bb.get("height", 0) > 0


def crop_add(groups, n):
    for p in n.get("fills") or []:
        ci = crop_ident(n, p)
        if not ci: continue
        k, r, asp = ci
        bb = n.get("absoluteBoundingBox") or {}
        g = groups.setdefault(k, {"key": k, "ref": p["imageRef"], "rect": r, "aspect": asp, "uses": 0, "nodes": [], "renderNode": None, "_area": 0, "w": 0, "h": 0})
        g["uses"] += 1
        if len(g["nodes"]) < 8: g["nodes"].append(n["id"])
        w, h = round(bb.get("width", 0)), round(bb.get("height", 0))
        g["w"], g["h"] = max(g["w"], w), max(g["h"], h)
        if w * h > g["_area"] and crop_safe(n, p):   # render the largest safe use — it has the highest resolution
            g["renderNode"], g["_area"] = n["id"], w * h


def collect_crops(doc):
    groups = {}
    for page in doc["document"]["children"]:
        walk(page, lambda n, d, p: crop_add(groups, n))
    return groups


def crop_local(out, crops):
    """If the sheet file is already on disk, cut the pieces **locally** — no API calls (no token or quota needed), original resolution kept,
    and even uses where a render is not safe (a node with children or overlapping effects) become individual files. Measured (2026-12): all 243 pieces came out this way, and
    28 of them were checked by eye with the rectangle on the sheet next to the cut piece (the node -> image direction is right).
    Without Pillow it does nothing (cannot decide != failure) — then fetch's node render and build's rectangle notation take over. Returns the number of pieces newly made."""
    try: from PIL import Image
    except Exception: return 0
    Image.MAX_IMAGE_PIXELS = None
    idir, cdir = os.path.join(out, "assets", "images"), os.path.join(out, "assets", *CROP_RENDER_NAME.split("/"))
    if not os.path.isdir(idir): return 0
    sheets = {x.rsplit(".", 1)[0]: x for x in os.listdir(idir) if os.path.isfile(os.path.join(idir, x))}
    made = 0
    for k, g in crops.items():
        dest = os.path.join(cdir, k + ".png")
        if os.path.exists(dest) or g["rect"].get("rot") or g["ref"] not in sheets: continue   # a piece with a rotation mixed in is not reproduced by an axis-aligned cut
        try:
            im = Image.open(os.path.join(idir, sheets[g["ref"]])); W, H = im.size; r = g["rect"]
            box = (max(0, round(r["x"] * W)), max(0, round(r["y"] * H)), min(W, round((r["x"] + r["w"]) * W)), min(H, round((r["y"] + r["h"]) * H)))
            if box[2] - box[0] < 2 or box[3] - box[1] < 2: continue
            piece = im.crop(box)
            if piece.mode not in ("RGB", "RGBA"): piece = piece.convert("RGBA")
            os.makedirs(cdir, exist_ok=True); piece.save(dest); made += 1
        except Exception: continue   # an unreadable sheet — leave this piece to the render / rectangle path
    return made


def rect_txt(r):
    pct = lambda v: f"{round(v * 100, 1):g}%"
    return f"x={pct(r['x'])} y={pct(r['y'])} w={pct(r['w'])} h={pct(r['h'])}" + (" (rotated transform — approximate)" if r.get("rot") else "")


# ── probe ───────────────────────────────────────────────────────────────
def cmd_probe(a):
    key, node = parse_url(a.url)
    tok = token()
    f = api(f"/files/{key}", tok, {"depth": 2})
    print(f"ready — file: {f.get('name')} · version {f.get('version')} · modified {f.get('lastModified')}")
    if node:
        print(f"node-id in the URL: {node}")
    for p in f["document"]["children"]:
        frames = sum(1 for c in p.get("children", []) if c["type"] in ("FRAME", "SECTION"))
        comps = sum(1 for c in p.get("children", []) if c["type"] in ("COMPONENT", "COMPONENT_SET"))
        print(f"  {p['id']:>12}  {p['name']}  — top-level frames/sections {frames} · components {comps}")


# ── fetch (REST) ────────────────────────────────────────────────────────
def cmd_fetch(a):
    key, _ = parse_url(a.url)
    tok = token()
    out = a.out
    raw = os.path.join(out, "raw")
    os.makedirs(raw, exist_ok=True)
    params = {}
    if a.pages:
        params["ids"] = a.pages
    fj = os.path.join(raw, "file.json")
    if a.resume and os.path.exists(fj):
        print("· reusing file JSON (--resume)")
        f = json.load(open(fj))
    else:
        print("· downloading file JSON…")
        f = api(f"/files/{key}", tok, params)
    f["_source"] = {"fileKey": key, "url": a.url, "pages": a.pages.split(",") if a.pages else None,
                    "fetchedAt": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "via": "rest"}
    if a.pages:  # passing ids leaves the other pages in the document as empty shells — keep only the selected pages
        keep = set(f["_source"]["pages"])
        f["document"]["children"] = [p for p in f["document"]["children"] if p["id"] in keep]
    with open(fj, "w") as fp:
        json.dump(f, fp, ensure_ascii=False)

    used_imgs, renders, icons = set(), {}, {}
    comp_meta = f.get("components", {})
    for page in f["document"]["children"]:
        def visit(n, d, parent):
            for p in (n.get("fills") or []) + (n.get("background") or []):
                if p.get("type") == "IMAGE" and p.get("imageRef"):
                    used_imgs.add(p["imageRef"])
            if n["type"] in ("COMPONENT", "COMPONENT_SET"):
                renders[n["id"]] = "components"
            if n["type"] == "INSTANCE":
                cm = comp_meta.get(n.get("componentId"), {})
                nm = cm.get("name", "")
                bb = n.get("absoluteBoundingBox") or {}
                if (":" in nm or "icon" in nm.lower()) and bb.get("width", 99) <= ICON_MAX and bb.get("height", 99) <= ICON_MAX:
                    icons.setdefault(cm.get("key") or n["componentId"], n["id"])
            elif n["type"] in ("FRAME", "GROUP") and vector_only(n) and not AUTO_NAME.match(n.get("name", "")):
                bb = n.get("absoluteBoundingBox") or {}
                if bb.get("width", 99) <= ICON_MAX and bb.get("height", 99) <= ICON_MAX:
                    icons.setdefault(icon_key(n), n["id"])   # a vector icon that is not a component — download once when name and size match (measured: 2,327 places · 78 icons)
        walk(page, visit)
        for s, _ in screens_of(page):
            renders[s["id"]] = "screens"

    print(f"· downloading {len(used_imgs)} image fills…")
    fills = api(f"/files/{key}/images", tok).get("meta", {}).get("images", {})
    miss = []
    idir = os.path.join(out, "assets", "images")
    have = {x.rsplit(".", 1)[0] for x in os.listdir(idir)} if os.path.isdir(idir) else set()
    for ref in sorted(used_imgs - have):   # skip what is already downloaded — resume with the same command after an interruption
        url = fills.get(ref)
        tmp = os.path.join(out, "assets", "images", ref)
        if not url or not download(url, tmp):
            miss.append(ref); continue
        os.replace(tmp, f"{tmp}.{sniff_ext(tmp)}")

    def render(ids, fmt, scale, folder, names=None):
        d = os.path.join(out, "assets", folder)
        stem = lambda i: (names or {}).get(i) or i.replace(":", "-")   # a crop is saved under its crop key, not the node id
        have = {x.rsplit(".", 1)[0] for x in os.listdir(d)} if os.path.isdir(d) else set()
        todo = [i for i in ids if stem(i) not in have]
        bad = []
        def go(chunk):
            r = api(f"/images/{key}", tok, {"ids": ",".join(chunk), "format": fmt, "scale": scale}, soft=True)
            if r is None:   # server dropped the connection or returned 5xx — split in half and retry; if even a single one fails, put it in the failure list
                if len(chunk) == 1: bad.append(chunk[0]); return
                h = len(chunk) // 2; go(chunk[:h]); go(chunk[h:]); return
            for nid, url in (r.get("images") or {}).items():
                if not url or not download(url, os.path.join(d, stem(nid) + "." + fmt)):
                    bad.append(nid)
            print(f"  {folder}: +{len(chunk)}", file=sys.stderr)
        for i in range(0, len(todo), RENDER_BATCH):
            go(todo[i:i + RENDER_BATCH])
        return bad

    print(f"· downloading {len(renders)} screen/component renders…")
    bad = render([i for i, k in renders.items() if k == "screens"], "png", 2, "screens")
    bad += render([i for i, k in renders.items() if k == "components"], "png", 2, "components")
    print(f"· downloading {len(icons)} icon SVGs…")
    bad += render(icons.values(), "svg", 1, "icons")
    looks = library_looks(f["document"], comp_meta)   # places of library parts — their original is not in this file, so they are not in the component renders above
    print(f"· downloading {len(looks)} library part looks…")
    bad += render(looks.values(), "png", 2, "instances")
    crops = collect_crops(f)   # places that show only part of a sheet — the same piece is rendered once as an individual file (if unsafe it is not rendered and build writes the rectangle)
    local = crop_local(out, crops)   # if the sheet is on disk, cut locally — only the remainder is downloaded by node render
    _cd = os.path.join(out, "assets", *CROP_RENDER_NAME.split("/"))
    rn = {g["renderNode"]: k for k, g in crops.items() if g["renderNode"] and not os.path.exists(os.path.join(_cd, k + ".png"))}
    if local: print(f"· cut {local} image crops locally (Pillow)")
    print(f"· image crops: {sum(g['uses'] for g in crops.values())} uses -> {len(crops)} individual pieces (render {len(rn)} · rectangle only {len(crops) - len(rn)}), downloading…")
    bad += render(rn.keys(), "png", 2, CROP_RENDER_NAME, names=rn)
    with open(os.path.join(raw, "fetch-report.json"), "w") as fp:
        json.dump({"missingImages": miss, "failedRenders": bad, "icons": icons, "libraryLooks": looks,
                   "crops": {"uses": sum(g["uses"] for g in crops.values()), "groups": len(crops), "rendered": len(rn), "rectOnly": len(crops) - len(rn)}}, fp, ensure_ascii=False, indent=1)
    print(f"✓ download complete → {out}  (image failures {len(miss)} · render failures {len(bad)})")
    return 1 if (miss or bad) else 0


# ── fetch-urls (MCP fallback) ─────────────────────────────────────────
def cmd_fetch_urls(a):
    """Download the list of temporary URLs that MCP's download_assets and get_screenshot returned.
    List format: [{"kind": "screens|components|instances|icons|images|crops", "node": "8:1296", "url": "..."}]
    kind=images is the original image so its name is unknown — the SHA-1 of its content is the Figma imageHash, so name it by that."""
    items = json.load(open(a.list))
    bad = 0
    for it in items:
        kind = it["kind"]
        if kind == "images":
            tmp = os.path.join(a.out, "assets", "images", "_tmp_" + h8(it["url"]))
            if not download(it["url"], tmp): bad += 1; continue
            digest = hashlib.sha1(open(tmp, "rb").read()).hexdigest()
            os.replace(tmp, os.path.join(a.out, "assets", "images", f"{digest}.{sniff_ext(tmp)}"))
        else:
            ext = "svg" if kind == "icons" else "png"
            # for kind=crops, node is not a node id but manifest.crops[].key — the file name must be the crop key for build to find it
            folder = CROP_RENDER_NAME if kind == "crops" else kind
            if not download(it["url"], os.path.join(a.out, "assets", folder, it["node"].replace(":", "-") + "." + ext)): bad += 1
    print(f"✓ {len(items) - bad}/{len(items)} saved")
    return 1 if bad else 0


# ── build ───────────────────────────────────────────────────────────────
def load_raw(out):
    """Merge raw/file.json (REST) or raw/mcp-*.json (fallback) into one REST-shaped document."""
    raw = os.path.join(out, "raw")
    if os.path.exists(os.path.join(raw, "file.json")):
        return json.load(open(os.path.join(raw, "file.json")))
    parts = sorted(p for p in os.listdir(raw) if p.startswith("mcp-") and p.endswith(".json")) if os.path.isdir(raw) else []
    if not parts:
        die(f"{raw}/has neither file.json nor mcp-*.json — run fetch first", 2)
    doc = {"name": None, "document": {"children": []}, "components": {}, "componentSets": {}, "_source": {"via": "mcp"}}
    for p in parts:
        d = json.load(open(os.path.join(raw, p)))
        doc["name"] = doc["name"] or d.get("name")
        for pg in d["document"]["children"]:   # pieces of the same page fetched in offset chunks are merged into one page
            same = next((x for x in doc["document"]["children"] if x["id"] == pg["id"]), None)
            if same: same["children"] += [c for c in pg["children"] if c["id"] not in {x["id"] for x in same["children"]}]
            else: doc["document"]["children"].append(pg)
        doc["components"].update(d.get("components", {}))
        doc["componentSets"].update(d.get("componentSets", {}))
        doc["_source"].update({k: v for k, v in d.get("_source", {}).items() if k != "via"})
    return doc


class Ranked:
    """Usage count per value + one evidence node. The top values (cumulative TOKEN_COVERAGE) are tokens, the rest are the tail."""
    def __init__(self):
        self.n, self.at = Counter(), {}
    def add(self, k, nid):
        if k is None: return
        self.n[k] += 1; self.at.setdefault(k, nid)
    def merge_colors(self):
        """Merge close colors into the most-used representative. A different opacity means a different color."""
        reps = []
        for k, c in self.n.most_common():
            base, _, alpha = k.partition("/")
            if not re.fullmatch(r"#[0-9A-F]{6}", base): reps.append(k); continue
            tgt = next((r for r in reps if r.partition("/")[2] == alpha and re.fullmatch(r"#[0-9A-F]{6}", r.partition("/")[0])
                        and rgb_dist(base, r.partition("/")[0]) <= COLOR_MERGE), None)
            if tgt is None: reps.append(k); continue
            self.n[tgt] += c; del self.n[k]
            self.merged = getattr(self, "merged", {}); self.merged[k] = tgt
    def split(self, cap=None):
        tot, acc, head, tail = sum(self.n.values()) or 1, 0, [], []
        for k, c in self.n.most_common():
            (head if acc / tot < TOKEN_COVERAGE and (cap is None or len(head) < cap) else tail).append(k)
            acc += c
        return head, tail


def rgb_dist(a, b):
    pa = [int(a[i:i + 2], 16) for i in (1, 3, 5)]; pb = [int(b[i:i + 2], 16) for i in (1, 3, 5)]
    return sum((x - y) ** 2 for x, y in zip(pa, pb)) ** 0.5


# ── input conflicts table (H7) — catch conflicts between inputs before building ────────────────────
# No service knowledge · zero tokens. The table is the PRD's "conflict / question candidates" — ask the human in one batch, and proceed with the recommendation (the description with the most function) until it is decided.
# The decision rules are the same standard as the after-implementation checks (ui-probe I8 language mix · I10 same-named input structure difference) —
# the per-language function-word lists are read straight from LANG_WORDS in ui-probe.browser.mjs (not copied: so the two places never judge differently).
# An input is recognised not by one box shape but by a score of several general signals (name · border · label · prefix · dropdown mark · masking …) — a label is a property of an input, not a precondition.
PROBE_MJS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "ui-ux-design", "scripts", "ui-probe.browser.mjs")
SCRIPT_RANGES = (("ko", ((0xAC00, 0xD7AF), (0x1100, 0x11FF), (0x3130, 0x318F))), ("ja", ((0x3040, 0x30FF),)), ("han", ((0x4E00, 0x9FFF), (0x3400, 0x4DBF))),
                 ("ru", ((0x0400, 0x04FF),)), ("ar", ((0x0600, 0x06FF), (0x0750, 0x077F))), ("th", ((0x0E00, 0x0E7F),)), ("hi", ((0x0900, 0x097F),)))
DIAL = re.compile(r"^\W*\+\s?\d{1,4}\s*$")
CHEVRON_CH = "▼▾⌄˅⌵"
INPUT_NAME = re.compile(r"(^|[^a-z])(input|field|textfield|text[ _-]?field|textbox|text[ _-]?box|select|dropdown|drop[ _-]?down|picker|combobox|search[ _-]?bar)([^a-z]|$)", re.I)
SELECT_NAME = re.compile(r"chevron|arrow|caret|drop[ _-]?down|expand|angle[ _-]?down|(^|[^a-z])down([^a-z]|$)", re.I)
TOGGLE_NAME = re.compile(r"(^|[^a-z])eye([^a-z]|$)|visib|show[ _-]?pass|hide[ _-]?pass", re.I)
PHONE_NAME = re.compile(r"phone|call|(^|[^a-z])tel([^a-z]|$)", re.I)
PFX_NAME = {"none": "no prefix", "country-select": "country select + input", "fixed-prefix": "fixed prefix + input"}
PFX_RANK = {"none": 0, "fixed-prefix": 1, "country-select": 2}
CONF_CAP = 12          # each table carries only this many (strongest first) — the rest become "and N more". With many rows the PRD step has more tokens to read
_WL_CACHE = {}


def _probe_src():
    try:
        return open(PROBE_MJS, encoding="utf-8").read()
    except OSError:
        return None


def word_lang_table():
    """LANG_WORDS of ui-probe.browser.mjs -> {word: language}. A word that spans two languages is left out (same as the probe). With no file, an empty table (script-only judgment)."""
    src = _probe_src()
    if src is None:
        return {}, False
    blk = re.search(r"const LANG_WORDS = \{(.*?)\n\};", src, re.S)
    if not blk:
        return {}, False
    tab = {}
    for lang, words in re.findall(r"^\s*(\w+): '([^']*)'\.split\(' '\)", blk.group(1), re.M):
        for w in words.split(" "):
            tab[w] = None if w in tab else lang
    return tab, True


def lang_names():
    """The language names (3+ characters) of LANG_ALIASES — a phrase naming a language, as a language picker lists them, is left out of the language judgment. An empty set if unreadable."""
    src = _probe_src() or ""
    blk = re.search(r"const LANG_ALIASES = \{(.*?)\n\};", src, re.S)
    out = set()
    for arr in re.findall(r"\[([^\]]*)\]", blk.group(1)) if blk else []:
        for w in re.findall(r"'([^']*)'", arr):
            if len(w) >= 3: out.add(w.lower())
    return out


def phrase_evidence(text, wl, names=()):
    """phrase -> (language, strong) or None (undecided = left out of the judgment). If the script differs it is that language (strong). For Latin-script text exactly one language must match in the word list (if it spans two, undecided),
    and if the matched words are all the words of the phrase it is strong · exactly half is weak (counted only if the same screen has a strong phrase of the same language) · less than half is undecided."""
    if text.strip().lower() in names: return None
    cnt = Counter()
    for ch in text:
        o = ord(ch)
        for name, rs in SCRIPT_RANGES:
            if any(a <= o <= b for a, b in rs):
                cnt[name] += 1; break
        else:
            if ch.isalpha() and (o < 0x250 or 0x1E00 <= o <= 0x1EFF): cnt["latin"] += 1
    if not cnt: return None
    top = cnt.most_common(1)[0][0]
    if top != "latin": return top, True
    toks = re.findall(r"[^\W\d_]+", text.lower())
    hit = Counter(wl[t] for t in toks if wl.get(t))
    if len(hit) != 1: return None
    lang, n = hit.most_common(1)[0]
    return (lang, n == len(toks)) if n * 2 >= len(toks) else None


def phrase_lang(text, wl, names=()):
    """Only a strongly confirmed language (weak evidence needs corroboration at the screen level, which lang_mix looks at)."""
    r = phrase_evidence(text, wl, names)
    return r[0] if r and r[1] else None


def lang_mix(texts, wl, names=()):
    """The phrase list of one screen -> (base language, base phrase count, {minority language: [phrases]}) or None. Per phrase only confirmed ones are counted (undecided is 0), base = the language with the most confirmed phrases,
    mixed = a language with fewer confirmed phrases than the base when there are 2 or more distinct confirmed languages. One-word labels are gathered and counted per screen (a single phrase is not judged on its own).
    Weak evidence (a phrase like 'Nama Kamu' where only half the words are in the list) is counted only if the same screen has a strong phrase of the same language (so an English phrase like 'Personal Data' is not counted as another language because of one word)."""
    ev = [(t, phrase_evidence(t, wl, names)) for t in texts]
    ev = [(t, e) for t, e in ev if e]
    strong = defaultdict(list); weak = defaultdict(list)
    for t, (l, st) in ev: (strong if st else weak)[l].append(t)
    by = defaultdict(list)
    for l in set(strong) | set(weak):
        if strong[l]: by[l] = strong[l] + weak[l]
    has_kana = "ja" in by; has_ko = "ko" in by
    if "han" in by:
        tgt = "ja" if has_kana else "ko" if has_ko else "han"
        by[tgt] = by.get(tgt, []) + by.pop("han") if tgt != "han" else by["han"]
    if len(by) < 2: return None
    base = max(by, key=lambda l: (len(by[l]), l))
    mixed = {l: ts for l, ts in by.items() if l != base and len(ts) >= 2 and len(ts) < len(by[base])}
    return (base, len(by[base]), mixed) if mixed else None


def norm_label(s):
    return re.sub(r"\s+", " ", re.sub(r"[^\w]+|_", " ", re.sub(r"[*:：]", " ", (s or "").lower()))).strip()


def fold_name(s):
    """The key that folds state-variant copies into one screen — the same name (ignoring whitespace · case) · a trailing "(2)" or "copy" is the same screen. A trailing number may be a step, so it is not folded."""
    t = re.sub(r"\s+", " ", (s or "").lower()).strip()
    return re.sub(r"(\s*\(\d+\)|\s+copy(\s\d+)?)$", "", t).strip()


def _spaced(name):
    return re.sub(r"([a-z])([A-Z])", r"\1 \2", name or "")


def _has_stroke(n):
    return any(s.get("visible") is not False for s in n.get("strokes") or [])


def screen_inputs(screen):
    """The input list of one screen [{label, key, prefix, select, mask, toggle, digits}]. An input is recognised by a signal score, not by box shape:
    border (+2) · name token input/field/select… (+2) · label above (+1.5) · floating inner label (+1.5)/placeholder (+1) · prefix number (+1.5) · dropdown mark on the right (+1) · masking (+1.5) · numeric value (+1) · left alignment (+1) / centre alignment (-2, a button).
    The sum must be 3.5 or more and at least one signal besides the box shape is needed. A prefix box drawn separately (a box holding only a number) is merged into the input to its right."""
    nodes, par = [], {}
    def grab(n, d, p):
        par[id(n)] = p
        if n is not screen and (n.get("absoluteBoundingBox") or {}).get("width") is not None and n["absoluteBoundingBox"].get("height") is not None: nodes.append(n)
    walk(screen, grab)
    box = lambda n: n["absoluteBoundingBox"]
    texts = [n for n in nodes if n["type"] == "TEXT" and (n.get("characters") or "").strip()]
    inside = lambda n, b: b["x"] - 1 <= box(n)["x"] + box(n)["width"] / 2 <= b["x"] + b["width"] + 1 and b["y"] - 1 <= box(n)["y"] + box(n)["height"] / 2 <= b["y"] + b["height"] + 1
    cands = []
    for c in nodes:
        if c["type"] not in ("FRAME", "GROUP", "INSTANCE", "COMPONENT", "RECTANGLE", "VECTOR"): continue
        b = box(c)
        if not (b["width"] >= 60 and 36 <= b["height"] <= 80 and b["width"] >= b["height"] * 1.3): continue
        named = bool(INPUT_NAME.search(_spaced(c.get("name"))))
        if not named:
            a = par.get(id(c)); k = 0
            while a is not None and k < 2:
                ab = a.get("absoluteBoundingBox") or {}
                if ab.get("height", 999) <= 120 and INPUT_NAME.search(_spaced(a.get("name"))): named = True; break
                a = par.get(id(a)); k += 1
        if not (_has_stroke(c) or named): continue
        dup = next((x for x in cands if all(abs(box(x["n"])[k] - b[k]) <= 3 for k in ("x", "y", "width", "height"))), None)
        if dup: dup["named"] = dup["named"] or named; dup["stroked"] = dup["stroked"] or _has_stroke(c); continue
        cands.append({"n": c, "b": b, "named": named, "stroked": _has_stroke(c)})
    boxed = {id(t) for t in texts for c in cands if inside(t, c["b"])}
    for c in cands:
        b = c["b"]
        c["body"] = sorted([t for t in texts if inside(t, b)], key=lambda t: (box(t)["x"], box(t)["y"]))
        c["others"] = [n for n in nodes if n is not c["n"] and n["type"] != "TEXT" and inside(n, b)]
        c["dials"] = [t for t in c["body"] if DIAL.match(t["characters"].strip())]
        c["rest"] = [t for t in c["body"] if t not in c["dials"]]
        c["pfx_box"] = None
    for p in cands:   # a box holding only a number = a prefix box drawn separately -> merge it into its immediate right neighbour
        if p["dials"] and not any(re.search(r"[^\W\d_]", t["characters"]) for t in p["rest"]):
            pb = p["b"]; best = None
            for q in cands:
                if q is p or q["dials"] and not q["rest"]: continue
                qb = q["b"]; gap = qb["x"] - (pb["x"] + pb["width"])
                ov = min(pb["y"] + pb["height"], qb["y"] + qb["height"]) - max(pb["y"], qb["y"])
                if -4 <= gap <= 24 and ov >= 0.7 * min(pb["height"], qb["height"]) and (best is None or gap < best[0]): best = (gap, q)
            if best and best[1]["pfx_box"] is None: best[1]["pfx_box"] = p; p["merged"] = True
    out = []
    for c in cands:
        if c.get("merged"): continue
        b, n = c["b"], c["n"]
        pbx = c["pfx_box"]
        zone = pbx["b"] if pbx else b
        dials = c["dials"] or (pbx["dials"] if pbx else [])
        span = (b["x"] + b["width"]) - zone["x"]
        dials = [d for d in dials if box(d)["x"] - zone["x"] < 0.45 * span and len(c["rest"]) <= 3]   # a prefix is at the front of an input — a number string inside a card is not a prefix
        rest = c["rest"]
        if len(rest) + len(dials) > 5: continue   # a box with many characters is a card
        left = zone["x"]
        label_above = None
        for t in texts:
            if id(t) in boxed: continue
            tb = box(t); gap = b["y"] - (tb["y"] + tb["height"])
            if -2 <= gap <= 32 and abs(tb["x"] - left) <= 16 and len(t["characters"].strip()) <= 40 and re.search(r"[^\W\d_]", t["characters"]):
                if label_above is None or gap < label_above[0]: label_above = (gap, t["characters"].strip())
        alpha = [t for t in rest if re.search(r"[^\W\d_]", t["characters"]) and not re.fullmatch(r"[●•*·\s]{3,}", t["characters"])]
        size = lambda t: (t.get("style") or {}).get("fontSize") or 0
        floating = len(alpha) >= 1 and len(rest) >= 2 and size(alpha[0]) and any(size(o) > size(alpha[0]) for o in rest if o is not alpha[0]) and box(alpha[0])["y"] <= min(box(o)["y"] for o in rest)
        centered = lambda t: ((t.get("style") or {}).get("textAlignHorizontal") == "CENTER") if (t.get("style") or {}).get("textAlignHorizontal") else abs(box(t)["x"] + box(t)["width"] / 2 - (b["x"] + b["width"] / 2)) < 0.06 * b["width"] and box(t)["width"] < 0.9 * b["width"]
        body_t = rest + dials
        left_al = any(not centered(t) for t in body_t)
        all_center = bool(body_t) and all(centered(t) for t in body_t)
        # prefix composition
        prefix = "none"
        if dials:
            d = dials[0]; db = box(d)
            near = [m for m in (pbx["others"] if pbx else c["others"]) + (c["others"] if pbx else []) if m["type"] != "TEXT" and min(box(m)["width"], box(m)["height"]) > 2 and box(m)["width"] <= 60 and box(m)["height"] <= 60
                    and not PHONE_NAME.search(m.get("name") or "")]
            def evidence(m):
                mb = box(m); nm = _spaced(m.get("name"))
                if SELECT_NAME.search(nm): return True
                if any(f.get("type") == "IMAGE" for f in m.get("fills") or []) and db["x"] - 80 <= mb["x"] <= db["x"] + db["width"] + 40: return True
                return m["type"] in ("VECTOR", "INSTANCE", "BOOLEAN_OPERATION") and 0 <= mb["x"] - (db["x"] + db["width"]) <= 30 and mb["x"] >= db["x"]
            flag = any(0x1F1E6 <= ord(ch) <= 0x1F1FF for ch in d["characters"]) or any(ch in CHEVRON_CH for ch in d["characters"])
            prefix = "country-select" if flag or any(evidence(m) for m in near) else "fixed-prefix"
        sel = any(SELECT_NAME.search(_spaced(m.get("name"))) and box(m)["x"] + box(m)["width"] / 2 > b["x"] + 0.6 * b["width"] for m in c["others"]) or any(ch in CHEVRON_CH for t in rest for ch in t["characters"])
        sel = sel and prefix == "none"
        tog = any(TOGGLE_NAME.search(_spaced(m.get("name"))) and box(m)["x"] + box(m)["width"] / 2 > b["x"] + 0.6 * b["width"] for m in c["others"])
        mask = any(re.fullmatch(r"[●•*·]{3,}", t["characters"].strip()) for t in rest)
        digits = 0
        for t in rest:
            s = t["characters"].strip()
            if re.fullmatch(r"[\d\s\-().]+", s) and sum(ch.isdigit() for ch in s) >= 4: digits = max(digits, sum(ch.isdigit() for ch in s))
        sc, spec = 0.0, 0.0
        sc += 2 if c["stroked"] else 0
        if c["named"]: sc += 2; spec += 1
        if label_above: sc += 1.5; spec += 1
        if floating: sc += 1.5; spec += 1
        elif len(alpha) == 1 and len(rest) == 1 and not label_above and b["width"] >= 200 and left_al: sc += 1; spec += 1   # one inner line = a placeholder input
        if dials: sc += 1.5; spec += 1
        if sel: sc += 1; spec += 1
        if mask: sc += 1.5; spec += 1
        if digits: sc += 1; spec += 1
        if left_al: sc += 1
        if all_center: sc -= 2
        if spec < 1 or sc < 3.5 or not body_t: continue
        label = (label_above[1] if label_above else (alpha[0]["characters"].strip() if alpha else "")).split("\n")[0].strip()
        key = norm_label(label)
        if len(key) < 2: key = ""
        if not key and prefix != "none": key = "(prefix)"
        out.append({"label": label, "key": key, "prefix": prefix, "select": sel, "mask": mask, "toggle": tog, "digits": digits})
    return out


def describe_input(g):
    parts = [PFX_NAME[g["prefix"]]]
    if g.get("select"): parts.append("dropdown select")
    if g.get("mask"): parts.append("masked")
    if g.get("toggle"): parts.append("show/hide toggle")
    return " · ".join(parts)


def _struct_rank(st):
    return (PFX_RANK[st[0]], st[1], st[2], st[3])


def _tokens(k):
    return {t for t in k.split() if len(t) >= 2}


def input_rows(occ, disp):
    """occ: {label key: {folded screen: [inputs]}} -> rows where the same input has a different structure from screen to screen (strongest first, by folded screen). The same input = the normalized labels are equal, or one side's words are a subset of the other's (2+ words),
    or both have a prefix number and the label words overlap (Phone number <-> Mobile number). A structure difference is (prefix · dropdown · masking · toggle) — a digit count is not counted as a conflict because the length differs per value (a filled value of 12 digits <-> 13 digits)."""
    keys = sorted(occ)
    uf = {k: k for k in keys}
    def find(k):
        while uf[k] != k: uf[k] = uf[uf[k]]; k = uf[k]
        return k
    def union(a, b):
        ra, rb = find(a), find(b)
        if ra != rb: uf[max(ra, rb)] = min(ra, rb)
    tok = {k: _tokens(k) for k in keys if k and not k.startswith("(")}
    post = defaultdict(set)
    for k, ts in tok.items():
        for t in ts: post[t].add(k)
    for k, ts in tok.items():
        if len(ts) < 2: continue
        sup = set.intersection(*(post[t] for t in ts))
        for o in sup:
            if o != k and len(tok[o]) > len(ts): union(k, o)
    dialk = [k for k in keys if any(i["prefix"] != "none" for g in occ[k].values() for i in g)]
    for i, a in enumerate(dialk):
        for b in dialk[i + 1:]:
            if a.startswith("(") or b.startswith("(") or any(len(t) >= 3 for t in tok.get(a, set()) & tok.get(b, set())): union(a, b)
    clus = defaultdict(list)
    for k in keys:
        if k: clus[find(k)].append(k)
    rows = []
    for root, ks in clus.items():
        per = defaultdict(list)   # folded screen -> [inputs]
        for k in ks:
            for g, arr in occ[k].items(): per[g] += arr
        if len(per) < 2: continue
        mode = {}
        for g, arr in per.items():
            c = Counter((i["prefix"], i["select"], i["mask"], i["toggle"]) for i in arr)
            mode[g] = max(c, key=lambda s: (c[s], _struct_rank(s)))
        var = defaultdict(list)
        for g, st in mode.items(): var[st].append(g)
        if len(var) < 2: continue
        best = max(var, key=lambda s: (_struct_rank(s), len(var[s])))
        lab = Counter(i["label"] for arr in per.values() for i in arr if i["label"]).most_common(1)
        label = lab[0][0] if lab else "(no label)"
        order = sorted(var.items(), key=lambda kv: (-len(kv[1]), kv[0]))
        mk = lambda st: {"prefix": st[0], "select": st[1], "mask": st[2], "toggle": st[3]}
        rows.append({"key": min(ks) if ks else root, "label": label, "screenCount": len(per),
                     "screens": [disp[g][0] for g in sorted(per, key=lambda g: disp[g][0])][:20],
                     "descriptions": [{"screen": disp[sorted(gs)[0]][0], "count": len(gs), "desc": describe_input(mk(st)), "others": [disp[g][0] for g in sorted(gs)[1:3]]} for st, gs in order],
                     "recommend": describe_input(mk(best)), "recommendFrom": disp[sorted(var[best])[0]][0],
                     "_strength": (sorted((len(g) for g in var.values()), reverse=True)[1], len(per))})
    return rows


def cf_assign(rows, kind, keyf):
    """A stable id `CF-<4 hex digits>` per row — a hash of the kind + the normalized key. If they collide within a bundle, rehash with a growing suffix in key order (deterministic)."""
    used = set()
    for r in sorted(rows, key=lambda r: keyf(r)):
        for i in range(1, 200):
            h = hashlib.sha1((f"{kind}|{keyf(r)}" + (f"|{i}" if i > 1 else "")).encode("utf-8")).hexdigest()[:4]
            if h not in used: break
        used.add(h); r["id"] = "CF-" + h
    return rows


def conflict_tables(screens, screen_nodes):
    """(input-structure conflict rows, language-mix rows, whether language judgment was possible, {'inputsMore': number of cut rows, 'languageMore': ...}). State-variant screens with the same name are folded into one screen."""
    wl, have = word_lang_table(); names = lang_names()
    occ = defaultdict(lambda: defaultdict(list)); disp = {}; mix = {}
    for s in screens:
        g = fold_name(s["name"]); disp.setdefault(g, (s["name"], s["file"]))
        node = screen_nodes[s["id"]]
        for i in screen_inputs(node):
            if i["key"]: occ[i["key"]][g].append(i)
        seen, texts = set(), []
        def grab(n, d, p):
            t = re.sub(r"\s+", " ", n.get("characters") or "").strip() if n["type"] == "TEXT" else ""
            if t and len(t) <= 80 and t.lower() not in seen and len(texts) < 300: seen.add(t.lower()); texts.append(t)
        walk(node, grab)
        m = lang_mix(texts, wl, names)
        if m:
            sig = m[0] + "|" + "|".join(sorted(f"{l}:{norm_label(t)}" for l, ts in m[2].items() for t in ts))   # screens with the same mixed phrases are one row (copies and state variants are many)
            r = mix.setdefault(sig, {"key": sig, "screen": s["name"], "file": s["file"], "base": m[0], "baseCount": m[1], "mixed": {l: ts[:4] for l, ts in m[2].items()}, "folded": {}})
            r["folded"][g] = s["name"]
    rows = cf_assign(input_rows(occ, disp), "input", lambda r: r["key"])
    mrows = cf_assign(list(mix.values()), "lang", lambda r: r["key"])
    rows.sort(key=lambda r: (r["_strength"], r["key"]), reverse=True)
    mrows.sort(key=lambda r: (len(r["folded"]), sum(map(len, r["mixed"].values())), r["key"]), reverse=True)
    more = {"inputsMore": max(0, len(rows) - CONF_CAP), "languageMore": max(0, len(mrows) - CONF_CAP)}
    rows, mrows = rows[:CONF_CAP], mrows[:CONF_CAP]
    for r in rows: r.pop("_strength", None)
    for r in rows + mrows: r.pop("key", None)
    for r in mrows:
        names = sorted(r.pop("folded").values()); r["screens"] = names[:20]; r["screenCount"] = len(names); r["screen"] = names[0]
    return rows, mrows, have, more


def conflicts_md(rows, mix, have, more=None):
    more = more or {}
    if not rows and not mix:
        return "# Input conflicts table\n\nNone — no input structure conflict and no language mix. The PRD step does not need to read this file any further.\n"
    md = ["# Input conflicts table — the PRD's conflict / question candidates", "",
          "These are the places where **inputs disagree with each other** inside the design. A machine found them from the bundle alone, with no service knowledge — the after-implementation checks (`ui-probe` I8 language mix · I10 same-named input structure difference) use the same standard. State-variant screens with the same name count as one screen.",
          "**The PRD carries each row below over as a \"conflict / question candidate\" with its `CF-xxxx` id unchanged.** Proceed with the recommendation, but ask the human in one batch — settle on one definition and apply it to every screen (if each screen builds its own, the implementation splits).", ""]
    if rows:
        md += ["## 1. Structure differences of the same input between screens", "", "| id | Input (label) | Screens by structure | Recommendation (the description with the most function) |", "| --- | --- | --- | --- |"]
        for r in rows:
            var = "<br>".join(f"{d['desc']} — {d['count']} screens: " + " · ".join([d["screen"]] + d["others"]) + (" and more" if d["count"] > 1 + len(d["others"]) else "") for d in r["descriptions"])
            md.append(f"| {r['id']} | {r['label']} | {var} | {r['recommend']} (use the description of `{r['recommendFrom']}` on every screen) |")
        if more.get("inputsMore"): md += ["", f"and {more['inputsMore']} more (weakest omitted)"]
        md.append("")
    if mix:
        md += ["## 2. Language mix in screen text", ""]
        if not have: md += ["> `ui-probe.browser.mjs` was not found, so the judgment of Latin-script languages was skipped (only languages with a different script are judged)."]; md += [""]
        md += ["| id | Screen | Main language | Mixed phrases |", "| --- | --- | --- | --- |"]
        for m in mix:
            sc = " · ".join(m["screens"][:3]) + (f" and {m['screenCount'] - 3} more screens" if m["screenCount"] > 3 else "")
            md.append(f"| {m['id']} | {sc} | {m['base']} ({m['baseCount']}) | " + " / ".join(f"{l}: " + "·".join(f"'{t[:30]}'" for t in ts) for l, ts in m["mixed"].items()) + " |")
        if more.get("languageMore"): md += ["", f"and {more['languageMore']} more (weakest omitted)"]
        md += ["", "Settle on one display language (the PRD's \"Display language:\" line) — translate the mixed phrases into that language, or if the mix is on purpose, write the reason."]
    return "\n".join(md) + "\n"


def cmd_build(a):
    out = a.out
    doc = load_raw(out)
    al = json.load(open(os.path.join(out, "aliases.json"))) if os.path.exists(os.path.join(out, "aliases.json")) else {}
    A = lambda sect: al.get(sect, {})
    comps_meta, sets_meta = doc.get("components", {}), doc.get("componentSets", {})
    report = json.load(open(os.path.join(out, "raw", "fetch-report.json"))) if os.path.exists(os.path.join(out, "raw", "fetch-report.json")) else {}
    crop_local(out, collect_crops(doc))   # a bundle collected by MCP fallback, or one whose renders could not be downloaded because the token expired, still gets its crops if the sheets are there

    R = {k: Ranked() for k in ("color", "text-color", "stroke", "font", "radius", "spacing", "shadow", "gradient")}
    local_defs = {}          # definition node id → node
    usage = defaultdict(list)  # definition key (key or id) → [(screen id, instance id, variant name)]
    images = defaultdict(lambda: {"nodes": [], "names": Counter(), "w": 0, "h": 0})
    sigs = defaultdict(list)   # candidate signature → [(screen id, node id, w, h, name)]
    screens, flows = [], []
    parent_of = {}

    def def_key(comp_id):
        m = comps_meta.get(comp_id, {})
        if m.get("componentSetId"):
            sm = sets_meta.get(m["componentSetId"], {})
            return sm.get("key") or m["componentSetId"], sm.get("name"), m.get("name")
        return m.get("key") or comp_id, m.get("name"), None

    def style_stats(n):
        nid = n["id"]
        for p in n.get("fills") or []:
            if p.get("visible") is False: continue
            if p["type"] == "SOLID": R["text-color" if n["type"] == "TEXT" else "color"].add(hexc(p["color"], p.get("opacity", 1)), nid)
            elif p["type"] == "IMAGE" and p.get("imageRef"):
                im = images[p["imageRef"]]; bb = n.get("absoluteBoundingBox") or {}
                if len(im["nodes"]) < 8: im["nodes"].append(nid)
                im["names"][n.get("name", "")] += 1
                im["w"] = max(im["w"], round(bb.get("width", 0))); im["h"] = max(im["h"], round(bb.get("height", 0)))
            elif p["type"].startswith("GRADIENT"):
                R["gradient"].add(p["type"].split("_")[1].lower() + "(" + ", ".join(f"{hexc(s['color'])} {round(s['position'] * 100)}%" for s in p.get("gradientStops", [])) + ")", nid)
        for p in n.get("strokes") or []:
            if p.get("visible") is not False and p["type"] == "SOLID": R["stroke"].add(hexc(p["color"], p.get("opacity", 1)), nid)
        if n.get("cornerRadius"): R["radius"].add(str(round(n["cornerRadius"], 1)), nid)
        elif n.get("rectangleCornerRadii") and any(n["rectangleCornerRadii"]): R["radius"].add(" ".join(str(round(x, 1)) for x in n["rectangleCornerRadii"]), nid)
        if n.get("layoutMode") and n["layoutMode"] != "NONE":
            if n.get("itemSpacing"): R["spacing"].add(str(round(n["itemSpacing"], 1)), nid)   # 0 means "no spacing", not a token
            for k in ("paddingTop", "paddingRight", "paddingBottom", "paddingLeft"):
                if n.get(k): R["spacing"].add(str(round(n[k], 1)), nid)
        for e in n.get("effects") or []:
            if e.get("visible") is False: continue
            if e["type"] in ("DROP_SHADOW", "INNER_SHADOW"):
                o = e.get("offset", {})
                R["shadow"].add(f"{'inset ' if e['type'] == 'INNER_SHADOW' else ''}{round(o.get('x', 0), 1)} {round(o.get('y', 0), 1)} {round(e.get('radius', 0), 1)} {round(e.get('spread', 0), 1)} {hexc(e['color'])}", nid)
            else:
                R["shadow"].add(f"{e['type'].lower()} {round(e.get('radius', 0), 1)}", nid)
        if n["type"] == "TEXT" and n.get("style"): R["font"].add(font_key(n["style"]), nid)

    # 1) Sweep definitions and screens in one pass
    pages = []
    for page in doc["document"]["children"]:
        pslug = A("pages").get(page["id"]) or slug(page["name"], page["id"].replace(":", "-"))
        pages.append({"id": page["id"], "name": page["name"], "slug": pslug, "screens": []})

        def defs(n, d, parent):
            if n["type"] == "COMPONENT_SET" or (n["type"] == "COMPONENT" and (parent or {}).get("type") != "COMPONENT_SET"):
                local_defs[n["id"]] = (n, page)
        walk(page, defs)

        for s, section in screens_of(page):
            sc = {"id": s["id"], "name": s["name"], "page": page["id"], "section": section,
                  "w": round(s["absoluteBoundingBox"]["width"]), "h": round(s["absoluteBoundingBox"]["height"]), "sig": h8(sig(s))}

            def visit(n, d, parent, sc=sc):
                if parent: parent_of[n["id"]] = parent["id"]
                style_stats(n)
                if n.get("transitionNodeID"):
                    flows.append({"screen": sc["id"], "from": n["id"], "to": n["transitionNodeID"]})
                for it in n.get("interactions") or []:
                    for act in it.get("actions") or []:
                        if act and act.get("destinationId"):
                            flows.append({"screen": sc["id"], "from": n["id"], "to": act["destinationId"], "trigger": (it.get("trigger") or {}).get("type")})
                if n["type"] == "INSTANCE":
                    k, nm, var = def_key(n.get("componentId"))
                    usage[k].append((sc["id"], n["id"], var))
                elif d > 0 and n["type"] in ("FRAME", "GROUP") and len([c for c in n.get("children", []) if c.get("visible") is not False]) >= 2:
                    bb = n.get("absoluteBoundingBox") or {}
                    sg = sig(n)
                    if sg.count("(") + sg.count(",") >= 2 and bb.get("width", 0) >= 24 and bb.get("height", 0) >= 16:
                        sigs[h8(sg)].append((sc["id"], n["id"], round(bb.get("width", 0)), round(bb.get("height", 0)), n.get("name", "")))
            walk(s, lambda n, d, p: visit(n, d, p))
            screens.append(sc); pages[-1]["screens"].append(sc["id"])

    for n, page in local_defs.values():
        walk(n, lambda x, d, p: style_stats(x))

    # 2) Components: local definitions + remote definitions used by screens (merged with the local ones by key)
    by_key = {}
    for nid, (n, page) in local_defs.items():
        meta = (sets_meta if n["type"] == "COMPONENT_SET" else comps_meta).get(nid, {})
        k = meta.get("key") or nid
        variants = n.get("children", []) if n["type"] == "COMPONENT_SET" else [n]
        by_key[k] = {"key": k, "id": nid, "figmaName": n["name"], "type": n["type"], "page": page["id"], "local": True,
                     "description": meta.get("description") or n.get("description") or "",
                     "props": {pk.split("#")[0]: {"type": pv.get("type"), "default": pv.get("defaultValue"), "options": pv.get("variantOptions")}
                               for pk, pv in (n.get("componentPropertyDefinitions") or {}).items()},
                     "variants": [{"id": v["id"], "name": v["name"]} for v in variants],
                     "w": round(n["absoluteBoundingBox"]["width"]), "h": round(n["absoluteBoundingBox"]["height"]), "node": n}
    for k, uses in usage.items():
        if k in by_key: continue
        cid = next((cid for cid, m in comps_meta.items() if (m.get("key") == k) or (sets_meta.get(m.get("componentSetId"), {}).get("key") == k) or cid == k), None)
        m = comps_meta.get(cid, {})
        nm = sets_meta.get(m.get("componentSetId"), {}).get("name") if m.get("componentSetId") else m.get("name")
        by_key[k] = {"key": k, "id": cid, "figmaName": nm or k, "type": "REMOTE", "page": None, "local": False,
                     "description": m.get("description", ""), "props": {}, "variants": [{"name": v} for v in sorted({v for _, _, v in uses if v})],
                     "w": None, "h": None, "node": None}
    # The same definition copied onto every page (same name and size) is one — merge into the one with the most uses. Remote Iconify copies with the same name are also one
    def fold(group):
        group.sort(key=lambda k: (-len(usage.get(k, [])), not by_key[k]["local"]))
        keep = group[0]
        for k in group[1:]:
            usage[keep] = usage.get(keep, []) + usage.pop(k, []); by_key[keep].setdefault("mergedKeys", []).append(k); del by_key[k]
    same = defaultdict(list)
    for k, c in by_key.items():
        # Name and size alone are not enough — “Walk” 1k and “Walk” 3k are different components with the same name and size. Variant names and structure must also match to be a copy
        if c["local"]: same[("L", c["figmaName"], c["w"], c["h"], tuple(v["name"] for v in c["variants"]), sig(c["node"]))].append(k)
        elif re.fullmatch(r"[a-z0-9-]+:[a-z0-9-]+", c["figmaName"] or ""): same[("I", c["figmaName"])].append(k)
    for g in same.values():
        if len(g) > 1: fold(g)
    # A remote definition with the same name as a local one, where there is only one such local, is the same component (a copy published to a library) — merge into the local one
    local_by_name = defaultdict(list)
    for k, c in by_key.items():
        if c["local"]: local_by_name[c["figmaName"]].append(k)
    for k in [k for k, c in by_key.items() if not c["local"]]:
        tgt = local_by_name.get(by_key[k]["figmaName"])
        if tgt and len(tgt) == 1:
            usage[tgt[0]] += usage.pop(k, []); by_key[tgt[0]].setdefault("mergedKeys", []).append(k); del by_key[k]
    names_seen = Counter(c["figmaName"] for c in by_key.values())
    ca = A("components")
    for c in by_key.values():
        a_ = ca.get(c["id"]) or ca.get(c["key"]) or {}
        c["name"] = a_.get("name") or c["figmaName"]
        c["purpose"] = a_.get("purpose", "")
        c["needsAlias"] = (not a_.get("name")) and (bool(GENERIC.search(c["figmaName"])) or names_seen[c["figmaName"]] > 1)
        c["slug"] = slug(c["name"], c["key"][:8]) + ("" if a_.get("name") or names_seen[c["figmaName"]] == 1 else "-" + h8(c["key"])[:4])
        c["uses"] = usage.get(c["key"], [])
        c["icon"] = c["key"] in (report.get("icons") or {}) or (":" in c["figmaName"] and (c["w"] or 0) <= ICON_MAX)
        c["iconify"] = c["figmaName"] if re.fullmatch(r"[a-z0-9-]+:[a-z0-9-]+", c["figmaName"] or "") else None

    # 3) Candidates: the same structure CANDIDATE_MIN or more times, and not one that is already just a single instance inside
    cand_alias = A("candidates")
    candidates = []
    screen_group = {s["id"]: (s["page"], s["sig"], s["w"]) for s in screens}
    for sg, occ in sigs.items():
        # If five copies of a screen differing only in state each contain the same chunk, that counts once, not five times — count by screen-structure group
        if len({screen_group[o[0]] for o in occ}) < CANDIDATE_MIN and len(occ) < CANDIDATE_MIN * 3: continue
        names = Counter(o[4] for o in occ if o[4] and not AUTO_NAME.match(o[4]))
        al_ = cand_alias.get(sg, {})
        candidates.append({"sig": sg, "count": len(occ), "screens": len({o[0] for o in occ}), "example": occ[0][1],
                           "size": f"{occ[0][2]}x{occ[0][3]}", "hint": names.most_common(1)[0][0] if names else "",
                           "name": al_.get("name"), "reject": al_.get("reject"), "purpose": al_.get("purpose", ""),
                           "nodes": [o[1] for o in occ[:12]]})
    candidates.sort(key=lambda c: -c["count"])
    # Of candidates that contain each other, keep only the outer one — do not have the same node set named twice
    seen_nodes = set()
    kept = []
    for c in sorted(candidates, key=lambda c: -int(c["size"].split("x")[0]) * int(c["size"].split("x")[1])):
        if set(c["nodes"]) <= seen_nodes: continue
        kept.append(c); seen_nodes.update(c["nodes"])
    candidates = sorted(kept, key=lambda c: -c["count"])
    # A candidate at least 80% inside another candidate is that candidate's sub-structure — it is built together with the outer one, so no separate decision is asked
    occ_nodes = {nid: cd["sig"] for cd in candidates for nid in [o[1] for o in sigs[cd["sig"]]]}
    for cd in candidates:
        occ = [o[1] for o in sigs[cd["sig"]]]
        def inside(nid):
            p_ = parent_of.get(nid)
            while p_:
                if p_ in occ_nodes and occ_nodes[p_] != cd["sig"]: return occ_nodes[p_]
                p_ = parent_of.get(p_)
            return None
        outer = [inside(x) for x in occ]
        if sum(1 for x in outer if x) >= 0.8 * len(occ):
            cd["nestedIn"] = Counter(x for x in outer if x).most_common(1)[0][0]

    # 4) Tokens
    ta = A("tokens")
    tokens = {}
    for kind, r in R.items():
        if kind in ("color", "text-color", "stroke"): r.merge_colors()
        head, tail = r.split(TOKEN_CAP.get(kind))
        names = ta.get(kind, {})
        tokens[kind] = {"tokens": [{"value": v, "name": names.get(v), "uses": r.n[v], "example": r.at[v],
                                    "merged": sorted(k for k, t in getattr(r, "merged", {}).items() if t == v) or None} for v in head],
                        "offToken": [{"value": v, "uses": r.n[v], "example": r.at[v]} for v in tail]}
        if kind == "font":
            def fparts(v):
                f = v.split("|"); return f[0], int(f[1]) if f[1].isdigit() else 400, float(f[2] or 0)
            for t in tokens[kind]["offToken"]:
                fa, w, sz = fparts(t["value"])
                near = min(tokens[kind]["tokens"], key=lambda x: (fparts(x["value"])[0] != fa, abs(fparts(x["value"])[2] - sz), abs(fparts(x["value"])[1] - w)), default=None)
                if near: t["nearest"] = near["name"] or near["value"]
        if kind in ("radius", "spacing"):
            num = lambda v: float(v.split()[0])
            for t in tokens[kind]["offToken"]:
                near = min(tokens[kind]["tokens"], key=lambda x: abs(num(x["value"]) - num(t["value"])), default=None)
                if near: t["nearest"] = near["name"] or near["value"]
        if kind in ("color", "text-color", "stroke"):
            named = [t for t in tokens[kind]["tokens"]]
            for t in tokens[kind]["offToken"]:
                base = t["value"].split("/")[0]
                near = min(named, key=lambda x: rgb_dist(base, x["value"].split("/")[0]), default=None)
                if near: t["nearest"] = near["name"] or near["value"]
    icon_names = sorted({c["iconify"] for c in by_key.values() if c["iconify"]})

    # 5) Asset list — attach a path only for what actually exists on disk (check counts missing ones as defects)
    def exists(folder, stem):
        d = os.path.join(out, "assets", folder)
        if not os.path.isdir(d): return None
        for f in os.listdir(d):
            if f.rsplit(".", 1)[0] == stem: return f"assets/{folder}/{f}"
        return None
    ia = A("images")
    img_list = []
    for ref, im in images.items():
        hint = next((n for n, _ in im["names"].most_common() if n and not AUTO_NAME.match(n)), "")
        img_list.append({"hash": ref, "name": ia.get(ref) or hint or None, "file": exists("images", ref), "w": im["w"], "h": im["h"],
                         "uses": sum(im["names"].values()), "nodes": im["nodes"]})
    img_list.sort(key=lambda x: -x["uses"])
    img_by_hash = {i["hash"]: i for i in img_list}
    crop_alias = A("crops")
    crop_list = [{"key": k, "name": crop_alias.get(k), "ref": g["ref"], "sheet": (img_by_hash.get(g["ref"]) or {}).get("file"), "file": exists(CROP_RENDER_NAME, k),
                  "rect": g["rect"], "aspect": g["aspect"], "uses": g["uses"], "nodes": g["nodes"], "renderNode": g["renderNode"], "w": g["w"], "h": g["h"]}
                 for k, g in collect_crops(doc).items()]
    crop_list.sort(key=lambda c: (-c["uses"], c["key"]))
    crop_by_key = {c["key"]: c for c in crop_list}

    # 6) Write
    tname = {}
    for kind in tokens:
        for t in tokens[kind]["tokens"]:
            tname[(kind, t["value"])] = t["name"] or t["value"]
            for mv in t.get("merged") or []: tname[(kind, mv)] = (t["name"] or t["value"]) + f" (≈{mv})"
        for t in tokens[kind]["offToken"]:
            if t.get("nearest"): tname[(kind, t["value"])] = f"{t['nearest']} (off-token {t['value']})"
    for d in ("components", "screens"):
        shutil.rmtree(os.path.join(out, d), ignore_errors=True)
    os.makedirs(os.path.join(out, "components"), exist_ok=True)

    live_al = al.get("live") or {}
    def live_of(ref, cr):   # aliases.json live: {image hash or crop key: "what opens in this place"}
        return (cr and live_al.get(cr["key"])) or live_al.get(ref)

    def describe(n):
        bits = []
        bb = n.get("absoluteBoundingBox") or {}
        if bb: bits.append(f"{round(bb.get('width', 0))}×{round(bb.get('height', 0))}")
        lm = n.get("layoutMode")
        if lm and lm != "NONE":
            pad = [round(n.get(k, 0)) for k in ("paddingTop", "paddingRight", "paddingBottom", "paddingLeft")]
            bits.append(f"auto-layout {lm.lower()} gap {round(n.get('itemSpacing', 0))} pad {' '.join(map(str, pad))} · {n.get('primaryAxisAlignItems', 'MIN').lower()}/{n.get('counterAxisAlignItems', 'MIN').lower()}")
        for p in n.get("fills") or []:
            if p.get("visible") is False: continue
            if p["type"] == "SOLID":
                v = hexc(p["color"], p.get("opacity", 1)); kind = "text-color" if n["type"] == "TEXT" else "color"
                bits.append(f"{'color' if n['type'] == 'TEXT' else 'bg'} {tname.get((kind, v), v + ' (off-token)')}")
            elif p["type"] == "IMAGE":
                im = img_by_hash.get(p.get("imageRef"), {})
                sheet = im.get("file") or "img:" + str(p.get("imageRef"))[:10]
                ci = crop_ident(n, p)
                cr = crop_by_key.get(ci[0]) if ci else None
                what = live_of(p.get("imageRef"), cr)
                if what:   # an example picture of a place that the device · OS · an external party fills at that moment — pointing at it as an asset makes the builder paste the picture
                    bits.append(f"**live area: {what}** — this is an example picture ({(cr and cr['file']) or sheet}). Do not use the picture; open the real function in this place")
                elif cr:   # a place that shows only part of a sheet — pointing at the whole sheet makes the builder squeeze all of it into the box
                    nm_ = f" “{cr['name']}”" if cr["name"] else ""
                    if cr["file"]: bits.append(f"image-crop {cr['file']}{nm_} (individual piece — use it as it is · the source sheet {sheet} is for reference only, never draw it whole)")
                    else: bits.append(f"image {sheet} piece {rect_txt(cr['rect'])}{nm_} (do not draw the whole sheet — cut out only this piece)")
                else:
                    bits.append(f"image {sheet} ({p.get('scaleMode', 'FILL').lower()})")
            elif p["type"].startswith("GRADIENT"):
                bits.append("gradient " + ", ".join(hexc(s["color"]) for s in p.get("gradientStops", [])))
        for p in n.get("strokes") or []:
            if p.get("visible") is not False and p["type"] == "SOLID":
                v = hexc(p["color"], p.get("opacity", 1)); bits.append(f"border {n.get('strokeWeight', 1)} {tname.get(('stroke', v), v)}")
        if n.get("cornerRadius"): bits.append(f"radius {tname.get(('radius', str(round(n['cornerRadius'], 1))), n['cornerRadius'])}")
        elif n.get("rectangleCornerRadii") and any(n["rectangleCornerRadii"]): bits.append("radius " + " ".join(str(round(x)) for x in n["rectangleCornerRadii"]))
        for e in n.get("effects") or []:
            if e.get("visible") is not False and e["type"] == "DROP_SHADOW": bits.append("shadow")
        if n["type"] == "TEXT" and n.get("style"):
            fk = font_key(n["style"]); bits.append(f"font {tname.get(('font', fk), fk)} ({font_detail(n['style'])})")
            al_ = n["style"].get("textAlignHorizontal")
            if al_ and al_ != "LEFT": bits.append(al_.lower())
        if n.get("opacity", 1) < 1: bits.append(f"opacity {round(n['opacity'], 2)}")
        if n.get("layoutPositioning") == "ABSOLUTE": bits.append("absolute")
        return " · ".join(bits)

    def outline(n, d=0, origin=None, lines=None, flow=False):
        lines = [] if lines is None else lines
        if n.get("visible") is False: return lines
        bb = n.get("absoluteBoundingBox") or {}
        origin = origin or (bb.get("x", 0), bb.get("y", 0))
        # A child inside auto-layout is positioned by the layout — write coordinates only for absolute placement
        placed = d and (not flow or n.get("layoutPositioning") == "ABSOLUTE")
        pos = f"@{round(bb.get('x', 0) - origin[0])},{round(bb.get('y', 0) - origin[1])} " if placed else ""
        nm = n.get("name", "")
        label = "" if AUTO_NAME.match(nm) else f" “{nm}”"
        ind = "  " * d
        if n["type"] == "INSTANCE":
            k, _, var = def_key(n.get("componentId"))
            c = by_key.get(k)
            ref = f"[{c['name']}](../../components/{c['slug']}.md)" if c else f"`{n.get('componentId')}`"
            props = {pk.split("#")[0]: pv.get("value") for pk, pv in (n.get("componentProperties") or {}).items()}
            texts = []
            walk(n, lambda x, dd, p: texts.append(x["characters"]) if x["type"] == "TEXT" and x.get("characters") else None)
            canon = (report.get("libraryLooks") or {}).get(look_key(n))
            png = canon and exists("instances", canon.replace(":", "-"))
            lib = (comps_meta.get(n.get("componentId")) or {}).get("remote") and max(bb.get("width", 0), bb.get("height", 0)) > ICON_MAX
            lines.append(f"{ind}- {pos}**{ref}**{(' ' + var) if var else ''}{(' ' + json.dumps(props, ensure_ascii=False)) if props and not var else ''}"
                         + ((f" · **drawn look** {png} (library picture part — this place's look as one picture, use it as is)" if is_picture(n) else
                             f" · **reference look** {png} (library part — made of text and shapes, so build it in code and compare with this picture)") if png
                            else " · **no look picture** (library part — check's LOOK-MISSING: fetch again, or an asset to receive without Figma access)" if lib else "") + f" `{n['id']}`"
                         + (f" — text: {' / '.join(t.replace(chr(10), ' ')[:60] for t in texts[:8])}" if texts else ""))
            return lines
        if n["type"] == "TEXT":
            lines.append(f"{ind}- {pos}TEXT “{(n.get('characters') or '').replace(chr(10), '⏎')[:200]}” · {describe(n)} `{n['id']}`")
            return lines
        svg = None
        if d and n["type"] in ("FRAME", "GROUP"):
            canon = (report.get("icons") or {}).get(icon_key(n), n["id"])
            svg = exists("icons", canon.replace(":", "-"))
        lines.append(f"{ind}- {pos}{n['type']}{label} · {describe(n)}" + (f" · **icon** {svg}" if svg else "") + f" `{n['id']}`")
        if svg or n["type"] in ("VECTOR", "BOOLEAN_OPERATION", "STAR", "POLYGON", "LINE", "ELLIPSE", "REGULAR_POLYGON"):
            return lines
        lm = n.get("layoutMode")
        for c in n.get("children", []) or []:
            outline(c, d + 1, origin, lines, bool(lm and lm != "NONE"))
        return lines

    def rel(p, depth):
        return ("../" * depth) + p if p else None

    for c in by_key.values():
        md = [f"# {c['name']}", "",
              f"- Figma: `{c['figmaName']}` · id `{c['id']}` · key `{c['key']}` · {'local definition' if c['local'] else 'remote (library) definition — original not in this file'}",
              f"- Purpose: {c['purpose'] or '_(fill in purpose in aliases.json)_'}"]
        if c["description"]: md.append(f"- Designer description: {c['description']}")
        if c["iconify"]: md.append(f"- **Iconify icon** `{c['iconify']}` — do not copy the SVG; use the same name via Iconify (`@iconify/react`, etc.)")
        if c["w"]: md.append(f"- Size: {c['w']}×{c['h']}")
        if c["props"]:
            md += ["", "## Properties", "", "| Property | Type | Default | Options |", "| --- | --- | --- | --- |"]
            md += [f"| {k} | {v['type']} | {v['default']} | {', '.join(v['options'] or [])} |" for k, v in c["props"].items()]
        md += ["", "## Variants", ""]
        for v in c["variants"]:
            img = exists("components", (v.get("id") or "").replace(":", "-")) if v.get("id") else None
            md.append(f"- `{v['name']}`" + (f" `{v['id']}`" if v.get("id") else "") + (f" — ![]({rel(img, 1)})" if img else ""))
        if c["node"]:
            md += ["", "## Structure (per variant)", ""]
            vs = c["node"].get("children", []) if c["type"] == "COMPONENT_SET" else [c["node"]]
            for v in vs:
                md += [f"### {v['name']}", ""] + outline(v) + [""]
        md += ["", f"## Usages ({len(c['uses'])})", ""]
        for sid, iid, var in c["uses"][:40]:
            s = next((x for x in screens if x["id"] == sid), None)
            if s: md.append(f"- {s['name']} `{sid}` ← instance `{iid}`{(' · ' + var) if var else ''}")
        c["file"] = f"components/{c['slug']}.md"
        open(os.path.join(out, c["file"]), "w").write("\n".join(md) + "\n")

    if candidates:
        os.makedirs(os.path.join(out, "components", "candidates"), exist_ok=True)
    for cd in candidates:
        cd["file"] = f"components/candidates/{slug(cd['name'] or cd['hint'] or 'candidate', 'candidate')}-{cd['sig']}.md"
        node = None
        for page in doc["document"]["children"]:
            def find(n, d, p):
                nonlocal node
                if n["id"] == cd["example"]: node = n
            if node is None: walk(page, find)
        md = [f"# Candidate: {cd['name'] or cd['hint'] or '(unnamed)'}", "",
              "This was not made a component in Figma, but the same structure repeats. In code, **make it one component**.", "",
              f"- Signature `{cd['sig']}` · {cd['count']}times · screens {cd['screens']}· representative size {cd['size']}",
              f"- Verdict: {'adopted → ' + cd['name'] if cd['name'] else ('rejected — ' + cd['reject'] if cd['reject'] else ('sub-structure — built together inside candidate `' + cd['nestedIn'] + '`' if cd.get('nestedIn') else '_undecided (aliases.json candidates)_'))}",
              f"- Purpose: {cd['purpose'] or '-'}", f"- Occurrence nodes: {', '.join('`' + x + '`' for x in cd['nodes'])}", "", "## Representative structure", ""]
        md += outline(node) if node else ["(node not found)"]
        open(os.path.join(out, cd["file"]), "w").write("\n".join(md) + "\n")

    cand_by_node = {nid: cd for cd in candidates if cd["name"] for nid in cd["nodes"]}
    sig_groups = defaultdict(list)
    for s in screens: sig_groups[(s["page"], s["sig"], s["w"])].append(s["id"])
    sid2 = {s["id"]: s for s in screens}
    flows_by_screen = defaultdict(list)
    seen_flow = set()
    for f in flows:   # REST puts the same link in both transitionNodeID and interactions — count it once
        k = (f["from"], f["to"], f.get("trigger") or "ON_CLICK")
        if k in seen_flow: continue
        seen_flow.add(k); flows_by_screen[f["screen"]].append(f)
    def variant_label(nid):
        cm = comps_meta.get(nid)
        if not cm: return None
        c = by_key.get(def_key(nid)[0])
        return f"variant switch → {(c['name'] if c else def_key(nid)[1]) or '?'} / `{cm.get('name')}`"
    screen_nodes = {}
    for page in doc["document"]["children"]:
        for s, _ in screens_of(page): screen_nodes[s["id"]] = s
    pslug = {p["id"]: p["slug"] for p in pages}
    used_slugs = Counter()
    for s in screens:
        base = slug(s["name"], s["id"].replace(":", "-")); used_slugs[(s["page"], base)] += 1
        s["file"] = f"screens/{pslug[s['page']]}/{base}{'' if used_slugs[(s['page'], base)] == 1 else '-' + s['id'].replace(':', '-')}.md"
    for s in screens:
        os.makedirs(os.path.join(out, os.path.dirname(s["file"])), exist_ok=True)
        img = exists("screens", s["id"].replace(":", "-"))
        s["preview"] = img
        sib = [x for x in sig_groups[(s["page"], s["sig"], s["w"])] if x != s["id"]]
        md = [f"# {s['name']}", "", f"- Figma id `{s['id']}` · {s['w']}×{s['h']} · page {next(p['name'] for p in pages if p['id'] == s['page'])}" + (f" · section {s['section']}" if s["section"] else "")]
        if img: md += [f"- Preview: ![]({rel(img, 2)})"]
        if sib: md.append("- Other states of the same structure: " + ", ".join(f"[{sid2[x]['name']}](../../{sid2[x]['file']})" for x in sib[:12]))
        outs = flows_by_screen.get(s["id"], [])
        if outs:
            md += ["", "## Flow (prototype links)", ""]
            for f in outs[:40]:
                t = sid2.get(f["to"])
                md.append(f"- `{f['from']}` {f.get('trigger') or 'ON_CLICK'} → " + (f"[{t['name']}](../../{t['file']})" if t else (variant_label(f["to"]) or f"`{f['to']}` (node outside the selected range)")))
        md += ["", "## Layout (top to bottom, coordinates in px relative to the screen)", ""]
        lines = outline(screen_nodes[s["id"]])
        # An adopted candidate gets a marker saying it points to the candidate doc instead of the structure
        for i, ln in enumerate(lines):
            m = re.search(r"`([^`]+)`$", ln)
            if m and m.group(1) in cand_by_node:
                lines[i] = ln + f"  ⟵ **[{cand_by_node[m.group(1)]['name']}](../../{cand_by_node[m.group(1)]['file']})**"
        md += lines
        open(os.path.join(out, s["file"]), "w").write("\n".join(md) + "\n")

    # Input conflicts table — the PRD's conflict / question candidates
    conf_rows, conf_mix, conf_have, conf_more = conflict_tables(screens, screen_nodes)
    open(os.path.join(out, "conflicts.md"), "w").write(conflicts_md(conf_rows, conf_mix, conf_have, conf_more))

    # Flowchart — shapes (SHAPE_WITH_TEXT) and connectors (CONNECTOR) drawn on the page. The planning branches and order live here
    diagrams = []
    shutil.rmtree(os.path.join(out, "flows"), ignore_errors=True)
    owner = {}   # node id → (name, owning screen id) — when an annotation connector points at an element inside a screen, spell it out by name
    for page in doc["document"]["children"]:
        for sc_, _ in screens_of(page):
            walk(sc_, lambda n, d, p, sid=sc_["id"]: owner.setdefault(n["id"], (n.get("name", ""), sid)))
        for c_ in page.get("children", []):
            owner.setdefault(c_["id"], (c_.get("name", ""), None))
    for page in doc["document"]["children"]:
        shapes, conns = {}, []
        def fl(n, d, p):
            if n["type"] in ("SHAPE_WITH_TEXT", "STICKY"):
                shapes[n["id"]] = {"id": n["id"], "text": (n.get("characters") or n.get("name") or "").strip(), "shape": n.get("shapeType", n["type"])}
            elif n["type"] == "CONNECTOR":
                conns.append({"from": (n.get("connectorStart") or {}).get("endpointNodeId"), "to": (n.get("connectorEnd") or {}).get("endpointNodeId"),
                              "label": (n.get("characters") or "").strip(), "id": n["id"]})
        walk(page, fl)
        if not shapes and not conns: continue
        os.makedirs(os.path.join(out, "flows"), exist_ok=True)
        fpath = f"flows/{pslug[page['id']]}.md"
        def label(nid):
            if nid in shapes: return shapes[nid]["text"].replace("\n", " ")
            if nid in sid2: return f"[screen] {sid2[nid]['name']}"
            if nid in owner:
                nm, sid = owner[nid]
                return f"«{nm}»" + (f" ({sid2[sid]['name']})" if sid in sid2 else "")
            return f"`{nid}`"
        def link(nid):
            if nid in sid2: return f"[{sid2[nid]['name']}](../{sid2[nid]['file']})"
            if nid in owner and owner[nid][1] in sid2:
                s_ = sid2[owner[nid][1]]; return f"«{owner[nid][0]}» in [{s_['name']}](../{s_['file']}) `{nid}`"
            return label(nid)
        mid = {}
        def m(nid):
            mid.setdefault(nid, f"n{len(mid)}"); return mid[nid]
        mer = ["```mermaid", "flowchart TD"]
        for nid, sh in shapes.items():
            t = sh["text"].replace('"', "'").replace("\n", " ")
            mer.append(f'  {m(nid)}{{"{t}"}}' if sh["shape"] in ("DIAMOND",) else f'  {m(nid)}["{t}"]')
        for c in conns:
            if not c["from"] or not c["to"]: continue
            for e in (c["from"], c["to"]):
                if e not in shapes and e not in mid: mer.append(f'  {m(e)}(["{label(e).replace(chr(34), chr(39))}"])')
            mer.append(f"  {m(c['from'])} -->{'|' + c['label'].replace('|', '/') + '|' if c['label'] else ''} {m(c['to'])}")
        mer.append("```")
        md = [f"# Flowchart — {page['name']}", "", "This is the planning flow drawn on the page. A diamond (DIAMOND) is a branch — the connector label is the branch condition.", "",
              f"- Shapes {len(shapes)} · Connections {len(conns)}", "", "## Diagram", ""] + mer + ["", "## Connections", ""]
        md += [f"- {link(c['from'])} → {link(c['to'])}" + (f" — **{c['label']}**" if c["label"] else "") + f" `{c['id']}`" for c in conns]
        orphan = [sh for nid, sh in shapes.items() if not any(nid in (c["from"], c["to"]) for c in conns)]
        if orphan:
            md += ["", "## Shapes with no connection (may be notes or a legend)", ""] + [f"- {o['text']} ({o['shape'].lower()}) `{o['id']}`" for o in orphan]
        open(os.path.join(out, fpath), "w").write("\n".join(md) + "\n")
        diagrams.append({"page": page["id"], "file": fpath, "shapes": len(shapes), "connectors": len(conns)})

    def pub(c):
        return {k: v for k, v in c.items() if k not in ("node",)}
    src = doc.get("_source", {})
    manifest = {"schema": "figma-bundle/1", "source": {"file": doc.get("name"), "version": doc.get("version"), "lastModified": doc.get("lastModified"), **src},
                "fidelity": "full" if src.get("via") == "rest" else "summary",
                "pages": pages, "screens": screens, "components": [pub(c) for c in by_key.values()], "candidates": candidates,
                "live": [{"ref": i["hash"], "file": i["file"], "what": live_al[i["hash"]]} for i in img_list if i["hash"] in live_al]
                        + [{"ref": c["key"], "file": c["file"], "what": live_al[c["key"]]} for c in crop_list if c["key"] in live_al]
                        + [{"ref": c["key"], "file": c["file"], "what": live_al[c["ref"]]} for c in crop_list if c["ref"] in live_al and c["key"] not in live_al and c["file"]],
                "conflicts": {"file": "conflicts.md", "inputs": conf_rows, "language": conf_mix, **conf_more},
                "images": img_list, "crops": crop_list, "iconify": icon_names, "flows": flows, "diagrams": diagrams, "fetch": report}
    json.dump(manifest, open(os.path.join(out, "manifest.json"), "w"), ensure_ascii=False, indent=1)
    json.dump({"coverage": TOKEN_COVERAGE, **tokens}, open(os.path.join(out, "tokens.json"), "w"), ensure_ascii=False, indent=1)

    # README — the index the implementing agent reads first
    T = lambda kind, k=12: "\n".join(f"| `{t['name'] or '—'}` | `{t['value']}` | {t['uses']} |" for t in tokens[kind]["tokens"][:k])
    rd = [f"# Design bundle — {doc.get('name')}", "",
          f"Source: {src.get('url', '')}  ", f"Version {doc.get('version')} · modified {doc.get('lastModified')} · extracted {src.get('fetchedAt', '')} · fidelity **{manifest['fidelity']}**", "",
          "## Reading order when implementing", "", "> `assets/…` paths in the document body are relative to this bundle root. The `id` at the end of a node line lets you find the Figma original again.", "",
          "1. The token tables in this file → move them into the code's theme/CSS variables. **Use the token name instead of hardcoding the value.** Snap `offToken` values to the `nearest` token",
          "2. `components/*.md` → one code component each. The variant and property tables are the props. Adopted candidates in `components/candidates/` also become components",
          "3. `screens/<page>/*.md` → screens. Instance lines become the matching component; assemble the remaining lines in place. A library part line whose original is not in this file uses its picture (`assets/instances/`) as is when it is a `drawn look` (a picture part), and is built in code and compared with that picture when it is a `reference look` (a text and shape part). Compare side by side with the preview PNG",
          "4. Images come from `assets/images/`; icons go through the Iconify library when there is an Iconify name, otherwise use the `assets/icons/` SVG"
          + (" — **where the design shows only part of a large image (a sheet), use the `image-crop assets/images/crops/…` piece file as it is. Do not draw the whole sheet squeezed into a small box.** For a line with no piece file, cut only that part out in CSS using the written `piece x=… y=… w=… h=…` (% of the original)" if crop_list else ""),
          "5. **This bundle is how it looks — behavior exists even when it is not written down.** Input frames · ▼ · icons inside a frame · a shutter do what such things normally do in the same kind of service. A `live area` line is an example picture: do not use it, open the real function (camera · map · OS window)",
          "6. The flowcharts in `flows/` are the reference for branching and order — if they differ from the prototype flow in a screen doc, follow the flowchart",
          "7. If you can access Figma, call `get_design_context` again by id only for nodes whose details are unclear (the bundle is the primary source)", "",
          f"## Scale", "", f"- Pages {len(pages)} · Screens {len(screens)} · Components {len(by_key)} (local {sum(c['local'] for c in by_key.values())}) · Adopted candidates {sum(1 for c in candidates if c['name'])} · Images {len(img_list)} · Iconify {len(icon_names)}"
          + (f" · Image crops {len(crop_list)} (files {sum(1 for c in crop_list if c['file'])} · rectangle only {sum(1 for c in crop_list if not c['file'])})" if crop_list else ""), ""]
    for kind, title in (("color", "Background and fill color"), ("text-color", "Text color"), ("font", "Typography (family|weight|size|line-height|letter-spacing)"), ("radius", "Corners"), ("spacing", "Spacing"), ("shadow", "Shadows")):
        if tokens[kind]["tokens"]:
            tot = sum(t["uses"] for t in tokens[kind]["tokens"] + tokens[kind]["offToken"]) or 1
            cov = round(100 * sum(t["uses"] for t in tokens[kind]["tokens"]) / tot)
            rd += [f"### {title}", "", f"{len(tokens[kind]['tokens'])} tokens cover {cov}% of usages. Snap the remaining {len(tokens[kind]['offToken'])} values to the `nearest` token in `tokens.json`.", "",
                   "| Name | Value | Uses |", "| --- | --- | --- |", T(kind, 30), ""]
    rd += ["## Components", "", "| Name | Figma name | Variants | Uses |", "| --- | --- | --- | --- |"]
    rd += [f"| [{c['name']}]({c['file']}) | `{c['figmaName']}` | {len(c['variants'])} | {len(c['uses'])} |" for c in sorted(by_key.values(), key=lambda c: -len(c['uses']))]
    rd += ["", "## Screens", ""]
    for p in pages:
        rd.append(f"### {p['name']}")
        rd += [f"- [{sid2[x]['name']}]({sid2[x]['file']})" for x in p["screens"]] + [""]
    rd += ["## Input conflicts table", "", (f"[conflicts.md](conflicts.md) — {len(conf_rows) + conf_more['inputsMore']} input structure differences · {len(conf_mix) + conf_more['languageMore']} screens with mixed languages (each row has a `CF-xxxx` id). **This table is the PRD's conflict / question candidates** — do not pick per screen in the implementation; use the one definition the PRD settled on (recommendation: the description with the most function) on every screen." if conf_rows or conf_mix else "conflicts.md — no input structure conflict and no language mix (no need to read it)."), ""]
    if diagrams:
        rd += ["## Flowcharts (planning)", ""] + [f"- [{next(p['name'] for p in pages if p['id'] == d['page'])}]({d['file']}) — shapes {d['shapes']} · connections {d['connectors']}" for d in diagrams] + [""]
    if crop_list:
        rd += ["## Image crops (individual pieces)", "", "Places that show only part of a sheet. Use the file as it is if there is one; otherwise cut it out by the rectangle (% of the original).", "",
               "| Name | Crop file or rectangle | Sheet | Uses |", "| --- | --- | --- | --- |"]
        rd += [f"| `{c['name'] or c['key']}` | {('`' + c['file'] + '`') if c['file'] else rect_txt(c['rect'])} | `{c['sheet'] or 'img:' + c['ref'][:10]}` | {c['uses']} |" for c in crop_list[:40]]
        if len(crop_list) > 40: rd.append(f"| … | {len(crop_list) - 40} more in `crops` of `manifest.json` | | |")
        rd.append("")
    if icon_names: rd += ["## Iconify icons", "", ", ".join(f"`{x}`" for x in icon_names), ""]
    open(os.path.join(out, "README.md"), "w").write("\n".join(rd) + "\n")
    print(f"✓ build — screens {len(screens)} · components {len(by_key)} · candidates {len(candidates)} · images {len(img_list)} → {out}")
    return 0


# ── check ───────────────────────────────────────────────────────────────
def cmd_looks(a):
    if not os.path.exists(os.path.join(a.out, "raw", "file.json")):
        print("cannot decide — no raw/file.json (not a bundle fetched over REST)", file=sys.stderr); return 2
    ml = missing_looks(a.out, load_raw(a.out))
    print(f"missing {len(ml)}" + (f" (e.g. `{ml[0][1]}` {ml[0][2]})" if ml else ""))
    return 1 if ml else 0


def cmd_check(a):
    out = a.out
    mp = os.path.join(out, "manifest.json")
    if not os.path.exists(mp):
        print("cannot decide — manifest.json is missing (before build)", file=sys.stderr); return 2
    m = json.load(open(mp)); tk = json.load(open(os.path.join(out, "tokens.json")))
    fails, warns = [], []
    F = lambda code, msg: fails.append(f"{code} {msg}")
    for s in m["screens"]:
        if not s.get("preview"): F("SCREEN-PREVIEW", f"{s['name']} `{s['id']}` preview PNG missing")
        if not os.path.exists(os.path.join(out, s["file"])): F("SCREEN-DOC", s["file"])
    names = Counter(c["name"] for c in m["components"])
    cdir = os.path.join(out, "assets", "components")
    rendered = {f.rsplit(".", 1)[0] for f in os.listdir(cdir)} if os.path.isdir(cdir) else set()
    for c in m["components"]:
        if c["needsAlias"]: F("COMP-NAME", f"`{c['figmaName']}` `{c['id']}` — a meaningless or duplicated name. Add name and purpose under aliases.json components")
        elif not c.get("purpose") and c["uses"]: warns.append(f"COMP-PURPOSE {c['name']} no purpose")
        if names[c["name"]] > 1: F("COMP-DUP", f"`{c['name']}` name appears {names[c['name']]} times — code component names would collide")
        if c["local"] and not c["iconify"]:
            for v in c["variants"]:
                if v.get("id") and v["id"].replace(":", "-") not in rendered:
                    F("COMP-PREVIEW", f"{c['name']} / {v['name']} render missing"); break
    for cd in m["candidates"]:
        if not cd["name"] and not cd["reject"] and not cd.get("nestedIn"): F("CAND-UNDECIDED", f"signature {cd['sig']} ({cd['count']}times, e.g. `{cd['example']}`, hint “{cd['hint']}”) — adopt (name) or reject (reject)")
    for i in m["images"]:
        if not i["file"]: F("IMG-MISSING", f"img {i['hash'][:10]} ({i['uses']}times) file missing")
        elif not i["name"]: warns.append(f"IMG-NAME {i['hash'][:10]} {i['w']}x{i['h']} no name")
    if "live" not in (json.load(open(os.path.join(out, "aliases.json"))) if os.path.exists(os.path.join(out, "aliases.json")) else {}):
        F("LIVE-UNDECIDED", "live areas have not been judged — write the pictures that show a camera screen · a map · an OS window · another app's screen under live in aliases.json ({} if there are none)")
    for l in m.get("live", []):
        if not str(l["what"]).strip(): F("LIVE-UNDECIDED", f"{l['ref'][:10]} what opens in this place is empty")
    for c in m.get("crops", []):
        if c.get("renderNode") and not c.get("file"):
            F("CROP-MISSING", f"crop {c['key']} ({c['uses']} uses, sheet {c['ref'][:10]}, e.g. `{c['renderNode']}`) has no individual render — collect again with --resume")
        elif not c.get("file") and not c.get("rect"):
            F("CROP-MISSING", f"crop {c['key']} ({c['uses']} uses) has neither a file nor a rectangle — the document points at the whole sheet")
        elif not c.get("name"): warns.append(f"CROP-NAME {c['key']} {c['w']}x{c['h']} ({c['uses']} uses) no name")
    for kind in ("color", "text-color", "font", "radius", "spacing", "shadow"):
        for t in tk[kind]["tokens"]:
            if not t["name"]: F("TOKEN-NAME", f"{kind} `{t['value']}` ({t['uses']}times) no name — aliases.json tokens.{kind}");
    tn = Counter((k, t["name"]) for k in tk if isinstance(tk[k], dict) for t in tk[k].get("tokens", []) if t["name"])
    for (k, n), c in tn.items():
        if c > 1: F("TOKEN-DUP", f"{k} token name `{n}`is attached to {c} values")
    if m["fidelity"] == "full" and os.path.exists(os.path.join(out, "raw", "file.json")):
        ml = missing_looks(out, load_raw(out))
        if ml: F("LOOK-MISSING", f"{len(ml)} library part look(s) have no picture in the bundle (e.g. `{ml[0][1]}` {ml[0][2]}) — an older extractor fetched this bundle, or the fetch was cut short. "
                 "Fetch again with --resume (needs Figma access). Without access, hand them to a person as assets to receive — a picture cut out of the screen previews is not the original")
    if m["fidelity"] != "full": warns.append("FIDELITY summary — this is an MCP-fallback bundle. Fill in detailed styles with get_design_context at implementation time")
    for w in warns[:30]: print(f"  ! {w}")
    if len(warns) > 30: print(f"  ! … {len(warns) - 30} more warnings")
    for f in fails[:60]: print(f"  ✗ {f}")
    if len(fails) > 60: print(f"  ✗ … {len(fails) - 60} more defects")
    byc = Counter(f.split()[0] for f in fails)
    print(("✗ check failed — " + " · ".join(f"{k} {v}" for k, v in byc.items())) if fails else f"✓ check passed (warnings {len(warns)})")
    return 1 if fails else 0


# ── self-test ───────────────────────────────────────────────────────────
def fixture():
    C = lambda r, g, b: {"r": r, "g": g, "b": b, "a": 1}
    orange, cream, gray = C(0.949, 0.451, 0.129), C(0.996, 0.984, 0.973), C(0.549, 0.549, 0.580)
    bb = lambda x, y, w, h: {"x": x, "y": y, "width": w, "height": h}
    txt = lambda i, s, col, size, x, y: {"id": i, "type": "TEXT", "name": s, "characters": s, "absoluteBoundingBox": bb(x, y, 200, 20),
                                        "fills": [{"type": "SOLID", "color": col}], "style": {"fontFamily": "Inter", "fontWeight": 500, "fontSize": size, "lineHeightPx": 19.3, "letterSpacing": -0.2}}
    btn = lambda i, label, x, y: {"id": i, "type": "GROUP", "name": "Group 1", "absoluteBoundingBox": bb(x, y, 343, 50), "children": [
        {"id": i + "r", "type": "RECTANGLE", "name": "Rectangle 1", "absoluteBoundingBox": bb(x, y, 343, 50), "cornerRadius": 5, "fills": [{"type": "SOLID", "color": orange}]},
        txt(i + "t", label, cream, 16, x, y + 15), {"id": i + "i", "type": "RECTANGLE", "name": "ChatGPT Image 1", "absoluteBoundingBox": bb(x + 90, y + 10, 30, 30), "fills": [{"type": "IMAGE", "imageRef": "abc123"}]}]}
    inst = lambda i, x, y: {"id": i, "type": "INSTANCE", "name": "Card", "componentId": "1:11", "absoluteBoundingBox": bb(x, y, 150, 100), "children": [txt(i + "t", "Walk 1k", orange, 14, x, y)]}
    screen = lambda i, name, k: {"id": i, "type": "FRAME", "name": name, "absoluteBoundingBox": bb(k * 500, 0, 393, 852), "fills": [{"type": "SOLID", "color": cream}],
                                 "children": [txt(i + ":h", "Hello", orange, 30, k * 500, 100), btn(i + ":b1", "Email", k * 500 + 25, 200), btn(i + ":b2", "Google", k * 500 + 25, 260), inst(i + ":c", k * 500, 400)],
                                 "interactions": [{"trigger": {"type": "ON_CLICK"}, "actions": [{"destinationId": "9:2"}]}] if i == "9:1" else []}
    comp_set = {"id": "1:10", "type": "COMPONENT_SET", "name": "Component 11", "absoluteBoundingBox": bb(0, -400, 320, 120),
                "componentPropertyDefinitions": {"State#1": {"type": "VARIANT", "defaultValue": "on", "variantOptions": ["on", "off"]}},
                "children": [{"id": "1:11", "type": "COMPONENT", "name": "State=on", "absoluteBoundingBox": bb(0, -400, 150, 100), "fills": [{"type": "SOLID", "color": gray}], "children": [txt("1:11t", "Walk", orange, 14, 0, -400)]},
                             {"id": "1:12", "type": "COMPONENT", "name": "State=off", "absoluteBoundingBox": bb(170, -400, 150, 100), "children": []}]}
    dup = {"id": "1:20", "type": "COMPONENT", "name": "Walk", "absoluteBoundingBox": bb(400, -400, 50, 50)}
    dup2 = {"id": "1:21", "type": "COMPONENT", "name": "Walk", "absoluteBoundingBox": bb(500, -400, 50, 50), "children": [txt("1:21t", "3k", orange, 12, 500, -400)]}
    s3 = screen("9:3", "Join", 2); s3["children"].append(txt("9:3:x", "extra", gray, 12, 1000, 600))
    s4 = screen("9:4", "Reset", 3); s4["children"] += [txt("9:4:x", "a", gray, 12, 1500, 600), txt("9:4:y", "b", gray, 12, 1500, 640)]
    # Image crops: two leaf nodes showing part of a sheet (sheet99) (same piece -> one kind) · one piece with children so it is not rendered (rectangle only) · one STRETCH used whole
    crop = lambda i, x, y, w, h, t: {"id": i, "type": "RECTANGLE", "name": "shoe", "absoluteBoundingBox": bb(x, y, w, h), "fills": [{"type": "IMAGE", "imageRef": "sheet99", "scaleMode": "STRETCH", "imageTransform": t}]}
    piece = [[0.13, 0, 0.4], [0, 0.14, 0.02]]
    s3["children"].append(crop("9:3:p", 1000, 650, 32, 26, piece))
    s4["children"] += [crop("9:4:p", 1500, 650, 32, 26, piece),
                       {"id": "9:4:q", "type": "FRAME", "name": "badge", "absoluteBoundingBox": bb(1500, 700, 60, 60), "fills": [{"type": "IMAGE", "imageRef": "sheet99", "scaleMode": "STRETCH", "imageTransform": [[0.2, 0, 0.1], [0, 0.2, 0.5]]}],
                        "children": [txt("9:4:qt", "NEW", cream, 10, 1500, 720)]},
                       {"id": "9:4:w", "type": "RECTANGLE", "name": "whole", "absoluteBoundingBox": bb(1500, 780, 40, 40), "fills": [{"type": "IMAGE", "imageRef": "abc123", "scaleMode": "STRETCH", "imageTransform": [[1, 0, 0], [0, 1, 0]]}]}]
    flow = [{"id": "5:1", "type": "SHAPE_WITH_TEXT", "name": "Permission granted?", "characters": "Permission granted?", "shapeType": "DIAMOND"},
            {"id": "5:2", "type": "SHAPE_WITH_TEXT", "name": "Sync", "characters": "Sync steps", "shapeType": "SQUARE"},
            {"id": "5:3", "type": "CONNECTOR", "name": "Yes", "characters": "Yes", "connectorStart": {"endpointNodeId": "5:1"}, "connectorEnd": {"endpointNodeId": "5:2"}},
            {"id": "5:4", "type": "CONNECTOR", "name": "c", "characters": "", "connectorStart": {"endpointNodeId": "5:2"}, "connectorEnd": {"endpointNodeId": "9:1"}}]
    page = {"id": "0:1", "type": "CANVAS", "name": "Sign-up", "children": [comp_set, dup, dup2, screen("9:1", "Login", 0), screen("9:2", "Login", 1), s3, s4] + flow}
    # the same set copied onto another page — must fold into one
    copy = json.loads(json.dumps(comp_set).replace('"1:1', '"7:1'))
    page2 = {"id": "0:2", "type": "CANVAS", "name": "Library copy", "children": [copy]}
    return {"name": "Fixture", "version": "1", "lastModified": "2026-11-03", "document": {"id": "0:0", "type": "DOCUMENT", "children": [page, page2]},
            "components": {"1:11": {"key": "k11", "name": "State=on", "componentSetId": "1:10"}, "1:12": {"key": "k12", "name": "State=off", "componentSetId": "1:10"},
                           "1:20": {"key": "k20", "name": "Walk"}, "1:21": {"key": "k21", "name": "Walk"}},
            "componentSets": {"1:10": {"key": "kset", "name": "Component 11"}, "7:10": {"key": "kcopy", "name": "Component 11"}}, "_source": {"via": "rest", "url": "fixture"}}


def conflict_fixture(kind="main"):
    """Input-conflict fixture (anonymous) — shapes seen in real designs, rebuilt with neutral names and text.
    a) Account (+2 copies: the same name · "(2)"): a phone number with the prefix box and the input box drawn apart (flag image + arrow image, floating label) · Signup: one box with number + arrow instance + inner label
    b) Checkout: label above + fixed prefix · Help: a fixed prefix with a different label (Mobile number)  c) Password: masking + toggle (Account) <-> plain text (Signup) · Email has the same structure everywhere
    d) Settings: every shape that is not an input (section title · chip · filled button · centre-text outline button · title + subtitle selection card) and the English phrases 'Personal Data' · 'Data Connection'
    e) Mixed: English phrases + short labels of a second language · Switcher: a list of language names · Brand: one word · a brand. kind='many' has 14 structure-conflict rows (to test the cap), 'none' is a bundle with no conflicts."""
    bb = lambda x, y, w, h: {"x": x, "y": y, "width": w, "height": h}
    C = {"r": .9, "g": .9, "b": .9, "a": 1}
    n_id = [0]
    def nid():
        n_id[0] += 1; return f"9:{n_id[0]}"
    def T(s, x, y, w=120, size=14, align="LEFT", h=20):
        return {"id": nid(), "type": "TEXT", "name": s, "characters": s, "absoluteBoundingBox": bb(x, y, w, h), "fills": [{"type": "SOLID", "color": C}],
                "style": {"fontFamily": "Inter", "fontWeight": 400, "fontSize": size, "lineHeightPx": h, "textAlignHorizontal": align}}
    def R(x, y, w, h, name="Rectangle 1", stroke=True, fill="SOLID", typ="RECTANGLE", kids=None):
        n = {"id": nid(), "type": typ, "name": name, "absoluteBoundingBox": bb(x, y, w, h), "fills": [{"type": fill, "color": C}]}
        if stroke: n["strokes"] = [{"type": "SOLID", "color": C}]
        if kids: n["children"] = kids
        return n
    def G(name, kids, typ="GROUP"):
        return {"id": nid(), "type": typ, "name": name, "absoluteBoundingBox": bb(0, 0, 1, 1), "children": kids}
    label_above = lambda s, x, y: T(s, x, y - 24, 160)
    def field_above(label, value, x, y, extra=None, align="LEFT"):   # label above + bordered box
        return [label_above(label, x, y), R(x, y, 300, 48), T(value, x + 12, y + 14, 200, align=align)] + (extra or [])
    def phone_split(x, y):   # prefix box (flag image + arrow image + number) + input box (floating label + value)
        return [G("Group a", [R(x, y, 117, 62), G("Group b", [T("+1", x + 70, y + 20, 33), R(x + 8, y + 14, 47, 34, "Image 1", False, "IMAGE"), R(x + 56, y + 30, 18, 11, "Image 2", False, "IMAGE")])]),
                G("Group c", [R(x + 123, y, 220, 62), T("Phone number *", x + 131, y + 8, 150, 12, h=15), T("555 010 1234", x + 131, y + 28, 150, 16)])]
    def phone_single(x, y):   # one box: number + arrow instance + divider + inner label
        return [R(x, y, 343, 50), T("+1", x + 14, y + 14, 30), {"id": nid(), "type": "FRAME", "name": "chevron-down", "absoluteBoundingBox": bb(x + 44, y + 18, 13, 14), "children": [{"id": nid(), "type": "VECTOR", "name": "Vector", "absoluteBoundingBox": bb(x + 45, y + 22, 10, 4)}]},
                {"id": nid(), "type": "LINE", "name": "Line", "absoluteBoundingBox": bb(x + 66, y + 10, 0, 30), "strokes": [{"type": "SOLID", "color": C}]}, T("Phone number", x + 80, y + 14, 200)]
    def phone_fixed(label, code, x, y):
        return [label_above(label, x, y), R(x, y, 300, 48), T(code, x + 12, y + 14, 30), T("555 010 1234", x + 56, y + 14, 150)]
    email = lambda x, y: field_above("Email", "name@mail.com", x, y)
    def password(x, y, masked):
        return field_above("Password", "●●●●●●●●" if masked else "plain secret", x, y,
                           [{"id": nid(), "type": "FRAME", "name": "eye-off", "absoluteBoundingBox": bb(x + 268, y + 14, 20, 20)}] if masked else None)
    nodes_of = {
        "Account": lambda: phone_split(20, 120) + email(20, 260) + password(20, 340, True),
        "Signup": lambda: phone_single(20, 120) + email(20, 260) + password(20, 340, False),
        "Checkout": lambda: phone_fixed("Phone number *", "+1", 20, 120) + email(20, 260),
        "Help": lambda: phone_fixed("Mobile number", "+44", 20, 120) + email(20, 260),
        "Settings": lambda: [T("Personal Data", 20, 40, 200, 18), T("Data Connection", 20, 70, 200), T("Please enter your name", 20, 100, 200), T("Confirm password", 20, 130, 200), T("Forgot password", 20, 160, 200),
                             R(20, 200, 60, 30, "Chip", False), T("Wood", 28, 205, 40),
                             R(20, 250, 343, 50, "Rectangle 2", False), T("Continue", 20, 265, 343, align="CENTER"),
                             T("Danger zone", 20, 330, 200), R(20, 360, 343, 44), T("Cancel", 20, 374, 343, align="CENTER"),
                             R(20, 430, 300, 70), T("Premium plan", 32, 440, 200, 16), T("Billed monthly", 32, 466, 200, 12)],
        "Mixed": lambda: [T(s, 20, 100 + 40 * i, 240) for i, s in enumerate(["Please enter your name", "Confirm password", "Forgot password", "Create account", "Masuk", "Daftar", "Simpan"])],
        "Switcher": lambda: [T(s, 20, 100 + 40 * i, 240) for i, s in enumerate(["Please enter your name", "Confirm password", "Forgot password", "Create account", "한국어", "일본어"])],
        "Brand": lambda: [T(s, 20, 100 + 40 * i) for i, s in enumerate(["Nama lengkap", "Nomor telepon", "Kata sandi", "Google", "Instagram", "Acme", "Login"])],
    }
    order = [("Account", 0), ("Account", 1), ("Account (2)", 2), ("Signup", 3), ("Checkout", 4), ("Help", 5), ("Settings", 6), ("Mixed", 7), ("Switcher", 8), ("Brand", 9)]
    if kind == "none": order = [("Checkout", 0), ("Help", 1)]
    def shift(nodes, k):
        def mv(n):
            n["absoluteBoundingBox"]["x"] += k * 500
            for c in n.get("children") or []: mv(c)
        for n in nodes: mv(n)
        return nodes
    scr = []
    for i, (name, k) in enumerate(order):
        if kind == "many":
            fields = []
            for j in range(14):
                fields += [label_above(f"Item {chr(97 + j) * 3}", 20, 100 + j * 80), R(20, 100 + j * 80, 300, 48)] + ([T("●●●●●●●●", 32, 114 + j * 80, 200)] if i == 1 else [T("plain value", 32, 114 + j * 80, 200)])
            kids = fields
            name = ("Alpha", "Beta")[i] if i < 2 else None
            if name is None: continue
        else:
            kids = nodes_of[name.split(" (")[0]]()
        kids = [x for x in kids]
        if name.startswith("Mixed") is False and kind == "main" and name in ("Account", "Account (2)") and k == 1: kids = [x for x in kids]
        scr.append({"id": f"1:{i + 1}", "type": "FRAME", "name": name, "absoluteBoundingBox": bb(k * 500, 0, 393, 852), "fills": [{"type": "SOLID", "color": C}], "children": shift(kids, k)})
    page = {"id": "0:1", "type": "CANVAS", "name": "Auth", "children": scr}
    return {"name": "Conflicts", "version": "1", "lastModified": "2026-12-11", "document": {"id": "0:0", "type": "DOCUMENT", "children": [page]}, "components": {}, "componentSets": {}, "_source": {"via": "rest", "url": "fixture"}}


def self_test():
    ok = bad = 0
    def expect(name, cond, detail=""):
        nonlocal ok, bad
        if cond: ok += 1; print(f"  ✓ {name}")
        else: bad += 1; print(f"  ✗ {name} {detail}")
    import io, contextlib
    def run(fn, out):
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(buf):
            rc = fn(argparse.Namespace(out=out))
        return rc, buf.getvalue()
    with tempfile.TemporaryDirectory() as t:
        os.makedirs(os.path.join(t, "raw")); json.dump(fixture(), open(os.path.join(t, "raw", "file.json"), "w"))
        rc, _ = run(cmd_build, t)
        expect("build exit 0", rc == 0)
        m = json.load(open(os.path.join(t, "manifest.json")))
        expect("4 screens · 3 components (1 set + 2 singles)", len(m["screens"]) == 4 and len(m["components"]) == 3, f"{len(m['screens'])}/{len(m['components'])}")
        expect("a copy of the same set on another page folds into one", "kcopy" in (next(c for c in m["components"] if c["key"] == "kset").get("mergedKeys") or []))
        expect("instance usages merge into the set", next(c for c in m["components"] if c["key"] == "kset")["uses"].__len__() == 4)
        cand = [c for c in m["candidates"] if c["count"] >= 8]
        expect("a repeated non-component button is picked up as a candidate", len(cand) == 1 and cand[0]["hint"] == "", json.dumps(m["candidates"])[:200])
        expect("screens with the same structure are grouped as siblings", "Other states of the same structure" in open(os.path.join(t, m["screens"][0]["file"])).read())
        fd = open(os.path.join(t, "flows", "sign-up.md")).read() if os.path.exists(os.path.join(t, "flows", "sign-up.md")) else ""
        expect("flowchart: branch label and screen endpoint remain in the doc", '{"Permission granted?"}' in fd and "|Yes|" in fd and "[Login](../screens/sign-up/" in fd, fd[:300])
        expect("flows resolve to screen links", "[Login](../../screens/sign-up/login-9-2.md)" in open(os.path.join(t, m["screens"][0]["file"])).read())
        # State with planted defects: no name · duplicate · undecided candidate · no preview · no image → must fail for each reason
        rc, outp = run(cmd_check, t)
        for code in ("COMP-NAME", "CAND-UNDECIDED", "SCREEN-PREVIEW", "IMG-MISSING", "TOKEN-NAME", "COMP-PREVIEW", "CROP-MISSING", "LIVE-UNDECIDED"):
            expect(f"check fails with {code}", rc == 1 and code in outp)
        # Fixed state: filling in aliases and assets must pass
        tk = json.load(open(os.path.join(t, "tokens.json")))
        names = {k: {x["value"]: f"{k}/{i}" for i, x in enumerate(tk[k]["tokens"])} for k in ("color", "text-color", "font", "radius", "spacing", "shadow", "stroke", "gradient")}
        json.dump({"components": {"1:10": {"name": "MissionCard", "purpose": "Mission card"}, "1:20": {"name": "WalkBadge", "purpose": "x"}, "1:21": {"name": "WalkBadgeLarge", "purpose": "x"}},
                   "candidates": {cand[0]["sig"]: {"name": "SocialLoginButton", "purpose": "Social login"}} | {c["sig"]: {"reject": "coincidence"} for c in m["candidates"] if c is not cand[0]},
                   "tokens": names, "images": {"abc123": "google-logo"}, "live": {}}, open(os.path.join(t, "aliases.json"), "w"))
        for d, ids in (("screens", ["9-1", "9-2", "9-3", "9-4"]), ("components", ["1-11", "1-12", "1-20", "1-21"]), ("images", ["abc123", "sheet99"])):
            os.makedirs(os.path.join(t, "assets", d), exist_ok=True)
            for i in ids: open(os.path.join(t, "assets", d, i + ".png"), "wb").write(b"\x89PNG")
        # Crops: a render target (leaf node) must have a file, and a crop that stays rectangle-only (it has children) must pass without one
        rc, _ = run(cmd_build, t)
        cm = json.load(open(os.path.join(t, "manifest.json")))["crops"]
        leaf = next((c for c in cm if c["renderNode"]), None); rect_only = next((c for c in cm if not c["renderNode"]), None)
        expect("2 crops: the same piece in two places folds into one kind, and a node with children is not a render target", len(cm) == 2 and leaf and leaf["uses"] == 2 and rect_only and rect_only["uses"] == 1, json.dumps(cm)[:300])
        expect("a STRETCH used whole (1:1 transform) is not a crop", all("9:4:w" not in c["nodes"] for c in cm))
        os.makedirs(os.path.join(t, "assets", "images", "crops"), exist_ok=True)
        open(os.path.join(t, "assets", "images", "crops", leaf["key"] + ".png"), "wb").write(b"\x89PNG")
        rc, _ = run(cmd_build, t)
        rc, outp = run(cmd_check, t)
        expect("check passes once aliases and assets are filled in", rc == 0, outp[-400:])
        expect("a crop with no name is a warning (not a block)", "CROP-NAME" in outp)
        d3 = open(os.path.join(t, json.load(open(os.path.join(t, "manifest.json")))["screens"][2]["file"])).read()
        d4 = open(os.path.join(t, json.load(open(os.path.join(t, "manifest.json")))["screens"][3]["file"])).read()
        expect("a crop line points at the crop file and mentions the sheet only as reference", f"image-crop assets/images/crops/{leaf['key']}.png" in d3 and "assets/images/sheet99.png is for reference only" in d3, d3[-500:])
        expect("a line with no crop file writes the rectangle", "piece x=10% y=50% w=20% h=20%" in d4 and "image-crop" in d4, d4[-700:])
        expect("a whole-image line is as before", "image assets/images/abc123.png (stretch)" in d4)
        expect("README tells you to use the crop as it is", "image-crop" in open(os.path.join(t, "README.md")).read() and "do not draw the whole sheet" in open(os.path.join(t, "README.md")).read().lower())
        # Delete the crop file (a collection miss) and it must fail with exactly that one defect
        os.remove(os.path.join(t, "assets", "images", "crops", leaf["key"] + ".png"))
        run(cmd_build, t); rc, outp = run(cmd_check, t)
        expect("without the crop render it fails with CROP-MISSING alone", rc == 1 and "CROP-MISSING" in outp and "check failed — CROP-MISSING 1" in outp, outp[-300:])
        open(os.path.join(t, "assets", "images", "crops", leaf["key"] + ".png"), "wb").write(b"\x89PNG")
        run(cmd_build, t)
        # A source with no crops is built and passes exactly as before (backward compatible)
        with tempfile.TemporaryDirectory() as t0:
            os.makedirs(os.path.join(t0, "raw")); fx = json.dumps(fixture())
            fx = json.loads(fx)
            def strip(n):
                for q in n.get("fills") or []: q.pop("imageTransform", None)
                for ch in n.get("children") or []: strip(ch)
            strip(fx["document"]); json.dump(fx, open(os.path.join(t0, "raw", "file.json"), "w"))
            run(cmd_build, t0); m0 = json.load(open(os.path.join(t0, "manifest.json")))
            expect("source with no crops: crops is empty and the README has no crop section", m0["crops"] == [] and "image-crop" not in open(os.path.join(t0, "README.md")).read() and "Image crops" not in open(os.path.join(t0, "README.md")).read())
        expect("an adopted candidate is linked in the screen doc", "SocialLoginButton" in open(os.path.join(t, json.load(open(os.path.join(t, "manifest.json")))["screens"][0]["file"])).read())
        # Live areas: the picture is not pointed at as an asset line (image …) and is exported through manifest.live — conformance.sh assets reads it
        al = json.load(open(os.path.join(t, "aliases.json"))); al["live"] = {"abc123": "camera"}; json.dump(al, open(os.path.join(t, "aliases.json"), "w"))
        run(cmd_build, t); rc, outp = run(cmd_check, t); ml = json.load(open(os.path.join(t, "manifest.json")))
        dl = open(os.path.join(t, ml["screens"][3]["file"])).read()
        expect("live area: the screen doc says it is an example picture and does not point at it as an asset line", rc == 0 and "**live area: camera**" in dl and not re.search(r"(^|[^-A-Za-z])image assets/images/abc123", dl), outp[-200:])
        expect("live area: manifest.live keeps the file and what it is", [(x["file"], x["what"]) for x in ml["live"]] == [("assets/images/abc123.png", "camera")], json.dumps(ml["live"]))
        al["live"] = {"sheet99": "map"}; json.dump(al, open(os.path.join(t, "aliases.json"), "w")); run(cmd_build, t)
        ml = json.load(open(os.path.join(t, "manifest.json")))["live"]
        expect("live area: naming the sheet makes its crop files example pictures too", any("/crops/" in x["file"] for x in ml) and any(x["file"].endswith("sheet99.png") for x in ml), json.dumps(ml))
        # A planted duplicate name must fail with COMP-DUP
        al = json.load(open(os.path.join(t, "aliases.json"))); al["components"]["1:21"]["name"] = "WalkBadge"; json.dump(al, open(os.path.join(t, "aliases.json"), "w"))
        run(cmd_build, t); rc, outp = run(cmd_check, t)
        expect("a duplicate alias fails with COMP-DUP", rc == 1 and "COMP-DUP" in outp)
    # Same name · size vector icons are different icons if the colors actually painted differ (an overridden color is not merged into the first color)
    def dots(rgb):
        return {"type": "GROUP", "name": "Slide progress", "absoluteBoundingBox": {"width": 31, "height": 7},
                "children": [{"type": "ELLIPSE", "fills": [{"type": "SOLID", "color": dict(zip("rgba", rgb + (1,)))}]},
                             {"type": "ELLIPSE", "fills": [{"type": "SOLID", "color": {"r": .85, "g": .85, "b": .85, "a": 1}}]}]}
    expect("icon key: different colors differ", icon_key(dots((1, .4, .08))) != icon_key(dots((.66, .85, .36))))
    expect("icon key: the same colors are the same", icon_key(dots((1, .4, .08))) == icon_key(dots((1, .4, .08))))
    hidden = dots((1, .4, .08)); hidden["children"].append({"type": "ELLIPSE", "visible": False, "fills": [{"type": "SOLID", "color": {"r": 0, "g": 0, "b": 1, "a": 1}}]})
    expect("icon key: the color of a hidden child is not counted", icon_key(hidden) == icon_key(dots((1, .4, .08))))
    # Input conflicts table — detection (each for its intended reason) · non-detection · folding · stable id · cap · zero rows
    def build_fixture(kind):
        d = tempfile.mkdtemp()
        os.makedirs(os.path.join(d, "raw")); json.dump(conflict_fixture(kind), open(os.path.join(d, "raw", "file.json"), "w"))
        rc, _ = run(cmd_build, d)
        return d, rc, json.load(open(os.path.join(d, "manifest.json")))["conflicts"]
    tc, rc, cf = build_fixture("main")
    try:
        rows = {r["label"]: r for r in cf["inputs"]}
        pr = next((r for r in cf["inputs"] if r["label"].lower().startswith("phone number")), None)
        descs = {d["desc"].split(" · ")[0]: d for d in pr["descriptions"]} if pr else {}
        expect("input conflict: a prefix box drawn apart (flag + arrow images) · one box (number + arrow instance) are a picker, a fixed number is a fixed prefix, so they split into one row",
               rc == 0 and pr and set(descs) == {"country select + input", "fixed prefix + input"} and descs["country select + input"]["count"] == 2 and descs["fixed prefix + input"]["count"] == 2, json.dumps(cf["inputs"], ensure_ascii=False)[:500])
        expect("input conflict: copies (the same name · \"(2)\") are one screen — 4 folded screens, each screen name only once per row", pr and pr["screenCount"] == 4 and len(set(pr["screens"])) == len(pr["screens"]) and "Account (2)" not in pr["screens"], json.dumps(pr, ensure_ascii=False)[:300] if pr else "")
        expect("input conflict: even with different labels (Phone number <-> Mobile number), if both have a prefix number and the words overlap it is the same input", pr and "Help" in pr["screens"] and "Checkout" in pr["screens"])
        expect("input conflict: the recommendation is the description with the most function (country select)", pr and pr["recommend"].startswith("country select + input"))
        pw = rows.get("Password")
        expect("input conflict: masking + toggle <-> plain text is one row and the reason is masking · toggle (not the prefix)", pw and {d["desc"] for d in pw["descriptions"]} == {"no prefix · masked · show/hide toggle", "no prefix"}, json.dumps(pw, ensure_ascii=False)[:300] if pw else "")
        expect("input conflict: an input with the same structure (Email) is not a row, and there are only two rows", "Email" not in rows and len(cf["inputs"]) == 2, str(list(rows)))
        by_screen = {s["name"]: s for s in []}
        wl, have = word_lang_table()
        doc = conflict_fixture("main")
        st = next(c for c in doc["document"]["children"][0]["children"] if c["name"] == "Settings")
        expect("input recognition: a section title · chip · filled button · centre-text outline button · title + subtitle card is not an input (no input signal)", screen_inputs(st) == [], str(screen_inputs(st)))
        sg = {c["name"]: c for c in doc["document"]["children"][0]["children"]}
        si = screen_inputs(sg["Account"])
        expect("input recognition: a label is a property — a prefix box · floating label · label-above input are all recognised (the prefix box is not counted separately)", sorted(i["label"] for i in si) == ["Email", "Password", "Phone number *"], str([i["label"] for i in si]))
        # An input with only a placeholder (no label) is an input too
        ph = {"id": "8:1", "type": "FRAME", "name": "P", "absoluteBoundingBox": {"x": 0, "y": 0, "width": 393, "height": 852}, "children": [
            {"id": "8:2", "type": "RECTANGLE", "name": "Rectangle 9", "absoluteBoundingBox": {"x": 20, "y": 100, "width": 300, "height": 48}, "strokes": [{"type": "SOLID", "color": {"r": 0, "g": 0, "b": 0, "a": 1}}], "fills": []},
            {"id": "8:3", "type": "TEXT", "name": "t", "characters": "Search here", "absoluteBoundingBox": {"x": 32, "y": 114, "width": 150, "height": 20}, "style": {"fontSize": 14, "textAlignHorizontal": "LEFT"}}]}
        tf = json.loads(json.dumps(ph)); tf["children"][0].update({"name": "Text Field", "strokes": [], "fills": [{"type": "SOLID", "color": {"r": .9, "g": .9, "b": .9, "a": 1}}]})
        un = json.loads(json.dumps(tf)); un["children"][0]["name"] = "Rectangle 5"
        expect("input recognition: with a name token (Text Field) a box with only a fill is an input, and with no name the shape alone is not an input", len(screen_inputs(tf)) == 1 and screen_inputs(un) == [], str(screen_inputs(tf)))
        expect("input recognition: an input with a placeholder and no label counts as an input", [i["label"] for i in screen_inputs(ph)] == ["Search here"], str(screen_inputs(ph)))
        expect("language mix: if the matched words are less than half the words of the phrase it is undecided", phrase_evidence("Data Connection Settings", wl) is None)
        expect("language mix: only Mixed is detected — the reason is the short labels of a second language (Masuk · Daftar · Simpan)", [m["screen"] for m in cf["language"]] == ["Mixed"] and cf["language"][0]["base"] == "en" and sorted(cf["language"][0]["mixed"]) == ["id"] and len(cf["language"][0]["mixed"]["id"]) == 3, json.dumps(cf["language"], ensure_ascii=False)[:300])
        sws = ["Please enter your name", "Confirm password", "Forgot password", "Create account", "한국어", "일본어"]
        expect("language mix: the language names a picker lists are not counted (proved with an input that is caught as a mix when there is no list)", lang_mix(sws, wl, ()) is not None and lang_mix(sws, wl, lang_names()) is None)
        expect("language mix: 'Personal Data' · 'Data Connection' (English, one word in another language's list) are not counted as another language", phrase_lang("Personal Data", wl) is None and phrase_lang("Data Connection", wl) is None and
               lang_mix(["Please enter your name", "Confirm password", "Forgot password", "Personal Data", "Data Connection"], wl, ()) is None)
        expect("language mix: one word · a brand (Google · Instagram · Acme · Login) is not counted", "Brand" not in [m["screen"] for m in cf["language"]] and "Settings" not in [m["screen"] for m in cf["language"]])
        expect("language mix: weak evidence (half the words) is counted only if the same language has a strong phrase", lang_mix(["Please enter your name", "Confirm password", "Forgot password", "Nama Kamu", "Nomor Ponsel"], wl, ()) is None
               and lang_mix(["Please enter your name", "Confirm password", "Forgot password", "Create account", "Masuk", "Nama Kamu"], wl, ()) is not None)
        ids = [r["id"] for r in cf["inputs"]] + [r["id"] for r in cf["language"]]
        expect("stable id: every row is CF-<4 hex digits> and unique within the bundle", ids and all(re.fullmatch(r"CF-[0-9a-f]{4}", i) for i in ids) and len(set(ids)) == len(ids), str(ids))
        cmd = open(os.path.join(tc, "conflicts.md")).read(); rdm = open(os.path.join(tc, "README.md")).read()
        expect("stable id: the first cell of the conflicts.md table is the same id", all(f"| {i} |" in cmd for i in ids))
        expect("conflicts.md says it is used as the PRD's conflict / question candidates and the README points at it", "the PRD's conflict / question candidates" in cmd and "conflicts.md" in rdm and "This table is the PRD's conflict / question candidates" in rdm)
        tc2, _, cf2 = build_fixture("main")
        expect("stable id: the same input gets the same id when rebuilt (deterministic)", [r["id"] for r in cf2["inputs"]] + [r["id"] for r in cf2["language"]] == ids)
        shutil.rmtree(tc2, ignore_errors=True)
        many = cf_assign([{"key": f"k{i}"} for i in range(3000)], "input", lambda r: r["key"])
        expect("stable id: even when 3000 are assigned, collisions grow a suffix and stay unique (format kept)", len({r["id"] for r in many}) == 3000 and all(re.fullmatch(r"CF-[0-9a-f]{4}", r["id"]) for r in many))
        wl2, have2 = word_lang_table()
        expect("the language judgment reads LANG_WORDS of ui-probe (no copy)", have2 and wl2.get("kata") == "id" and wl2.get("password") == "en")
        expect("script judgment (Hangul · kana · Cyrillic)", phrase_lang("전화번호", wl) == "ko" and phrase_lang("ログイン", wl) == "ja" and phrase_lang("Пароль", wl) == "ru" and phrase_lang("Google", wl) is None)
    finally:
        shutil.rmtree(tc, ignore_errors=True)
    tm, rcm, cfm = build_fixture("many")
    try:
        mdm = open(os.path.join(tm, "conflicts.md")).read()
        expect("cap: of 14 structure conflicts only 12 rows are carried with \"and 2 more\", and manifest keeps the cut count too", rcm == 0 and len(cfm["inputs"]) == 12 and cfm["inputsMore"] == 2 and "and 2 more" in mdm, f"{len(cfm['inputs'])} {cfm.get('inputsMore')}")
    finally:
        shutil.rmtree(tm, ignore_errors=True)
    tn, rcn, cfn = build_fixture("none")
    try:
        mdn = open(os.path.join(tn, "conflicts.md")).read()
        expect("zero rows: with no conflicts conflicts.md is a one-line note and the PRD step does not read further", rcn == 0 and cfn["inputs"] == [] and cfn["language"] == [] and len(mdn.encode("utf-8")) < 300 and "does not need to read" in mdn, mdn)
    finally:
        shutil.rmtree(tn, ignore_errors=True)
    with tempfile.TemporaryDirectory() as t:
        rc, _ = run(cmd_check, t)
        expect("check before build cannot decide (2)", rc == 2)
    # drawn look of library parts: two places with the same look are one picture · different clothes are separate · icon size and parts inside the outer part are not fetched
    with tempfile.TemporaryDirectory() as t:
        fx = fixture(); bbx = lambda x, y, w, h: {"x": x, "y": y, "width": w, "height": h}
        av = lambda i, x, ref, kids=(): {"id": i, "type": "INSTANCE", "name": "HaniAvatar", "componentId": "13:1", "absoluteBoundingBox": bbx(x, 500, 120, 160),
                                         "children": [{"id": i + "b", "type": "RECTANGLE", "name": "body", "absoluteBoundingBox": bbx(x, 500, 120, 160), "fills": [{"type": "IMAGE", "imageRef": ref}]}] + list(kids)}
        ic = lambda i, x: {"id": i, "type": "INSTANCE", "name": "star", "componentId": "13:2", "absoluteBoundingBox": bbx(x, 700, 24, 24), "children": []}
        scr = {c["id"]: c for c in fx["document"]["children"][0]["children"] if c["id"].startswith("9:")}
        scr["9:1"]["children"] += [av("9:1:av", 0, "sit", [ic("9:1:avi", 10)]), ic("9:1:ic", 0)]
        scr["9:2"]["children"].append(av("9:2:av", 500, "sit", [ic("9:2:avi", 510)]))
        scr["9:3"]["children"].append(av("9:3:av", 1000, "sit-overalls"))
        fx["components"].update({"13:1": {"key": "kav", "name": "Property 1=Sit hani", "remote": True}, "13:2": {"key": "kic", "name": "star", "remote": True}})
        looks = library_looks(fx["document"], fx["components"])
        expect("library part looks: the same look is one picture · different clothes separate · icon size and inner parts excluded", sorted(looks.values()) == ["9:1:av", "9:3:av"], json.dumps(looks))
        os.makedirs(os.path.join(t, "raw")); json.dump(fx, open(os.path.join(t, "raw", "file.json"), "w"))
        json.dump({"libraryLooks": looks}, open(os.path.join(t, "raw", "fetch-report.json"), "w"))
        os.makedirs(os.path.join(t, "assets", "instances")); open(os.path.join(t, "assets", "instances", "9-3-av.png"), "wb").write(b"png")
        rc, _ = run(cmd_build, t)
        ml = json.load(open(os.path.join(t, "manifest.json")))
        doc_of = lambda sid: open(os.path.join(t, next(x["file"] for x in ml["screens"] if x["id"] == sid))).read()
        l3 = next((ln for ln in doc_of("9:3").splitlines() if "`9:3:av`" in ln), "")
        l1 = next((ln for ln in doc_of("9:1").splitlines() if "`9:1:av`" in ln), "")
        expect("the screen line points at that place's look picture", rc == 0 and "drawn look** assets/instances/9-3-av.png" in l3, l3)
        expect("a look that was not fetched gets no invented path", "drawn look" not in l1, l1)
        ui = {"id": "9:4:nav", "type": "INSTANCE", "name": "Nav bar", "componentId": "13:3", "absoluteBoundingBox": bbx(1500, 780, 382, 77),
              "children": [{"id": "9:4:navt", "type": "TEXT", "name": "Home", "characters": "Home", "absoluteBoundingBox": bbx(1510, 790, 40, 12)}]}
        fx["components"]["13:3"] = {"key": "knav", "name": "Nav bar - Home", "remote": True}
        scr["9:4"]["children"].append(ui); json.dump(fx, open(os.path.join(t, "raw", "file.json"), "w"))
        lk = library_looks(fx["document"], fx["components"]); json.dump({"libraryLooks": lk}, open(os.path.join(t, "raw", "fetch-report.json"), "w"))
        open(os.path.join(t, "assets", "instances", "9-4-nav.png"), "wb").write(b"png"); run(cmd_build, t)
        ml = json.load(open(os.path.join(t, "manifest.json")))
        l4 = next((ln for ln in doc_of("9:4").splitlines() if "`9:4:nav`" in ln), "")
        expect("a part with text is not a picture but a reference look — built in code", "**reference look** assets/instances/9-4-nav.png" in l4 and "drawn look" not in l4, l4)
        expect("a picture part without text is a drawn look used as is", "**drawn look** assets/instances/9-3-av.png" in next((ln for ln in doc_of("9:3").splitlines() if "`9:3:av`" in ln), ""))
        json.dump({"libraryLooks": looks}, open(os.path.join(t, "raw", "fetch-report.json"), "w")); os.remove(os.path.join(t, "assets", "instances", "9-4-nav.png"))
        scr["9:4"]["children"].remove(ui); del fx["components"]["13:3"]; json.dump(fx, open(os.path.join(t, "raw", "file.json"), "w")); run(cmd_build, t)
        expect("a look that was not fetched says so on its line", "no look picture" in l1 and "no look picture" not in l3, l1)
        _, co = run(cmd_check, t)
        expect("check catches the missing look as LOOK-MISSING (1 · example place)", "LOOK-MISSING 1 library part look(s)" in co and "`9:1:av`" in co, co[-600:])
        open(os.path.join(t, "assets", "instances", "9-1-av.png"), "wb").write(b"png")
        _, co = run(cmd_check, t)
        expect("a fully fetched bundle has no LOOK-MISSING", "LOOK-MISSING" not in co, co[-600:])
        json.dump({}, open(os.path.join(t, "raw", "fetch-report.json"), "w"))
        _, co = run(cmd_check, t)
        expect("a bundle an older extractor fetched (no look list) is all LOOK-MISSING", "LOOK-MISSING 2 library part look(s)" in co, co[-600:])
    print(f"\nself-test: pass {ok} · fail {bad}")
    return 1 if bad else 0


def main():
    if "--self-test" in sys.argv:
        sys.exit(self_test())
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sp = ap.add_subparsers(dest="cmd", required=True)
    p = sp.add_parser("probe"); p.add_argument("--url", required=True)
    p = sp.add_parser("fetch"); p.add_argument("--url", required=True); p.add_argument("--out", required=True); p.add_argument("--pages")
    p.add_argument("--resume", action="store_true", help="do not re-download raw/file.json, and skip assets already on disk")
    p = sp.add_parser("fetch-urls"); p.add_argument("--list", required=True); p.add_argument("--out", required=True)
    for c in ("build", "check", "looks"):
        p = sp.add_parser(c); p.add_argument("--out", required=True)
    a = ap.parse_args()
    sys.exit({"probe": cmd_probe, "fetch": cmd_fetch, "fetch-urls": cmd_fetch_urls, "build": cmd_build, "check": cmd_check, "looks": cmd_looks}[a.cmd](a) or 0)


if __name__ == "__main__":
    main()
