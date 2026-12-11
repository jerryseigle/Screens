# Screens Cloud

Screens Cloud keeps a church's workspaces in step across its computers and browsers, remembers each computer's displays, and lets a browser prepare a service or work as a remote. It runs on the church's own Cloudflare account, on Cloudflare's free plan. Nothing runs on servers that Create It for Church operates.

## What a church does

1. On one Mac, open **Settings › Cloud** and sign in to Cloudflare (or paste an API token under **Use an API token instead**).
2. Press **Set Up**. Screens uploads the cloud service to the church's account, turns on its `workers.dev` address and makes this Mac an owner. If the church already set it up, Screens picks up the existing service instead.
3. On another Mac with the church's Cloudflare login, just sign in: it joins the same cloud. For a volunteer who shouldn't have that login, and for Screens Web, press **Invite a Device…**. It shows a code, a link and a QR code. The code works once, for 15 minutes.
4. Send the volunteer the link (**Copy Link**). On their Mac they paste it under **Join with an invite** in Settings › Cloud; the link carries the address and the code. For Screens Web, open the link in a browser or scan the QR code.
5. Create or open a workspace from the switcher at the top of the Service panel, File › Open Workspace, or Settings › Cloud.

**Settings › Cloud shows the sync status first** on a joined computer: Syncing with the open workspace, the Cloudflare account it syncs through and the last sync, or Connected, Offline, Paused or Not syncing. Beside it is the one way out: **Sign Out…** on a Mac with the church's Cloudflare login, **Leave…** on one that joined with an invite. Devices lists this computer first, with its name to edit, then the others with Remove…. Version 4 of the cloud services reports the account name to joined devices (`/api/about`, kept behind the device check because account names often hold an email address). **Update…** appears in a row of its own only when the app carries a newer cloud service.

**No Sign In button while syncing works.** Cloudflare gives Screens no refresh token, so a sign-in lasts about an hour, and syncing never needs it. Set Up, **Update…** and **Activate Storage** each open Cloudflare's sign-in themselves when there is no current one, check the account holds this Mac's cloud services, and carry on (`cloudflare_sign_in_ended` in `get_cloud_status` reports an expired sign-in). Sign Out… or Leave… asks once, then this Mac stops syncing, keeps its own library and forgets the Cloudflare sign-in (`leave_cloud`); other computers keep syncing. A Mac with the church's Cloudflare login joins again by signing in; others need a new invite.

**Moving to another Cloudflare account.** When an owner Mac signs in with a different Cloudflare account (or chooses one), Screens moves Screens Cloud there with no Leave step: it sends the open workspace's last edits, sets up the cloud services in the new account and makes the workspace again there from what is on screen, under the same name (or "… from" the Mac's name if that account already has one). This Mac's own library is kept. Other workspaces stay in the old account, which keeps running until the church removes it, and other devices join again with a new code. If setup stops partway, signing in again finishes the move (`moving_workspace` in `get_cloud_status`). A Mac that joined with a code never moves the setup; Settings › Cloud tells it the services are in another account.

**A new account's workers.dev address.** A Cloudflare account that has never used Workers has no `workers.dev` address, which Cloudflare reports as error 10063 (with status 403, so it is not a missing permission). Set Up makes one. Cloudflare takes a few minutes to publish a new address, and a Mac that asks for it too early remembers it as missing for up to half an hour, so Set Up asks Cloudflare's public DNS over HTTPS until the address exists before this Mac looks it up, and turns the address on again every half minute while it waits.

## What syncs

| Synced in a workspace | Kept on each computer |
|---|---|
| Services and their order, saved presentations, themes and galleries, Looks, output assignments, and show setup (timers, macros, messages, overlays, the logo, canvases, songs) | Audio, MIDI and network control, ProPresenter and band following, backups, the library location, Mac media folders, output settings, keys, appearance |

- Photos and videos sync through media sync once it is turned on (below). Until a computer has one, a slide that uses it shows it as on another computer (`MediaAsset.cloudMissing`).
- Each workspace is split into small records (`service:`, `presentation:`, `theme:`, `gallery:`, `look:`, `output:`, `show:<field>`), built in [WorkspaceRecords.swift](../Apple/Cloud/WorkspaceRecords.swift).
- The server numbers every change. A computer that was offline sends its edits with the last number it saw. When two computers changed the same record, the later edit wins and the other is kept under **Replaced changes** in Settings › Cloud › Workspaces, where it can be brought back. An older edit never overwrites a newer one.
- Edits that arrive from elsewhere reach the audience at the next cue. The Display panel marks a live slide that changed with an **Updated** pill.
- **This Mac only** is the computer's own library. Opening a workspace first saves that library (and makes a backup), and returning to This Mac only, or leaving the cloud setup, brings it back.

