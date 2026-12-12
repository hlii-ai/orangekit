<!-- orangekit-catalog: name v1 -->
# name — name

## Spec
- Names differ by culture: **do not narrow the character classes** (allow letters of every language · spaces · hyphens · apostrophes · periods). Block only digits · control characters · emoji
- One field (full name) is the default. Splitting into family name · given name only when the input says so (at least one character, and a single-word name is accepted)
- Trim leading and trailing whitespace · collapse repeated spaces into one · the length cap is an input value (80 characters if none) — input stops at the cap and the reason shows
- Autofill `name` (when split, `given-name` · `family-name`) · auto-capitalize per word · auto-correct off
- Immediate notice: on blur, if empty or containing disallowed characters, under the field

## Acceptance scenarios
- **name.1 · normal** Enter a single-word name and a name with spaces, one at a time → both are accepted
- **name.2 · boundary** Enter up to the cap and then more → it stops at the cap and a length hint shows
- **name.3 · violation** Press or paste digits · emoji → those characters do not go in (blocked) or the reason shows under the field
- **name.4 · fix** Move away leaving it empty so the error shows, then enter a name → the error disappears

## When the input says otherwise
If the input decided a minimum · maximum character count or allowed characters, follow it (rules table R-). A real-name verification requirement only when the input says so.

## What it does not do
Do not build name spell-checking · nickname duplicate checks · banned-word checks (only when defined in the input).
