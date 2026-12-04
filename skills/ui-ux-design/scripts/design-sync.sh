#!/bin/bash
# skills/ui-ux-design/scripts/design-sync.sh — canvas ↔ MASTER.md token cross-check
#
# The two documents **do not overlap in jurisdiction**: MASTER.md holds the tokens and the direction, the canvas holds the per-screen composition.
# The overlapping set is only three things — color, font, signature — and that is exactly where drift is possible.
# This script looks at only the **two a machine can decide** (color, font) — the signature is prose,
# so set operations are impossible on it and Claude compares it by eye.
#
#   design-sync.sh [--master <MASTER.md>] [--canvas <canvas.html>]
#   design-sync.sh --bundle <design bundle dir> [--src <source dir>] [--tasks <tasks.md>]
#
#   --master <path>   default: the first of dev/docs/design/*/MASTER.md
#   --canvas <path>   local HTML downloaded from the Saved canvas
#   --bundle <path>   figma-asset-extractor bundle (tokens.json · manifest.json) ↔ **code** cross-check. For projects where the bundle is the primary source
#   --src <path>      code root (default .). Theme files (theme|tokens|design-tokens|tailwind.config) define the tokens, so they are excluded
#   --tasks <path>    every bundle screen ↔ the "Screen map" table of tasks.md (default: the first dev/active/*/tasks.md)
#   --self-test       self-test with fixtures
#   -h, --help
#
# --bundle verdict (OT26 2026-12: two deliverables built from the same bundle split opposite ways on "token and asset use" versus "every screen" — a machine checks both):
#   · a bundle screen id missing from the tasks.md screen map table -> defect (a missing screen does not get built). A row marked `excluded` counts as a decision
#   · a token font family with no **load mechanism** (@font-face · font link · @fontsource) -> defect (a font-family name alone is replaced by a system font)
#   · a hex literal in the code that is not in the tokens (merged included) -> WARN (derived shades are legitimate). More hex outside the tokens than inside is a defect
#
# Verdict: a color or font of MASTER.md that is **absent** from the canvas is a defect — a signal the write-back is unfinished.
#       The reverse direction (a color only in the canvas) is a WARN and does not raise the exit code:
#       a canvas legitimately carries derived shades, borders, and overlays. Folding those into a block
#       makes a false positive, and false positives make the user turn the guard off.
#
# Exit codes: 0 = match · 1 = mismatch · 2 = undecidable
#            Undecidable has two branches and they **mean opposite things**:
#              · MASTER.md has no `## Canvas` section  → canvas not in use (normal)
#              · the section exists but the canvas is unreachable → declaration and reality disagree (report it)
set -uo pipefail   # no -e: run every check to the end and emit the whole report

FAIL=0; WARN=0; PASS=0
C_R=$'\033[31m'; C_G=$'\033[32m'; C_Y=$'\033[33m'; C_D=$'\033[2m'; C_0=$'\033[0m'
[ -t 1 ] || { C_R=""; C_G=""; C_Y=""; C_D=""; C_0=""; }

# Copies doctor.sh's conventions (not a source — lib/common.sh's set -Eeuo pipefail and its
# ERR trap conflict with the "run every check to the end" policy). return 0 is explicit:
# the original bad/warn return 1 when $2 is empty, so `... && warn ... || ok ...` runs both sides.
detail() { [ -n "${1:-}" ] || return 0; printf '%s\n' "$1" | sed "s/^/      ${C_D}/;s/\$/${C_0}/"; return 0; }
ok()   { PASS=$((PASS+1)); printf "  ${C_G}✓${C_0} %s\n" "$1"; detail "${2:-}"; return 0; }
bad()  { FAIL=$((FAIL+1)); printf "  ${C_R}✗${C_0} %s\n" "$1"; detail "${2:-}"; return 0; }
warn() { WARN=$((WARN+1)); printf "  ${C_Y}!${C_0} %s\n" "$1"; detail "${2:-}"; return 0; }
skip() { printf "  ${C_D}–${C_0} %s\n" "$1"; detail "${2:-}"; return 0; }
sec()  { printf "\n${C_D}── %s ─────────────────────────────${C_0}\n" "$1"; return 0; }
num()  { local v; v=$(printf '%s' "${1:-}" | tr -d '[:space:]'); case "$v" in ''|*[!0-9]*) printf '0';; *) printf '%s' "$v";; esac; }

