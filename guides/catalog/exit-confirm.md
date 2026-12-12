<!-- orangekit-catalog: exit-confirm v1 -->
# exit-confirm — exit confirmation

## Spec
- Confirm before leaving **only when there is unsaved input (dirty)** — if there is no input or it is saved, do not ask
- The same confirmation on every way out: back button · system back · edge swipe · tab switch · link · modal close · (web) reload/tab close (browser confirmation)
- In the dialog the names of the two choices are the actions: "Keep editing" (default focus) / "Leave" — "Yes/No" is forbidden. "Leave" discards the input
- Confirming an irreversible action (delete · payment) is separate: one line saying what happens + a button named for the action
- Accessibility: `alertdialog` · first focus on the safe side

## Acceptance scenarios
- **exit-confirm.1 · no prompt** Press back without typing anything → it goes to the previous screen without a confirmation
- **exit-confirm.2 · prompt** Type something and press back → the "Keep editing" / "Leave" confirmation appears
- **exit-confirm.3 · keep · leave** Press "Keep editing" in the confirmation → the screen and input are unchanged. Press back again → press "Leave" → it goes to the previous screen

## When the input says otherwise
Confirmation text · threshold (which input counts as dirty): the input wins. If it says automatic draft saving without a confirmation, that is the input (do not attach this item).

## What it does not do
Do not build draft saving · draft recovery (only when the input has them). Do not attach a confirmation to a screen with no input.
