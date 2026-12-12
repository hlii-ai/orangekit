<!-- orangekit-catalog: close v1 -->
# close — modal · sheet close

## Spec
- **One component** (modal · bottom sheet) has every way to close: the ✕ button · pressing outside (the dark area) · for a sheet, dragging down · Esc / system back. Look · position · behavior are the same on every modal
- When opened, focus goes inside (focus trap), and when closed it returns to the button that opened it. The screen behind is blocked from scrolling · clicking
- A modal with input confirms before closing if there are unsaved values (`exit-confirm`). Whether a dangerous confirmation dialog (delete) can be dismissed by pressing outside is also decided by the input
- Accessibility: `dialog` role · title linked · the ✕'s name "Close" · touch target 44px or larger
- Draw inside the safe areas (notch · bottom bar)

## Acceptance scenarios
- **close.1 · ✕** Open a modal and press ✕ → it closes and focus returns to the button that opened it
- **close.2 · outside · Esc** Open and press outside; open again and press Esc → both close
- **close.3 · confirm to keep input** Try to close a modal with typed input → a confirmation shows and pressing "Keep editing" leaves the values intact
- **close.4 · lock behind** Press the screen behind while the modal is open → it does not respond

## When the input says otherwise
Whether pressing outside is allowed · dragging down · confirmation: the input wins. For a modal whose design has no close button, `[question]` (recommendation: add ✕ — a modal with no way out is a dead end).

## What it does not do
Do not rebuild the modal per screen. Do not build auto-close (a timer) · re-show (don't show again) that are not in the input.
