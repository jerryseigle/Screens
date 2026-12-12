# Screens Cloud

Screens Cloud keeps a setup's workspaces in step across its computers and browsers, remembers each computer's displays, and lets a browser prepare a service or work as a remote. It runs on the owner's own Cloudflare account, on Cloudflare's free plan, and keeps media in their own Google Drive or Cloudflare storage. Nothing runs on servers that Create It for Church operates.

## Setting it up

1. On one Mac, open **Settings › Cloud** and sign in to Cloudflare (or paste an API token under **Use an API token instead**).
2. Press **Set Up**. Screens uploads the cloud service to the church's account, turns on its `workers.dev` address and makes this Mac an owner. If the church already set it up, Screens picks up the existing service instead.
3. Choose where media is kept: **Google Drive** or **Cloudflare**. A new setup syncs nothing until this is chosen, because a workspace without its media isn't much use: the Workspaces tab, the workspace switcher and invites appear right after. A setup from before there was a choice keeps syncing without storage and is only reminded.
4. On another Mac with the Cloudflare login, just sign in: it joins the same cloud. For someone who shouldn't have that login, and for Screens Web, press **Invite…** under Devices and choose how long the invite lasts: 15 minutes, 1 day or 7 days. It shows a code, a link and a QR code, and works once. An invite that hasn't been used is listed with **Copy Link** and **Cancel**. **Can invite others** beside a computer lets it make invites too; everything else an owner does stays with Macs signed in to Cloudflare.
5. Send the person the link (**Copy Link**). On their Mac they paste it under **Join with an invite** in Settings › Cloud; the link carries the address and the code. For Screens Web, open the link in a browser or scan the QR code.
6. Create or open a workspace from the switcher at the top of the Service panel, File › Open Workspace, or Settings › Cloud.

**Settings › Cloud shows the sync status first** on a joined computer: Syncing with the open workspace, the Cloudflare account it syncs through and the last sync, or Connected, Offline, Paused or Not syncing. Beside it is the one way out: **Sign Out…** on a Mac with the Cloudflare login, **Leave…** on one that joined with an invite. Devices lists this computer first, with its name to edit, then the others with Remove…. Version 4 of the cloud services reports the account name to joined devices (`/api/about`, kept behind the device check because account names often hold an email address). **Update…** appears in a row of its own only when the app carries a newer cloud service.

**No Sign In button while syncing works.** Cloudflare gives Screens no refresh token, so a sign-in lasts about an hour, and syncing never needs it. Set Up, **Update…** and **Activate Storage** each open Cloudflare's sign-in themselves when there is no current one, check the account holds this Mac's cloud services, and carry on (`cloudflare_sign_in_ended` in `get_cloud_status` reports an expired sign-in). Sign Out… or Leave… asks once, then this Mac stops syncing, keeps its own library and forgets the Cloudflare sign-in (`leave_cloud`); other computers keep syncing. A Mac with the Cloudflare login joins again by signing in; others need a new invite.

**Moving to another Cloudflare account.** When an owner Mac signs in with a different Cloudflare account (or chooses one), Screens moves Screens Cloud there with no Leave step: it sends the open workspace's last edits, sets up the cloud services in the new account and makes the workspace again there from what is on screen, under the same name (or "… from" the Mac's name if that account already has one). This Mac's own library is kept. Other workspaces stay in the old account, which keeps running until the church removes it, and other devices join again with a new code. If setup stops partway, signing in again finishes the move (`moving_workspace` in `get_cloud_status`). A Mac that joined with a code never moves the setup; Settings › Cloud tells it the services are in another account.

**A new account's workers.dev address.** A Cloudflare account that has never used Workers has no `workers.dev` address, which Cloudflare reports as error 10063 (with status 403, so it is not a missing permission). Set Up makes one. Cloudflare takes a few minutes to publish a new address, and a Mac that asks for it too early remembers it as missing for up to half an hour, so Set Up asks Cloudflare's public DNS over HTTPS until the address exists before this Mac looks it up, and turns the address on again every half minute while it waits.

## What syncs

| Synced in a workspace | Kept on each computer |
|---|---|
| Services and their order, saved presentations, themes and galleries, Looks, output assignments, and show setup (timers, macros, messages, overlays, the logo, canvases, songs), the music library and its playlists | Audio settings, MIDI and network control, ProPresenter and band following, backups, the library location, Mac media folders, output settings, keys, appearance |