MASTER=""; CANVAS=""; SELFTEST=0; BUNDLE=""; SRC="."; TASKS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --master)   MASTER="${2:-}"; shift 2 ;;
    --canvas)   CANVAS="${2:-}"; shift 2 ;;
    --bundle)   BUNDLE="${2:-}"; shift 2 ;;
    --src)      SRC="${2:-}"; shift 2 ;;
    --tasks)    TASKS="${2:-}"; shift 2 ;;
    --self-test) SELFTEST=1; shift ;;
    -h|--help)  sed -n '2,27p' "$0" | sed -E 's/^#[[:space:]]?//'; exit 0 ;;
    *) printf "unknown option: %s (see --help)\n" "$1" >&2; exit 2 ;;
  esac
done

# ── extraction ────────────────────────────────────────────────────────
# Colors are taken only from the `### Color Palette` (persist) or `### Colors` (one-shot output) table.
# Sweeping the whole file lets the example CSS in Component Specs pass itself off as palette.
master_hexes() {   # $1 master
  awk '/^### (Color Palette|Colors)/{on=1; next} on && /^### /{on=0} on' "$1" \
    | grep -oiE '#[0-9a-f]{6}|#[0-9a-f]{3}\b' | norm_hex
}
# Expand 3-digit to 6-digit and uppercase — #FFF and #ffffff must not be counted as different colors.
norm_hex() {
  tr '[:lower:]' '[:upper:]' \
    | awk '{ h=substr($0,2)
             if (length(h)==3) h=substr(h,1,1) substr(h,1,1) substr(h,2,1) substr(h,2,1) substr(h,3,1) substr(h,3,1)
             print "#" h }' \
    | sort -u
}
canvas_hexes() { grep -oiE '#[0-9a-f]{6}|#[0-9a-f]{3}\b' "$1" | norm_hex; }

master_fonts() {   # $1 master — the Heading/Body roles only
  grep -oE '^- \*\*(Heading|Body) Font:\*\*.*' "$1" \
    | sed -E 's/^- \*\*(Heading|Body) Font:\*\* *//' \
    | sed -E 's/[[:space:]]+$//' | grep -v '^$' | sort -u
}
# Is that name actually used in a font-family declaration of the canvas? An incidental string
# outside a declaration (a font name appearing in body copy) does not count as font usage.
canvas_font_decls() { grep -oiE 'font-family[^;}]*' "$1" | tr '[:upper:]' '[:lower:]'; }

# ── cross-check ───────────────────────────────────────────────────────
compare() {   # $1 master  $2 canvas
  local m="$1" c="$2" miss_c=0 miss_f=0 extra
  local mh ch
  mh=$(master_hexes "$m"); ch=$(canvas_hexes "$c")

  if [ -z "$mh" ]; then
    warn "no palette found in MASTER.md" "there is no \`### Color Palette\` table — skipping the color cross-check"
  else
    local h
    while IFS= read -r h; do
      [ -z "$h" ] && continue
      printf '%s\n' "$ch" | grep -qxF "$h" || { bad "MASTER color missing from the canvas: $h" "the write-back is unfinished, or the canvas dropped this color"; miss_c=$((miss_c+1)); }
    done <<< "$mh"
    [ "$miss_c" -eq 0 ] && ok "all $(num "$(printf '%s\n' "$mh" | wc -l)") MASTER palette colors present in the canvas"
  fi

  # The reverse direction is a WARN — derived shades and borders are not folded into a block.
  extra=$(printf '%s\n' "$ch" | grep -vxF -f <(printf '%s\n' "$mh") 2>/dev/null | head -8)
  if [ -n "$extra" ] && [ -n "$mh" ]; then
    warn "$(num "$(printf '%s\n' "$ch" | grep -vxcF -f <(printf '%s\n' "$mh") 2>/dev/null)") colors present only in the canvas" \
         "$(printf '%s' "$extra" | tr '\n' ' ')
If they are derived shades this is normal. If they are a new role, put them into the MASTER.md palette"
  fi

  local mf f decls
  mf=$(master_fonts "$m"); decls=$(canvas_font_decls "$c")
  if [ -z "$mf" ]; then
    warn "no font role found in MASTER.md" "there is no \`- **Heading Font:**\` / \`- **Body Font:**\` line"
  else
    while IFS= read -r f; do
      [ -z "$f" ] && continue
      printf '%s' "$decls" | grep -qiF "$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')" \
        || { bad "MASTER font missing from the canvas font-family: $f" "the write-back is unfinished, or the canvas uses a different font"; miss_f=$((miss_f+1)); }
    done <<< "$mf"
    [ "$miss_f" -eq 0 ] && ok "all MASTER font roles present in the canvas"
  fi

  skip "this script does not judge the signature" "it is prose, so set operations are impossible — Claude compares \`## Signature\` against the canvas by eye"
  return 0
}

