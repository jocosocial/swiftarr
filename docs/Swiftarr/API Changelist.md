# Changes to API functions or structures

## Dec 2, 2021

- THO account can now access most Admin endpoints (creating daily themes, uploading schedules, promoting moderators), but not server settings.
- Added `postAsModerator` and `postAsTwitarrTeam` fields to `PostContentData`. When a post is **created** in Twitarr, Forums, or Fezzes,
and the poster is a moderator, and the poster sets one of these options, the post's author will be set to the indicated user instead of the 
actual poster.
- FezPostData had its UUID-valued `authorID` field changed to a `UserHeader` field named `author`.

## Dec 5, 2021

- Added a method to ModerationController to allow for mods to re-categorize forum threads: `POST /api/v3/mod/forum/:forum_ID/setcategory/:category_ID`
- Modified `ForumModerationData` to include the categoryID of a forum being moderated.
- Added a new `ModeratorActionType` case called `move` for moderator log entries where mods use their new power.

## Dec 7, 2021

- Added `FezPostModerationData` to ModeratorControllerStructs, allowing moderators to perform mod actions on fez posts.
- Added `categoryID` to ForumEditLogData, a component of ForumModerationData. Changing the category of a forum now creates a log entry;
the entry contains the previous category the forum was in.

## Dec 14, 2021

- Removed `SeaMonkey` struct, changing all API references to it into the very similar `UserHeader` struct instead.
- Added a new ModeratorActionType: `post`. Used when a mod posts as @moderator or @TwitarrTeam. Change only affects Mod-level API.

## Jan 6, 2022

- Added 'twitarrteam' as a new access level. Members of the Twitarr dev team should be elevated to this access level. TwitarrTeam
access is between Moderator and THO; importantly it gives access to the @TwitarrTeam seamail inbox.
- Added a call to promote users to TwittarTeam, callable by THO and above, and a call to promote users to THO, callable by admin.
- The call to downgrade access levels requires THO access to set 'banned' or 'unverified'. Moderator level still required to set
'quarantined' or 'verified'.
- added the '?foruser=' query parameter to several Fez API calls; used by moderators and TwittarTeam members to access their 
respective shared Seamail inboxes.

## Feb 2, 2022

- Added a "purpose" string to CategoryData. Intent is to give users an idea of what each category is for, to increase likelihood
that various categories will be used and will contain appropriate content.

## Feb 8, 2022

- Changed "activeAnnouncementCount" in UserNotificationData to "activeAnnouncementIDs". The new value is an array of all the 
announcement IDs that are currently active. activeAnnouncementIDs.count is equal to the old value. This fixes an issue where
it was possible to have a new announcement where clients couldn't detect it.
- Added "suggestedPlayers" to BoardgameData. This value comes from BoardGameGeek's XML API, and is the value from the "bestNumPlayers"
poll that has the highest number of "best" votes. Roughly, this value should be the community's idea of the 'ideal' number of players
for this game.

## Apr 17, 2022

- Added "hideReplies" to the list of query options for "/api/v3/twitarr"

## Apr 22, 2022

- FezContentData now has createdByModerator and createdByTwitarrTeam fields, allowing mods to create Seamails that appear to be
from the @moderator user and not themselves.

## Apr 30, 2022

- Added "GET /api/v3/forum/recent" to retrieve recently viewed forums for a user.

## Sep 22, 2022

- When getting forum threads in a category, threads may now be sorted by the start time of the associated Event for each thread.
Only applicable for Event categories (Official Events, Shadow Events). Event categories get Event sorting by default.
- CategoryData now has an isEventCategory field.

## Sep 24, 2022

- Adds a new filter option when getting fez info: "onlynew", which only returns fezzes with new messages.

## Oct 8, 2022

- Added a board game recommendation engine at: "/api/v3/boardgames/recommend". This code uses some values the DB has about games that
aren't currently available through the API.

## Nov 20, 2022

- With the addition of User Roles, there are now 3 Admin endpoints for managing roles (get/add/delete) for THO and above,
and 3 similar endpoints for use by those with the Shutternaut Manager role for managing the Shutternaut role.
- The ForumListData type has 2 new optional fields, only non-null if the Forum Thread is for an Event. One field is the Date
the event starts, the other is the TimeZone the boat will be in when the event starts.

## Jan 29, 2023