## Media sync

Photos and videos are kept in the church's own Cloudflare R2 bucket, `screens-media`. Cloudflare asks for a payment method before it turns on R2, even though the first 10 GB of storage each month are free (then about 1.5¢ per GB a month), so media sync is the one part of Screens Cloud that needs a card on file. Everything else stays free with no card.

1. **Media storage** in the Cloudflare section of **Settings › Cloud** is one open row, with no drop-down. While it is off, it says "Sync photos and videos to every computer. Free up to 10 GB a month. Cloudflare asks for a card to activate." with **Activate Storage** on the same line (`turn_on_cloud_media`). That opens the account's R2 page (`https://dash.cloudflare.com/<account>/r2/overview`), which shows Total Due Now: $0.00; the church chooses **Add R2 subscription to my account**, and Cloudflare asks for the card there. Screens never sees the card. Screens checks every five seconds for half an hour (**Stop Waiting** ends it) and, when R2 is on, finishes by itself.
2. Screens then makes the bucket, binds it to the Worker as `MEDIA` and waits until `/api/version` reports `media: true`. Every computer then sees media sync on.
   - Screens can't add the card or turn R2 on itself. Cloudflare's own command line tool turns R2 on with `POST /accounts/<account>/subscriptions` (`{"rate_plan": {"id": "r2_paid"}, "frequency": "monthly"}`) and billing permission, but Cloudflare doesn't offer billing to outside OAuth clients (checked December 2026: the client's scope list has no Billing, and `billing:read` is refused as `invalid_scope`). The code for it stays: an API token with Billing Write, or billing IDs listed in `ScreensCloudflareBillingScopes` in `Config/macOS.plist` if Cloudflare adds them, lets **Activate Storage** open the billing page instead, watch for the card and turn R2 on itself. `ScreensCloudflareR2RatePlan` overrides `r2_paid`.
3. In an open workspace, each computer uploads the photos and videos it has that the bucket doesn't (`w/<workspace>/<media id>`), after every workspace sync, and downloads the ones other computers added into `Application Support/ChurchSimply Screens/Cloud Media`. A downloaded photo or short video is put back into the library as the computer that added it had it; a video linked on another Mac's drive plays from the downloaded copy.
4. Files up to 50 MB go up in one request; larger ones go in 50 MB parts, because Cloudflare's free plan accepts requests up to 100 MB.

The page shows the space used against the free 10 GB, an estimate past it, what is uploading or downloading, and **Files in the cloud** with **Delete…** for each file and **Delete Unused…** for files the open workspace no longer uses or that deleted workspaces left. Nothing is removed from the bucket by itself, and deleting a workspace removes its files. Each photo or video has **Sync to Cloud** in the media bin's right-click menu (`MediaAsset.syncToCloud`); turning it off, or deleting a used file from the cloud, keeps it on the computers that already have it. The media bin marks each tile with its state (in the cloud, uploading, downloading, on another computer, or kept out of the cloud).

Updates keep the bucket bound (`keep_bindings` includes `r2_bucket`). Signing in asks for **Workers R2 Storage Write** as an optional permission; a church that declined it signs in again from the Media section.

## Screens on your computers

Every Mac reports its connected displays by vendor, model and serial number. In **Settings › Displays**, an output's **Screen** menu lists every computer's displays, so an operator at home can assign the outputs for Sunday. When that Mac opens the workspace, each assigned output opens on the matching physical display. Displays can be renamed or forgotten in Settings › Cloud › Workspaces.

## Screens Web

**Screens Web** is a light version of Screens in a browser, between a remote and the full app, served by the church's Screens Cloud. It prepares and runs from anywhere: services, slide text, labels, stage notes, slide order, library items and screen assignments under **Prepare**, and Previous, Next, taking a slide and clearing layers under **Run**. Running works only while a Mac with **Let Screens Web run this Mac** turned on in **Settings › Remote Control** has the workspace open. The browser cannot change the cloud setup, switch the Mac's library or workspace, run backups, leave Show mode or set keys ([`WorkspaceSync.remoteAllowed`](../Apple/Cloud/WorkspaceSync.swift)).

Browsers do not offer operating-system controls, so Screens Web uses Screens' own glass styling, matching the Mac app's Desk colors, on every system.

## Commands

