# Speech models tried for Director

**Settled by Jerry, December 29, 2026:** NVIDIA is the usual one, Apple is free too, and ElevenLabs is the one Premium uses. AssemblyAI and OpenAI were tried and removed. The rest of this page is the record of how they were chosen.

Director needs words that are right and arrive while they are being sung or spoken. These are the models Jerry wants to compare, one at a time, starting with NVIDIA Nemotron Speech Streaming (December 2026).

## What each one costs

US dollars for one combined feed, at the prices the companies listed on December 28, 2026. Check them again before choosing one.

| Model | Runs on | 1 hour | 2 hours | 3 hours | 4 hours | 5 hours |
|---|---|---|---|---|---|---|
| NVIDIA Nemotron Speech Streaming | This computer | Free | Free | Free | Free | Free |
| Apple speech recognition  | This computer | Free | Free | Free | Free | Free |
| Whisper, the open version | This computer | Free | Free | Free | Free | Free |
| [ElevenLabs Scribe, live](https://elevenlabs.io/pricing/api) | Internet | $0.22 | $0.44 | $0.66 | $0.88 | $1.10 |
| [Deepgram Nova-3](https://deepgram.com/pricing) | Internet | $0.29 | $0.58 | $0.87 | $1.16 | $1.45 |
| [AssemblyAI STT-3.7 Realtime](https://www.assemblyai.com/pricing) | Internet | $0.30 | $0.60 | $0.90 | $1.20 | $1.50 |
| [OpenAI GPT-Live-Transcribe or GPT-Realtime-Whisper](https://developers.openai.com/api/docs/pricing) | Internet | $1.02 | $2.04 | $3.06 | $4.08 | $5.10 |

- ElevenLabs adds $0.05 an hour for giving it words to expect.
- AssemblyAI charges for the time connected. Its Realtime Agent model, made for talking with a computer, is $0.45 an hour.
- Only one stream is ever sent, so more microphones never cost more ([who comes first](director-how-it-works.md#who-comes-first)).
- NVIDIA Parakeet Unified and Moonshine are two more free ones that run on the computer.

## How microphones are sent

- **A free model on the computer:** each microphone is heard by itself, so the words can be marked as the lead's or the choir's.
- **A paid service:** one stream only, and Screens chooses which microphones go into it. Director matches the words to the slides and leaves out ad-libs that match none.

A paid service hears the room's sound over the internet, and hears nothing until someone chooses it.

## How they were compared

Each is tried on a branch of its own, made from `main` when its turn comes, named `director-voice-` and the model, such as `director-voice-nvidia-nemotron-speech-streaming`. A bug that isn't about one model is fixed on `main`, so every branch gets it.

The same recordings are used for all of them, sung and spoken, from more than one service:

1. Did the right slide come up?
2. How long after the words?
3. Did it ever move on an ad-lib, or during prayer?

## What is known so far

| Model | Result |
|---|---|
| Apple speech recognition | Good on speech. Misses much of the singing: 40% of its words matched the song in one test. |
| Whisper large-v3-turbo | 57% in the same test, about 0.65 seconds for each 6-second piece on an M3 Pro. Not made for live use. Given the lyrics as a hint, it made up lyrics during prayer. |
| NVIDIA Nemotron Speech Streaming | Built, and waiting for Jerry to try it on a service. A [608 MB download](https://huggingface.co/FluidInference/nemotron-speech-streaming-en-0.6b-coreml) under the [NVIDIA Open Model License](https://www.nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license/), which allows commercial use. On one short clip of clear computer speech it got every word right, up to half a second after each was said. It takes sound 0.56 seconds at a time, and each piece takes about 0.02 seconds on an M3 Pro, or 0.04 with four microphones. It is English only and needs Apple silicon. NVIDIA's model can also work in pieces of 0.08 or 0.16 seconds, but its publisher here measured many more wrong words with those. |