- The server settings endpoint at `GET /api/v3/admin/serversettings` is now available to twitarrteam. It was previously unavailable.
- New endpoint for live reloading of the board games seed at `POST /api/v3/boardgames/reload`. Requires admin.
- New endpoint for live reloading of the karaoke seed at `POST /api/v3/karaoke/reload`. Requires admin.
- Forums now support muting (`GET /api/v3/forum/mutes`, `POST/DELETE /api/v3/forum/:ID/mute`, `POST /api/v3/forum/:ID/mute/remove`). A parameter `isMuted` has been added to the various `ForumData` structs reflecting this state.
- Forum sort order is now influenced by the mute state. Muted forums sort to the end of the paginated results.
- Forums associated with a schedule event now contain the event ID.

## Feb 1, 2023

- Added PhonecallController which adds several endpoints supporting phone calls between Twitarr clients. Currently only used by the Kraken.
The new controller includes the addition of several phone-related notification packets which may be sent over the Notification Websockets.
- Added UserFavorite endpoints, to get/add/remove favorites. Used by phonecall UI so user can call favorites without performing a search.
But, this feature may have other users.

## Feb 13, 2023

- The BoardgameData DTO has a new field: "hasExpansions" which is TRUE iff the boardgame is a base game for which there exist expansions
in the game library. This means a game that has published expansions will still return FALSE for this field if the board game library
doesn't have the expansions.

## Feb 19, 2023

- Fezzes now support a `search` parameter. This works just like all of the other searchable endpoints. Seamails and LFGs are now searchable in the API!

## Feb 27, 2023

- Fez `open`, `joined`, and `owned` queries now support a `hidePast` parameter. When `true`, fezzes with a start date more than 1 hour in the past will be hidden. These queries use default values that match query behavior prior to the addition of this parameter, so clients which do not support it will see no change in list behavior.
- Fez `joined` and `owned` queries now allow the `cruiseday` parameter. It functions identically to the `cruiseday` parameter on `open` fezzes.

## Sep 21, 2023

- New AdminController endpoint at `GET /api/v3/admin/schedule/viewlog` to view the automatic schedule update log and at `GET /api/v3/admin/schedule/viewlog/:log_id` for specific log event.
- New AdminController endpoint at `GET /api/v3/admin/schedule/reload` to trigger a run of the automatic schedule update process.

## Dec 15, 2023

- Announcement management endpoints now have minimum access level of `twitarrTeam` rather than `tho`.

## Dec 27, 2023

- Add `timeZoneID` to `EventData` struct.
- Disabled features now return HTTP 451.

## Jan 17, 2024

- THO and Admin accounts can continue to use Swiftarr features even if those sections have been disabled.
- New FezController endpoints to mute/unmute a Fez at `POST/DELETE /api/v3/fez/:fez_ID/mute` and `POST /api/v3/fez/:fez_ID/mute/remove`.
- New ForumController endpoint at `GET /api/v3/forum/unread` to retrieve a list of forums that are unread to the requesting user.
- `ProfilePublicData` now includes `dinnerTeam` field, and no longer includes `preferredPronoun`. Pronouns were moved to `UserHeader`.
- Add `timeZoneID` to `FezData` and `ForumListData`.
- Moderators and above can specify a `creatorid` parameter in the `GET /api/v3/forum/search` request.
- Moderator Action Log now returns a `ModeratorActionLogResponseData` rather than `[ModeratorActionLogData]`.

## Feb 12, 2024

- New ForumController endpoints for retrieving pinned posts (`GET /api/v3/forum/:forumID/pinnedposts`) and pinning/unpinning them (`POST/DELETE /api/v3/forum/post/:postID/pin`).
- New ForumController endpoints for moderators to pin a forum thread at `POST/DELETE /api/v3/forum/ID/pin`.

## Feb 19, 2024

New Micro Karaoke feature. API changes include:

- new Controller Structs (DTOs) only used by Micro Karaoke
- a new field in the Global Notification struct,
- a new App Feature enum case, 
- new notification type,
- new Report types (both Songs and Song Snippets are Reportable content),
- new User Role -- KaraokeAmbassador

## Feb 27, 2024

- `UserNotificationData` now includes `nextJoinedLFGID` and `nextJoinedLFGTime`.
- `SettingsAdminData` now includes `upcomingEventNotificationSeconds`, `upcomingEventNotificationSetting`, and `upcomingLFGNotificationSetting`.
- New `SocketNotificationType` of `joinedLFGStarting`.

## Jun 25, 2024

- `PostSearchData` now uses `Paginator` to report pagination data--previously the same data was reported via top-level ints.

## Jun 28, 2024

- `BoardgameData` has new fields: gameTypes, categories, and mechanics.
- `BoardgameResponseData` now uses a standard paginator instead of top-level total, start, and limit fields.
- `/api/v3/boardgames/expansions/:boardgameID` now returns a `BoardgameResponseData` instead of an array of `BoardgameData`

## Aug 19, 2024

