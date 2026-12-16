---
paths:
  - "src/**"
  - "app/**"
  - "apps/**"
  - "packages/**"
  - "services/**"
  - "server/**"
  - "backend/**"
  - "api/**"
  - "lib/**"
---
<!-- orangekit-rule-version: 3.57.5 -->
<!-- Universal rules of backend design. Stack-specific traps belong to stack-*.md, and secret placement, input and authorization boundaries belong to security.md, so they are not here.
     Basis: in the product-development comparison evaluation (2026-11, 5 harnesses x 3 runs), outputs with only the rule cards installed collapsed at the same spots
     in all three runs — SQL inside route files (46% of handlers) · no request ID in responses · 4xx not declared in the spec · no idempotency key on point mutations.
     All of these lived only in the detailed guides or nowhere, and the guides were not invoked even when installed. So they were raised into a card that does not depend on being invoked. -->

# Backend Design Card

## Layers — HTTP translates, rules live in services, storage lives in one place

- A route or handler unpacks the request, extracts the authenticated principal, **calls a service or query function**, and turns the result into a response. Do not put
  SQL, transactions, or vendor calls inside a handler — the idiom of keeping routes and queries together in a module folder makes that feel natural. The same query then
  gets duplicated in the admin API and in batch jobs, and verifying one rule means bringing up the whole app and DB.
- Put business rules in service functions that know nothing of the framework's request object, and split the judgments (validation · calculation · permitted transitions) out as **pure functions**
  unit-tested without a DB. One service function owns the storage and transaction boundary — the rollback scope shows in the function name.
- Keep external vendors in `integrations/` (or `adapters/`), **one file per vendor**. URL · headers · payload · status-code interpretation end there, and only a narrow result
  (issued · duplicate · rejected · outage) is returned to the domain. If every call site interprets status codes, the same vendor logic gets copied into five places.

## Operational visibility — one request must be traceable end to end

- Carry a request ID in the response header (`x-request-id`) and in **every log line of that request**. It is the only key linking logs to a user's complaint during an incident.
- Log a 5xx at error level from the one root error handler, with the request ID · cause (SQLSTATE · vendor name) · stack (bind values and tokens excluded —
  `security.md`). A 5xx log without a cause pushes the cost of reproduction onto a person.
- Log an external-service failure at warn or above with the service name, and surface it in the dependency status of the readiness response. If it is not visible it gets misdiagnosed as "our bug".

## Contract — the spec states the behavior

- For each operation, **declare every status code it can actually return** (401 · 403/404 · 409 · 422 · 429 · 503). Do not lump them into a single `default` —
  generators quietly produce a `default` for you, and a response not in the spec is one a client cannot handle.
- Expose the error envelope's `code` as an **enum** from the project's error catalogue. A free string cannot be branched on by clients. Answer an external outage with a code
  that is in the contract (for example `UPSTREAM_UNAVAILABLE` 503).
- A mutation with a hard-to-reverse side effect — money · points · stock · issuance by an external party — takes an **idempotency key** (`Idempotency-Key`) and returns the same
  response to a repeat request with the same key. Mobile retries are normal behavior and a double deduction is an incident.
- Every list takes a `limit` (with a ceiling) and a cursor, and filter parameter names are uniform across resources. A list with no ceiling becomes an outage once the data grows.
- A bulk write (sync · batch recording) does not emit SQL proportional to the row count — use batch inserts or aggregate queries. 150 SQL statements per request is the first thing to collapse under load.

## Defaults when the spec is silent — pick these without asking

