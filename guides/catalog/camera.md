<!-- orangekit-catalog: camera v1 -->
# camera — camera · photo picker (real device)

## Spec
- The capture screen is a **real camera feed** (web `getUserMedia` → a video inside the screen · a native camera module). Do not lay down a sample photo · a fake viewfinder — even in the preparing · denied · unsupported states show a status message, not a picture
- Permission is `permission`: request right before opening; on denied · permanently denied · no device, **the alternative = file (gallery) picking** follows
- After capture: a preview + "Retake" / "Use". Using it passes that one image to the next step (size cap · orientation fix). Always turn the camera stream off when leaving the screen
- Front · rear switching only when the input has it. Picking from the gallery when the input has it or when it is needed as the alternative
- Accessibility: the shutter's name "Take photo" · status messages are text (read by screen readers)

## Acceptance scenarios
- **camera.1 · normal** Open the capture screen → a real video element shows (a camera stream is attached) and the shutter is enabled
- **camera.2 · capture** Press the shutter → the image just taken from the video shows as a preview with "Retake" · "Use"
- **camera.3 · retake** Press "Retake" → back to the video and the previous image is not passed on
- **camera.4 · denied · no device** Permission is denied or there is no camera → the reason message and a "Choose photo" alternative show, and there is no sample photo
- **camera.5 · cleanup** Leave the screen → the camera stream is turned off

## When the input says otherwise
Capture guide text · guide frame · screen layout: the design wins. But do not put the design's sample photo in the video's place — pictures go only in the guide area (`identity: live area`).

## What it does not do
Do not build photo upload · editing (crop · filters) · face recognition · QR scanning (only when the input has them).