- Bunch of new APIs in the new PerformerController, along with associated DTOs. All additive.
- `EventData` now has a list of the Performers that will be at the event.
- New App feature for Performer methods.

## Aug 22, 2024

- Add `PersonalEvent` feature.
- API endpoints, notification and report types, DTO.
- Add `isFavorite` to `ProfilePublicData`

## Dec 3, 2024

- UserNotificationData has new fields for `addedTo<Seamail, LFG, PrivateEvent>`. Although these are additive, since they take precedence
over their "newMessageCount" analogues, some cases where previously clients would see a message count field increase, now they see the
associated AddedToChat field value increase.
- UserNotificationData has a new `PrivateEventMessageCount` field
- SocketNotificationData has new `addedTo...` message types

## Dec 25, 2024

- `CategoryData` now implements `Paginator`, removes `numThreads`

## Jan 01, 2025

- New admin endpoint `POST /api/v3/admin/notifications/reload` to trigger the Redis consistency checker.

## Jan 03, 2025

- `/api/v3/boardgames/recommend` is now a `POST` rather than a `GET` with the same request body.

## Feb 13, 2025

- `/api/v3/user/whoami` now includes `accessLevel` and `roles` for the current user

## Feb 15, 2025

- Added new `Performer` delete endpoint `DELETE /api/v3/performer/:performer_ID` (for moderators)

## Nov 05, 2025

- Added `discordUsername` to `ProfilePublicData`.

## Dec 13, 2025

- New open-access endpoint `GET /api/v3/client/settings` returns cruise configuration data (`ClientSettingsData`) including canonical hostnames, cruise start date, cruise length, port timezone info, schedule URL, ship WiFi SSID, pre-registration status, and database installation ID. Allows client apps to fetch environment configuration dynamically instead of hardcoding values in bundled env files.

## Dec 20, 2025

- `POST /api/v3/fez/:fez_ID/update` now allows Seamail owners to rename their chats.

## Dec 21, 2025

- `GET /api/v3/forum/unread` no longer returns muted threads.
- New forum thread mark-as-read endpoint `POST /api/v3/forum/ID/markRead`
- `GET /api/v3/client/settings` now also includes `minAccessLevel` and `maxForumPostImages`.
- Added `maxForumPostImages` to `SettingsAdminData`.
- `PostContentData` `images` can now incude up to 8 `ImageUploadData`, conditional based on role and settings.

## Feb 02, 2026

- New `EventType` of `.dining`

## Feb 07, 2026

- `KaraokePerformedSongsData` now includes `songID` and `isFavorite`.

## Feb 08, 2026

- `GET /api/v3/photostream` now supports `eventID` and `locationName` query parameters.

## Feb 09, 2026

- New admin endpoints for bulk performer import (TT and above): `POST /api/v3/admin/performer/bulk/upload`, `GET /api/v3/admin/performer/bulk/verify`, `POST /api/v3/admin/performer/bulk/apply`.

## Mar 01, 2026

- `GET /api/v3/fez/joined` with `onlynew=[true,false]` now include/exclude newly added-to fezzes.

## Jul 19, 2026

- `GET /api/v3/client/settings` now also includes `maxImageSize`, the maximum uploadable image size in bytes.
- `GET /api/v3/photostream` now supports a `byUser` UUID query parameter.
- `POST /api/v3/photostream/upload` now returns the created
`PhotostreamImageData` in its successful response body.

## Aug 22, 2026

- Added `hasUsedRegCodeForPasswordRecovery` and `accountCreatedAt` to `RegistrationCodeUserData`.
- `GET /api/v3/admin/regcodes/stats`, `GET /api/v3/admin/regcodes/find/:search_string`, and `GET /api/v3/admin/regcodes/findbyuser/:userID` are now accessible to TwitarrTeam and above **or** users with the `accountmanager` role.
- New endpoint `POST /api/v3/admin/regcodes/unlock/:userID` re-enables one-time registration-code password recovery (strips the spent `*` prefix on `User.verification` and clears `recoveryAttempts`). TwitarrTeam or `accountmanager` only.
- Added `photostreamUploadRateLimit` (seconds between photostream uploads; `0` disables the limit) to `SettingsAdminData`, `SettingsUpdateData`, and `ClientSettingsData`.
- `GET /api/v3/client/settings` now also includes `photostreamUploadRateLimit`.

## Aug 26, 2026

- New `QuartermasterController`, a "have/need" item board (see `/api/v3/quartermaster` endpoints for the full list).
- New moderator endpoints for reviewing and setting the moderation state of Quartermaster items: `GET /api/v3/mod/quartermaster/ID`, `POST /api/v3/mod/quartermaster/ID/setstate/STRING`.

