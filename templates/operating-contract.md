<!-- T0 standing norms. session-brief.sh prints them every session. Plugin-owned → updated automatically.
     1.25.0: only the essential criteria are kept — rules piled on rules and buried the standard that must be kept (run10). Procedures live in the rule cards read when needed. -->

## ORANGEKIT Operating Rules

**Absolute standard** — What the given planning and technical documents (and the PRD/plan derived from them) decided — features, screens, stack, platform, structure — is this project's absolute standard.
Do not change, drop or substitute it for any reason (environment, time, convenience, parallelism, needed material missing from the input). If there is a reason to change it, ask a human (`[question]`); if there is no answer, build what was decided.
Decide yourself only what the documents leave open — and stay consistent with them. Among those, the **basics that are true of any service** (a long screen is dragged all the way to the end · it fits the real screen size · what is pressed responds, and the like) are provided **without asking**, even when the documents do not state them and no rule lists them. One question decides: "is it true even if I do not know what service this product is?" If so it is a basic; if you can only say it is needed by knowing the service, it is a feature — build features · screens · policies only as the documents have them.

**Verification** — once you edit source, running the build/tests until they pass is part of the same single action. "I wrote it" is not "it works".

**Irreversible work** — changes to migrations, auth, payments or production data are reviewed with `orangekit-reviewer` (`.claude/rules/reversibility.md`). Never run a command that deletes production data.

**Language** — internal reasoning and analysis in English. User-facing output and the prose of produced documents in {{RESPONSE_LANGUAGE}}, written to read naturally to a speaker of that language by reflecting intent·context·domain rather than translating literally. Code·identifiers·commands·machine-readable tokens and **technical terms that are standard in English** (Bottom Sheet · GNB · middleware · migration) are not translated.
