# Screens Cloud

Screens Cloud keeps a church's workspaces in step across its computers and browsers, remembers each computer's displays, and lets a browser prepare a service or work as a remote. It runs on the church's own Cloudflare account, on Cloudflare's free plan. Nothing runs on servers that Create It for Church operates.

## What a church does

1. On one Mac, open **Settings › Cloud** and sign in to Cloudflare (or paste an API token under **Use an API token instead**).
2. Press **Set Up**. Screens uploads the cloud service to the church's account, turns on its `workers.dev` address and makes this Mac an owner. If the church already set it up, Screens picks up the existing service instead.
3. Press **Invite a Device…** for each other computer or browser. It shows a code, a link and a QR code. The code works once, for 15 minutes.
4. On the other computer, **Join with a code** in Settings › Cloud. In a browser, open the link.
5. Create or open a workspace from the switcher at the top of the Service panel, File › Open Workspace, or Settings › Cloud.

**Update** appears beside the version when the app carries a newer cloud service. Signing out of Cloudflare does not stop syncing; only the Cloudflare account is forgotten.

## What syncs

| Synced in a workspace | Kept on each computer |
|---|---|
| Services and their order, saved presentations, themes and galleries, Looks, output assignments, and show setup (timers, macros, messages, overlays, the logo, canvases, songs) | Audio, MIDI and network control, ProPresenter and band following, backups, the library location, Mac media folders, output settings, keys, appearance |

- Media bytes do not sync yet. A slide that uses a photo or video the computer doesn't have shows it as on another computer (`MediaAsset.cloudMissing`). Syncing media through R2 waits until it can be turned on from the app.
- Each workspace is split into small records (`service:`, `presentation:`, `theme:`, `gallery:`, `look:`, `output:`, `show:<field>`), built in [WorkspaceRecords.swift](../Apple/Cloud/WorkspaceRecords.swift).
- The server numbers every change. A computer that was offline sends its edits with the last number it saw. When two computers changed the same record, the later edit wins and the other is kept under **Replaced changes** in Settings › Cloud, where it can be brought back. An older edit never overwrites a newer one.
- Edits that arrive from elsewhere reach the audience at the next cue. The Display panel marks a live slide that changed with an **Updated** pill.
- **This Mac only** is the computer's own library. Opening a workspace first saves that library (and makes a backup), and returning to This Mac only, or leaving the cloud setup, brings it back.

## Church displays

Every Mac reports its connected displays by vendor, model and serial number. In **Settings › Displays**, an output's **Church display** menu lists every computer's displays, so an operator at home can assign the outputs for Sunday. When that Mac opens the workspace, each assigned output opens on the matching physical display. Displays can be renamed or forgotten in Settings › Cloud.

## The browser version

The browser version prepares and runs: services, slide text, labels, stage notes, slide order, library items and church display assignments under **Prepare**, and Previous, Next, taking a slide and clearing layers under **Remote**. Remote control works only while a Mac with **Remote control** turned on has the workspace open. The browser cannot change the cloud setup, switch the Mac's library or workspace, run backups, leave Show mode or set keys ([`WorkspaceSync.remoteAllowed`](../Apple/Cloud/WorkspaceSync.swift)).

Browsers do not offer operating-system controls, so the browser version uses Screens' own glass styling, matching the Mac app's Desk colors, on every system.

## Commands

Every control has a command in [CloudCommands.swift](../Apple/Cloud/CloudCommands.swift): `get_cloud_status`, Cloudflare sign-in and account, `set_up_cloud_services`, `update_cloud_services`, joining and devices, workspaces (`list_`, `create_`, `open_`, `rename_`, `delete_workspace`), `sync_now`, `set_sync_paused`, replaced changes, church displays and computers, and `set_output_church_display` for an output's assignment.

## Code

| Path | Holds |
|---|---|
| `Cloud/src` | The Cloudflare Worker: the Directory Durable Object (devices, join codes, workspaces, computers, displays) and one Workspace Durable Object per workspace (records, replaced changes, the live WebSocket) |
| `Cloud/web` | The browser version |
| `Apple/Resources/Cloud/screens-cloud.js` | The built Worker, checked in so the Mac app builds and uploads it without Node |
| `Apple/Cloud` | The Mac side: connection, Cloudflare setup, sync engine, records, church displays, commands |
| `Apple/Settings/CloudSettingsPage.swift`, `Apple/Workspace/CloudControls.swift` | The Settings page, the workspace switcher, the church display picker and File › Open Workspace |

To change the Worker or browser version:

```sh
cd Cloud && npm install && npm run build
```

`npm run check` type-checks, and `npm run dev` runs the service locally at `http://localhost:8787` (with `Cloud/.dev.vars` holding `SETUP_KEY=…`). When the Worker changes in a way existing setups need, raise `CLOUD_VERSION` in `Cloud/src/shared.ts` and `CloudServices.bundledVersion` together, and add a migration to both when a Durable Object class changes. `bash Scripts/check-cloud-records.sh` checks that workspace records round-trip.

## Still open

- **Sign in to Cloudflare** needs an OAuth client. Register one in Cloudflare with redirect address `church.createit.screens://cloudflare/authorized` and set `SCREENS_CLOUDFLARE_CLIENT_ID` when building (it fills the `ScreensCloudflareClientID` Info.plist key; `ScreensCloudflareRedirectURI` and `ScreensCloudflareScopes` can override the defaults). Until then the button stays disabled and churches use an API token. A public client will likely need a verified domain, privacy policy and logo.
- The first setup on a real Cloudflare account has been tested only against a local Worker (`wrangler dev`).
- Media syncing, Windows and Chromebook apps, and remote control from iPhone and Android are future work.