## Aug 27, 2026

- `UserNotificationData` has new `addedToSeamailIDs`, `addedToLFGIDs`, and `addedToPrivateEventIDs` fields. Each is an
array of the chat IDs counted by the corresponding `addedTo<Seamail, LFG, PrivateEvent>Count` field, letting clients
show *which* chats the user was added to rather than just how many. The arrays are empty when not logged in. Purely
additive; the existing count fields are unchanged and are now derived from these arrays, so counts and IDs always agree.

## Aug 30, 2026

- New endpoint `POST /api/v3/auth/username` returns a `UserHeader` given a registration code plus password or recovery key (`UserUsernameLookupData`).
- `GET /api/v3/users/match/allnames/:search_string` now accepts `?sort=favorites`, which sorts users the requester has favorited first.

## Sep 02, 2026

- `AnnouncementCreateData` gains optional `postAsUser`. TwitarrTeam callers may author as self, TwitarrTeam, or admin; THO as self, THO, or admin; admin as any of those. Unknown values (including `moderator`) return 403. Create applies the selected author; edit validates decoded values but preserves the existing author.

## Sep 06, 2026

- New moderator endpoint `GET /api/v3/mod/privateevent/:eventID`, returning the same `PersonalEventModerationData` as the existing `GET /api/v3/mod/personalevent/:eventID` (which still works, unchanged).

## Sep 07, 2026

- New endpoint `GET /api/v3/users/:user_id/vcard` returns a downloadable vCard (`.vcf`) of a user's land-based contact fields. The HTML profile page has a Save vCard button.
- New endpoint `GET /api/v3/events/photographerreport` returns a paginated photography-coverage report (`Paginated<ShutternautScheduleReportData>`) of events flagged as needing a photographer and/or assigned a Shutternaut.
- New endpoint `GET /api/v3/events/photographerreport/download` returns the same report as a CSV of all matching rows.

## Sep 08, 2026

- Fezzes (LFG, Seamail, Private Event) can be favorited by members.
  - New endpoints `POST/DELETE /api/v3/fez/:fez_ID/favorite` and `POST /api/v3/fez/:fez_ID/favorite/remove`.
  - `FezData.MembersOnlyData` has a new `isFavorite` field. 
  - `GET /api/v3/fez/joined` and `GET /api/v3/fez/owner` now support a `?favorite=true` filter.
- `POST/DELETE /api/v3/fez/:fez_ID/mute` is no longer rejected for privileged mailboxes (`@moderator`/`@TwitarrTeam`).
- `FezContentData` gains an optional `firstPost` (`PostContentData`), letting `POST /api/v3/fez/create` create the intial post in the same call.

## Sep 12, 2026

- Added `POST /api/v3/fez/:fez_ID/markRead`, mirroring the existing forum `markRead` endpoint.

## Sep 18, 2026

- The admin operations under `/api/v3/hunts` are now accessible to TwitarrTeam and above **or** users with the `huntmanager` role.

## Sep 20, 2026

- `GET /api/v3/performer/official` and `GET /api/v3/performer/shadow` now support a `?search=STRING` parameter, full-text searching across each performer's name, organization, title, and bio.
- `FezData`, `FezContentData`, `PersonalEventData`, and `PersonalEventContentData` gain a `visibility` field (`private`/`public`/`unlisted`). Seamails/LFGs/Personal Events have a fixed visibility that can't be changed; Private Events default to `private` but the owner may set `unlisted`, which lets non-members view (without `.members`) and self-join via `POST /api/v3/fez/:fez_ID/join` without needing an invite.

## Sep 26, 2026

- `GET /api/v3/fez/owner` now supports `?onlynew`, `?matchID`, and `?foruser`, matching `GET /api/v3/fez/joined`.

## Oct 19, 2026

- Added a Client Apps index (mostly for printed posters):
  - Open: `GET /api/v3/admin/clients` `GET /api/v3/admin/clients/:client_app_id`
  - TT and above: `POST /api/v3/admin/clients/create`, `POST /api/v3/admin/clients/:client_app_id/update`, `DELETE /api/v3/admin/clients/:client_app_id/update` `DELETE /api/v3/admin/clients/:client_app_id`.

## Oct 20, 2026

- `EventData` gains an optional `ageRating` field (`allAges`/`teensAndOlder`/`adultsOnly`/`kidsOnly`), null when the event has no known rating.
- `GET /api/v3/events` now supports `?ageRating=` to filter on it, including `?ageRating=unrated` for events with no rating.
- `SocketNotificationData` gains an optional `secondaryContentID` field.
- Added three new `ModeratorActionType` values logged by the account-manager registration-code endpoints: `regCodeSearched` (`GET /api/v3/admin/regcodes/find/:search_string`), `regCodeViewed` (`GET /api/v3/admin/regcodes/findbyuser/:userID`), and `accountUnlocked` (`POST /api/v3/admin/regcodes/unlock/:userID`). The moderator action log (`ModeratorActionLogData.actionType`) can now return these values.

