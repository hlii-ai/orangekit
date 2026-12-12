<!-- orangekit-catalog: toast v1 -->
# toast — notification message (toast)

## Spec
- Every screen raises them through **one notification channel** (`notify`) — position · look · length · when they vanish are the same. Success · info vanish automatically (3-5 seconds), and **an error stays until the user dismisses it or retries**
- Read by screen readers (`role=status`/`alert`, errors use `alert`). Dismissible by keyboard · touch. Does not cover the safe area · tab bar · keyboard
- The same text raised in a row is merged (not stacked). At most 3 are visible at once
- Copy is in the user's language · one dictionary. Do not show internal error text (`error.message`) as is
- "Undo" for a reversible action (delete) only when the input has it, as an action button

## Acceptance scenarios
- **toast.1 · success** Press save → a success notification shows and vanishes after a few seconds
- **toast.2 · error** A request fails → an error notification shows and stays until the user dismisses it (or presses retry)
- **toast.3 · repeated** Do the same action twice quickly → the same notification is not stacked into two

## When the input says otherwise
Notification position · wording · duration: the input wins (once, inside the component). If the input drew a banner · inline text instead of a notification, that is the input.

## What it does not do
Do not build notifications that are not in the input (push · email · notification center · notification settings). This item is short in-app messages only.
