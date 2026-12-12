<!-- orangekit-catalog: password v1 -->
# password — password

## Spec
- The default is a hidden value + a **show toggle** (pressed state · accessible name "Show/hide password"). Pasting is allowed (password managers). Autofill `current-password` (login) · `new-password` (sign-up · change)
- Rules (length · character classes) are the input's R- rules. If the input does not say, only 8 characters or more. The rules **are shown before typing** (a checklist) · and whether each is met changes as the user types
- If there is a confirm field in the input for sign-up · change, a mismatch is shown immediately under the confirm field. Do not build a confirm field that is not there
- Auto-capitalize · auto-correct off. Do not trim leading and trailing whitespace (it is part of the password)
- The login failure wording is one only: "Incorrect email or password" (do not reveal which was wrong)

## Acceptance scenarios
- **password.1 · normal** Enter a value that satisfies the rules → it is hidden and the rules checklist turns fully met
- **password.2 · show** Press the show toggle → the typed value shows, and pressing once more hides it again
- **password.3 · violation** Enter a value shorter than the rule and move away → which rule is not met shows under the field
- **password.4 · fix** With a confirm field and a mismatch, fix the confirm field to match → the mismatch message disappears

## When the input says otherwise
The input's rules · whether there is a confirm field · whether there is a show toggle win. Requests below the floor, such as forbidding paste, are followed but with a `[question]`.

## What it does not do
Do not build password recovery · change · a strength meter (score) · login-attempt lockout (only when the input has them — then the lockout shows the reason and when it unlocks).