- Media syncs through the storage the owner chose (below). Until a computer has a file, a slide that uses it shows it as on another computer (`MediaAsset.cloudMissing`).
- Each workspace is split into small records (`service:`, `presentation:`, `theme:`, `gallery:`, `look:`, `output:`, `show:<field>`), built in [WorkspaceRecords.swift](../Apple/Cloud/WorkspaceRecords.swift).
- The server numbers every change. A computer that was offline sends its edits with the last number it saw. When two computers changed the same record, the later edit wins and the other is kept under **Replaced changes** in Settings › Cloud › Workspaces, where it can be brought back. An older edit never overwrites a newer one.
- Edits that arrive from elsewhere reach the audience at the next cue. The Display panel marks a live slide that changed with an **Updated** pill.
- **This Mac only** is the computer's own library. Opening a workspace first saves that library (and makes a backup), and returning to This Mac only, or leaving the cloud setup, brings it back.

## Media

An owner chooses one storage for the whole setup, and people who joined with an invite never see the question.

| | Google Drive | Cloudflare |
|---|---|---|
| Space | What the Google account has (15 GB free), shared with its mail and Google Photos | 10 GB free each month, then about 1.5¢ per GB a month |
| Needs | A Google sign-in by the owner | A card on file with Cloudflare |
| Where files go | Drive's hidden app area (`appDataFolder`), which doesn't show among the person's files | The `screens-media` R2 bucket |
| How they travel | Straight between each computer and Google | Through the cloud services |

Media is every image, video and audio file the workspace uses, including the music library's tracks and the logo. In an open workspace, each computer uploads the files it has that the storage doesn't, after every workspace sync, and downloads the ones other computers added into `Application Support/ChurchSimply Screens/Cloud Media`. A downloaded image or short video is put back into the library as the computer that added it had it; a video or a track kept on another Mac's drive plays from the downloaded copy. Each track is a record of its own (`track:`) that leaves out where the file is, because every computer has its own place for it. Each image or video has **Sync to Cloud** in the Media bin's right-click menu, and each track in its playlist's.

**Storage** in Settings › Cloud shows where files are kept, "3 of 5 files ready" or "Everything is ready", the space used, what is uploading or downloading, the files in the cloud and Recently Deleted. When something needs a person it says so in a row of its own with the button that fixes it: **Sign In to Google…** when Google ended the sign-in, and **Get More Storage…** beside the space used. Services and slides keep syncing whatever happens to the storage. Quitting while a file is uploading asks first.

**Screens' list decides, not the storage.** A file that disappears from the storage without being deleted in Screens, such as after **Delete hidden app data** in Drive's settings, is uploaded again by a computer that has it, and the page says which are still missing. When the storage can't be read at all, nothing is taken for missing.

### Google Drive

- Screens asks for one permission, `https://www.googleapis.com/auth/drive.appdata`. It can't see any of the person's own files.
- The owner signs in on the Mac. The long-lived sign-in (the refresh token) goes straight to the setup's own cloud services and isn't kept on the Mac. The cloud services give each joined computer a pass that lasts about an hour (`GET /api/storage/pass`), so invited people read and write the files without signing in to Google. Browsers never get a pass; Screens Web loads images through the cloud services.
- Uploads are resumable, in 8 MB stretches. Google's address for an unfinished upload is remembered in `Cloud/media-<workspace>.json` for the week it lasts, so a long video carries on after Screens opens again.
- Each file carries the setup, workspace and media ID in `appProperties`, so two setups in one Google account never mix their files. If two computers upload the same file at once, the extra copy is removed.
- Signing in with a different Google account than the files are in asks first (`replace_account`).

**The Google client.** Google sign-in uses the Google Cloud project `churchsimply-screens`, made in December 2026 with the Drive API on and the one `drive.appdata` scope, which Google lists as non-sensitive. Every platform belongs in this one project, so they share its sign-in page and Google's approval, and each has a client ID of its own:

- **Mac, iPhone and iPad** share the client **Screens for Mac**, of Google's iOS type, with bundle ID `com.churchsimply.screens`. Its ID is the `SCREENS_GOOGLE_CLIENT_ID` build setting. It isn't a secret. Google returns to the ID written backwards (`com.googleusercontent.apps.…:/oauth2redirect`).
- **Windows** will need a client of type Desktop app, and **Android** one of type Android with the app's package name and signing certificate. Make each when its app is built.
- **Screens Web** needs none. It reads files through the cloud services.

While the app is in testing, only the Google addresses under Audience › Test users can sign in, up to 100, and a sign-in ends after 7 days. Before a release, put the updated [privacy policy](../Site/public/privacy/index.html) on churchsimply.com, fill in Branding, publish the app and send it for Google's brand verification, which checks that churchsimply.com is ours.

### Cloudflare