## Oct 21, 2026

- `UserCreateData` gains an optional `agreeToTerms` boolean. `POST /api/v3/user/create` now requires it to be `true`; requests omitting it (or sending `false`) are rejected with a 400. `POST /api/v3/user/add` is unaffected and does not require it. Clients that create accounts must be updated to send the new field.

## Oct 26, 2026

- Added `GET /api/v3/admin/dailytheme/schedule/verify` (returns `DailyThemeUpdateDifferenceData`) and `POST /api/v3/admin/dailytheme/schedule/apply`. Both accept `cruiseDayOffset`; apply also accepts `skipNew`, `skipDiff`, `skipDelete`.
- Daily theme management endpoints (`/api/v3/admin/dailytheme/*`) now require TwitarrTeam or above (previously THO).

## Nov 01, 2026

- `SocketNotificationData` gains an optional `notificationID` field.
- New endpoint `GET /api/v3/notification/log` returns the logged-in user's notification history, paginated (`Paginated<NotificationLogData>`), most recent first.
- Available during preregistration (owner-only, LFG/`personalEvent`/`privateEvent` types only, no `initialUsers` or `firstPost`): `GET /api/v3/fez/types`, `GET /api/v3/fez/owner`, `GET /api/v3/fez/:fez_ID`, `POST /api/v3/fez/create`, `POST /api/v3/fez/:fez_ID/update`, `POST /api/v3/fez/:fez_ID/cancel`, `POST /api/v3/fez/:fez_ID/delete`, `DELETE /api/v3/fez/:fez_ID`, and `GET /api/v3/users/:user_ID/profile` (own profile only).
- `POST /api/v3/fez/:fez_ID/update` accepts `fezType: privateEvent` on a `personalEvent` (one-way conversion).
- Admin: `UserSaveRestoreData` gains optional `fezzes: [FezSaveRestoreData]`; `BulkUserUpdateVerificationData` gains `fezCounts`.

## Nov 02, 2026

- Added TwitarrTeam endpoints to link a Performer (official or shadow) to any Event by hand: `POST /api/v3/admin/performer/:performer_ID/event/:event_ID`, and to remove a link: `DELETE /api/v3/admin/performer/:performer_ID/event/:event_ID`. Manual links are preserved when the performer spreadsheet is re-applied via `POST /api/v3/admin/performer/link/apply`.
- Added `POST /api/v3/performer/self`, which lets users with the `performerselfeditor` role, and TwitarrTeam and above, create or update their Shadow Event Performer profile without attaching it to an event. TwitarrTeam can then attach the profile to any event using the new admin link endpoint.

## Nov 06, 2026

- New role `communitysupport` ("Community Support") and feature flag `communitySupport`.
- New `/api/v3/communitysupport/*` controller for Community Support reports: `POST /report`, `GET /reports`, `GET /report/:report_id`, `POST /report/:report_id/status`, `POST /report/:report_id/discussion`, `GET /actionlog`, and `GET /export` (THO and above). Available to role holders, TwitarrTeam, and above; plain moderators have no access.
- New shared mailbox user `@CommunitySupport` (`?foruser=communitysupport`). `FezContentData` gains `createdByCommunitySupport`; `PostContentData` gains `postAsCommunitySupport`.
- `UserNotificationData` gains optional `communitySupportData`. New notification type `communitySupportForumMention`, with a matching `SocketNotificationData.NotificationTypeData` case.

## Nov 12, 2026

- `scheduleUpdateURL` has been removed from `SettingsAdminData` and `SettingsUpdateData`.
- `ClientSettingsData` gains `schedBaseUrl`, the base URL of the sched.com site (e.g. `https://jococruise2026.sched.com`).

## Nov 13, 2026

- `POST /api/v3/user/password` now returns `TokenStringData` (still 201). A password change revokes the user's existing token on every device; clients must replace their stored token with the returned one.
- `POST /api/v3/auth/recovery` now always returns a new token and revokes the old one, instead of returning the existing token. An unknown username now fails with the same 400 as a wrong recovery key.
- Failed attempts on `POST /api/v3/auth/login`, `/auth/recovery`, `/auth/username`, `/user/create` (bad registration codes), and `/user/password` (wrong current password) are now rate limited per username/registration code and per client IP. Over the limit, these return 429 with a `Retry-After` header (seconds). The recovery and username lookup lockouts that used to return a permanent 403 are now this temporary 429.
- Admin: `SettingsAdminData` and `SettingsUpdateData` gain `authRateLimitEnabled`, `authRateLimitLoginFailures`, `authRateLimitUsernameFailures`, `authRateLimitIPFailures`, and `authRateLimitRecoveryFailures`.
- Admin: added `POST /api/v3/admin/authratelimits/clear` (TwitarrTeam and above), which clears all current auth rate limit lockouts and returns `AuthRateLimitClearData`.

