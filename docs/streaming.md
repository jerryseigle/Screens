# Streaming

How Screens streams and records one display. Setup is in **Settings › Streaming**. The **Live** page starts and ends a stream and shows how it is going.

## Sound

Screens makes two mixes on its own channels ([ScreensAudio.swift](../Apple/Live/ScreensAudio.swift)).

| Mix | What is in it | Where it goes |
|---|---|---|
| Room | Music, videos, clips, the inputs set to play in the room, test tones | The main output and Listen |
| Stream | Music, videos, clips and every input that is on | Streams, recordings, NDI and SDI |

- Streams and recordings are stereo at 48 kHz from start to finish. With more than two Screens channels, Settings › Streaming chooses which go left and right. A single-channel device plays on both sides.
- The room's level, delay, mute and solo don't change the stream. The stream has its own level and delay.
- A new audio input, such as a mixer, plays in **Stream only**, because the room already hears the mixer. That stops it coming back out of the speakers and looping. **Room and stream** is a choice, with a warning when the input and the main output are the same device.
- A video input's sound, and any input saved before this choice existed, stays out of the room on its own when it comes from the main output's device, or when it is the Mac's own microphone near its own speakers.
- A new audio input starts on **Auto Off**. The Mac usually plays into the same mixer that feeds it, so when a video with sound starts, the mixer fades out of the stream, and it fades back in when the video ends, stops on its last frame or is cleared. Videos that are silent, turned down or behind words, music, clips and cameras on the Video layer don't affect it. An input set to **On** stays on through videos.
- For music, the mixer stays on, because people are singing into it. When Screens plays into the mixer and the mixer sends everything back, turn on **Already has Screens' sound** for that input. While it is on, the stream uses the mixer's copy, so music isn't heard twice and live microphones are never cut.
- A device that stops is filled in with silence so the stream continues ([StreamSound.swift](../Apple/Broadcast/StreamSound.swift)).

## Where a stream goes

**Settings › Streaming › Stream to** lists every destination, and **Add Destination…** offers about 75 services and any other RTMP server ([StreamServices.swift](../Apple/Broadcast/Destinations/StreamServices.swift)). Each is set up once. The stream goes to every one that is on, with the same picture and sound.

- **Signed in** (YouTube, and Twitch once this copy of Screens has a client ID): Screens gets the server and key itself and sets the title.
- **Server and stream key** (everything else, and YouTube or Twitch for anyone who prefers it): the service's server is filled in, Get Your Stream Key… opens its page, and the key stays in the Keychain. No command returns it.
- A service that gives a new key for every stream, such as Instagram, asks for it before each one and forgets it afterward.
- Each destination has its own connection and reconnects by itself ([StreamConnection.swift](../Apple/Broadcast/Destinations/StreamConnection.swift)). One in trouble doesn't stop the others. One with a key can be turned on or off during a stream.

## The title and other details

**Usual details** in Settings › Streaming are the title, description, picture and choices every stream starts from. Start stream opens a sheet with them filled in. A change there is for that stream only, unless Use Every Time is pressed. Turn off **Show the details before each stream** to start in one click. A stream that goes only to servers with keys always starts in one click. Saved setups keep the details of other kinds of service.

`{date}` in a title or description becomes the day of the stream.

## YouTube

A person signs in once, in their own browser. Screens makes each broadcast, sends to it, takes it live, shows the chat and ends it.

- **Later** in the sheet schedules a broadcast, so people can find it and set a reminder. The Live page lists what is coming up, with Edit… and Delete…. Start stream uses the one scheduled for about now (from three hours before to two hours after) by itself. A broadcast made in YouTube Studio works the same way.
- **Go live as soon as the picture arrives**, when off, waits for Go Live on YouTube on the Live page, so the picture can be checked in YouTube Studio first.
- YouTube doesn't end a broadcast when the connection drops, so a few minutes without internet doesn't end the service. End stream ends it. One that was never ended is offered on the Live page the next time.
- The picture is kept in Application Support on this Mac. YouTube takes one only from a channel with a verified phone number; without it the stream goes on and the Live page says so.
- The sign-in is in the Keychain. YouTube's stream key is only in memory.
- YouTube gives all copies of Screens one daily allowance. Viewers are checked every two minutes, and the chat is YouTube's own page, which uses none of it.

### Setting up sign-in for a build

The build needs a Google client ID, which is public and not a secret.

1. In the Google Cloud console, make a project and turn on **YouTube Data API v3**.
2. Fill in the consent screen with the `https://www.googleapis.com/auth/youtube` scope.
3. Make an OAuth client of type **iOS** with the bundle ID `com.churchpolished.screens`.
4. Set `SCREENS_YOUTUBE_CLIENT_ID` in the Xcode project to the client ID.

While the project is in testing, only the listed test users can sign in, and they sign in again every 7 days. Google has to verify the app before other churches use it, and the daily allowance needs to be raised.

### Setting up Twitch sign-in for a build

Register Screens in Twitch's developer console as a **Public** client, which has no secret, and set `SCREENS_TWITCH_CLIENT_ID` in the Xcode project to its client ID. Until then Twitch is added with a stream key.

## Later

- Sign-in for Facebook, which needs Meta's app review and business verification, and for services that need a secret, which would go through Screens Cloud. Until then they work with a stream key.
- More than one YouTube channel at a time with sign-in. A second one can be added with its stream key.

## Checking it

`python3 Tests/Live/verify.py` streams to a receiver on this Mac. It checks stereo, drifting and missing sound devices, reconnection, every resolution, and a whole YouTube stream against a stand-in for Google.

`python3 Tests/Live/verify.py --silent` checks only the destinations, YouTube and Twitch against the Debug build in `build/broadcast-tests`, and plays no sound.