1. **Activate Storage** (`choose_cloud_storage` or `turn_on_cloud_media`) opens the account's R2 page (`https://dash.cloudflare.com/<account>/r2/overview`), which shows Total Due Now: $0.00. The owner chooses **Add R2 subscription to my account**, and Cloudflare asks for the card there. Screens never sees the card. It checks every five seconds for half an hour (**Stop Waiting** ends it) and, when R2 is on, finishes by itself.
2. Screens then makes the bucket, binds it to the Worker as `MEDIA` and waits until `/api/version` reports `media: true`.
   - Screens can't add the card or turn R2 on itself. Cloudflare's own command line tool turns R2 on with `POST /accounts/<account>/subscriptions` (`{"rate_plan": {"id": "r2_paid"}, "frequency": "monthly"}`) and billing permission, but Cloudflare doesn't offer billing to outside OAuth clients (checked December 2026: the client's scope list has no Billing, and `billing:read` is refused as `invalid_scope`). The code for it stays: an API token with Billing Write, or billing IDs listed in `ScreensCloudflareBillingScopes` in `Config/macOS.plist` if Cloudflare adds them, lets **Activate Storage** open the billing page instead, watch for the card and turn R2 on itself. `ScreensCloudflareR2RatePlan` overrides `r2_paid`.
3. Files up to 50 MB go up in one request; larger ones go in 50 MB parts, because Cloudflare's free plan accepts requests up to 100 MB.

Updates keep the bucket bound (`keep_bindings` includes `r2_bucket`). Signing in asks for **Workers R2 Storage Write** as an optional permission; someone who declined it signs out and in again to allow it.

### Switching storage

**Switch…** copies every file to the other storage on the Mac that chose it, checks that each arrived at its full size, and only then switches every computer over and empties the old storage. Everything keeps working in the old storage meanwhile, files added during the switch are copied too, and it carries on after Screens closes. **Cancel** keeps the storage in use and removes what was copied. If that Mac isn't around, another owner Mac can **Continue**.

### Deleting

Deleting works the same on every computer. **Delete from All Computers…** in the Media bin says where the file is used first. It then leaves every service, saved presentation, theme layout and playlist in the workspace, on every computer, and its file waits in **Recently Deleted** for 30 days.

- **Restore** puts it back in the media list and on the slides and layouts it was on. Slides deleted or given other media since then are left alone. Before removing it, Screens saves where it was used ([MediaDeletion.swift](../Apple/Core/MediaDeletion.swift)).
- **Delete Now…** removes the file for good to free its space. Only an owner can.
- A computer that was off takes the file out when it reconnects, before it sends any of its own edits, so it never sends a deleted file back. Undo, or adding the file again later, keeps it.
- A display showing it keeps showing it until it changes. Originals in a Mac's folders are never touched.
- A file left by a deleted workspace has nowhere to come back to, so deleting it is permanent, and the page says so.

## Screens on your computers

Every Mac reports its connected displays by vendor, model and serial number. In **Settings › Displays**, an output's **Screen** menu lists every computer's displays, so an operator at home can assign the outputs for Sunday. When that Mac opens the workspace, each assigned output opens on the matching physical display. Displays can be renamed or forgotten in Settings › Cloud › Workspaces.

## Screens Web

**Screens Web** is a light version of Screens in a browser, between a remote and the full app, served by the church's Screens Cloud. It prepares and runs from anywhere: services, slide text, labels, stage notes, slide order, library items and screen assignments under **Prepare**, and Previous, Next, taking a slide and clearing layers under **Run**. Running works only while a Mac with **Let Screens Web run this Mac** turned on in **Settings › Remote Control** has the workspace open. The browser cannot change the cloud setup, switch the Mac's library or workspace, run backups, leave Show mode or set keys ([`WorkspaceSync.remoteAllowed`](../Apple/Cloud/WorkspaceSync.swift)).

Browsers do not offer operating-system controls, so Screens Web uses Screens' own glass styling, matching the Mac app's Desk colors, on every system.

## Commands

Every control has a command in [CloudCommands.swift](../Apple/Cloud/CloudCommands.swift): `get_cloud_status`, Cloudflare sign-in and account, `set_up_cloud_services`, `update_cloud_services`, joining and devices, workspaces (`list_`, `create_`, `open_`, `rename_`, `delete_workspace`), `sync_now`, `set_sync_paused`, replaced changes, screens and computers, and `set_output_screen` for an output's assignment. Invites have `create_join_code`, `list_join_codes`, `cancel_join_code`, `copy_join_link` and `set_device_can_invite`. Storage has `choose_cloud_storage`, `sign_in_to_google_drive`, `open_google_storage_page`, `continue_storage_switch`, `cancel_storage_switch`, `get_cloud_media_status`, `check_cloud_media`, `turn_on_cloud_media`, `stop_waiting_for_cloudflare_card`, `open_cloudflare_r2_page`, `sync_media_now`, `list_cloud_media`, `delete_cloud_media`, `delete_unused_cloud_media` and `set_media_cloud_sync`. Deleting has `delete_media`, `get_media_library_uses`, `list_deleted_media`, `restore_deleted_media` and `delete_media_now`. `set_cloud_page` and `finish_cloud_prompt` cover the page's lists and questions.