## Nov 11, 2026

- The minimum password length for `/user/create`, `/user/password`, and `/auth/recovery` (`newPassword`) is now 8 characters, up from 6. Existing passwords still work.

## Nov 14, 2026

- Admin: added `POST /api/v3/admin/schedule/upload`, which takes the raw sched.com `GET /api/session/export?format=json` response as the request body and stages it for `GET /admin/schedule/verify` and `POST /admin/schedule/update/apply`, the same as an `.ics` upload. Added `POST /api/v3/admin/schedule/fetch`, which has the server pull the export from the Sched API itself and stage it. Both are TwitarrTeam and above.
- Admin: `EventUpdateDifferenceData` gains optional `minorChanges` (`[EventMinorChangeData]`), listing the old and new values of each changed field for the events in `minorChangeEvents`.
- Admin: added `POST /api/v3/admin/performer/bulk/sched/upload`, which takes the raw sched.com `GET /api/role/export?role=speaker&format=json&fields=username,name,about,url,avatar,company,position,sessions` response and stages it for `performer/bulk/verify` and `performer/bulk/apply`. Added `POST /api/v3/admin/performer/bulk/sched/fetch`, which has the server pull the speakers from the Sched API itself. Both are TwitarrTeam and above.
- Admin: `GET /api/v3/admin/performer/bulk/verify` and `POST /api/v3/admin/performer/bulk/apply` take `?overwrite=true`. Without it, apply now merges: profile fields that are nil or blank in the upload keep their existing values, and years attended are added to existing years.
- `ScrapedPerformerEventReferenceData.startTime` is now optional.
- `CategoryData` gains an optional `defaultSort` field to direct clients to the preferred thread sort for a category. Splashdot sets this to `create` (newest threads first).
- Category thread requests now honor `CategoryData.defaultSort` when `sort` is omitted. Supported values are `create`, `title`, `update`, and `event`.
- Event categories advertise `defaultSort: "event"`. Explicit `sort=event` requests for non-event categories return HTTP 400.

## Nov 15, 2026

- Removed `GET /api/v3/mod/twarrt/:id` and `POST /api/v3/mod/twarrt/:id/setstate/:state`. The twarrt stream is gone. `ReportType` still includes `twarrt` so existing report rows decode.
- `SwiftarrFeature.tweets` is deprecated but still accepted and emitted in `disabledFeatures`.
- Removed notification types `twarrtMention` and `alertwordTwarrt` from `SocketNotificationData`. `UserNotificationData` still includes `twarrtMentionCount` and `newTwarrtMentionCount`.

## Nov 22, 2026

- `SocketNotificationData` gains an optional `author: UserHeader`, set for forum mention, alertword, and chat unread message notifications.

## Nov 25, 2026

- `ForumData` gains `readCount`: the number of posts the user had read in the forum before the request, defined the same as `ForumListData.readCount`. `readCount - paginator.start` is the index of the first unread post in `posts`.

## Nov 27, 2026

