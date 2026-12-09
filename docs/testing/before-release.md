# Test before release

Features that are built and pass the command checks but have not yet been tried by hand in the running app. Test each one before a release and remove it from this list once it passes. Add a feature here when it is merged without a hand test.

| Feature | What to test | Steps | Needs |
|---|---|---|---|
| Planning Center song order | A song's order from the plan becomes its arrangement: the plan's own order wins over the arrangement's, V1, Verse 1 and Verse match, Chorus x2 plays twice, a label with no section is named, and Arrange Planning Center songs updates songs already in the service. | [T-54](additional-features-test-plan.md#t-54-planning-center-songs) | A Planning Center account with a real plan |
| Timecode | A timeline follows LTC from a sound input and MIDI Time Code from a MIDI source, holds when stopped and stops when timecode stops. | [T-51b](additional-features-test-plan.md#t-51b-timecode-plays-a-timeline) | An LTC source or a MIDI Time Code source |
| Music player | Playing, fading and clearing music on the Audio layer. | [T-34](additional-features-test-plan.md#t-34-music-playlists) | Speakers or headphones |
