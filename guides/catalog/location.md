<!-- orangekit-catalog: location v1 -->
# location — location

## Spec
- Location is the **real device location**. Ask through `permission` at the moment of use, and once allowed take the current location once (or track, if the input says so). Do not lay down fake coordinates · a fixed city
- While fetching, a progress indicator · after a time limit (e.g. 10 seconds) a failure message. Distinguish the failure kinds: denied · location off · timeout · unsupported · not a secure connection (`permission.6` — error code 1 is the same as a denial, so check `isSecureContext` first)
- **There is always an alternative**: manual entry · address search (`address`). The screen is not blocked when location fails
- The accuracy requirement comes from the input ("near the current location" is approximate, "route" is precise). Battery · privacy: track only while needed and stop when leaving the screen
- A map is a real map library only when the input has one (not a picture)

## Acceptance scenarios
- **location.1 · normal** Press "Current location" and allow → after the progress indicator the received location is reflected in the screen's value (address · coordinates · map center)
- **location.2 · denied** Deny → the reason and the manual-entry path show and the screen is not blocked
- **location.3 · timeout · off** The location does not arrive in time → a timeout message and retry · manual entry show
- **location.4 · cleanup** Leave a tracking screen → location tracking stops

## When the input says otherwise
Accuracy · map · whether to track · the location alternative: the input wins. If the input did not draw a location element, do not attach this item.

## What it does not do
Do not build location history storage · background tracking · geofences · location sharing (only when the input has them). Do not decide the country · language automatically from location.
