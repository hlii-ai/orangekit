<!-- orangekit-catalog: states v1 -->
# states — empty · loading · error states

## Spec
- Every screen that shows async data has **five states**: loading · present · empty · error · offline. Every screen uses one component each (`Loading` · `Empty` · `Error`)
- Loading: at first reserve the space (skeleton · spinner) so the layout does not jump; a background refresh does not erase existing data and shows a small indicator. Accessibility `role=status`
- Empty: **what is empty + what to do next** (an action button if there is one). Operator content is the screen on launch day (zero items is normal)
- Error: the reason in the user's words + a **Try again** button (pressing it re-runs the same request). Do not show internal messages. Do not erase input · scroll
- Offline: the connectivity message takes priority over the error. If possible show the last data and mark it. Retry automatically when back
- Loading · errors of load-more (pagination) are separate at the end of the list (do not change the whole screen)

## Acceptance scenarios
- **states.1 · loading** Serve data slowly → a loading indicator shows and switches to the list when done
- **states.2 · empty** The server returns an empty list → what is empty and the next action show (it is not a blank screen)
- **states.3 · error · retry** The server fails → the reason in the user's words and "Try again" show, and pressing it re-sends the request and on success the list shows
- **states.4 · offline** Open with the connection cut → a connectivity message shows (not an internal error text) and when the connection returns it fills in automatically
- **states.5 · load-more failure** The next-page request fails → the list already shown stays as is and a retry shows at the end

## When the input says otherwise
Empty · error wording · illustration · action button: the input (design) wins — into the component's content slot. If the design has no error state, this item's default is the assumption (`assumption (default quality bar: states)`).

## What it does not do
Do not lay demo · sample data in the empty-state place. Do not build refresh rules (auto polling) · offline storage (outbox) that are not in the input.