- `POST /api/v3/fez/ID/create` now returns "201 Created" instead of "200 OK" if the post was created.
- `POST /api/v3/fez/ID/create` and `POST /api/v3/forum/ID/create` now support a UUID `idempotencyKey` parameter. If you would retry creating a post on an error (which might happen because the ship's wifi can get flaky in crowded areas), generate a UUID and use it for all retries of the same post. If it's set, creation will return "200 OK" if the post already existed (but with the same content as the 201 respose would have), or "409 Conflict" if you already used that UUID for a different post, or if the post was deleted between original posting and your retry. If you don't set the parameter, you get the old behavior, which is that each attempt might post the same thing.

## Nov 28, 2026

- New Daily Report controller at `/api/v3/admin/dailyreport` (TwitarrTeam and above): list, create (drafts from server data), get, update, regenerate, delete, and a standalone `/html` export. New DTOs `DailyReportCreateData`, `DailyReportUpdateData`, `DailyReportListData`, `DailyReportData`.
- New `GET /api/v3/admin/auditlog` (TwitarrTeam and above), returning `Paginated<AuditLogEntryData>`; query parameters `since`, `until`, `type`, `start`, `limit`.
- Admin: `SettingsAdminData` and `SettingsUpdateData` gain `dailyReportEndHour` and `dailyReportEndMinute`, the ship-time cutoff for the default daily report window (default 17:00). Out-of-range values return 400.

## Nov 29, 2026

- User role management is now open to TwitarrTeam and above. `GET /api/v3/admin/userroles/:user_role`, `POST /api/v3/admin/userroles/:user_role/addrole/:user_id`, and `POST /api/v3/admin/userroles/:user_role/removerole/:user_id` previously required THO.
- `/api/v3/users/userrole/:user_role` (list), `.../addrole/:user_id`, and `.../removerole/:user_id` are now also available to TwitarrTeam and above, in addition to Shutternaut Managers. Still limited to the `shutternaut` role.
- Role management failures on the `/users/userrole` endpoints now return 403 instead of 400, both for callers who can't manage roles and for roles other than `shutternaut`.
- Moderator management is now open to TwitarrTeam and above: `GET /api/v3/admin/moderators`, `POST /api/v3/admin/moderator/promote/:user_id`, and `POST /api/v3/admin/user/demote/:user_id` previously required THO. Demoting requires an access level at or above the target's (403 otherwise).
- `GET /api/v3/admin/twitarrteam` and `GET /api/v3/admin/tho` are now available to TwitarrTeam and above (read-only). `POST /api/v3/admin/twitarrteam/promote/:user_id` and `POST /api/v3/admin/tho/promote/:user_id` are also now TwitarrTeam and above, but a caller can only promote to a level at or below their own, so promoting to THO requires THO.
- Adding a role now returns 400 if the target user isn't verified (or higher). Removing a role now returns 404 if the target user doesn't exist.
- Attempts to change the name or access level of a special account (`@admin`, `@THO`, `@TwitarrTeam`, `@moderator`, `@CommunitySupport`, or a Client account) now return 403 instead of 400. Affects `POST /api/v3/user/username`, `POST /api/v3/user/:user_id/username`, `POST /api/v3/mod/user/:user_id/setaccesslevel/:access_level`, and the promote/demote endpoints.

## Dec 2, 2026

- Emoji reactions on forum and chat posts: new `POST /api/v3/forum/post/ID/react`, `POST /api/v3/fez/post/ID/react` and `POST /api/v3/fez/post/ID/unreact` take a `PostReactionData` body naming one emoji, kept exactly as sent, or a custom emoji token. Each user may add up to 10 different reactions to a post.
- `POST /api/v3/forum/post/ID/unreact` takes an optional `PostReactionData` body. Without one it still removes the user's legacy like, and the forum `laugh`, `like` and `love` routes and `PostData` like fields still work.
- `PostData`, `PostDetailData`, `FezPostData` and `SocketFezPostData` gain `reactions` (`[ReactionData]`) and `reactionRevision`. Chat sockets send `SocketFezReactionData` when a post's reactions change; ignore any with a lower `reactionRevision` than the one shown.
- New `GET /api/v3/client/emoji` returns the custom emoji catalog as `[CustomEmojiData]`.

## Dec 13, 2026

- URL query parameters are now decoded through typed `Content` structs (`Sources/swiftarr/Controllers/Structs/QueryStructs.swift`). A malformed value (a non-numeric `start`, `limit`, or `cruiseday`, a date that isn't ISO 8601, an unknown enum or `UUID`, an unparseable boolean) now returns 400 instead of being ignored.
- Fez `type`/`excludetype`, Quartermaster `category`, and admin clients `platform` now require exact raw values; aliases such as `private` and case-insensitive matching are gone. `platform` also rejects an empty value: use `all` or omit it.
- Boolean query parameters use standard values (`true`/`1`/`on`, `false`/`0`, any case); other values return 400. Previously several only recognized the text `true`.
- The fez list routes have their own query parameters: `foruser` is accepted only on `fez/joined`, `fez/owner`, and `fez/former`. `GET /api/v3/personalevents` accepts `start` and `limit` but no longer reads the fez type filters.
- `sort=event` is rejected on the forum list routes other than `forum/categories/:id`.
- Date query parameters (forum `beforedate`/`afterdate`, events `date`/`time`, admin audit log `since`/`until`) take ISO 8601, the same as JSON bodies. Seconds since 1970 is still accepted.
- New `GET /api/v3/locations` returns the visible venues as `[LocationData]`, with or without auth. Clients can cache it to suggest locations for LFGs and filter the schedule; use `displayName` as the suggested value. `Event.location` and LFG `location` remain freeform strings.
- New TwitarrTeam and above endpoints under `/api/v3/admin/locations`: list (includes hidden), `create`, `:location_id/update`, `:location_id/delete` (or `DELETE`), and `upload`, `fetch`, `verify` and `apply` to load Sched's venue list (400 if the server has no Sched API key). New DTOs `LocationData`, `LocationUploadData`, `LocationUpdateDifferenceData`.

## Dec 16, 2026

- `POST /api/v3/fez/create`: `FezContentData` gains an optional UUID `idempotencyKey`. Retrying with the same key returns "200 OK" with the original `FezData` instead of creating a duplicate; reusing a key for a different fez, or retrying after the fez was deleted, returns "409 Conflict".

## Dec 17, 2026

- `FezContentData` and `PersonalEventContentData` `startTime`/`endTime` also accept an ISO 8601 local date-time with no offset (`2027-02-24T14:00`), meaning ship wall clock time on that day. Both must use the same form. Instants work as before.
- `FezContentData` and `PersonalEventContentData` with an `endTime` before `startTime`, or an invalid wall clock date like `2027-02-30T10:00`, now return 400.
- `FezContentData` and `PersonalEventContentData` gain optional `timeZoneID`, the zone `startTime` was read in (send back `FezData.timeZoneID` when editing). In the hour repeated when the ship's clocks go back, `timeZoneID` picks which pass; without it a time there means the first pass, unless that has already begun. Unknown zone IDs return 400.
- LFGs and personal events now last the length between the posted start and end even if the ship's clocks change during them, so show the returned `endTime` in `timeZoneID`, like `startTime`.
- Event `day`, `cruiseday` and `date` filters, and the LFG and personal event `cruiseday` filters, now use the server's day boundary in ship time (default 3 AM). Personal event `cruiseday` previously ran from midnight to 3 AM the next day.
- `UserNotificationData.nextFollowedEventTime`, `nextJoinedLFGTime` and `EventFeedbackReport.eventTime` are now real instants, like other schedule times.
- `AnnouncementCreateData.displayUntil` is now read as a real instant, or accepts a ship wall clock like `FezContentData.startTime`.
- `ClientSettingsData.portTimeZoneAbbrev` and `portTimeZoneOffset` are now for embarkation day.
- `ClientSettingsData` gains `dayBoundaryHour`, the hour (0-23, ship time) at which the `day`, `cruiseday` and `date` filters start and end a cruise day.

## Dec 18, 2026

- `EventData.endTime` is `startTime` plus the listed length; show it in `timeZoneID`, like `startTime`.
- `GET /api/v3/events?date=` returns the cruise day the given time belongs to, so a time before the day boundary hour is on the day before.
- `FezContentData` and `PersonalEventContentData` `timeZoneID` accepts any IANA region name (`Asia/Kolkata`, `Etc/UTC`), not only the ones Foundation lists.

## Dec 20, 2026

- Admin: the bulk userfile (`SaveRestoreData`) gains optional `locations: [LocationSaveRestoreData]`; `BulkUserUpdateVerificationData` gains `locationCounts`.
- New TwitarrTeam and above `POST /api/v3/admin/locations/upload` (raw Sched `venue/list` JSON) and `POST /api/v3/admin/locations/fetch` stage a venue list. `verify` and `apply` use the staged list if there is one, and `apply` discards it; with nothing staged they fetch from Sched as before.

## Dec 27, 2026

- Add optional stickers to puzzles in hunts. `sticker` can be set to a base-64 encoded image in `POST /api/v3/hunts/create`. The result of `GET /api/v3/hunts/puzzles/:PuzzleID` and the `puzzle` repeated field in the result of `GET /api/v3/hunts/:HuntID` and `GET /api/v3/hunts/:HuntID/admin` contain a `stickerFilename` field which is set if the puzzle has a sticker and you have access to the answer (i.e. you've solved it, or you're an admin). This is appropriate for passing to the `/api/v3/image/full/STRING` API.

## Dec 28, 2026

- `POST /api/v3/photostream/upload` now returns 400 Bad Request unless the image is square (1:1 aspect ratio).
- Added `photostreamMaxCaptureAge` (seconds, enforced by clients; `0` disables the age limit) to `SettingsAdminData`, `SettingsUpdateData`, and `ClientSettingsData`.

## Dec 31, 2026

- Adding and removing a photographer sign-up (`/api/v3/events/:event_id/photographer`) now returns 403 Forbidden unless the caller has the `shutternaut` role or is the `admin` account.
- The `admin` account may now call the `needsphotographer` endpoints.
- `POST /api/v3/photostream/upload` now returns 400 Bad Request for animated images (GIF, WebP, etc. with more than one frame). Single-frame images in those formats are still accepted.
