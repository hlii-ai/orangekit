<!-- orangekit-catalog: tabbar v1 -->
# tabbar — tab bar

## Spec
- **One component** appears on every top-level tab screen in the same look · same place (fixed at the bottom). Tab count · names · icons are the input. On sub-screens (stacked screens) it shows or hides as the input says
- The current tab is distinguished not only by color but by shape (weight · fill) + `aria-current`. Each tab's touch target 44px or larger · the label is always visible
- **Bottom safe-area margin** (`env(safe-area-inset-bottom)` · native uses the safe-area inset). When the keyboard rises the tab bar does not cover the input (hide it or do not push it up above the keyboard)
- Switching tabs preserves each tab's stack · scroll. Pressing the already selected tab again goes to the top of that tab (the first screen, if it is a stack)
- A badge (notification count) only when the input has it, as a number, with 99+ handling

## Acceptance scenarios
- **tabbar.1 · normal** Press another tab → that tab's screen shows and only that tab is marked current
- **tabbar.2 · press again** Press the tab icon again for a tab that went into a detail → that tab's first screen (the top) shows
- **tabbar.3 · preservation** Scroll in tab A, go to tab B and come back → the scroll position is unchanged

## When the input says otherwise
Tab layout · order · whether it shows on detail screens: the input wins. If there is only one tab, do not build a tab bar.

## What it does not do
Do not build tabs · a center button (+) · badges that are not in the input. Do not draw the tab bar separately per screen.
