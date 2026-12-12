<!-- orangekit-catalog: phone v1 -->
# phone — phone number (country picker)

## Spec
- The country picker **has a default and can be changed** (default = the service region the input names, else the device region → else the first item of the input). With many countries, search (`picker`). Fixing the country to one is something only the input can do
- Block on input: digits only (spaces · hyphens · parentheses · `+country code` · a leading `0` in a paste are cleaned up on receipt) · per-country maximum digits. Numeric keypad (`tel`) · autofill `tel-national` (the country field is `tel-country-code`)
- Immediate notice: on blur, if the digit count is outside the country range, one line under the field. While typing, only a digit-count hint
- The stored · sent value is one international format (E.164, `+<country code><number>`). The screen shows a readable per-country format
- Disabled reason: if the number is empty or out of range, the reason is under the field (do not just grey out the button)
- Changing the country does not clear the number already entered — it is re-judged under the new country's rules

## Acceptance scenarios
- **phone.1 · normal** Pick country "A" and enter a number within the country's rules → the entered number shows in a readable format with no error, and the value is in `+country code...` form
- **phone.2 · boundary** Enter the country rule's minimum and maximum digit counts → both are accepted, and pressing more after the maximum does not enter
- **phone.3 · violation** Press or paste letters · symbols → only digits remain (cleaned up without an error message). Leave it shorter than the minimum and move to another field → the reason shows under the field and the input stays
- **phone.4 · fix** With the error showing, fix the digits to be in range → the error disappears and the rest of the entered digits stay
- **phone.5 · change country** Enter a number, then change the country to another → the number stays and is judged under the new country's rules, and the country picker is not pinned to a single default

## When the input says otherwise
If the input fixed the country list · digit counts · format, follow it. If it pinned a single country, remove the picker (remove the ▼ look too) and follow the input. If the design has a country ▼ but the planning document names only one country, `[question]` (recommendation: selectable).

## What it does not do
Do not build OTP · SMS verification (only together with `code-input`, when verification is defined in the input). Do not build contact import · duplicate-number checks · location requests other than country auto-detection.
