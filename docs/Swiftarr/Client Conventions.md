# Client Conventions

## Photostream

The Photostream is meant to be a snapshot of what is happening on the boat right now. Clients are responsible for keeping old photos out.

### Capture Time

* A client may only upload a photo taken within the last `photostreamMaxCaptureAge` seconds (from `GET /api/v3/client/settings`; `0` means no age limit).
* Work out the photo's age on one clock: the device's current time minus the capture time. Device clocks on board are often
wrong by hours, and the age is still right when both readings share the error.
* Photos may be taken in the client's own camera or attached from another camera app or photo library. This lets
photographers share a photo right away from a paired camera.
* If the client cannot determine the capture date before upload, it must tell the user the upload is not allowed.
* Send the capture date as `createdAt` in `PhotostreamUploadData`, corrected for any known difference between the device clock and the server's.

### Image Requirements

* Photos must be square (1:1 aspect ratio). Crop on the client, so the user chooses what gets cut off.
* Photos must be stills. An animated image (a GIF, WebP, PNG, or other format with more than one frame) is not allowed;
a single-frame image in one of those formats is fine.

### Server Enforcement

The server does not check `createdAt`, since a wrong device clock would get recent photos refused. It stores the value as sent.

The server does enforce the image requirements: `POST /api/v3/photostream/upload` returns 400 Bad Request for a photo
that is not square or is animated.
