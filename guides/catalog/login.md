<!-- orangekit-catalog: login v1 -->
# login — social · email login

## Spec
- **Only the method buttons the input named** show (social providers · email). Do not fill in provider buttons that are not in the input. Provider logos · wording follow the provider guidelines · the design
- Email login uses the `email` + `password` items (autofill `username` · `current-password`). While submitting, the button locks and shows progress, and pressing twice quickly still makes one request
- A failure gives a reason and a retry path: wrong credentials (one wording) · network (retry) · provider cancel (quietly back to the login screen) · no account (a sign-up path only when the input says sign-up). The input stays on failure (the password may be excepted)
- On login success → to the screen the user was heading for (`returnTo`, internal paths only), else the first screen the input decided
- When the session ends, send to login but let the user come back to the screen · input they were on
- Logout is immediate without confirmation (unless the input says otherwise) and clears the local token · cache

## Acceptance scenarios
- **login.1 · normal (email)** Submit with a valid email · password → after a progress indicator the screen the user was heading for (or the first screen) shows
- **login.2 · normal (social)** Press a social button and the provider returns success → the first screen shows
- **login.3 · violation** Enter a wrong password → one wording, "Incorrect email or password...", shows and the email remains
- **login.4 · cancel · error** Close the social window / the network is down → a cancel leaves the login screen as is, an error shows the reason and retry
- **login.5 · double press** Press submit twice quickly → there is one request

## When the input says otherwise
Provider list · sign-up path · keep-me-signed-in · whether logout confirms: the input wins. Conflicts about social button order · whether email login exists are a `[question]`.

## What it does not do
Do not build sign-up · password recovery · email verification · two-step verification · automatic account linking (only when defined in the input). The auth server · token issuance are decided by the stack guide's auth section.