# ── bundle ↔ code cross-check ─────────────────────────────────────
bundle_compare() {   # $1 bundle  $2 source root  $3 tasks.md ("" means search)
  local B="$1" S="$2" T="$3"
  [ -f "$B/tokens.json" ] || { printf "undecidable — the bundle has no tokens.json: %s\n" "$B" >&2; return 2; }
  command -v python3 >/dev/null 2>&1 || { printf "undecidable — python3 not found\n" >&2; return 2; }
  [ -n "$T" ] || T=$(ls -1 "$S"/dev/active/*/tasks.md 2>/dev/null | head -1)
  local rep py; py=$(mktemp); cat > "$py" <<'PY'
import json,os,re,sys
B,S,T=sys.argv[1],sys.argv[2],sys.argv[3]
tok=json.load(open(os.path.join(B,'tokens.json'),encoding='utf-8'))
def toks(sec):
    v=tok.get(sec) or {}; items=v.get('tokens') if isinstance(v,dict) else v
    return items if isinstance(items,list) else []
hexes=set()
for sec in ('color','text-color','stroke'):
    for t in toks(sec):
        val=str(t.get('value','')); m=re.match(r'^(#[0-9A-Fa-f]{6})',val)
        if m: hexes.add(m.group(1).upper())
        for mm in (t.get('merged') or []):
            m2=re.match(r'^(#[0-9A-Fa-f]{6})',str(mm))
            if m2: hexes.add(m2.group(1).upper())
    for t in ((tok.get(sec) or {}).get('offToken') or []) if isinstance(tok.get(sec),dict) else []:
        m=re.match(r'^(#[0-9A-Fa-f]{6})',str(t.get('value',''))); 
        if m: hexes.add(m.group(1).upper())
fams=set()
for t in toks('font'):
    fam=str(t.get('value','')).split('|')[0].strip()
    if fam and fam.lower() not in ('sf pro','system-ui','-apple-system'): fams.add(fam)
SKIP=('node_modules','dist','build','.next','.git','coverage')
THEME=re.compile(r'(theme|tokens|design-tokens|tailwind\.config|global|globals|variables)',re.I)
inside=0; outside={}; fontdecl=''
for d,dn,fn in os.walk(S):
    dn[:]=[x for x in dn if x not in SKIP and not x.startswith('.')]
    if '/dev/docs/' in d.replace(os.sep,'/')+'/' or '/docs/' in d.replace(os.sep,'/')+'/': continue
    for f in fn:
        if not f.endswith(('.ts','.tsx','.js','.jsx','.vue','.svelte','.css','.scss','.html')): continue
        p=os.path.join(d,f)
        try: s=open(p,encoding='utf-8',errors='replace').read()
        except OSError: continue
        # Count only a **load mechanism**, not a "declaration" — @font-face · a Google Fonts link · an @fontsource import · a font file reference.
        # A deliverable that wrote only font-family: Poppins and never loaded it was painted in a system font — an observed failure (OT26 run4 2026-12)
        for m in re.finditer(r'@font-face[^}]*|fonts\.googleapis[^\'\"\s]*|@fontsource[^\'\"\s]*|fonts\.bunny[^\'\"\s]*|[^\'\"\s]*\.(?:woff2?|ttf|otf)\b',s): fontdecl+=m.group(0).lower()+'\n'
        if THEME.search(f) or THEME.search(os.path.relpath(d,S)): continue
        for m in re.finditer(r'#[0-9A-Fa-f]{6}\b',s):
            h=m.group(0).upper()
            if h in hexes: inside+=1
            else: outside[h]=outside.get(h,0)+1
missing_fonts=[f for f in fams if re.sub(r'[^a-z0-9]','',f.lower()) not in re.sub(r'[^a-z0-9\n]','',fontdecl)]
screens=[]
mf=os.path.join(B,'manifest.json')
if os.path.exists(mf):
    man=json.load(open(mf,encoding='utf-8'))
    for sc in man.get('screens') or []:
        if not isinstance(sc,dict): continue
        fpath=str(sc.get('file',''))
        if '/draft' in fpath or ' 2' in fpath: continue
        screens.append((str(sc.get('id','')),str(sc.get('name','')),fpath))
mapped=set(); excluded=0; rows=0
if T and os.path.exists(T):
    txt=open(T,encoding='utf-8',errors='replace').read()
    sec=re.split(r'^## ',txt,flags=re.M)
    body=''.join(x for x in sec if x.lower().startswith('screen map') or x.startswith('화면 대조'))
    for line in body.splitlines():
        if line.startswith('|') and not re.match(r'^\|\s*-',line):
            rows+=1
            for sid,nm,fp in screens:
                if (sid and sid in line) or (fp and os.path.basename(fp)[:-3] in line): mapped.add(sid)
            if re.search(r'excluded|제외',line,re.I): excluded+=1
unmapped=[(sid,nm) for sid,nm,fp in screens if sid not in mapped]
print(json.dumps({'tokens':len(hexes),'fonts':sorted(fams),'missingFonts':missing_fonts,'inside':inside,'outsideTotal':sum(outside.values()),'outsideTop':sorted(outside.items(),key=lambda x:-x[1])[:6],'screens':len(screens),'tasks':T if T and os.path.exists(T) else None,'rows':rows,'mapped':len(mapped),'excludedRows':excluded,'unmapped':unmapped[:12],'unmappedTotal':len(unmapped)},ensure_ascii=False))
PY
  rep=$(python3 -I "$py" "$B" "$S" "${T:-}") || { rm -f "$py"; printf "undecidable — could not read the bundle\n" >&2; return 2; }
  rm -f "$py"
  command -v jq >/dev/null 2>&1 || { printf "undecidable — jq not found. Raw result:\n%s\n" "$rep" >&2; return 2; }
  local v
  sec "bundle ↔ code (tokens)"
  v=$(num "$(printf '%s' "$rep" | jq -r '.tokens')")
  local inside outside; inside=$(num "$(printf '%s' "$rep" | jq -r '.inside')"); outside=$(num "$(printf '%s' "$rep" | jq -r '.outsideTotal')")
  if [ "$v" -eq 0 ]; then warn "tokens.json has no color tokens — skipping the color cross-check"
  elif [ "$outside" -eq 0 ]; then ok "all ${inside} hex literals in the code are within the ${v} token colors"
  elif [ "$outside" -gt "$inside" ]; then bad "more hex literals outside the tokens than inside (outside ${outside} · inside ${inside}) — the tokens are not the source of the theme" \
    "$(printf '%s' "$rep" | jq -r '.outsideTop[] | "\(.[0]) ×\(.[1])"' | tr '\n' ' ')
Generate tokens.json into one place (CSS variables or a theme file) and have components use token names only"
  else warn "${outside} hex literal(s) outside the tokens (${inside} inside)" "$(printf '%s' "$rep" | jq -r '.outsideTop[] | "\(.[0]) ×\(.[1])"' | tr '\n' ' ')
If they are derived shades, that is fine. If they are a new role, promote them to tokens"; fi
  local mfonts; mfonts=$(printf '%s' "$rep" | jq -r '.missingFonts[]?')
  if [ "$(printf '%s' "$rep" | jq -r '.fonts | length')" = "0" ]; then warn "tokens.json has no font tokens — skipping the font cross-check"
  elif [ -z "$mfonts" ]; then ok "every token font family has a load mechanism ($(printf '%s' "$rep" | jq -r '.fonts | join(", ")'))"
  else bad "token fonts with no load mechanism (@font-face · font link · @fontsource): $(printf '%s' "$mfonts" | tr '\n' ' ')" "writing only the name in font-family is silently replaced by a system font — load the web font, then use it in font-family"; fi
  sec "bundle ↔ tasks.md (every screen)"
  local sc un rows t; sc=$(num "$(printf '%s' "$rep" | jq -r '.screens')"); un=$(num "$(printf '%s' "$rep" | jq -r '.unmappedTotal')"); rows=$(num "$(printf '%s' "$rep" | jq -r '.rows')"); t=$(printf '%s' "$rep" | jq -r '.tasks // empty')
  if [ "$sc" -eq 0 ]; then warn "the bundle manifest has no screens — skipping the screen cross-check"
  elif [ -z "$t" ]; then bad "no tasks.md, so whether the ${sc} screens are implemented cannot be cross-checked" "list screen id ↔ route in the \"## Screen map\" table of dev/active/<slug>/tasks.md"
  elif [ "$rows" -eq 0 ]; then bad "tasks.md has no \"## Screen map\" table (${sc} bundle screens)" "without the table nobody counts the missing screens — screen id | route · component | status (done / excluded: reason)"
  elif [ "$un" -eq 0 ]; then ok "all ${sc} bundle screens are in the screen map table (including $(num "$(printf '%s' "$rep" | jq -r '.excludedRows')") excluded row(s))"
  else bad "${un}/${sc} bundle screens missing from the screen map table" "$(printf '%s' "$rep" | jq -r '.unmapped[] | "\(.[0]) \(.[1])"' | head -8 | tr '\n' ' ')
If implemented, add a row; if you will not build it, record the decision as \`excluded: reason\`"; fi
  return 0
}

# ── self-test ─────────────────────────────────────────────────────────
# Confirms that a fixture with a planted defect gets its verdict **for the intended reason**. Alive ≠ working.
self_test() {
  sec "design-sync self-test"
  local T; T=$(mktemp -d); trap 'rm -rf "$T"' RETURN
  local sfail=0

  cat > "$T/MASTER.md" <<'MD'
# Design System: Fixture

## Signature
One large visual anchor.

## Direction review
Changed the accent to get out of the default cluster.

## Canvas
- URL: https://example.invalid/artifact/fixture
- Confirmed: 2026-09-10

## Global Rules

### Color Palette

| Role | Hex | CSS Variable |
|------|-----|--------------|
| Primary | `#2563EB` | `--color-primary` |
| CTA/Accent | `#F97316` | `--color-cta` |

### Typography

- **Heading Font:** Playfair Display
- **Body Font:** Inter
MD

  # Matching fixture — a derived shade (#1E40AF) is planted on purpose: it is a WARN, not a defect.
  cat > "$T/match.html" <<'HT'
<style>
  :root { --p: #2563eb; --c: #F97316; --shade: #1E40AF; }
  h1 { font-family: "Playfair Display", serif; }
  body { font-family: 'Inter', sans-serif; }
</style>
HT
  sed 's/#2563eb/#7C3AED/' "$T/match.html" > "$T/hex-drift.html"
  sed "s/'Inter'/'Roboto'/" "$T/match.html" > "$T/font-drift.html"
  grep -v '^## Canvas$' "$T/MASTER.md" | grep -v 'example.invalid' | grep -v '^- Confirmed' > "$T/MASTER-nocanvas.md"

  _case() {   # $1 label  $2 expected code  $3 expected phrase  $4.. args
    local label="$1" want="$2" needle="$3"; shift 3
    local out rc
    out=$(bash "$0" "$@" 2>&1); rc=$?
    if [ "$rc" -ne "$want" ]; then
      bad "$label — exit $rc (expected $want)" "$(printf '%s' "$out" | head -4)"; sfail=$((sfail+1)); return 0
    fi
    if ! printf '%s' "$out" | grep -qF "$needle"; then
      bad "$label — exit is right but the reason differs" "expected phrase: $needle"; sfail=$((sfail+1)); return 0
    fi
    ok "$label — exit $rc · reason cross-check passed"
    return 0
  }

  # -- bundle ↔ code fixtures --
  mkdir -p "$T/b/screens/final" "$T/ok/src/theme" "$T/ok/dev/active/f" "$T/drift/src" "$T/drift/dev/active/f"
  cat > "$T/b/tokens.json" <<'JS'
{"color":{"tokens":[{"value":"#F27321","name":"brand/primary","merged":["#F26C1D"]},{"value":"#FFFFFF","name":"surface/white"}],"offToken":[]},
 "font":{"tokens":[{"value":"Poppins|400|14.0","name":"body/md"}]}}
JS
  printf '{"screens":[{"id":"1:10","name":"Home","file":"screens/final/home.md"},{"id":"1:20","name":"Settings","file":"screens/final/settings.md"}]}\n' > "$T/b/manifest.json"
  printf ':root{--brand:#F27321;--white:#FFFFFF}\n@font-face{font-family:"Poppins";src:url(/p.woff2)}\nbody{font-family:Poppins,sans-serif}\n' > "$T/ok/src/theme/tokens.css"
  printf 'export const Btn = () => <button className="bg-brand">x</button>\n' > "$T/ok/src/Btn.tsx"
  printf '# Tasks\n\n## Screen map\n| Screen id | Route | Status |\n| --- | --- | --- |\n| 1:10 Home | /home | done |\n| 1:20 Settings | - | excluded: out of scope for the first release |\n' > "$T/ok/dev/active/f/tasks.md"
  printf 'export const Btn = () => <button style={{background:"#123456",color:"#654321",fontFamily:"Poppins"}}>x</button>\nconst c2="#ABCDEF";\n' > "$T/drift/src/Btn.tsx"
  printf '# Tasks\n\n## Screen map\n| Screen id | Route | Status |\n| --- | --- | --- |\n| 1:10 Home | /home | done |\n' > "$T/drift/dev/active/f/tasks.md"
  _case "code matching the bundle"          0 "token colors"         --bundle "$T/b" --src "$T/ok"
  _case "code with most hex outside tokens" 1 "not the source of the theme" --bundle "$T/b" --src "$T/drift"
  _case "font declared but never loaded"    1 "no load mechanism"          --bundle "$T/b" --src "$T/drift"
  _case "screen missing from the map table" 1 "1:20"                       --bundle "$T/b" --src "$T/drift"
  _case "bundle without tokens.json"        2 "undecidable"                --bundle "$T/nowhere"

  _case "matching canvas"             0 "present in the canvas"  --master "$T/MASTER.md" --canvas "$T/match.html"
  _case "canvas with one hex changed" 1 "#2563EB"                --master "$T/MASTER.md" --canvas "$T/hex-drift.html"
  _case "canvas with body font changed" 1 "Inter"                --master "$T/MASTER.md" --canvas "$T/font-drift.html"
  _case "MASTER with no canvas"       2 "canvas not in use"      --master "$T/MASTER-nocanvas.md"
  _case "declared but nothing there"  2 "could not be reached"   --master "$T/MASTER.md"

  printf "\n"
  if [ "$sfail" -gt 0 ]; then
    printf "${C_R}self-test failures: %d${C_0}\n" "$sfail"; return 1
  fi
  printf "${C_G}self-test passed — 10 fixtures${C_0}\n"; return 0
}

if [ "$SELFTEST" -eq 1 ]; then
  self_test; exit $?
fi
if [ -n "$BUNDLE" ]; then
  bundle_compare "$BUNDLE" "$SRC" "$TASKS"; rc=$?
  [ "$rc" -eq 2 ] && exit 2
  printf "\n────────────────────────────────────────────\n"
  printf "  defects %s · warnings %s · confirmed %s\n\n" "$FAIL" "$WARN" "$PASS"
  [ "$FAIL" -gt 0 ] && exit 1
  exit 0
fi

# ── run ───────────────────────────────────────────────────────────────
if [ -z "$MASTER" ]; then
  MASTER=$(ls -1 dev/docs/design/*/MASTER.md 2>/dev/null | head -1)
fi
[ -n "$MASTER" ] && [ -f "$MASTER" ] || {
  printf "undecidable — MASTER.md not found%s\n" "${MASTER:+: $MASTER}" >&2
  printf "  point --master at dev/docs/design/<project>/MASTER.md\n" >&2
  exit 2; }

sec "design token cross-check"
printf "  ${C_D}MASTER: %s${C_0}\n" "$MASTER"

CANVAS_DECLARED=0
grep -qE '^## Canvas' "$MASTER" && CANVAS_DECLARED=1

if [ -z "$CANVAS" ]; then
  if [ "$CANVAS_DECLARED" -eq 0 ]; then
    ok "canvas not in use — MASTER.md is canonical down to the composition" \
       "there is no \`## Canvas\` section. The layout is carried by the direction-review one-pass items (rules/ui-design.md §3)"
    exit 2
  fi
  warn "canvas is declared but could not be reached" \
       "$(grep -A3 -E '^## Canvas' "$MASTER" | grep -oE 'https?://[^ )]+' | head -1)
Download the published version and pass it with --canvas"
  exit 2
fi

[ -f "$CANVAS" ] || {
  warn "could not reach the canvas file" "$CANVAS"; exit 2; }

printf "  ${C_D}canvas: %s${C_0}\n" "$CANVAS"
compare "$MASTER" "$CANVAS"

printf "\n"
if [ "$FAIL" -gt 0 ]; then
  printf "${C_R}%d mismatch(es)${C_0} · %d warning(s) — the write-back is unfinished (Step 2.7)\n" "$FAIL" "$WARN"
  exit 1
fi
printf "${C_G}tokens match${C_0} · %d warning(s) — only the signature eye-check remains\n" "$WARN"
exit 0
