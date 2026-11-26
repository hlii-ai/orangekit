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
<!-- orangekit-rule-version: 3.47.0 -->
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

## What is not here

Secret placement · input · authorization boundaries → `.claude/rules/security.md` · stack-specific traps → `.claude/rules/stack-*.md` · wiring examples → the detailed guide skills (if installed)