## Code

| Path | Holds |
|---|---|
| `Cloud/src` | The Cloudflare Worker: the Directory Durable Object (devices, join codes, workspaces, computers, displays), one Workspace Durable Object per workspace (records, replaced changes, the live WebSocket), media routes for either storage (`media.ts`) and Google's sign-in and Drive (`google.ts`) |
| `Cloud/web` | Screens Web, the browser version |
| `Apple/Resources/Cloud/screens-cloud.js` | The built Worker, checked in so the Mac app builds and uploads it without Node |
| `Apple/Cloud` | The Mac side: connection, Cloudflare setup, sync engine, records, media sync (`CloudMedia.swift`, with uploads and downloads in `CloudMediaTransfer.swift`, choosing and switching in `CloudStorage.swift`, deleting in `RecentlyDeleted.swift` and Google's sign-in in `GoogleDriveSignIn.swift`), screens, commands |
| `Apple/Settings/CloudSettingsPage.swift`, `Apple/Settings/CloudMediaStorageRows.swift`, `Apple/Settings/RemoteControlSettingsPage.swift`, `Apple/Workspace/CloudControls.swift` | Settings › Cloud (Account and Workspaces tabs, with storage in its own section), Settings › Remote Control, the workspace switcher, the screen picker and File › Open Workspace |

To change the Worker or Screens Web:

```sh
cd Cloud && npm install && npm run build
```

`npm run check` type-checks, and `npm run dev` runs the service locally at `http://localhost:8787` (with `Cloud/.dev.vars` holding `SETUP_KEY=…`), with a local R2 bucket standing in for the church's. When the Worker changes in a way existing setups need, raise `CLOUD_VERSION` in `Cloud/src/shared.ts` and `CloudServices.bundledVersion` together, and add a migration to both when a Durable Object class changes. `bash Scripts/check-cloud-service.sh` runs the cloud services on this computer with a stand-in for Google and checks storage, invites, Recently Deleted and switching. After building the Mac app, `bash Scripts/check-cloud-records.sh` checks that workspace records round-trip and that deleted media goes back where it was, and `bash Scripts/check-drive-transfers.sh` checks the app's Google Drive uploads and downloads.

## Cloudflare sign-in and churchsimply.com

**Sign in to Cloudflare** uses an OAuth client in the ScreenApp Cloudflare account, with no client secret (PKCE), redirect address `https://churchsimply.com/cloudflare/authorized/`, client address `https://churchsimply.com`, and the app icon as its logo. Cloudflare only redirects to web addresses, so that page (in [Site](../Site/public/cloudflare/authorized/index.html)) passes the answer straight to `com.churchsimply.screens://cloudflare/authorized`, which the sign-in window in Screens catches. Its ID goes in the `SCREENS_CLOUDFLARE_CLIENT_ID` build setting, which fills the `ScreensCloudflareClientID` Info.plist key. Its scopes are `workers-scripts.admin account-settings.read workers-r2.write` (Workers Admin, Account Settings Read and Workers R2 Storage Write), set in `CloudflareSetup.scopes` and overridable with a `ScreensCloudflareScopes` key in `Config/macOS.plist`; the client in the dashboard must list the same scopes. The first two are required and R2 is optional, so a church can decline it until it wants media sync. Cloudflare's scope names follow its API token permission names, and `GET /client/v4/oauth/scopes` lists them. Don't use Workers Editor (`workers-scripts.edit`): Cloudflare refuses to create a new Worker with it ("No access to the specified resource", status 403), so Set Up fails at installing the cloud services. The dashboard no longer offers Workers Scripts Write to OAuth clients. The client may not ask for `offline_access`, so the sign-in lasts until Cloudflare expires it; Screens then asks the operator to sign in again, which matters only for Set Up and Update.

The client is public (made public with Jerry's approval in December 2026), so any church can sign in with its own Cloudflare account. Set Up then installs the cloud services in that church's account, never in ScreenApp. Cloudflare verified churchsimply.com through a TXT record, which must stay in the domain's DNS. The domain is in a different Cloudflare account, and only that record is needed, so the domain didn't have to move. A public client can't be made private again.

The site at churchsimply.com (home page, privacy policy and terms) is in [Site](../Site/). Deploy it with `npx wrangler deploy` from that folder, signed in to the account that holds the domain.

## Still open

- Windows and Chromebook apps, and remote control from iPhone and Android, are future work. Screens Web shows slides' background images but doesn't play videos or upload media yet. A simple remote on the church's own network, with no cloud, is a separate idea from Screens Web.
