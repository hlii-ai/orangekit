<!-- orangekit-catalog: email v1 -->
# email — email

## Spec
- Block on input: strip whitespace (including paste and trailing spaces) · email keyboard (`email`) · auto-capitalize off · auto-correct off · autofill `email` (login `username` · sign-up `email`)
- Immediate notice: on blur, if the format (`@` and a dot in the domain) is wrong, one line under the field. Do not notify while typing
- Comparison · storage use the value normalized to lowercase. The screen shows what the user typed
- Even when the format is right, do not judge whether the address really exists (that is a verification email — only when the input has it)
- Disabled reason: if empty or the format is wrong, the reason is under the field

## Acceptance scenarios
- **email.1 · normal** Enter a valid address and move to another field → no error. It is accepted even with mixed case and the stored value is lowercase
- **email.2 · violation** Enter a value without `@` and move to another field → a format hint shows under the field and the input stays
- **email.3 · cleanup** Paste an address with leading and trailing whitespace → it goes in without whitespace and there is no error
- **email.4 · fix** With the error showing, fix it into a valid address → the error disappears

## When the input says otherwise
Policies such as allowed domains · company-mail-only: the input wins (rules table R-). If the input says a username instead of email, do not attach this item.

## What it does not do
Do not build verification mail · email duplicate checks · domain suggestions · newsletter consent.
