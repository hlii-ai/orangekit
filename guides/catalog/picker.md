<!-- orangekit-catalog: picker v1 -->
# picker — country · list picker

## Spec
- The current value is always visible, and **what was picked can be reopened and changed**. If there is a default, start with the "default" value selected
- 12 items or fewer → the platform default picker (web `<select>` · a native sheet). More → **search** (typing filters, with a no-match notice). A country list searches by both name and code (the phone country code)
- Open, pick and close by keyboard · screen reader (`combobox`/`listbox` semantics · close with Esc · focus returns)
- Closing without picking leaves the value as it is. If required and empty, the reason is under the field
- Item data (country · code) comes from one place — do not copy the list per screen

## Acceptance scenarios
- **picker.1 · normal** Open the list and pick an item → it closes and the picked value shows in the field
- **picker.2 · change** Reopen a field that already has a value and pick another item → the value changes and the previous value is gone
- **picker.3 · search** Type some letters in a list with many items → only the filtered items show, and if there is no match a no-match notice shows
- **picker.4 · cancel** Open and then close with Esc or by pressing outside → the value is unchanged

## When the input says otherwise
Items · order · default · multi-select: the input wins. If there is really only one thing to pick, remove the look that suggests it can be picked (▼).

## What it does not do
Do not add items that are not in the input to the list. Do not decide the countries the service supports from the country list (the support scope is an input rule).
