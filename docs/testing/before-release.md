# Test before release

Features that are built and pass the command checks but have not yet been tried by hand in the running app. Test each one before a release and remove it from this list once it passes. Add a feature here when it is merged without a hand test.

| Feature | What to test | Steps | Needs |
|---|---|---|---|
| Planning Center song order | A song's order from the plan becomes its arrangement: the plan's own order wins over the arrangement's, V1, Verse 1 and Verse match, Chorus x2 plays twice, a label with no section is named, and Arrange Planning Center songs updates songs already in the service. | [T-54](additional-features-test-plan.md#t-54-planning-center-songs) | A Planning Center account with a real plan |
| Timecode | A timeline follows LTC from a sound input and MIDI Time Code from a MIDI source, holds when stopped and stops when timecode stops. | [T-51b](additional-features-test-plan.md#t-51b-timecode-plays-a-timeline) | An LTC source or a MIDI Time Code source |
| Music player | Playing, fading and clearing music on the Audio layer. | [T-34](additional-features-test-plan.md#t-34-music-playlists) | Speakers or headphones |
| Signing in to Screens Cloud | Create Account and Sign In open the browser and come back to Screens signed in, with an email code and with Google; Cancel stops waiting; signing the Mac out on the website keeps its edits and asks to sign in again; Sign Out… goes back to This Mac. | Settings › Cloud › Account | The service online, with its sign-in set up |
| Workspaces | New, empty and as a copy; Keep in the Cloud…; switching while something is live; opening one that isn't on this Mac; removing one; deleting one for everyone while another Mac has it open; switching and editing with the internet off. | Settings › Cloud › Workspaces, and the switcher in the Service panel | Two Macs signed in |
| Media in the cloud | An image, a long video, a playlist's songs and the logo reach a second Mac that doesn't have them; quitting during an upload asks first; full storage says so while slides keep syncing; Get More Storage… appears at 80% for owners only, and media that didn't fit goes up after upgrading. | Media bin and Controls › Music | Two Macs in one workspace |
| Recently Deleted | Delete an image used on slides: it leaves both Macs, a display showing it keeps it, Restore on the website puts it back on its slides, Delete now removes it for good. Repeat with the second Mac off, then turn it on. | Media bin › Delete from All Computers…, then the website's Storage page | Two Macs in one workspace |
| Screens Web | Preparing a service with images showing, and running a Mac that allows it. | The website › Workspaces › Open | A workspace with media |
