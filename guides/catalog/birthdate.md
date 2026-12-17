<!-- orangekit-catalog: birthdate v1 -->
# birthdate — birthdate

## Spec
- Paging a calendar back by decades is a pain for a birthdate → the default is **year · month · day numeric input** (order follows the regional format). If the input drew a calendar picker, **draw lists to pick day · month · year plus a confirm button inside the screen** — labels and month names in the display language, and the value does not change until confirm is pressed. Platform and browser pickers are drawn in the device language and commit the value mid-selection, so use them only when the display language simply follows the device language. Do not build a month calendar grid
- Block on input: digits only · 4-digit year · 2-digit month · 2-digit day, moving to the next cell when the digit count fills. Tell the user about a date that does not exist (February 30)
- Range: no future dates · the lower bound is an input value (1900 if none) · an age limit, if any, is an R- rule (from the input)
- Immediate notice: on blur, if the date does not hold or is out of range, under the field
- The value is stored as one ISO (`YYYY-MM-DD`), the screen shows the regional format

## Acceptance scenarios
- **birthdate.1 · normal** Fill year · month · day validly → accepted without error and the value is ISO
- **birthdate.2 · violation** Enter February 30 or tomorrow's date and move away → the reason shows under the field and the input stays
- **birthdate.3 · auto-advance** Fill the 4-digit year → focus goes to the month
- **birthdate.4 · fix** After the error shows, fix the day → the error disappears and year · month stay

## When the input says otherwise
If the input names an age limit (N years or older) · a range, follow it as an R- rule. If the design is a calendar picker, implement it with the lists + confirm button from the spec, with the same range rules.

## What it does not do
Do not build an age readout · zodiac sign · identity verification.
