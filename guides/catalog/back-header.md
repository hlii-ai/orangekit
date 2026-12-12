<!-- orangekit-catalog: back-header v1 -->
# back-header — back header

## Spec
- **One component** (title + back button on the left + a slot on the right) is used by every stacked screen · step flow. Look · position · behavior are the same on every screen. A top-level tab has no back button
- Back = the previous screen (scroll · input preserved). If the user entered directly by deep link and there is no previous screen, go to the app's natural parent screen. A step flow goes to the previous step (input preserved)
- The same action is also wired to the system back (Android) · edge swipe (iOS) · browser back. A web app (added to the home screen · web view) has no browser buttons, so provide a visible back button + edge swipe yourself
- If there is unsaved input, confirm before leaving (`exit-confirm`). Back after completion · payment does not repeat the submission
- Accessible name "Back" · touch target 44px or larger · the title is the screen title (one line, ellipsis)

## Acceptance scenarios
- **back-header.1 · normal** Go from a list into a detail and press back → the list shows and the scroll position is unchanged
- **back-header.2 · deep link** Enter directly at the detail screen's address and press back → the in-app parent screen (the list) shows
- **back-header.3 · edge swipe** Swipe from the left edge to the right → same result as back (nothing happens on a top-level screen)
- **back-header.4 · step flow** Press back at step 2 → step 1 shows with its input kept
- **back-header.5 · consistency** Open two screens that have back and compare → it is the same component, so position · look · name are the same

## When the input says otherwise
The title · right-hand button · back icon shape that go in the header: the design wins (once, inside the component). For a screen whose design has no back button, "none" is the input, so `[question]` (recommendation: a stacked screen should have one).

## What it does not do
Do not build a back button per screen. Do not add home · menu · search buttons that are not in the input to the header.
