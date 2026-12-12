<!-- orangekit-catalog: address v1 -->
# address — address

## Spec
- Take it in separate fields: address 1 · address 2 (detail) · city · region (state/province) · postal code — only the fields each country has (if the input fixed the fields, as they are). Autofill `address-line1` · `address-line2` · `address-level2` · `address-level1` · `postal-code` · `country`
- If search · autocomplete is in the input, use it. **If search is absent or fails, it continues into manual entry** (no dead end). Picking a search result fills the fields and the user can edit them
- Block the postal code by regional format (digit count · characters). Whether the detail address is required is decided by the input
- Immediate notice: if a required field is empty, under that field on blur. At submit, gather and notify per field at once
- Filling from a map · the current location only when the input has it (`location`)

## Acceptance scenarios
- **address.1 · normal** Fill all fields correctly → no error and the submitted value is split per field
- **address.2 · manual entry path** Search fails or has no results → the failure reason and "Enter manually" show, and pressing it opens the fields
- **address.3 · pick from search** Pick one search result → the fields fill and those fields can be edited
- **address.4 · violation** Leave a required field empty or enter a malformed postal code and submit → under each wrong field the reason shows, and the values of correctly entered fields remain

## When the input says otherwise
Field layout · required-ness · search service: the input wins. If the input drew only a single-line address, use one line (splitting the fields is a `[question]` recommendation).

## What it does not do
Do not wire in an address-search service arbitrarily (only what the input · stack decided). Do not build saved address book · default shipping address · deliverable-region checks.