Every control has a command in [CloudCommands.swift](../Apple/Cloud/CloudCommands.swift): `get_cloud_status`, Cloudflare sign-in and account, `set_up_cloud_services`, `update_cloud_services`, joining and devices, workspaces (`list_`, `create_`, `open_`, `rename_`, `delete_workspace`), `sync_now`, `set_sync_paused`, replaced changes, screens and computers, and `set_output_screen` for an output's assignment. Media sync has `get_cloud_media_status`, `check_cloud_media`, `turn_on_cloud_media`, `stop_waiting_for_cloudflare_card`, `open_cloudflare_r2_page`, `sync_media_now`, `list_cloud_media`, `delete_cloud_media`, `delete_unused_cloud_media` and `set_media_cloud_sync`; `set_cloud_page` and `finish_cloud_prompt` cover Files in the cloud and its Delete prompts.

## Code

| Path | Holds |
|---|---|
| `Cloud/src` | The Cloudflare Worker: the Directory Durable Object (devices, join codes, workspaces, computers, displays), one Workspace Durable Object per workspace (records, replaced changes, the live WebSocket), and media routes for the R2 bucket (`media.ts`) |
| `Cloud/web` | Screens Web, the browser version |
| `Apple/Resources/Cloud/screens-cloud.js` | The built Worker, checked in so the Mac app builds and uploads it without Node |
| `Apple/Cloud` | The Mac side: connection, Cloudflare setup, sync engine, records, media sync (`CloudMedia.swift`), screens, commands |
| `Apple/Settings/CloudSettingsPage.swift`, `Apple/Settings/CloudMediaStorageRows.swift`, `Apple/Settings/RemoteControlSettingsPage.swift`, `Apple/Workspace/CloudControls.swift` | Settings › Cloud (Account and Workspaces tabs, with Media storage in the Cloudflare section), Settings › Remote Control, the workspace switcher, the screen picker and File › Open Workspace |

To change the Worker or Screens Web:

```sh
cd Cloud && npm install && npm run build
```

`npm run check` type-checks, and `npm run dev` runs the service locally at `http://localhost:8787` (with `Cloud/.dev.vars` holding `SETUP_KEY=…`), with a local R2 bucket standing in for the church's. When the Worker changes in a way existing setups need, raise `CLOUD_VERSION` in `Cloud/src/shared.ts` and `CloudServices.bundledVersion` together, and add a migration to both when a Durable Object class changes. `bash Scripts/check-cloud-records.sh` checks that workspace records round-trip.

## Cloudflare sign-in and churchsimply.com

**Sign in to Cloudflare** uses an OAuth client in the ScreenApp Cloudflare account, with no client secret (PKCE), redirect address `https://churchsimply.com/cloudflare/authorized/`, client address `https://churchsimply.com`, and the app icon as its logo. Cloudflare only redirects to web addresses, so that page (in [Site](../Site/public/cloudflare/authorized/index.html)) passes the answer straight to `com.churchsimply.screens://cloudflare/authorized`, which the sign-in window in Screens catches. Its ID goes in the `SCREENS_CLOUDFLARE_CLIENT_ID` build setting, which fills the `ScreensCloudflareClientID` Info.plist key. Its scopes are `workers-scripts.admin account-settings.read workers-r2.write` (Workers Admin, Account Settings Read and Workers R2 Storage Write), set in `CloudflareSetup.scopes` and overridable with a `ScreensCloudflareScopes` key in `Config/macOS.plist`; the client in the dashboard must list the same scopes. The first two are required and R2 is optional, so a church can decline it until it wants media sync. Cloudflare's scope names follow its API token permission names, and `GET /client/v4/oauth/scopes` lists them. Don't use Workers Editor (`workers-scripts.edit`): Cloudflare refuses to create a new Worker with it ("No access to the specified resource", status 403), so Set Up fails at installing the cloud services. The dashboard no longer offers Workers Scripts Write to OAuth clients. The client may not ask for `offline_access`, so the sign-in lasts until Cloudflare expires it; Screens then asks the operator to sign in again, which matters only for Set Up and Update.

The client is public (made public with Jerry's approval in December 2026), so any church can sign in with its own Cloudflare account. Set Up then installs the cloud services in that church's account, never in ScreenApp. Cloudflare verified churchsimply.com through a TXT record, which must stay in the domain's DNS. The domain is in a different Cloudflare account, and only that record is needed, so the domain didn't have to move. A public client can't be made private again.

The site at churchsimply.com (home page, privacy policy and terms) is in [Site](../Site/). Deploy it with `npx wrangler deploy` from that folder, signed in to the account that holds the domain.

## Still open

- Windows and Chromebook apps, and remote control from iPhone and Android, are future work. Screens Web doesn't show or upload media yet. A simple remote on the church's own network, with no cloud, is a separate idea from Screens Web.
