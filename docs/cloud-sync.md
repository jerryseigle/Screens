# Screens Cloud

Screens Cloud keeps workspaces and their media the same on every computer a church uses, remembers each computer's displays, and serves Screens Web. It runs on Create It for Church's servers. People use the website at [app.churchsimply.com](https://app.churchsimply.com), and the app reaches the service at cloud.churchsimply.com. Churches install, update and set up nothing. Everything in Screens that isn't syncing works without it.

The service and its website are in a separate private project. This repository holds the app's side.

## Signing in

1. Open **Settings › Cloud** and press **Create Account** or **Sign In**. The website opens in the person's own browser.
2. They sign in there and press their organization, or create one. Someone added to another organization can still create their own, there or from the menu at the foot of the website. The browser brings them back to Screens, signed in.

Screens never sees a password. It makes a secret, gives the website only the secret's hash, and gets back a code that works once, for two minutes, and only together with the secret ([CloudAccount.swift](../Apple/Cloud/CloudAccount.swift)). The code is traded for this computer's own pass, which is kept in the Keychain, is never shown or returned by a command, and stops working the moment the computer or the person is removed on the website.

When that happens, the open workspace stays open and keeps its edits. Signing in again sends them. **Sign Out…** sends the last edits, goes back to This Mac and forgets the pass.

People, computers, storage and billing are on the website (**Manage Account…**). When media fills 80% of the plan, owners also see **Get More Storage…** under the storage bar, which opens the website's Billing page. An owner adds someone by typing their email address, and that person is in when they sign in with it.

## Workspaces

A workspace is a whole library: services, presentations, themes, Looks, show setup and music. **Settings › Cloud › Workspaces** lists them, and so do the switcher at the top of the Service panel and File › Open Workspace.

| Icon | Where it is |
|---|---|
| Laptop | **This Mac**, the computer's own library. It can't be renamed, deleted or put in the cloud |
| Drive | Only on this computer |
| Cloud | In the cloud and on this computer, so it opens without the internet |
| Cloud with an arrow | In the cloud. It downloads when it is opened |

- **New Workspace…** starts empty (with this computer's displays, Looks and themes) or as a copy of what is open, in the cloud or only here.
- **Keep in the Cloud…** moves one from this computer to the cloud.
- **Remove…** takes a cloud workspace off this Mac, or, for owners, deletes it for everyone. One that is only here is deleted.
- Opening another workspace keeps what is live on each display live.

The open workspace is the library file itself. Each of the others is kept whole in its own file in a Workspaces folder beside it ([Workspaces.swift](../Apple/Cloud/Workspaces.swift)), and a switch that is cut short finishes at the next launch. A backup remembers its workspace and can't be restored into another. A workspace deleted from the cloud while it is open here, or while it holds unsent edits, stays on this computer as a copy that no longer syncs.

## What syncs

| Synced in a workspace | Kept on each computer |
|---|---|
| Services and their order, saved presentations, themes and galleries, Looks, output assignments, show setup (timers, macros, messages, overlays, the logo, canvases, songs), the music library and its playlists, and all their media | Audio settings, inputs, MIDI and network control, ProPresenter and band following, backups, the library's location, Mac media folders, output settings, keys, appearance |

- Each workspace is split into small records (`service:`, `presentation:`, `theme:`, `gallery:`, `look:`, `output:`, `track:`, `show:<field>`), built in [WorkspaceRecords.swift](../Apple/Cloud/WorkspaceRecords.swift).
- The service numbers every change. A computer that was offline catches up from the last number it saw and sends only what changed on it. When two people change the same record, the later edit wins and the other is kept under **Replaced changes** on the website, where it can be brought back.
- Edits that arrive from elsewhere reach the audience at the next cue. The Display panel marks a live slide that changed with an **Updated** pill.
- **Pause** stops syncing on this computer. Edits wait here until **Resume**.

## Media

Media is every image, video and audio file the workspace uses, including the music library's tracks and the logo. Each computer uploads what it has that the cloud doesn't and downloads what others added into `Application Support/ChurchSimply Screens/Cloud Media`. An image or short video goes back into the library as the computer that added it had it. A video or track kept on another Mac's drive plays from the downloaded copy. Until a file arrives, its slide shows it as on another computer (`MediaAsset.cloudMissing`).

Each image or video has **Sync to Cloud** in the Media bin's right-click menu, and each track in its playlist's. When storage is full, songs and slides keep syncing and the page says so. Quitting while a file is uploading asks first.

### Deleting

**Delete from All Computers…** in the Media bin says where the file is used first. It then leaves every service, saved presentation, theme layout and playlist in the workspace, on every computer, and waits in **Recently Deleted** on the website's Storage page for 30 days.

- **Restore** puts it back in the media list and on the slides and layouts it was on, when a computer has the workspace open. Slides deleted or given other media since then are left alone. Screens saves where it was used before removing it ([MediaDeletion.swift](../Apple/Core/MediaDeletion.swift)).
- **Delete now** removes the file for good. Only an owner can.
- A computer that was off takes the file out when it reconnects, before it sends any of its own edits, so it never sends a deleted file back. Undo, or adding the file again later, keeps it.
- A display showing it keeps showing it until it changes. Originals in a Mac's folders are never touched.
- The Storage page also marks files nothing uses and can move them to Recently Deleted.

## Screens on your computers

Every Mac reports its connected displays by vendor, model and serial number. In **Settings › Displays**, an output's **Screen** menu lists every computer's displays, so an operator at home can assign the outputs for Sunday. When that Mac opens the workspace, each assigned output opens on the matching physical display. The website's Computers page renames and forgets them.

## Screens Web

**Screens Web** is a light version of Screens in a browser, between a remote and the full app. It prepares and runs from anywhere: services, slide text, labels, stage notes, slide order, library items and screen assignments under **Prepare**, and Previous, Next, taking a slide and clearing layers under **Run**. Running works only while a Mac with **Let Screens Web run this Mac** turned on in **Settings › Remote Control** has the workspace open. A browser can't change the account, switch the Mac's library or workspace, run backups, leave Show mode or set keys ([`WorkspaceSync.remoteAllowed`](../Apple/Cloud/WorkspaceSync.swift)).

## Commands

Every control has a command in [CloudCommands.swift](../Apple/Cloud/CloudCommands.swift): `get_cloud_status`, `check_cloud_account`, `sign_in_to_cloud`, `cancel_cloud_sign_in`, `sign_out_of_cloud`, `open_cloud_website`, `dismiss_cloud_problem`, `set_computer_name` and `set_remote_control` for the account; `list_workspaces`, `create_workspace`, `open_workspace`, `rename_workspace`, `keep_workspace_in_cloud`, `remove_workspace_copy`, `delete_workspace`, `sync_now`, `set_sync_paused` and the replaced changes' `list_`, `restore_` and `discard_` for workspaces; `list_screens`, `rename_screen`, `forget_screen`, `rename_cloud_computer`, `remove_cloud_computer` and `set_output_screen` for screens. Media has `get_cloud_media_status`, `list_cloud_media`, `sync_media_now`, `set_media_cloud_sync`, `delete_media`, `get_media_library_uses`, `list_deleted_media`, `restore_deleted_media` and `delete_media_now`. `set_cloud_page` and `finish_cloud_prompt` cover the page's tabs, list and questions.

## Code

| Path | Holds |
|---|---|
| `Apple/Cloud/CloudAccount.swift` | Signing in and out, who is signed in, and every request to the cloud |
| `Apple/Cloud/Workspaces.swift` | The workspaces, opening one, making, renaming and deleting them |
| `Apple/Cloud/WorkspaceSync.swift`, `WorkspaceRecords.swift` | Sending and receiving edits, the live connection and Screens Web; splitting a library into records |
| `Apple/Cloud/CloudMedia.swift`, `CloudMediaTransfer.swift`, `RecentlyDeleted.swift` | Media sync, uploads and downloads, deleting and restoring |
| `Apple/Cloud/KnownScreens.swift` | The displays on every computer |
| `Apple/Settings/CloudSettingsPage.swift`, `Apple/Workspace/CloudControls.swift` | Settings › Cloud, the workspace switcher, the screen picker and File › Open Workspace |

The address is the `SCREENS_CLOUD_ADDRESS` build setting. A Debug build uses a copy of the service running on the same Mac instead when this is set (only `localhost` is accepted):

```sh
defaults write com.churchsimply.screens screens.cloud.test_address http://localhost:8787
```

After building the Mac app, `sh Scripts/check-cloud-records.sh` checks that records round-trip and that deleted media goes back where it was, and `sh Scripts/check-cloud-account.sh http://localhost:8787` checks signing in, workspaces, syncing, media and signing out against that copy, with its own preferences and library.

## Still open

- Windows and Chromebook apps, and remote control from iPhone and Android, are future work. Screens Web shows slides' background images but doesn't play videos or upload media yet. A simple remote on the church's own network, with no cloud, is a separate idea from Screens Web.
