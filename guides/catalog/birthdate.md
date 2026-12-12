<!-- orangekit-catalog: birthdate v1 -->
# birthdate — birthdate

## Spec
- Paging a calendar back by decades is a pain for a birthdate → the default is **year · month · day numeric input** (order follows the regional format); if the input drew a calendar picker, the platform picker (a form that picks the year first). Do not build a custom calendar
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
If the input names an age limit (N years or older) · a range, follow it as an R- rule. If the design is a calendar picker, implement with the platform picker, with the same range rules.

## What it does not do
Do not build an age readout · zodiac sign · identity verification.
