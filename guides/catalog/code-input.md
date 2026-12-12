<!-- orangekit-catalog: code-input v1 -->
# code-input — PIN · OTP grouped input

## Spec
- The cell count (4-8) is an input value. Numeric keypad · autofill `one-time-code` (OTP) · one digit per cell. A PIN is hidden (`masked`) and an OTP is visible (hidden if the input says so)
- Typing moves to the next cell, erasing moves to the previous one. A paste is **split across the cell count** (spaces · hyphens removed). Auto-submit when the cells are full only if the input decided so, otherwise a submit button
- **Pressing any cell of a filled group clears the whole group and starts over** (one typo never blocks you)
- Mismatch · expiry sends the user back to the right step: wrong value → clear the group and show the reason + remaining attempts, expired → request again. When locked, show the reason and when it unlocks
- If resend is in the input, show the wait time as a number and disable it meanwhile (reason shown)
- Accessibility: the group is one group (label "Verification code, N digits"), each cell "digit N"

## Acceptance scenarios
- **code-input.1 · normal** Enter digits one after another up to the cell count → each digit moves to the next cell and when full the value is delivered as one code
- **code-input.2 · paste** Paste the whole code into the first cell → it is split and fills the cells
- **code-input.3 · fix (erase)** Enter some, then erase → it goes back to the previous cell, that cell empties and the earlier values stay
- **code-input.4 · fix (all)** Press the middle cell of a full group → all cells are cleared and focus goes to the first cell
- **code-input.5 · violation** Enter a letter → it does not go in. The server answers wrong → the group is cleared and the reason (remaining attempts) shows
- **code-input.6 · lock** The server answers locked → input is disabled and the reason and unlock time show

## When the input says otherwise
Cell count · masking · auto-submit · attempt count: the input wins. If the input drew a single-line input without cells, use a single line + the same blocking rules.

## What it does not do
Do not build sending the code (SMS · mail delivery) · code issuance · a biometric replacement — this item is the receiving input only. If the input has no PIN · OTP, do not use it.
