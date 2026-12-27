# Screens Cloud

Screens Cloud keeps workspaces and their media the same on every computer a church uses, remembers each computer's displays, and serves Screens Web. It runs on ChurchPolished's servers. People use the website at [app.churchpolished.com](https://app.churchpolished.com), and the app reaches the service at cloud.churchpolished.com. Churches install, update and set up nothing. Everything in Screens that isn't syncing works without it.

The service and its website are in a separate private project. This repository holds the app's side.

## Signing in

1. Open **Settings › Cloud** and press **Create Account** or **Sign In**. The website opens in the person's own browser.
2. They sign in there and press their organization, or create one. Someone added to another organization can still create their own, there or from the menu at the foot of the website. The browser brings them back to Screens, signed in.

Screens never sees a password. It makes a secret, gives the website only the secret's hash, and gets back a code that works once, for two minutes, and only together with the secret ([CloudAccount.swift](../Apple/Cloud/CloudAccount.swift)). The code is traded for this computer's own pass, which is kept in the Keychain, is never shown or returned by a command, and stops working the moment the computer or the person is removed on the website.

When that happens, this Mac signs out as Sign Out… does: a Mac is only ever signed in or signed out. Edits not sent yet stay in the workspace's copy on this Mac and go out after signing in again. **Sign Out…** sends the last edits, goes back to This Mac and forgets the pass. **Switch Organization** on the Account tab lists every organization the person is in; switching does what signing out does, then gets a pass for the other organization from Screens Cloud without opening the browser.

People, computers, storage and billing are on the website (**Manage Account…**). When media fills 80% of the plan, owners also see **Get More Storage…** under the storage bar, which opens the website's Billing page. An owner adds someone by typing their email address, and that person is in when they sign in with it.

## Workspaces

A workspace is a whole library: services, presentations, themes, Looks, show setup and music. **Settings › Cloud › Workspaces** lists them, and so do the switcher at the top of the Service panel and File › Open Workspace.

| Icon | Where it is |
|---|---|
| Laptop | **This Mac**, the computer's own library. It can't be renamed, deleted or put in the cloud |
| Drive | Only on this computer |
| Cloud | In the cloud and on this computer, so it opens without the internet |
| Cloud with an arrow | In the cloud. It downloads when it is opened |

- While this Mac is signed out and has workspaces besides This Mac, a yellow icon pulses beside the workspace menu at the top of the Service panel, unless the Mac has no internet. Hovering says the workspaces aren't syncing, and clicking opens Settings › Cloud to sign in.
- **New Workspace…** asks for a name and whether to keep it in the cloud, and starts empty with this computer's displays, Looks and themes. **Duplicate…** in any workspace's menu makes a copy of that workspace, in the cloud or only here.
- **Keep in the Cloud…** moves one from this computer to the cloud.
- **Remove…** takes a cloud workspace off this Mac, or, for owners, deletes it for everyone. One that is only here is deleted.
- Opening another workspace keeps what is live on each display live.

The open workspace is the library file itself. Each of the others is kept whole in its own file in a Workspaces folder beside it ([Workspaces.swift](../Apple/Cloud/Workspaces.swift)), and a switch that is cut short finishes at the next launch. A backup remembers its workspace and can't be restored into another. A workspace deleted from the cloud while it is open here, or while it holds unsent edits, stays on this computer as a copy that no longer syncs.

## What syncs

| Synced in a workspace | Kept on each computer |
|---|---|
| Services and their order, saved presentations, themes and galleries, Looks, output assignments, show setup (timers, macros, messages, overlays, the logo, canvases, songs), the music library and its playlists, and all their media | The library's location, Mac media folders, keys, passwords and AI sign-ins, macOS permissions, the switches that let others or AI run it, appearance |

- Each workspace is split into small records (`service:`, `presentation:`, `theme:`, `gallery:`, `look:`, `output:`, `track:`, `show:<field>`), built in [WorkspaceRecords.swift](../Apple/Cloud/WorkspaceRecords.swift).
- **Each computer's own settings** sync too, in records only that computer uses: `show:computer/<computer ID>/<field>` for audio, inputs, MIDI and network control, ProPresenter and band following, Director, backups and output settings, with `devices`, its sound devices and cameras ([ComputerSetups.swift](../Apple/Show/ComputerSetups.swift)). So the church's Mac can be set up from home, on or off, and nobody else's settings change. `get_computer_setups` reads them, `set_up_computer` runs a settings command for one computer, and Settings › Director has a Computer menu. A computer that hasn't opened the workspace in this version yet has `waiting` instead, a list of commands it runs itself when it does. A computer reads what was set up for it before it sends its own. Versions before 1.4.1 leave these records alone.
- The Bible the workspace uses downloads by itself on a signed-in computer, unless it isn't bought or was removed there.
- The service numbers every change. A computer that was offline catches up from the last number it saw and sends only what changed on it. When two people change the same record, the later edit wins and the other is kept under **Replaced changes** on the website, where it can be brought back.
- Edits that arrive from elsewhere reach the audience at the next cue. The Display panel marks a live slide that changed with an **Updated** pill.
- **Pause** stops syncing on this computer. Edits wait here until **Resume**.

## Media

Media is every image, video and audio file the workspace uses, including the music library's tracks and the logo. Each computer uploads what it has that the cloud doesn't and downloads what others added into `Application Support/ChurchPolished/Cloud Media`. An image or short video goes back into the library as the computer that added it had it. A video or track kept on another Mac's drive plays from the downloaded copy. Until a file arrives, its slide shows it as on another computer (`MediaAsset.cloudMissing`).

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

## Running another Mac

Someone with Screens on their own Mac can run the service on another Mac from anywhere, as if they were sitting at it.

1. On the Mac that shows the service, turn on **Let others run this Mac** in **Settings › Remote Control**, with a cloud workspace open.
2. On the other Mac, open the same workspace and choose that Mac at the top of the **Display** panel.

The Display panel, the Live and Next marks, Controls, the Timeline, the music and Live then show the other Mac, and everything that runs a service happens there: slides, Next, sending to one display, media, clearing, Looks, timers, messages, macros, overlays, music, video inputs, audio input modes and levels, recording and streaming. Editing happens here and syncs, and an edit goes out before the slide that needs it. Settings, windows and this Mac's own displays, music and automation stay this Mac's. MIDI, OSC and network control run the Mac they are connected to.

- Both can run it. The Mac in the building says who is running it, with **Stop**, which turns the switch off and ends it for everyone.
- If a connection drops, the Mac in the building keeps showing what is up, and the other one says so and reconnects by itself.
- The menu lists every Mac in the organization, with a green icon while it is on and a red one while it is off. The Display panel shows only the chosen Mac's displays: those whose screen is on it, or that were added while running it, and any set to **Every Mac** in Settings › Displays.
- A Mac that is off can be chosen to prepare its displays. Looks, stage layouts and screens are saved to the workspace for when it comes on. Slides, messages and clearing show only as a preview here, and nothing is sent to that Mac. Its cameras, macros, timeline, recording and streaming need it to be on. When it comes on, **Run It** takes control.
- If the Mac being run shuts down or loses the internet, nothing more is sent to it. The cloud says when it is back, and then it can be run again by itself. **Prepare** sets it up instead of waiting.
- The other Mac accepts only [`ElsewhereCommands`](../Apple/Core/ElsewhereShow.swift), only from someone signed in to the same organization with the same workspace open, and only while its switch is on. Its stream settings, keys, files and account can't be reached.

**How it works.** The live connection carries messages from one Mac to the other. The Mac being run sends what is live whenever it changes, without images or videos, which the other fills in from its own copy of the library ([OtherMacReport.swift](../Apple/Cloud/OtherMacReport.swift)). `StudioStore` keeps both: `ownOutputs` and `session` are always this Mac's, and `outputs`, `showLive` and `shownSession` are what the operator sees. Screens, NDI, SDI and broadcasts draw with `showsThisMac`, so they never show another Mac's service. Automation wraps its commands in `ThisMac.$only`, so they never leave this Mac.

### Live video

**Show them live video**, under that switch, also sends the Mac's video inputs to the Video tab of whoever runs it, with Live Preview on. All of them travel as one small picture, so many cameras cost no more than one, and the button on a tile shows one larger. It starts only while someone is looking and stops when they aren't. It uses less while the Mac streams.

Video goes straight from one Mac to the other with WebRTC, which costs nothing. Screens Cloud only helps them find each other. Some networks block that. An add-on, bought on the website, lets Cloudflare carry it through, and **If a network blocks live video** in Settings › Remote Control explains it. Its price and hours come from the service and are never written in the app or in this repository.

## Screens Web

**Screens Web** is a light version of Screens in a browser, between a remote and the full app. It prepares and runs from anywhere: services, slide text, labels, stage notes, slide order, library items and screen assignments under **Prepare**, and Previous, Next, taking a slide and clearing layers under **Run**. Running works only while a Mac with **Let others run this Mac** turned on in **Settings › Remote Control** has the workspace open. A browser can't change the account, switch the Mac's library or workspace, run backups, leave Show mode or set keys ([`WorkspaceSync.remoteAllowed`](../Apple/Cloud/WorkspaceSync.swift)).

## Chatbots from anywhere

A person adds one address to their chatbot and signs in with their Screens account. While **Let AI run this Mac from the cloud** is on in **Settings › AI**, this computer keeps a line open to Screens Cloud. Each request comes down it word for word and [CloudAssistants.swift](../Apple/Assistant/CloudAssistants.swift) hands it to `AssistantSession`, the code that answers a chatbot on this Mac. So both have the same commands, limits, mistakes and undo, in every workspace, This Mac included, and a new command needs nothing more to work in both.

- It is off until the operator turns it on, on each computer. The Display panel names the chatbot while it is running Screens, with Stop, which turns the switch off. What is live stays up.
- An editor's chatbots run only computers that editor signed in. An owner's run any computer with the switch on.
- With several computers on, the chatbot asks which one, and it stays on that one. It never moves to another by itself.
- macOS permission questions still need someone at the computer. On iPad and iPhone it works while Screens is on screen.

### With every computer off

A chatbot can still set up a cloud workspace: services, songs, slides, Scripture, themes, Looks, displays, timers, macros, messages and the rest of the show setup. Each edit is saved like one from a computer, so it is there when Screens opens.

- [CloudEngine](../CloudEngine) is this app's own command code built as WebAssembly for the service: `Apple/Core`, `Apple/Show`, `AssistantSession`, `WorkspaceRecords`, the Changes list, Scripture and songs sent as text, linked rather than copied. `CloudStudio.swift` holds one open workspace, and small stand-ins take the place of what only a computer has.
- Nothing goes on a screen. Equipment settings are changed for one computer with `set_up_computer`; asked for without saying whose, they are refused with the list of computers. Also refused are commands for a computer's own files, windows, accounts and devices, such as importing from a folder or Planning Center. Each says it needs Screens open on a computer.
- A workspace kept only on a computer can't be reached. With several in the cloud, the chatbot asks which.
- The last 10 edits can be taken back after the cloud has put the workspace away, until someone else edits it.
- Pictures and short videos sent in a request go to the organization's media. Larger ones are added in Screens.
- Bibles are the organization's own whose license covers reading in the cloud. No fonts are there, so verses are divided by measured letter widths; the check compares them with a Mac's.
- When a computer comes on, the chatbot asks before moving to it.

`sh Scripts/build-cloud-engine.sh` builds it, with the Swift 6.4.2 toolchain and its WebAssembly SDK from swift.org. A new command reaches the cloud when the service is built with it and deployed. `sh Scripts/check-cloud-engine.sh kjv.json` runs the same edits in it and in the Mac build and compares every answer and saved record.

## Commands

Every control has a command in [CloudCommands.swift](../Apple/Cloud/CloudCommands.swift): `get_cloud_status`, `check_cloud_account`, `sign_in_to_cloud`, `cancel_cloud_sign_in`, `sign_out_of_cloud`, `open_cloud_website`, `dismiss_cloud_problem`, `set_computer_name` and `set_remote_control` for the account; `get_running_mac`, `run_other_mac`, `set_remote_video`, `get_live_video_add_on` and `explain_live_video` for running another Mac; `list_workspaces`, `create_workspace`, `open_workspace`, `rename_workspace`, `keep_workspace_in_cloud`, `remove_workspace_copy`, `delete_workspace`, `sync_now`, `set_sync_paused` and the replaced changes' `list_`, `restore_` and `discard_` for workspaces; `list_screens`, `rename_screen`, `forget_screen`, `rename_cloud_computer`, `remove_cloud_computer` and `set_output_screen` for screens. Media has `get_cloud_media_status`, `list_cloud_media`, `sync_media_now`, `set_media_cloud_sync`, `delete_media`, `get_media_library_uses`, `list_deleted_media`, `restore_deleted_media` and `delete_media_now`. `set_cloud_page` and `finish_cloud_prompt` cover the page's tabs, list and questions. Chatbots from anywhere have `get_cloud_assistants`, `set_cloud_assistant_control` and `copy_cloud_assistant_address`.

## Code

| Path | Holds |
|---|---|
| `Apple/Cloud/CloudAccount.swift` | Signing in and out, who is signed in, and every request to the cloud |
| `Apple/Cloud/Workspaces.swift` | The workspaces, opening one, making, renaming and deleting them |
| `Apple/Cloud/WorkspaceSync.swift`, `WorkspaceRecords.swift` | Sending and receiving edits, the live connection and Screens Web; splitting a library into records |
| `Apple/Cloud/CloudMedia.swift`, `CloudMediaTransfer.swift`, `RecentlyDeleted.swift` | Media sync, uploads and downloads, deleting and restoring |
| `Apple/Assistant/CloudAssistants.swift` | This computer's line for chatbots in the cloud, and who is running it |
| `CloudEngine` | This app's commands built for the cloud, for setting up with no computer on |
| `Apple/Cloud/KnownScreens.swift` | The displays on every computer |
| `Apple/Core/ElsewhereShow.swift` | What is live on another Mac, and the commands that run it |
| `Apple/Cloud/MacDisplays.swift` | Which displays belong to which Mac |
| `Apple/Cloud/OtherMac.swift`, `MacVisitors.swift`, `OtherMacReport.swift` | Running another Mac; being run by others; what one tells the other |
| `Apple/Cloud/OtherMacVideo.swift`, `LiveVideoLink.swift`, `LiveVideoGrid.swift`, `LiveVideoAddOn.swift` | Live video between two Macs, its connection, its one picture, and the add-on |
| `Apple/Workspace/OtherMacViews.swift` | Choosing a Mac and who is running this one, at the top of the Display panel |
| `Apple/Settings/CloudSettingsPage.swift`, `Apple/Workspace/CloudControls.swift` | Settings › Cloud, the workspace switcher, the screen picker and File › Open Workspace |

The address is the `SCREENS_CLOUD_ADDRESS` build setting. A Debug build uses a copy of the service running on the same Mac instead when this is set (only `localhost` is accepted):

```sh
defaults write com.churchpolished.screens screens.cloud.test_address http://localhost:8787
```

After building the Mac app, `sh Scripts/check-cloud-records.sh` checks that records round-trip and that deleted media goes back where it was, and `sh Scripts/check-cloud-account.sh http://localhost:8787` checks signing in, workspaces, syncing, media and signing out against that copy, with its own preferences and library. `sh Scripts/check-mac-to-mac.sh http://127.0.0.1:8787` runs two copies of Screens and checks running one from the other, with live video. `sh Scripts/check-cloud-assistants.sh http://127.0.0.1:8787` signs a chatbot in and compares its commands and answers with those of a chatbot on this Mac.

## Still open

- Windows and Chromebook apps, and remote control from iPhone and Android, are future work. Screens Web shows slides' background images but doesn't play videos or upload media yet. A simple remote on the church's own network, with no cloud, is a separate idea from Screens Web.
