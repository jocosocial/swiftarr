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

### Server Enforcement

The server does not reject an upload because of its `createdAt`, since a wrong device clock would get recent photos refused.
If `createdAt` is in the future or older than `photostreamMaxCaptureAge`, the server stores the upload time instead.
