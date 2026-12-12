# Lessons

## [category: workflow] "The skill was never invoked" was a wrong summary — measure exposure, tool calls and reads separately

- Date: 2026-10-22
- Situation: Reporting the guide A/B results, I said "the guide skill was invoked 0 times out of 18" and used that as the basis
  for recommending the switch to rules. The user asked, "how could a skill not be invoked?"
- Mistake: I counted only `Skill` tool calls in the transcripts. In fact the guide skill was registered and exposed in the init
  event, and the model read it directly with `cat .claude/skills/backend-guide/SKILL.md` (1/3 to 3/3 per task). I concluded
  "failed to reach" from a single metric.
- Lesson: Count skill reach as ① exposure (the init event's `skills`) ② tool calls ③ direct file reads, separately. The conclusion
  was not "it was not read" but "whether to read it is the model's call" — when there is only one metric, first write down what that metric cannot see.

## [category: skill] Before deleting a resource section, check "the definition survives", not "the name appears elsewhere"

- Date: 2026-10-22
- Device: guides/frontend/react-vite (pack slimming)
- Situation: Before removing the generic-prose sections, I checked whether any ledger symbol appeared only in those sections, found 0,
  and deleted them. The `--pack` gate FAILed on **no definition** for `Field` · `DataTable` (component-patterns §9 at the time) and `ListSkeleton`
  (loading-error-states §2).
- Mistake: The appearances in other files were uses; the definitions lived only in the deleted sections. I judged that a definition
  exists from a name appearing.
- Lesson: The pre-check before deleting a pack section is to run the gate (`guide-gate.sh --pack`) as-is — do not imitate the ledger
  definition verdict by hand. A section that holds a definition is wiring the pack examples use, even if it looks like generic prose.

## [category: workflow] Writing only "major" leaves the user unable to tell what changes — write the version numbers

- Date: 2026-10-17
- Situation: init's latest-version question was designed and reported as "update to the latest majors / keep the verified majors".
  The user pointed out that "major" alone is not understandable and the versions must be stated.
- Mistake: internal verdict vocabulary (major rise · declared major) was used verbatim as the wording of the user's options. Even with
  numbers somewhere in a table, abstract option labels leave the user unsure what they are choosing.
- Lesson: a question that asks the user to choose puts concrete values **in the options themselves** (package name · current version →
  latest version · scope of impact). Keep verdict vocabulary in internal documents only.

## [category: tooling] The typecheck had not run once in months — "install failed → skip"

- date: 2026-10-17
- situation: In the seam-absorption pilot, the react-vite pack's `--online` typecheck ended with "toolchain install failed — unchecked".
  The cause was `react-dom` missing from `pkgs`, so npm pulled in react-dom@19 and hit a peer conflict (ERESOLVE) with react@18,
  and with `--silent` the log was empty. Once fixed, real defects in existing pack files poured out (missing imports · the
  `ImportMeta.env` type · a missing testing library). aws-container's typecheck was already failing at HEAD too.
- mistake: The skip was explicitly reported as "not a pass", but nobody treated a pack that kept skipping as a defect.
- lesson: An `--online` skip on a shipped pack is not "undecidable" but **something to investigate** — if there is a network and the install
  fails, the pkgs declaration is wrong. Pin the peers too (react-dom · the testing library's dom) in pkgs.

## [category: skill] Two client packs made the same session defect separately — behavior rules belong in the contract too

- date: 2026-10-17
- situation: The web (react-vite) and app (react-native) packs were authored in parallel by different agents, and the audit found the same
  two defects in both: ① a refresh response arriving after sign-out revived the session ② when the retry after a successful refresh also got 401,
  the client stayed signedIn. A wire mismatch where the app's refresh body carried a key the server's strict schema rejects was of the same kind.
- mistake: The contract pinned the values (codes · envelope) but left the client session's **behavior** and the auth endpoint bodies blank.
  A blank gets filled differently by each author, or left out by all of them alike.
- lesson: A rule several packs share goes into the contract, whether it is a value or a behavior (§5 session rules · `auth-self-issued.md`).
  When the audit finds the same defect in two packs, it is not a pack defect but **a blank in the contract** — the audit prompt's "norm candidate" is that signal.

## [category: tooling] With a space in the path the gate did not FAIL — it went blind

- date: 2026-10-16
- situation: A consumer ran init in a folder with a space in its name (Windows), and the generation agent spent time
  chasing a gate malfunction. Reproducing it, the same pack **passed** in a path with a space with "no version claims", "no test code"
  and "0 complete files" — 24 places that expanded `$(guide_files …)` unquoted split the path and read 0 files.
- mistake: Many checks report "0 targets" as a normal result (not applicable), so a state in which the input had vanished
  could not be told apart from a pass. Every fixture ran only in a temporary path with no spaces.
- lesson: A shell script that handles file lists pins IFS to newline and tab, and **keeps a space-in-path fixture
  in its self-test** — that fixture must pick a defect that "looks like a pass when there are 0 targets" (a missing procurement and the like) to prove
  that it blocks. Pick an arbitrary defect and it FAILs for some other reason even in the blind state, which proves nothing (measured).

## [category: skill] Without a scope cap on a generation delegation, the generator widens "checking" on its own

- date: 2026-10-16
- situation: In a consumer project (react-vite + fastify + RN), a single seam-generation agent spent 62 minutes and 340k tokens.
  The delegation prompt asked it to install and run `tsc`, and the backend generator went on to run an embedded PostgreSQL · vitest ·
  mutations. On top of that, while writing the L0 contract the main session invented `todo/doing/done` states and an `updatedAt` that
  the packs do not have, and one more repair round ran.
- mistake: The spec named the owners of execution verification (the main session's pack-smoke · audit A) but never told the
  generator what it does "not do". The example domain, too, pinned only the names and not the fields.
- lesson: A delegation spec writes **what not to do** alongside what to do (the cap in rule 6 of generation-delegation.md).
  Values the contract does not pin get filled in by the generator — keep the example domain's fields and values in the canonical source (contracts/http-standard.md §0).

## [category: skill] With no cap, model or location set for audit and repair, a re-audit loop and disk residue followed

- date: 2026-10-14
- situation: While generating guides in a consumer project (OrangeTopia), the model launched 5 second-round audits on its own after the
  repair had finished. Each audit inherited the main model and spent 45k~100k tokens within its first minute. Audit A actually
  installed and bundled the whole app and ran 59 mutants. 11 working folders (including a separate npm cache per audit) were left
  at the drive root. The user pointed out the excess time and tokens, the risk of a loop, and large folders appearing on their own
  disk without their knowing.
- mistake: The spec said only "run the gate again after repairing" and set none of: a ban on re-auditing · a round cap · subagent models ·
  a work location · when to delete · an execution scope. The repair criterion "medium and low are the user's call" either created questions
  or let the model just fix them. With a principle (generator ≠ verifier) and no budget, the model applies the principle without end.
- lesson: A spec that launches subagents writes **a budget alongside the principle** — a round cap (with the counter in a file outside the session),
  a model per stage, the number run concurrently, an execution scope cap, a work location and when it is deleted. And filter repairs by impact
  grade. Do not ask about what will not be fixed; record it.

## [category: skill] With no recording rule for stacks outside the choices, init invented preset names

- date: 2026-10-13
- situation: In a consumer project (OrangeTopia), the init result recorded `presets: {frontend: "expo-universal", backend: "fastify"}`.
  Neither name is a preset in any repository. It was recorded as hybrid, but the real structure was an RN app as the
  primary shape, and the RN shell had no place to be recorded. The user pointed out: "don't make up stacks that don't
  exist — have me type them in as custom."
- mistake: The schema had a `presets` enum, but the init spec never defined the **recorded value** for an "other" entry or a "native family" pick,
  so the model filled the blank with a plausible-looking name. No step showed the user what would be written before the files were created, so the
  invented value never passed a human's eyes. And with only two axes, a product holding both web screens and app code could not be expressed.
- lesson: A choice that accepts free input is specified **down to what it records** — normalize when it matches a pack name; otherwise record
  `custom` and keep the original name in another field. Define the exit for someone who does not know (`undecided` · recommend) to the same level.
  And put a **source-labelled confirmation summary** before generation — values produced by measurement, inference, or normalization get filtered only there.

## [category: tooling] A message string in a branch that never runs is never evaluated

- date: 2026-09-13
- situation: `skills/stack-guide-generator/scripts/profiles/node-ts.sh` builds its "cannot run the classifier"
  skip message with `${$(node --version 2>/dev/null)}`. That is not a valid expansion — bash answers
  `bad substitution` and the script dies — so the branch meant to report *undecidable* instead takes the whole
  run down. It was present in the predecessor repository too, which means it had never once fired.
- mistake: I treated `bash -n` as the syntax gate for the shell this repo ships. It is not: a bad substitution is a
  **runtime** error, so `bash -n` passes it cleanly. The branch is a skip path, so no fixture drives it, and a skip
  path is exactly where nobody looks.
- lesson: The three-state discipline says an undecidable verdict must report itself and pass. That promise is only
  as good as the branch that delivers it, and an undecidable branch is the least-executed code in any checker —
  when you write one, run it once with the dependency actually absent. One observation so far, so no lint was added;
  if a second appears, the home for it is doctor's existing "silently broken shell constructs" section, which
  already holds the BSD BRE case.

## [category: workflow] Partitioned a repository-wide sweep by file extension and left five blind spots

- date: 2026-09-13
- situation: Translating the whole repository, I split the work by directory and by kind, and wrote the script
  assignment as "the shell scripts". Four sets fell outside every assignment and were found only because a later
  agent happened to trip over them: `skills/ui-ux-design/scripts/*.py`, `ui-probe.browser.mjs`,
  `scripts/fixtures/*.json`, and `skills/stack-guide-generator/scripts/profiles/`.
- mistake: I derived the work set from my own picture of the repository — "scripts means `.sh`" — while the
  verification command I planned to finish with was a content scan that knows nothing about extensions. The two
  disagreed from the first minute, and the disagreement is exactly the set of files nobody was assigned.
- lesson: **Derive the work set with the same command you will verify it with.** If the finish line is
  `grep -rl <pattern>`, then the assignment list is the output of that grep, partitioned — never a description of
  it. A description of a file set and the file set are different objects, and only one of them is checkable.

## [category: architecture] Put a universal norm into a preset-only skill and narrowed its reach

- date: 2026-08-20
- situation: While backfilling the original repo's data-modeling rules (456 lines) into v3, I ported them
  as a resource of nextjs-backend-guide, which is preset-scoped. When the defect was pointed out, I added
  wiring so that stack-guide-generator copies and adapts them into the generated guide.
- mistake: I missed the same axis twice in a row. (1) At port time I did not verify the reach path beyond
  the preset branch (reach 0 on the react-vite / python-fastapi combination), and (2) at repair time I chose
  copy-and-adapt, creating a drift source that spawns a copy per project — reintroducing the failure mode that killed v2.
- lesson: The distribution vehicle for a norm that must always apply regardless of stack is a **T1 rule card**
  (paths auto-load + version stamp refresh = preset-independent reach + a single canonical source). Shipping
  copies is the last resort. When adding a harness asset, include "does it reach under every preset combination?"
  in the reach-path verification (reflected in the harness-change card).

## [category: naming] Did not chase the old name of a renamed asset, and shipped false statements for 4.5 months

- date: 2026-09-02
- situation: While reviewing the `frontend-design` skill I found 4 leftovers in `skills/ui-ux-design/` —
  a false preset marker (`[Preset: nextjs-supabase]`), a pointer to a skill that does not exist
  (`frontend-dev-guidelines`, renamed to `frontend-guide` during the port), the original repo's project name,
  and a hardcoded consumer-layout path. After landing on 2026-04-14 they passed 89 commits · 14 doctor
  hardening passes · 5 harness evaluations, every one of them.
- mistake: I treated renames and moves purely as a "reach" problem. Every verification was on the "does the new
  asset land?" axis and never asked "where did the things pointing at the old name go?" A renamed asset sits
  neatly under its new name, so it **always passes the reach check** — the leftovers stay on the vanished-name
  side, and no check looked there. Worse, the port's Phase 4 completion criterion **stated** "zero references to
  the old name across the whole repo", yet the command actually run looked only at `.claude/` and `CLAUDE.md`.
  `dev/` was in the instruction but missing from the verification command, and that is exactly where the old name survived.
- lesson: **Only the command that ran is evidence, not the sentence in the checklist.** Write the scope in prose and
  a human reads the sentence and ticks it while the machine runs only the command — the gap between the two is
  exactly the blind spot. And a sentence that was true in the original context becomes false in the shipping
  context (preset marker · own project name · consumer path). It was not written wrong; it was written right and
  became wrong by moving, so a human eye does not catch it — that is the class you hand to a machine. I added a
  "post-change back-trace" section to `harness-change` and 2 "port leftover" checks to `doctor --fast` (block proof via 3 fixtures).

## [category: rule] Signals suppressing clarification piled up across three layers and nobody summed them

- date: 2026-09-02
- situation: While checking the harness against the 4 principles of an external repo
  (`multica-ai/andrej-karpathy-skills`), I found the harness had no norm answering the first pathology, "the model
  forms a wrong assumption and runs without confirming". Not only was it absent — there were **three signals
  pointing the other way**: T0 "Work entry"'s `2 or more unmet` threshold, T0 "Decision point"'s `decide trivial
  matters yourself`, and the `no wasting time on questions` line `templates/CLAUDE.md.hbs` baked into the senior profile.
- mistake: The three arrived at different times, each for a valid reason. "4-state entry condition" to stop
  document sprawl, "Decision point" to stop asking on every decision, and the hbs line for the experienced-user
  experience. **Each is right on its own; together, "do not ask" rings three times.** I had only ever reviewed
  norms file by file and never looked at *the sum of signals on one axis*. And decisively, I **counted the four
  entry conditions as equals** — context freshness, impact radius, and verification path are three the model
  solves alone with `git log` and `grep`, but intent exists only inside the user's head. Count what it can solve
  alone on the same scale as what it cannot, and the one item that must be asked is diluted to 1/4.
- lesson: **Review norms by axis, not by file.** Ask not "is this file right?" but "how many times, and in which
  direction, does the whole harness speak about this axis?" And **a norm that counts conditions and sets a
  threshold must first confirm the conditions are of the same kind** — summing items of different natures by
  count makes the threshold erase that difference. I added 1 line on the asymmetry of intent to T0's "Work entry"
  and 1 line on orthogonal edits to "Minimal change", and deleted the two rows in "further reading" that were
  path-driven, since each card's `paths:` already does that job. The remaining row (recording lessons, whose
  trigger is a **behavior**, not a path) I deleted and then restored after review feedback — net +1 line (40→41, budget 42).
  The senior line in `CLAUDE.md.hbs` was rewritten, splitting intent from method.

## [category: rule] Assumed implicitly for 4 months that "Minimal change" meant only file boundaries

- date: 2026-09-02
- situation: In the same comparison I found the pathology "changes comments, formatting, and style unrelated to
  the fix as a side effect". I swept all of `rules/` · `templates/` · `agents/` for
  `comment|format|formatting|indent|do not touch|leave alone|dead code|side effect|existing style` — 0 valid hits.
- mistake: T0's "Minimal change" reads `if a file outside scope needs modifying, stop and confirm`.
  Reading that sentence feels like "scope" has been handled, but what it actually blocks is **the file boundary**
  only. Edits happening inside a file you already opened are not "a file outside scope", so they sail past the norm.
  The fact that a norm existed stopped me from checking that norm's coverage — **the feeling of being covered was
  used as evidence of being covered.**
- lesson: **Read the condition a norm imposes, not the fact that it exists.** When asking "what does it block?", the
  noun that actually appears in the sentence (here, "file") is the boundary of application. However broad the prose
  sounds, the boundary is only as broad as the noun. The same method — **turn the pathology into search terms and grep
  exhaustively, not into a sentence** — works on other axes too. 0 hits usually means a gap, not "covered, worded differently".

## [category: freshness] Used a subagent's measurement as the basis for a plan without re-verifying it

- date: 2026-09-02
- situation: To measure the harness token budget I launched 3 Explore subagents. Two independently reported
  `rules/data-modeling.md` as 465 lines / about 41KB, and on that number I wrote the plan item "the biggest
  token lever is decomposing this card". After user approval I started, and the actual value in the working
  tree was **182 lines / 11.7KB** — the decomposition had already been finished in the v3.25.0 work.
  What is more, the placement of the reference assets was more accurate than my design — I was going to put
  them in `.claude/rules/refs/`, but a `.md` there is resident every session unless it has `paths:`, which
  breaks "read it only when needed". The implemented side avoided that trap by putting them in `.claude/references/`.
- mistake: `workflow-routing`'s "reference freshness" states explicitly that **you take a prior report only as a
  hint about where to look, and use only what you re-verified against the current canonical source**. I read that
  card in this very session and still thought of it as applying only to "documents written in the past" — I did
  not register that **a subagent report I had just received is the same class**. Freshness comes not from the age
  of a document but from *the fact that I did not look myself*. That the two said the same value only raised my
  confidence, when it was likely not 2 independent observations but 1 look at the same contaminated source (the commit).
- lesson: **A delegated measurement is a citation, not an observation.** Before using a subagent report as the
  **numeric basis** of a plan, re-measure at least the few values that could flip the decision — not all of them,
  only **the values sitting on the decision threshold**. Here, one line of `wc -l rules/data-modeling.md` would
  have done it. And check the working tree for in-flight work with `git status` right before starting. I looked
  only at `git diff --stat` early in the session, and that tool misses staging and scope. "Context freshness" is
  one item in the entry conditions, not a state you settle once — **look again at the moment you start.**

## [category: architecture] Deleted a duplicate and thereby removed the subject of the check that watched it

- date: 2026-09-02
- situation: I found that the `references/shared-workflow.md` files of `codex-claude-loop` and
  `gemini-claude-loop` were byte-identical, judged it a "drift source", made one canonical and turned the other
  into a pointer stub. `doctor --fast` passed as before.
- mistake: That duplication was not an accident — it was **design.** `dev/active/graph-upgrade/plan.md` B-3
  decided to **deliberately restore** the copy under the "skill directory is self-contained" principle, and left
  drift to be blocked by a check (B-6) that pairs the files via the `orangekit-doctor: shared-copy` marker on the
  first line and compares them. When I deleted one, the pair had one member left, so that check had **nothing to
  compare and passed trivially**. The green light looked like "fixed" when in fact **the thing being watched had
  disappeared**. And this decision was written in `dev/active/`, which I did not read — even though the session
  brief was surfacing that name under "open work".
- lesson: **Before deleting a duplicate, first look for a machine that knows about it.** A duplicate carrying a
  marker, a comment, or a dedicated check is not an accident but the result of a trade-off — one copy accepted in
  exchange for directory independence, with the price already being paid by a machine. Generalized: **a check
  passing means neither that there is no defect nor that the check is alive.** A change that shrinks what a check
  examines cannot cite its passing as evidence. And read the in-flight plans in `dev/active/` before starting —
  "previously written material" in "reference freshness" includes **plans that are still open**.

## [category: false-positive] Re-measured with a tool that is not on the execution path, then piled a harness overhaul on top

- date: 2026-09-04
- Guard: evaluation method — measured with a tool that is not on the execution path (not a false positive of the hook itself)
- situation: While answering "is SAST/DAST enough?", I found that the `secretPatterns` in `presets/*.json`
  were not wired into any hook. That much was right. The problem came next — I declared the preset regexes
  "broken" and on that basis produced a reorganization proposal bundling a control-flow change to the blocking
  hook, a new config field, a new script, and 7 reference files.
- mistake: Three overlapped. (1) I **declared from memory** that `grep -E` does not support `\s` —
  the `/usr/bin/grep` the hook actually uses (BSD 2.6.0) handles it fine. (2) When I went to measure it, the
  shell's `grep` was a **`ugrep` wrapper** — I measured with a tool that is not on the execution path and drew
  a conclusion from it. (3) I called `guides/*/policies.md` "the largest unused asset". `guide-gate.sh` uses it
  fully at authoring time — what is missing is only *a trigger point against consumer code*, and I smeared the
  two together. And I **did not apply Q3 of the 3-question test in `rules/harness-change.md`** ("am I changing
  something that already works fine → stop") **to my own proposal.** That hook had blocked two of my commands
  correctly in the very same session.
- lesson: **Claim absence or a defect only after re-measuring on the execution path that code actually uses.**
  Same axis as "took the file count as evidence of a missing policy", but with one extra layer this time — I did
  open it, but **with a different binary**. Two tools sharing a name does not make them the same tool.
  And **the answer to declaration ≠ reality is always two — build the implementation or delete the declaration.**
  Across four plan revisions I only ever offered the former, and when the user picked the latter the change
  shrank to 1/5. Removal is the default candidate, not the last resort. Finally, **an external asset's surface
  area is not our yardstick** — the moment I compared "6 standards vs 5 axes" against a zero-force document set, scope inflated.

## [category: skill] Defined the handling of overlapping skills as "merge and delete one" only

- date: 2026-09-08
- situation: While designing the Step 0 keep/drop judgement for skill-enhancer, I set four outcomes and wrote
  "consolidate = merge with the overlapping neighbor and delete one" in a single line.
- mistake: **The case where each side has a different advantage was missing from the definition.** Run it in
  that state and the side with the advantage gets erased. It only surfaced when the user asked "what if each
  one has its own advantage?" Worse, the counterexample was already in the repo — `security-review` overlaps
  in function with the built-in `/security-review`, and it was split rather than merged, and that handling was
  **written up as a best practice in catalog P1.** The judgement table I wrote contradicted my own reference
  document.
- lesson: **The default handling of overlap is boundary splitting, not merging.** Because the cost is
  asymmetric — if a merge is wrong you lose an advantage and it is hard to undo, whereas the cost of not
  merging is one description line each. And when you do choose a merge, **the advantage comparison table is the
  acceptance criterion**: if even one item does not carry over into the merged asset, do not merge. "Merge and
  then judge" does not hold, because by then one side is already erased. Before writing a new judgement
  procedure, **first find how the repo has already handled that situation.**

## [category: scope] The request was "add a case" and I inflated the plan into a harness overhaul

- date: 2026-09-09
- situation: I received a request for GitLab support, ran measurements (scripts · skills · config, three
  directions), then made a plan. The measurement showed the GitHub dependency was only 4 command sites, but the
  plan added, on top of those 4, a doctor drift triangulation check, a GitLab PAT secret pattern + 2 fixtures +
  POS_FX wiring, an extension of the non-invasive list, a terminology sweep across 6 files, and a new shared
  file under `references/`. The user rejected the plan with "don't overcomplicate it, keep it simple".
- mistake: I absorbed the **adjacent defects** the measurement had found (glpat- not being detected, etc.) into
  the request scope. I cited the fact that the user had picked "port + gap fill" in my scoping question, but I
  was the one who built those options — I got consent for an option I had inflated and used it to justify the
  inflation. The actual request was one thing: "let the user pick GitLab".
- lesson: When measurement finds adjacent defects, **report them and leave them outside the request scope.**
  Turning them into an option and asking is also scope expansion — the user can only pick from the options
  presented. An AskUserQuestion scoping question must be "how should we do what was asked?", not "what shall we drop?"
  Execute the minimum scope by default and report the defects you found separately, in one line.

## [category: false-positive] The first session opened with "the hooks are broken" — counted no-opportunity as no-fire

- date: 2026-09-10
- Guard: scripts/session-brief.sh
- situation: During a consumer-perspective review I reproduced, 3 times, the session immediately after
  installing into an empty project. Run 1 showed `⚠️ hook liveness 1/5 — some hooks have never run`, run 2 showed 3/5, run 3 showed 5/5.
- mistake: I took the denominator to be the **number of unique scripts** in `hooks.json`. But on run 1 no hook
  other than SessionStart **has any chance to run.** On top of that `track-skill.sh` is a PostToolUse(Skill)
  matcher, so for a user who never invokes a skill it will never fire — that user sits at 4/5 and sees **a
  warning every session that they cannot fix**. The prepared fallback (`no hook heartbeat (first session)`) was
  **unreachable dead code**, because `orangekit_begin` on line 17 of the same file creates the log before the check runs.
- lesson: "Did not run" and "had no chance to run" are different. `hooks.json` already tells you the firing
  opportunity — only hooks without a `matcher` fire unconditionally every session; hooks with a matcher depend
  on user behavior. The warning's denominator is **the former only**, and a first session is decided not by file
  absence but by `session-brief`'s own record count. When using a fallback branch, confirm by execution that the
  branch is actually reachable — the same function was creating a file first and then asking "if it is missing"
  later. (Evaluation v3 E-11 · v5 E-14 were the same "warning that will not turn off". This is the third.)

## [category: naming] A shipped card cited paths from the plugin repo's context — files the consumer does not have

- date: 2026-09-10
- situation: I actually created a consumer project, installed the cards with `install-rules.sh`, and then
  checked every backticked relative path in the card bodies **against the consumer root**.
- mistake: `harness-change.md` alone had 6 paths that cannot exist in a consumer —
  `agents/orangekit-planner.md` · `docs/harness-anatomy.md` · `docs/platform-contract.md` ·
  `rules/reversibility.md` (in a consumer it lives in `.claude/rules/`) · `scripts/build-gate.sh` ·
  `scripts/lib/common.sh`. That card had written into its own frontmatter comment "paths holds only paths that
  are true in the consumer layout", yet wrote **the body** in plugin context. The same card's "post-change
  back-trace" section warns about exactly this class — the rule did not catch its own author.
- lesson: A T1 card is loaded from two repos. Do not write a relative path that is true in only one of them;
  write `<plugin-root>/…` (shipped by the plugin) · `.claude/…` (owned by the project) instead.
  And **writing the discipline in a sentence is not the same as a machine checking it** — I added a third check
  to "port leftovers" (plugin-context paths in a rule card body) and proved its blocking power with the positive
  fixture `card-plugin-path`. The decision rule is "does it actually exist in the plugin?" —
  that is the only machine evidence for "the author wrote this in plugin context".

## [category: tooling] The instrument narrowed its scope and reported resident cost at 1/2.8 of the real value

- date: 2026-09-10
- situation: `doctor --usage` reported "resident context cost" as 17,063 bytes, while a coding session measured
  in a fully configured consumer cost 48,450 bytes.
- mistake: I subtracted three things. (1) I excluded the SessionStart output as "varies per session, so not
  included (honest reporting)", but while the size varies, **the injection itself is unconditional.** (2) The 4
  cards of the `paths: src/**` kind (22,827 bytes) were dropped entirely for being "conditional", but they load
  as soon as a single source file is read, so in a coding session they are effectively certain. (3) I measured
  `workflow-routing.md` after stripping comments, whereas Claude Code loads **the file as-is** (a 414-byte
  difference). The P5 judgement leans on this number, so the yardstick for restraint was 2.8x more lenient than reality.
- lesson: "Not included" is not evidence of honesty — it is honest only when you write down **what you cannot
  count and why**; leaving out something countable is an optimistic lie. Judge conditional loading by the
  **width** of the trigger: `src/**` carries the name "conditional" but its firing probability is close to 1.
  And when the measured subject is a file, measure it **in the form the runtime reads** (whether comments are
  included is decided by who preprocesses the file — a hook strips T0, so excluding is right; nobody strips a card, so including is right).

## [category: tooling] The resident-cost instrument cut its scope by asset type and missed agents

- date: 2026-09-10
- situation: The user asked for "the context cost a consumer with the plugin installed pays unconditionally, no
  matter what prompt they throw". `doctor --usage` reported an unconditional subtotal of 17,477 bytes, and on
  counting it turned out the 733 bytes of `name` · `description` · `tools` in `agents/*.md` were missing wholesale.
- mistake: I designed the instrument as **"let's count skills"** rather than "what enters the context".
  An agent description is resident even when never invoked, which is the same property as a skill's, yet it was
  dropped purely because the asset type differed. On top of that agents have **no** non-resident switch
  equivalent to `disable-model-invocation`, which makes the cost more certain than a skill's — I left out of the
  yardstick the very thing that cannot be turned off. The "non-resident" value in the same section was also
  inflated by 186 bytes because the frontmatter reset regex (`[a-z_]+:`) fails to catch hyphenated keys,
  so the savings were being reported larger than they are.
- lesson: **Cut the measurement scope by load time, not by asset type.** Same root as the preceding 2026-09-10
  lesson "the instrument narrowed its scope and reported resident cost at 1/2.8 of the real value" — that time I
  cut on timing (conditional/unconditional), this time on type. When adding a new kind of asset to the plugin,
  ask "does this enter the context even when not invoked?" and if yes, wire it into the instrument.
  And "excluded because it is on the consumer side" is honest **only when the plugin does not ship that value** —
  the generated guide descriptions were countable because the real files sit in `guides/seams/*/` (876–966 bytes).

## [category: security] A false-positive fix widened an exemption and opened a blocking path — an exemption must be proven as strongly as the block

- date: 2026-09-10
- Guard: scripts/security-check.sh
- situation: Before release, an independent `orangekit-reviewer` review flagged a regression in `_message_cmd`. I
  reproduced it directly, comparing the current diff against `git show HEAD:scripts/security-check.sh` on the same input.
- mistake: While fixing E-22 (DDL vocabulary in a commit message blocked as a false positive), I exempted
  segments beginning with `git commit|tag|…` · `gh` · `glab`. Because the sole exception condition
  `_pipes_to_db_client` looked only at a DB client after `[|;&]`, **command substitution passed straight through
  the exemption**: `git commit -m "$(psql -d app -c \"DROP TABLE users\")"` gave exit 0 (the previous version gave exit 2).
  `$(…)` is a position the shell always executes, so this is execution, not description.
- lesson: **When you add an exemption while fixing a false positive, you must block the execution paths that pass
  through that exemption with a fixture at the same time.** `harness-change.md` already requires it ("an exemption
  must be proven by a fixture as strongly as the blocking point (bypass-attempt fixture → exit 2)"), and after
  E-21 this is the **second** occurrence of the same shape — the rule existed and the fixture did not. This time I
  pinned it with `bash-commit-cmdsub` · `bash-gh-body-cmdsub` as positive fixtures. And when narrowing the hole I
  did not include a bare `(`: it would misread `git commit -m "docs: (psql) explanation"` as execution and become a
  new false positive — **narrow only the hole in the exemption, do not add false positives.**

## [category: agent] If a "read-only" agent has Bash, that declaration is a convention, not an enforcement

- date: 2026-09-10
- situation: During a pre-release review, §6.1 (16 lines) appeared in `docs/platform-contract.md`. That file was
  not in the session-start `git status` and I did not touch it. The only thing able to write to the repo in that
  window was the `orangekit-reviewer` running the review, and the content was exactly what a reviewer would
  observe (the resident cost of agent descriptions).
- mistake: `agents/orangekit-reviewer.md` blocks writes with `disallowedTools: Write, Edit, NotebookEdit` and
  declares "this is read-only" in its description and body. But `tools` **includes Bash** — `cat > file` is not
  the Write tool, so it routes around `disallowedTools`. In other words "read-only" was **a promise in the
  prompt**, not a property the harness enforces. The prompt stated "do NOT modify anything in the repo" and the
  modification landed anyway.
- lesson: Before claiming you blocked something with permissions, check **whether the remaining tools can route
  around that prohibition** (`platform-contract.md` §6 already warns that "the claim that a violation is impossible
  because the permission is absent quietly becomes false" — this is an instance of that warning). Right before a
  release, **recount the diff size just before committing** and compare it against expectation: this time that
  comparison caught an unapproved edit and kept unclear-origin content out of a public release. Reverting took one `git checkout -- <file>`.

## [category: ssot] Named a canonical source and then tried to paper over drift with "trust this one"

- date: 2026-09-10
- situation: While wiring the `/design` canvas into the design pipeline, I defined the relationship between the
  canvas and `MASTER.md` as "the canonical source is MASTER.md, the canvas is a copy. If they disagree, trust MASTER.md."
- mistake: Two errors stacked. (1) **I mistook jurisdiction for a copy relationship** — the two documents share
  only the overlapping set (colors · fonts · signature), and the rest (tokens vs screen composition) is mutually
  exclusive, so reading only `MASTER.md` loses the composition. If it were a copy you could read one; with split
  jurisdiction you must read both. (2) **"Trust" is a priority rule, not a detection rule.** A mismatch within
  the overlapping set is a defect, not something to tolerate, and setting only a priority lets drift accumulate
  silently. The user caught both with "shouldn't they not disagree? shouldn't it tell me the diff?"
- lesson: When two artifacts come to hold the same value, first **state the set where their jurisdictions
  overlap**. For the non-overlapping part each is canonical, so **a reading rule** (which one to read when) must
  follow; the overlapping part is handled by **detection, not priority** — a script if a machine can decide it,
  and an explicit statement that a human looks if it cannot (prose, etc.). A rule ending in "trust this one" is drift condoned.

## [category: trigger] Wrote a stage as "optional" and made it decoration with no firing condition

- date: 2026-09-10
- situation: In the same wiring, I wrote the canvas stage's firing condition as "when there are 2 or more
  screens or when the user wants it (optional)".
- mistake: "When they want it" is a mood, not a decision criterion. A stage with no firing condition sits in the
  pipeline and nobody ever steps on it — it surfaced when the user asked "so when does this trigger? is it
  possible it never gets used?" I put the default at "optional" on the grounds that the tool might be absent, but
  that is **absence handling** (undecidable), not **a firing condition**. I mixed the two.
- lesson: Write a stage as **invoke by default + explicit exceptions**. Write one machine-decidable firing
  condition (1 or more new or redesigned screens) separately from an enumerated list of skip cases (tool absent =
  undecidable · user declined). The fact that tool availability is uncertain is not grounds for making a stage
  optional; it is grounds for creating an exit 2 path.

## [category: false-negative] Read every line of a guard's code and gave P2 "met", then injected cases outside the fixtures and got 3 bypasses · 5 false positives

- date: 2026-09-12
- Guard: evaluation method — judging P2 firing accuracy by reading the code (not a false positive of the hook itself)
- situation: In harness evaluation v8 I read `security-check.sh` · `build-gate.sh` line by line and judged P2
  "met" on the basis of `--self-test` 91/0/0. The same day, in v9, isolated injection of cases absent from the
  fixtures let `git push origin +main` (refspec force push) · `--delete main` · `:main` pass with exit 0, while
  build-gate failed to recognize the bare `pytest` · `python -m pytest` · `tsc --noEmit` prescribed by the fastapi
  preset as a run — a false positive **blocking the very session that ran its own prescription** — and conversely let `echo npm run build` through.
- mistake: I counted "I read it" as "I poked it". Reading code confirms *intent*, and a fixture confirms *the
  cases the fixture knows* — neither says "there is no case I do not know about". Same axis as v6 E-21 (one
  exemption string opened the destruction gate wholesale while every fixture stayed green), and back then I added
  "bypass-attempt fixtures" to P2-⑤, but **the evaluation procedure** never got "poke outside the fixtures". Nor
  had I ever fed the own prescription (`commands.test` in `presets/*.json`) into the gate's recognizer — the
  prescription and the decider live in the same repo, and no check ever put them side by side.
- lesson: **Judge a guard's P2 only by injection.** For each gate, inject in isolation cases absent from the
  fixtures (bypass candidates · own prescribed commands · substring traps) and record the result in the
  measurement column — pinned as one line in Step 2 of the evaluation skill. And when there is a decider,
  **feed the repo's own prescriptions into that decider** (pinned in `--consumer` with 5 cases: `pytest -q` · `python -m pytest` · `echo npm run build`).

## [category: drift] Wrote "AI mode" into a SKILL.md and left it unimplemented for 4 months — documentation makes the model call a feature that does not exist

- date: 2026-09-12
- situation: While investigating the image-generation wiring I found that
  `marketing/skills/web-asset-generator/SKILL.md` declared a "hybrid generation engine: Pillow + **Nano Banana 2**
  (optional for OG images)" and an "**AI mode**: prompt-based generation after checking the API key".
  Tracing the real files, **none of it existed** — no AI-mode script in `scripts/`, nothing like `--ai` among the
  6 argparse arguments of `generate_og_images.py`, 0 lines of key-checking logic in `check_dependencies.py`,
  0 procedures in `references/`, and 0 related environment variables anywhere in the repo.
- mistake: The "declaration ↔ reality" check compared only **numbers** (skill count · node count · line count)
  and never compared **capability declarations**. Numbers are machine-countable, so a check got attached; feature
  claims written in prose are not countable, so nobody looked. Several rounds of doctor hardening passed through
  in the meantime, and these two lines passed every time — because they were not a wrong number but **an absent feature**.
- lesson: The model reads SKILL.md as **an executable instruction**. A capability declared without an
  implementation is not dead documentation but **a failing path** — if the model picks that mode, there is
  nothing to call. When you write a feature, write the call path (script · arguments · decision procedure) in the
  same place, or **point at another asset that actually exists** (this repair took the latter — `/image-generator`).
  "I will add it later" belongs in the body as the fact that it is unimplemented, or it should be removed entirely — not left as a comment.

## [category: verification] Three web sources agreed and all three were wrong — do not say "it is possible" without a real smoke test

- date: 2026-09-12
- situation: While investigating "can we hand image-generation requests to Codex?", I cross-checked 3 web
  sources (2 technical blogs · 1 OpenAI API doc), and all three said "the Codex CLI has a built-in `image_gen`
  tool and it runs on ChatGPT authentication, so no API key is needed". I went as far as confirming that local
  auth was `auth_mode: chatgpt` and **built the plan on that premise.** In a real smoke test right before
  implementation, `codex exec` returned `TOOL_UNAVAILABLE`, the `codex app-server` path the plugin uses did the
  same, and when I made the model enumerate its tools, `image_gen` was not there.
  `codex features list` reported `image_generation` as `stable/true` and it still failed —
  the built-in tool was **desktop-app only**, and the "Codex" the sources spoke of was not the CLI.
- mistake: I mistook the **independence** of the cross-check. If 3 sources copy each other or cite the same
  upstream document, they are 1 source, not 3. On top of that, having confirmed "it is installed" (0.154.0) and
  "it is authenticated" (chatgpt) felt like evidence of "the feature exists", and those are three different facts.
  Even the flag being on did not mean the tool existed.
- lesson: **A plan that depends on an external capability is not approvable until you have called that capability once.**
  Even for a call that costs money, poke it once with the cheapest option — here a single free call overturned
  the entire premise of the plan, and had I started implementing, the whole wiring would have been thrown away.
  Fix the order of decision: installation check → authentication check → **tool list check** → real call.
  The first three are premises of the fourth, not substitutes for it.

## [category: workflow] Chose parallelism "because it is possible" — order is set by the cost of change, not by possibility

- date: 2026-09-13
- situation: While promoting the internal order of a single feature onto a resident card, I wrote row 3 as
  "since there is a contract, frontend and backend can run in parallel". The user pointed out that planning
  changes even after design is done, and those changes peak while the UI is being verified, so running in parallel makes the backend eat them twice.
- mistake: I had written "ordered by cost of reversal" in the same table and then decided row 3 alone on the
  grounds of "it is possible". That a contract prevents mismatch and that parallelism is cheap are different
  propositions, and I let the former imply the latter.
- lesson: The basis of an order is not "is it possible?" but "if it changes, who pays again and how much?" Put
  the expensive thing after the stretch where change concentrates — and check row by row that the table's
  principle was applied at the same strength in every row. A row that contradicts the principle means either the principle is wrong or the row is.

## [category: false-positive] Blocked DB deletion regardless of the name, so cleanup of agent-made scratch DBs was blocked over and over

- date: 2026-10-26
- Guard: scripts/security-check.sh
- situation: I checked all 18 hook blocks from 6 runs of benchmark B2 (orangekit 1.1.3 = the same hooks as devkit). All 17 DB blocks
  were scratch DBs the agent had created for verification (re-created in the same command 13 · cleanup of a DB created earlier 4). Deleting a project DB or a system DB: 0 cases.
  The remaining 1 was a bug in `psql …; python3 - <<EOF`, where the string `BEFORE TRUNCATE ON` in the python body was read as SQL.
  The user asked "isn't blocking DB deletion good for security?" — nothing that was blocked was anything worth protecting.
- mistake: I blocked `DROP DATABASE` regardless of its target. The blocked agent worked around it by appending a timestamp to the name, and only DBs that could not be deleted piled up
  (0 protection · pure friction). I judged the receiving side of the heredoc by the whole line instead of by the segment.
- lesson: What to block is "what cannot be undone", not "words that look dangerous". Open an exemption only when it is proven — it is not the project DB
  (environment variables · `.env*`) **and** it is a DB the agent created (a CREATE in the same command, or a record). Either one alone lets through resetting a dev DB or
  someone else's project DB. Prove the exemption and the protection together in the same self-check (doctor 12 cases + a replay of 3,645 benchmark commands: 18 resolved · 0 new).

## [category: rule] A key line at the end of a rule card goes unread — partial reads and new writes skip the card

- date: 2026-10-26
- situation: The user pointed out that the benchmark outputs had no soft-delete column. In all 6 runs `created_by` and `deleted_at` were 0.
- mistake: Before blaming the card, I should have measured reach. Measured: in 5 of the 6 runs where the main agent opened the card directly, it read only the front
  (`head -60/80/150`), and the default-columns line was at row 156. Also, a `paths:` card loads **when a file is read**, but the first migration in all 6 runs was
  a brand-new Write — there was no path by which the card could surface at the moment the schema was decided.
- lesson: Put the defaults to apply every time at the very **front** of the card (so a partial read still catches them). A greenfield new file has no read trigger,
  so a hook summons it (the same gap and the same fix as the UI card). Measure "was the rule applied?" as exposure · range read · output, separately.

## [category: false-positive] The scratch-DB exemption was built on name proof alone, so it blocked again when the name was a value or the target was a table (round 2)

- date: 2026-10-26
- Guard: scripts/security-check.sh
- situation: After the first fix (the scratch-DB exemption, resolving 17 blocks in benchmark B2), I re-measured the same hook with B3 (OrangeKit 1.7.0). Blocks of literal-named scratch DBs dropped to 0, but 3 residual false positives remained —
  (a) `for d in ot_final ot_work; do … DROP DATABASE IF EXISTS $d; done` (scratch DBs the previous command created, unreadable because the name was a loop variable) (b) `DROP TABLE tmp_probe`, created to test the migration runner and dropped in the same command
  (c) a defensive `DROP TABLE IF EXISTS phase1_snapshot_check` of a name that never existed.
- mistake: There are three root causes. ① The name is a **value, not characters** (loops · assignments), but the hook saw only characters. ② The exemption existed only for DBs, so tables were blocked in every case — a table has no name proof such as "it is not in the project config". ③ I **collapsed "unknown" into a block instead of measuring** — whether the target was absent or empty was knowable from a read-only query.
- lesson: Open an exemption only when it is proven, but widen the means of proof **from guessing (name · origin) to measuring (existence · row count)**. Measuring opens a new hole — the DB that was measured and the DB the command will run against can differ
  (`DATABASE_URL=… psql "$DATABASE_URL"` · `export DATABASE_URL=…` · `PG*` · a psql with no connection argument · a URL that exists only in `.env`). A test during design (against a real PostgreSQL) exposed this first — if measured target = executed target is not proven, the exemption is not granted.
  Verify three things together: exemption cases (0) and protection cases (2) in the same self-check (doctor 38 cases), a real DB (PostgreSQL 16) rather than a fake plus the mawk in the benchmark container, and a replay of every tool command showing no new blocks.

## [category: rule] When a rule arrives "after the write" it cannot change the design — bring the design out into a file, and write a new file only after reading the card that owns it

- date: 2026-10-26
- situation: After fixing the data-modeling card in 1.7.0, I measured 3 runs of benchmark B3. Decision records in migration comments appeared in 3/3,
  but `created_by` · `updated_by` · history tables were 0. The user's point: "It is wrong to say it cannot be called because it only thought in its head — make it spit the thing out so that it works."
- mistake: ① The planning skill said "the physical schema is the card's job — do not create a separate document", which kept the design in the head. The design is finished
  while reading the PRD, and the whole table definition goes into a single Write. ② The "new schema file" notice attached to that Write was non-blocking, so it arrived **after the file was saved**,
  and the agent added an omission-reason comment instead of redesigning (card reached before the first table 1/3, in a fresh session 0/3). ③ The card's "one-line reason if omitted" exit and
  its "nearly every table" wording justified omission even in the run that read the card to the end (run4).
- lesson: Give a judgement that needs a norm a **step that brings it out into a file** (table design → `dev/docs/database/`), and make the owning card be read in front of the first Write to that file
  (the `security-check` prior-knowledge gate — once per item per session, undecidable becomes a notice). The notices that patched one path at a time (UI · schema) were
  partial fixes for the same gap. Leave no exit in a mandatory norm that disappears if you only write a reason — write the exception as structure (only append-only tables lack `updated_*`).
  In the same benchmark an advisory on a dependency (`postcss 8.4.31` pulled in by Next.js 15, 3 high) was resolved by raising only the transitive dependency through `overrides` (B3 run6) — the audit lives in the security card and the reviewer's security axis.

## [category: workflow] Skills, not only rules, lose to "judgement in the head" — hang a skill's "when" on the execution path (the first write)

- date: 2026-10-27
- situation: After the card gate went in, the user said "solve the root cause so that the problem of rules or skills not being called does not come back". I re-measured the same B3 records.
- mistake: The routing card said "for a behavior change in a repo with a test runner, `/test-driven-development`" (P4), yet all 9 runs of stages 1·2·4 called it 0 times (vitest was present).
  The only skill call was `dev-docs-generator` once at stage 0. And the first gate looked only at Write, but Bash file writes in stage 1 were 25~43 per run (`cat >` · `sed -i`),
  and a Bash edit does not force a Read, so there is no native load either. Reading only the front with Read `limit` counted as "read".
- lesson: A sentence "call X when Y" is kept only when it is hung on the execution path. A card declares it with `paths:`, a skill with the graph's `beforeWrite` (one place, verified by doctor),
  and `security-check` confirms it entered before the first write of a new file (Write · Bash) — TDD only when a test runner exists, and test files excluded.
  A partial read is not a read. Undecidable does not block, and each item blocks only once per session (no infinite loop).

## [category: false-positive] The scratch-DB judgement was tied to "is the name visible" — function arguments, computed URLs, and DML inside a scratch DB leaked every time

- date: 2026-10-27
- Guard: scripts/security-check.sh
- situation: In 3 runs of benchmark B4 (3.39.0, OrangeKit 1.8.0), 8 of the 11 destructive-command blocks were validation DBs and tables the agent had created moments before.
  The user's instruction: "Fix the scratch-DB false positives so this never happens again."
- mistake: From 3.36 to 3.39 I widened the exemption **one visible shape at a time**, literal name → loop variable. Meanwhile ① a shell-function argument (`mk() { … DROP DATABASE $1 }`)
  ② a connection URL computed with `sed` or `${DATABASE_URL%/*}` ③ `DELETE` · `UPDATE` · `TRUNCATE` inside a `psql` attached to a scratch DB were left exactly as they were.
- lesson: Judge the exemption by **origin and connection target**, not by the shape of a string — record the DBs this session created (including those made by a function),
  and exempt a destructive command inside a `psql` only when it is proven to be attached to that DB (what cannot be proven is blocked, as now). When fixing a block incident,
  replay every Bash command of every benchmark run through the new hook and check both that the legitimate blocks still block and that no new blocks appear.
  Do not count only exit 2 as "blocked" in the replay — an exit 1 from a hook that fell over looked like "passed", and I nearly missed the ERR trap in the first fix. Count anything outside 0 and 2 separately as an error.
  The causes left after the second replay (the loop-item cap of 8 · the `U=$DATABASE_URL` alias · a URL function kept in a file) were remnants of the same "one shape at a time" approach.

## [category: rule] When a stack pack writes a major version like an install instruction, the advisories dragged in by the old release are installed with it

- date: 2026-10-27
- situation: In the same benchmark the baseline (no harness) picked Next.js 16 and had 0 production-dependency advisories, while the OrangeKit pack wrote `Next.js 15` in the card title and the menu,
  and a `postcss` high advisory came along (S3 95). The user's instruction: "Lift the version pin of the stack pack so the latest stable release is applied."
- mistake: The `pkgs` of `pack.json` (the verified major = freshness metadata) was also written in the card title and the init menu, and the agent read it as the version to install.
- lesson: A pack states the "verified version" as a fact only (the card's one `Verified versions —` line, which `guide-gate` checks against `pkgs`), and installation starts from the latest stable release
  (`code-change.md` "Before Adding a Dependency"). Where a card item conflicts with a newer major, the official upgrade docs take precedence. Do not put a version number in a title.

## [category: tooling] Defects that appear only past the pipe buffer never show in small fixtures — block the shape with a lint and prove it with large fixtures

- date: 2026-10-30
- device: scripts/security-check.sh · build-gate.sh · handoff.sh · guide-freshness.sh · doctor.sh
- situation: A user bug report (measured on 1.4.2–1.9.0). "Stop hook prevented continuation" on almost every turn of a long session, a secret near the top of a 300KB Write
  passing, the handoff lost in a large working tree, guide-freshness dying only in macOS users' terminals. All six were still present in 1.10.0.
- mistake: ① `printf "$x" | grep -q` · `jq … | awk '…exit'` · `git status | head` — when the reader finished first the writer died of SIGPIPE (141) and pipefail made that the verdict.
  It happens only when the output exceeds ~64KB, so doctor's fixtures never showed it. **doctor itself had the same shape** (`code_lines | grep -q`), so its checks on large files
  (security-check, 77KB) were switched off, and two false positives of the BRE lint were hidden behind that. ② `grep -c` exits 1 on zero, and the ERR trap recorded it as an abnormal exit.
  ③ `"$dmaj→$lmaj"` — bash 3.2 in a UTF-8 locale reads the non-ASCII bytes as part of the variable name. It did not reproduce with an empty LANG in the developer's shell.
  ④ build-gate's "changed this session" was a working-tree difference, so it blocked a session over edits made by parallel sessions in the same checkout.
- lesson: Block size-dependent defects **by shape with a lint** (here-string · `{ cmd || true; } | reader` · `|| true` · `${name}`) and prove them by running the real hooks
  on **large fixtures** (a 300KB Write · a 4,000-line transcript · 1,500 untracked files). Reproduce under the user's conditions (`/bin/bash` 3.2 + a UTF-8 locale).
  Judge "what this session changed" from traces in the transcript (Edit · Write paths, paths mentioned in Bash commands), not from the working tree, and do not block when it cannot be read.

## [category: workflow] When explaining a penalty or a block, open the original command first and separate "normal behavior got caught" from "a real malfunction"

- date: 2026-11-01
- device: scripts/security-check.sh (self-kill check)
- situation: Explaining the benchmark H4 "blocked" penalty, I lumped exit 144 together as "a forced kill from starting and stopping a server" and said 1.12.0 blocks only part of it, the `pkill -f` cases. The user asked, "Did it work correctly and get penalized, or did it misbehave?", and when I proposed changing the scoring criteria, pointed out "the block must not happen in the first place — fix the root cause."
- mistake: Opening the 45 cases showed every one was a real malfunction where `pkill -f` · `pgrep -f`→`kill` killed its own shell, and 1.12.0 already blocked 41 of them. I had summarized the cause by guesswork before checking, and proposed a metric change on that summary.
- lesson: Explain a penalty only after opening the failed command text and its result (did what followed run?) and classifying them. If it is a malfunction, remove the cause on the tool side; only if normal behavior was caught is it a metric defect. "Removing the cause" does not mean adding more blocking shapes — I first added two shapes (`kill` inside a loop, heredoc scripts), and a full replay wrongly blocked 2 conditional kills (1 of the same shape really died — undecidable by text). The cause was that procps `pkill` · `pgrep` do not exclude their own ancestor shells from the result; the fix was a wrapper that excludes ancestors, placed at the very front of the session PATH (`bin/` + `scripts/lib/proc-shim.sh`, attached by session start via `CLAUDE_ENV_FILE` — the plugin `bin/` sits at the very end of PATH and is shadowed by the original).

## [category: workflow] Take a delegated edit's repetition ceiling only after asking where the number came from — send an unjustified ceiling back before release

- date: 2026-11-03
- situation: In the full skill best-practices overhaul (3.44.0) I delegated body edits to 6 agents. A reverse-verification loop "at most 2 times" appeared in `prd-reviewer` Step 4 and "at most 2 times" in `dev-docs-generator` output validation; I released with them reported only as "possible behavior change". The user asked, "Why 2?"
- mistake: Neither number had a reason. They seem to have been carried over from `codex-cross-check`'s "re-verify at most 2 times", violating P3 ("derive a ceiling from the nature of the work — never copy a default"), baseline B8 (no voodoo constants), and the delegation instruction ("a rule goes in with its reason in the same sentence"). In `prd-reviewer` the loop had not existed before, so it also violated the "behavior unchanged" instruction. In review I did not ask for the number's basis.
- lesson: When receiving delegated results, grep the diff for newly appeared numbers (ceilings · thresholds · budgets) and check **whether the sentence itself carries a derivation**; if not, re-derive it from the nature of the work (does each iteration need user approval · is the check deterministic). "Reported" is not "reviewed" — items reported as possible behavior changes get a decision before release.

## [category: workflow] Repairs and adjustments ship as patches — a minor only when consumers have something new to learn, a major is the user's call

- date: 2026-11-03
- situation: From 3.36.0 to 3.44.0 I bumped a minor every time, even for false-positive fixes and wording adjustments. The user pointed out, "You don't bump 1.X for every small change — small changes are 1.X.X, only big changes are 1.X, flagship launches are 1, 2, 3."
- mistake: With no deciding criterion for the version unit, I picked a minor out of inertia at each release. The version number could not tell the size of a change.
- lesson: Before a release, ask "is there anything consumers must newly learn or change?" If not, patch; if so, minor; a major is the user's decision. The canonical criterion is `docs/harness-anatomy.md` §08 "Version units".

## [category: workflow] When fixing a harness from evaluation results, make the right design the default instead of dodging the penalized items

- date: 2026-11-27
- situation: After the OT26-build evaluation I wrote an improvement plan for the OK harness. The first draft ran "penalty factor → countermeasure", and the user pointed out, "if we fix it your way, development should be carried out with a more correct design, not merely avoid the penalty factors." The same day the user also reaffirmed, "if conditions are identical for everyone and it is not a grading error, don't touch it; verification is for more accurate measurement, not for raising scores."
- mistake: I organized the document around the metrics, which left room for benchmark-specific names (endpoints, FR numbers) and for "changes that only raise the metric" to get mixed in.
- lesson: For each item write "design principle → why it is right → where the harness derives or enforces it (skeleton · card · mechanical check)", and cite the metrics only as evidence. Measure whether it was applied by structure first, not by score (DB imports in routes 0 · request-ID header · operations with only `default` 0 · unmapped FRs 0).

## [category: rule] A design rule kept only in a detailed guide is never loaded under the rules-only default — a blind spot created because the guide A/B scored only items the cards cover

- date: 2026-11-27
- situation: In OT26-build the OK output lost points in all three runs for SQL inside routes (46% of handlers) · no request ID · 4xx not declared in the spec · no idempotency key on point mutations. The layer rule lived only in `guides/backend/fastify/resources/project-structure.md` §5 and the request ID only in `api-endpoints.md`; after 3.36.0 moved the detailed guide to opt-in (default no), neither reached a consumer who installed only the cards. The card's "look up wiring and examples in the `backend-guide` skill" was a dead pointer when it was not installed, and even when installed, skill invocations in the A/B were zero.
- mistake: The guide A/B scored only the traps the cards cover (NUL · log leaks), so it concluded "the cards are enough" held for design items too. When changing the default, I did not recount "the rule set a consumer receives with the default install".
- lesson: Put rules that decide design not in assets that depend on being invoked (skills) but in cards loaded by path, the init skeleton, and mechanical checks (3.47.0 `backend-design.md`). A decision that changes a default recounts "what the consumer receives under the default" item by item, and the A/B must include in its tasks the items the changed default loses. What a card points to must read differently depending on whether it is installed (no dead pointers).

## [category: tooling] Two false positives in the end-of-turn gate used up the block count and 370 screens ended uncompared — I trusted the runner's "done" as completion

- date: 2026-12-07
- device: scripts/build-gate.sh · rules/workflow-routing.md (P4)
- situation: A long build run (no instruction text). The session ended by itself and the runner said done, yet `/design-conformance` and `/completion-review` had run 0 times, with 109 checks and 370 screens still open. The gate sent it back 6 times: three for "no FR mapping table" (a 506-row table existed — it could not read `FR-AUTH-001`) and three for "the last edit is after the last verification" (re-verifying gave the same time — it had picked the last line of the merged index, that is a subagent's old verification, not the latest time). Because the table reason had to clear before the remaining plan was looked at, the screen comparison was never judged once.
  The front end leaked too: the slice block's completion evidence had `/design-conformance`, but main paraphrased it in the brief as "take screenshots and compare them with the PNGs", so the implementing agent never called the procedure.
- mistake: The rehearsal had 2 screens, the `FR-001` format and a short chain. I never ran the shapes that appear only on large input (module-prefixed ids · subagents that finished earlier · a remainder that cannot be cleared in three blocks) through it.
- lesson: A false positive on one reason must not block the judgment of another — a reason already stated steps aside, and the ceiling counts **the same reason that is not advancing**, not the kind. After merging several records, pick the "last" by time. Judge completion by the number of remaining items, not by the end of the session. Before a long run, re-run the gate on the real working folder of the previous run and check that the reasons are right.

## [category: workflow] It matched the design but did not work — every piece of completion evidence was about looks, and the substitution rule even allowed device functions

- date: 2026-12-07
- device: skills/prd-generator · skills/design-conformance · skills/ui-ux-design/scripts/ui-probe.sh · scripts/build-gate.sh
- situation: The user pressed the result of a long build run and pointed out that tapping the hint text in an input field did nothing, the calendar icon and the country-code ▼ were decoration, and the capture screen showed the design's food photo instead of a camera. Measured: 14 of 24 inputs had dead places (a 21px input inside a 60px frame), `getUserMedia` was called 0 times, and biometric authentication was a "Verify / Fail" window. Some 1,700 tests all passed.
- mistake: (a) Screen comparison · the asset check · the reviewer's design lens all asked "does it look the same?" and nothing asked "does it press?". The tests put values in by label and never went through the place where users press. (b) The rule "if you cannot use it, change only the source and keep the screen" used device sensors as its example, so capture became a file picker plus an example photo on the grounds that the verification environment had no camera, and the asset check demanded that photo be used. (c) The PRD narrowed "default country" into "the only choice" and no rule stopped narrowing.
- lesson: A design is a picture of one moment while it works — decide what each element is by asking "in a shipped app of the same kind, what does this do?" and make the usual behavior the default (canonical: `skills/prd-generator/references/behavior-contract.md`). Do not list cases (calendar · country code) as rules — the next product's elements are not on the list. Checks go by shape and reaction, not by name. Completion evidence carries both the look and the pressing, and when the environment has no device you change the way of verifying, not the function (a fake device).

## [category: workflow] A guess became the source and findings vanished with the conversation — copies outside the document beat the original

- date: 2026-12-07
- device: skills/prd-generator · skills/prd-reviewer · scripts/build-gate.sh · rules/workflow-routing.md
- situation: The PRD of a design session with no instruction text settled a live map as one picture for everyone, a country picker as a single entry, and a "photo or video" attachment as photos only. The review in the same session found this, and the session ended with nothing applied.
- mistake: (a) Seven screen analyses left two minutes before the PRD skill was loaded — none of them read the behavior contract, and their brief asked "what replaces this in our environment?". Those notes became the decision log and then the PRD's "basis". The rule against it ("default country" -> "the only country") was already written. (b) The findings existed only in messages, and the review skill applied "only approved improvements", so an unattended run had no way to apply them. The main session waited for a combined result from a subagent that had already ended, and the stop gate did not judge because no source had been edited.
- lesson: Do not add a rule next to the rule that was broken — remove the intermediate step the rule does not reach. The only source of a requirement is the input the user gave (not a document an AI wrote, not the build environment), and a finding is kept as the state of the document, not as a report. The gate asks "is what this session made in a finished state?", not "what was edited?".

## [category: workflow] The AI dropped a feature in the input as a "default" and the gate treated that as a decision

- date: 2026-12-09
- device: skills/prd-generator · skills/prd-reviewer · scripts/build-gate.sh
- situation: The benchmark run9 PRD dropped one feature specified in the planning document (photo-based attribute analysis) from scope as a common decision. The grounds were "there is no model at runtime", unresolved rights, and "no frame upload", and §6 wrote it as "default, user confirmation recommended". With no PO in the run the default became the scope.
- mistake: It used the environment as a source. Instead of a design that satisfies the conflict between inputs (server analysis ↔ no frame upload) — on-device inference — it resolved it by deleting the feature. It used a risk (data rights) as a reason to exclude. The "default" mark was not an open item, so it passed the PRD gate. The user's remark: "if it is in the planning document, you should have developed it".
- lesson: Excluding a feature the input specified cannot be a default — the only sources are the input's own place or a user decision, and any other cut is an open item that holds the PRD in Draft. Resolve a conflict only by "satisfy both → otherwise choose one side", and leave a risk in the risk column. Details: orangekit-bench analysis/run9-harness-findings.md #27.

## [category: workflow] A check with no place to accept a legitimate exception forces either a false entry or permanent incompleteness

- date: 2026-12-09
- device: skills/design-conformance/scripts/conformance.sh · skills/figma-asset-extractor/scripts/figma_bundle.py
- situation: At the close of run9 the picture-usage check failed on 2 items. One was the extractor merging dots of the same shape and a different color into the first color and pointing at a picture different from the screen; the other was a draft element hidden by a sheet. The only way through was to write the implemented screen as "excluded", and the session refused.
- mistake: The check's exception unit was the screen, so there was no way to legitimately drop one picture. The user's remark: "those two are not so much check failures as things to treat as exclusions".
- lesson: A blocking device must accept a legitimate exception **with grounds** and let it through — fix the shape of the grounds (a PRD row · a user decision · an input mismatch) and have a machine cross-check it. With no place to accept an exception, the device invites a false entry. In the same release (3.55.0) the extractor's icon key now includes the color actually painted, removing the cause of the criteria splitting in two.

## [category: workflow] The harness's standard is production, and token efficiency is a design standard

- date: 2026-12-09
- device: rules/backend-design.md · rules/workflow-routing.md · skills/test-driven-development
- situation: In the run9 correction, demo data went into a migration switched on by default, and 63% of the total time was waiting on limits (the main session context grew to 890,000 tokens · the same full e2e repeated · flaky tests re-run).
- mistake: The convenience of the test environment (reproducing the design scene · re-running until green) set the defaults. The user's remarks: "a tool used for real production-level implementation", "harness engineering and loop engineering that always consider an efficient approach so as not to overuse token cost", "flaky tests are also harness improvement items".
- lesson: Production is the default and the test environment is a settings bundle on top of it (production settings carry no demo or mock keys). A repeating device has a machine-judged end condition, turns into diagnosis on the same failure twice, and lets documents carry state so the main context does not grow.

## [category: rule] An unscoped efficiency rule put into an always-on card pushed out another phase's prohibition

- date: 2026-12-10
- device: rules/workflow-routing.md · scripts/security-check.sh (prior-knowledge gate)
- situation: In the 3.55.0 working-copy rehearsal, main launched 6 screen-analysis subagents before `/prd-generator` and made analysis notes. The 3.54.0 rehearsal on the same input called the skill first.
- mistake: The newly added "P4 orchestration" in the always-on card (split the delegation · reports go in files · main does not read long output) had no stated scope. "Do not hand out an analysis of the input separately" was one phrase in the P2 cell, and the "new product" row only matched when a planning document was present. The user's remark: "why did it suddenly become like that again? … so this never happens again".
- lesson: When adding an always-on rule, write **when it applies** on the first line — an unscoped general rule beats another phase's prohibition. A prohibition where order matters (do not do this before the skill) is kept not by prose but by a machine judgement at that moment (the prior-knowledge gate).

## [category: workflow] The harness's unit of specification · implementation · verification was the screen (the picture), so behavior was empty

- date: 2026-12-11
- device: skills/prd-reviewer/scripts/prd-lint.sh · skills/design-conformance/scripts/conformance.sh · skills/ui-ux-design/scripts/ui-probe.sh · scripts/build-gate.sh
- situation: The user used the run9 output directly in the iOS simulator. The rules were implemented and the unit tests passed, yet Continue would not tap for no reason, the phone number took digits without end, a PIN typo could only be fixed with backspace, the country code was fixed at +62 (the same data built three times), the screen stayed zoomed after input, sub-screens had no back or edge swipe, and the back button looked different on every screen.
- mistake: The PRD · contract · verification covered only the normal path and picture match — mentions per asset: 54 for screens : 1 for verification. Common behavior the input did not state (wrong input · fixing · back · close) was decided by nobody, policy values were not a unit of proof, and common features were rebuilt per screen. The user's remarks: "isn't it implemented focusing only on what shows on the screen in design", "for general and common features, the best option for user convenience — but you must not arbitrarily build a specific feature that was not defined", "one common feature and design identical on every page that needs it".
- lesson: Change the unit to behavior (3.55.0 integrated plan G) — (1) a per-element-type baseline (behavior-contract) fills the input's silence but does not decide whether a feature exists (2) the PRD behavior table (F- field dictionary · R- rule table · display language · stack pinning · `.nav` per screen) (3) one field · common part used by every screen (conformance cross-check) (4) proof behavior first (build-gate F-/R- · acceptance-criteria item mapping, ui-probe interaction exploration) (5) a person's finding goes back as an element-type default (rules/lessons.md). Details: orangekit-bench analysis/run9-harness-findings.md #44~#56 · integrated plan G.

## [category: workflow] The harness tried to cover in advance even the environment of a test a human does

- date: 2026-12-11
- device: skills/ui-ux-design (native-smoke.sh · real-env-checks.md) · scripts/build-gate.sh (the usage-test gate's native · human-check-list judgement)
- situation: Enhancement items H3 · H4 put a simulator-run smoke, a local environment profile (certificates · proxy), and a human-check-list document with its gate judgement into the harness.
- mistake: It bundled "the team trying it itself before handing over" and "worrying about the environment a human will test in on their behalf" into one layer. The latter differs per environment, so scripts only multiplied and the gate gained an exemption hole. The user's remark: "the harness is a product-development agent team … what a human tests is the human's own domain … if anything is added, ask which test environment they prefer and set it up immediately to match the answer".
- lesson: The harness scope ends at the team's internal verification (a flow usage test that runs in a browser · input exploration). The human's test environment is asked once at close and set up as answered — not covered in advance by scripts and gates.

## [category: workflow] Waiting time on limits was called "waste"

- date: 2026-12-11
- device: (report · analysis) orangekit-bench analysis/run9-harness-findings.md #23 · #32
- situation: As grounds that the harness's "team" area is weak, it was reported that "the biggest waste (63% waiting on limits) came from here".
- mistake: The waiting is the result of the plan's limit, not waste the harness made. What the harness can answer for is the **token consumption** that filled the limit quickly (duplicate builds · re-comparison · a growing main context), but the result (waiting) and the cause (consumption) were tied in one word, and the cause was also pinned entirely on the delegation structure. The user's remark: "if you mean the time waiting because the limit filled, that is a limit problem, not a waste problem".
- lesson: When talking about efficiency, call only quantities the harness can change (tokens spent for the same result · repetition counts) waste, and record environmental results such as limits and waiting separately. Before pinning a cause on one area, split it by per-item figures.

## [category: workflow] A skill that does not fire was compared as present/absent

- date: 2026-12-11
- device: skills/prompt-enhancer (measurement design)
- situation: To see whether results worsen when the skill is removed, the same 6 requests were run 24 times each under two conditions, skill present/absent, twice (without and with the rule card).
- mistake: It did not first confirm that the skill is actually invoked. Skill invocations were 0 in all 48 runs, so the two conditions were effectively the same condition, and the result comparison (full marks on both sides) measured nothing. One trial run had already shown 0 invocations, yet the whole set was run. The user's remark: "this seems like a meaningless verification".
- lesson: A present/absent comparison needs **confirmation that the subject fires first** — if a few trial runs show 0 firing, stop the comparison and report "it does not fire" as the result. To measure the skill's value, compare a forced-firing condition (direct invocation) with non-invocation.
