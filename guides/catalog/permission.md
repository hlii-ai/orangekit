<!-- orangekit-catalog: permission v2 -->
# permission — permission request (camera · location · notifications, etc.)

## Spec
- Ask **at the moment of trying to use the feature** (no batch request at app start). Before asking, show in one line why it is needed (the OS dialog may appear only once)
- Five states: not yet asked · allowed · denied (can be asked again) · **permanently denied** (the OS will not ask again → a path to settings) · **no device / unsupported**. Each shows different guidance and an **alternative** (a path that leads to the next item)
- After a permanent denial · enabling in settings and returning, **re-read** and refresh the state (if the user turned it on in settings but the screen is still blocked, it is a defect)
- **Not a secure connection** is a sixth cause — on the web · in a webview, camera · microphone · location · biometrics open only on https · localhost; on any other address the browser hides the feature (no camera API) or returns the same error as a denial (location error code 1). Check `isSecureContext` **first** and say "this works only over a secure connection" — guidance that says "no device" · "blocked" sends the user after a cause they cannot fix (found in a run: an http review address showed "no camera" · "the site blocked location")
- The app is usable even when denied: only that feature falls back to the alternative (manual entry · file picking). Even with permission, if there is no device (no camera), show the no-device guidance
- Once allowed, the feature opens straight away with no request screen

## Acceptance scenarios
- **permission.1 · request timing** Open the app and view the first screen → no permission dialog appears, and pressing the feature button requests after the reason guidance
- **permission.2 · allow** Allow at the request → the feature opens
- **permission.3 · deny** Deny at the request → the denial guidance and the alternative show and the rest of the app is usable
- **permission.4 · permanent denial** Open the feature in the permanently denied state → a "Turn on in Settings" path and the alternative show, and it does not try to raise the OS dialog again
- **permission.5 · no device** There is no device → not permission guidance but no-device guidance and the alternative show
- **permission.6 · not a secure connection** The feature is opened on an address that is not https · localhost → not "no device" · "denied" but guidance that a secure connection is needed, and the alternative show

## When the input says otherwise
Permission wording · alternative · request timing (e.g. up front at onboarding): the input wins. Do not request a permission that is not in the input.

## What it does not do
Do not request a permission in advance when the feature is not in the input. Push-notification token issuance · background location only when the input has them.
