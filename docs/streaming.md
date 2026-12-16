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
- A new audio input starts on **Auto Off**. The Mac usually plays into the same mixer that feeds it, so when a video with sound starts, the mixer fades out of the stream, and it fades back in when the video ends, stops on its last frame or is cleared. Videos that are silent or turned down, music, clips and cameras on the Video layer don't affect it. An input set to **On** stays on through videos.
- For music, the mixer stays on, because people are singing into it. When Screens plays into the mixer and the mixer sends everything back, turn on **Already has Screens' sound** for that input. While it is on, the stream uses the mixer's copy, so music isn't heard twice and live microphones are never cut.
- A device that stops is filled in with silence so the stream continues ([StreamSound.swift](../Apple/Broadcast/StreamSound.swift)).

## YouTube

A person signs in once, in their own browser. Start stream then asks for the title, who can watch, made for kids, category and delay, filled in from last time. They can pick a saved setup or a stream already made on YouTube. Screens makes the broadcast, sends to it, takes it live, shows the chat and ends it.

- `{date}` in a title or description becomes the day of the stream.
- YouTube doesn't end a broadcast when the connection drops, so a few minutes without internet doesn't end the service. End stream ends it. One that was never ended is offered on the Live page the next time.
- The sign-in is in the Keychain. YouTube's stream key is only in memory, and no command returns it.
- YouTube gives all copies of Screens one daily allowance. Viewers are checked every two minutes, and the chat is YouTube's own page, which uses none of it.

### Setting up sign-in for a build

The build needs a Google client ID, which is public and not a secret.

1. In the Google Cloud console, make a project and turn on **YouTube Data API v3**.
2. Fill in the consent screen with the `https://www.googleapis.com/auth/youtube` scope.
3. Make an OAuth client of type **iOS** with the bundle ID `com.churchpolished.screens`.
4. Set `SCREENS_YOUTUBE_CLIENT_ID` in the Xcode project to the client ID.

While the project is in testing, only the listed test users can sign in, and they sign in again every 7 days. Google has to verify the app before other churches use it, and the daily allowance needs to be raised.

## Later

- Sign-in for more services, such as Facebook. Each is a new case of `StreamService` with its own folder beside [YouTube](../Apple/Broadcast/YouTube). Until then they work with a server and stream key, under **Stream to** or **Also stream to**.
- A picture for the video (a thumbnail).

## Checking it

`python3 Tests/Live/verify.py` streams to a receiver on this Mac. It checks stereo, drifting and missing sound devices, reconnection, every resolution, and a whole YouTube stream against a stand-in for Google.
