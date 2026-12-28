# Client Conventions

## Photostream

The Photostream is meant to be a snapshot of what is happening on the boat right now. Clients should keep old
photos out before uploading, to avoid wasting a round-trip over congested wifi.

### Capture Time

* A client may only upload a photo if its EXIF capture date shows it was taken no longer ago than `photostreamMaxCaptureAge` seconds (from `GET /api/v3/client/settings`; `0` means no age limit), and no more than 5 minutes in the future.
* Photos may be taken in the client's own camera or attached from another camera app or photo library. This lets
photographers share a photo right away from a paired camera.
* If the client cannot determine the capture date before upload, it must tell the user the upload is not allowed.
* Send the capture date as `createdAt` in `PhotostreamUploadData`.

### Server Enforcement

The server rejects uploads whose `createdAt` is outside these limits.