A decision that the PRD, the contract and the existing code do not settle defaults to the values below. If the project `CLAUDE.md` or an existing code pattern differs, that wins
(the routing card's precedence). Why: three builds from the same PRD (2026-11 · 3 runs) each had a **different run** as the best per area, and every difference was an
improvised decision where the spec was silent — a single "sync once every 5 minutes" in one run produced 41 of the 57 acceptance-check failures.

| Decision | Default | Operational reason |
| --- | --- | --- |
| Sync · refresh | When the user opens the screen, pull the external source (device · health data · external API) **immediately** and reflect it. Put no server-side time-interval rejection ("once per N minutes" · `throttled`) — lock **only concurrent runs** (a lease per user and source) | The customer opens the app to see the steps they just walked, now. An interval limit saves no calls — it makes the screen wrong for that long |
| Clock for business-time rules | Date boundaries · deadlines · streaks are read **only through one app-clock module** (`clock`). That module's current time is the **wall clock** (`Date.now()` and the like) — using a monotonic clock (`performance.now()` and the like) for token `iat` · `exp` or deadline checks falls behind after the host sleeps, and a token just issued becomes "in the future". A monotonic clock is only for elapsed time (retry intervals · limits). Cutoffs by signup date or deploy date exist only when the PRD has an FR for them | With two clocks a test cannot move time and a midnight-boundary bug cannot be reproduced |
| SQL on the request path | Authentication in 1 statement (user + session JOIN), time injected as a parameter, a global gate every request passes through (maintenance · version) costs ≤1 SQL per request | One SQL statement in the spot every request crosses sets the whole throughput |
| Ownership of in-progress state | State with a start→end (session · ride · recording) is **created, ID-issued and owned by the server**. If a client ID must be accepted: an ownership check + an "one active" partial unique index | A PUT on a client-chosen ID becomes overwriting someone else's state (IDOR) and a concurrent-start race |
| Invariants · ledgers | Every invariant (INV) in the spec is put in a DB constraint (CHECK · UNIQUE · FK · partial index). A points · credits ledger is append-only + `idempotency_key UNIQUE` + a source-reference column | An app-side check is duplicated per path and one is missed. A constraint blocks every path at once |
| Idempotency key | **Lease** the key — claim the in-flight row first (with an expiry), a concurrent request with the same key gets 409, and if the process dies mid-request a resend takes over after the lease expires | "Store the first response" alone leaves a key whose request died midway incomplete forever |
| Shutdown | Finish in-flight requests, then close (`close()`), and force termination only at the deadline. Do not use options that forcibly cut connections | Every deploy cuts the payments · recordings that were in flight |
| Logging | info or above regardless of environment. Do not drop to `silent` because it is a test or CI | A 5xx in an environment with logs off has to be reproduced by a person |
| Boot · seed | One entry point brings up the API (readiness 200) → then the web. Do not put seed in a migration; split it in two — **reference data** (terms · code tables · calculation bases) is an idempotent command in every environment, **demo** (examples of operator content drawn in the design) is a separate command that runs only in development · test settings, and every row carries a provenance mark (`is_demo` and the like). Operator content in production starts at 0 and enters only through the admin path | If the web starts first the first screen looks like a failure. Demo in a migration · or on by default lands in the production DB — and the empty screen · the screen an operator filled is never verified |
| Structure | Judgments · calculations live in `domain/` (0 framework imports) + paired unit tests, external dependencies are injected through one `AppDeps`, batches · hooks are in one registry | Only pure modules can prove a rule without a DB. One injection point means one test double |
| Test isolation | Process state (limiter counters · caches) is cleared in setup or moved to the DB | The same test fails differently depending on run order |
| Scratch DB for verification | A suffix convention + the dedicated channel (`security-check.sh --scratch-db`). Do not DROP with a shared URL | `data-modeling.md` "Scratch DB for verification" |
| Environment separation | Split production / development / **test (verification)** settings by per-environment files or injection and make it visible in a name (`appEnv`). The code path is one — no "bypass if test" branch. Verification-only values (mock service addresses · fixed ports · a test clock) exist only in the test settings, and the production settings do not have those keys | If the settings are an http test host, the **verification runner** reproduces the security condition (`ui-probe --insecure-origin-ok`) — so correct code does not break only in verification |
| Derived aggregates | A screen computed from source data — rankings, statistics, summaries — computes **immediately on the first read when the periodic job's cache is empty**. "Refreshed every 4 hours" is a cache policy, not a reason for an empty screen | Data is visible on the first read right after the seed |

**A machine does the proof at the end** — 0 time-interval rejection codes in a sync-type endpoint · 0 `Date.now()`/`new Date()` outside `clock` ·
0 forced connection-cut options · 0 logger `silent` · `domain/` exists · `limit` on list responses. Put these greps in the project's `commands.verify`
and build-gate will point to running them instead of build/test.

## What is not here

Secret placement · input · authorization boundaries → `.claude/rules/security.md` · stack-specific traps → `.claude/rules/stack-*.md` · wiring examples → the detailed guide skills (if installed)
