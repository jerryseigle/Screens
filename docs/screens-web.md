# Screens Web

Screens Web is the full Screens app in a browser. These are Jerry's decisions about it, made in December 2026. **It is paused:** nothing here is built yet, and work starts on the branch `screens-web` when Jerry says so.

## What it is

- **Screens Mac**, **Screens Windows** and **Screens Web** are three full apps that look and work alike. None of them needs another to run.
- Screens Web does what Screens Mac does, on its own, with no Mac. It is served by Screens Cloud.
- It is drawn in the Mac's style, with Liquid Glass, because a web page can look however we choose. Screens Windows follows Windows' own look and is otherwise the same.
- What sits in the Mac's Settings window opens in a drawer in Screens Web.
- Every command works the same way as on the Mac, through the same command layer.

## Screens Web is not a remote

Running another computer is what a remote does, and any copy of Screens can do it through Screens Cloud; a direct connection over the church's own network comes later (see AGENTS.md). Screens Web is never called a remote, on screen, in code or in documents.

## Browsers

Screens Web asks the browser what it can do rather than checking which browser it is, and offers whatever is there. If code can get around a browser's limit, it does. Where it can't, Screens Web says so on screen and points to the desktop app, rather than leaving the control out silently.

**Screens and outputs**
- Chrome and Edge run the full show. They can list every screen, including those on extra video cards, and put a display on the screen the operator chooses (the browser's `getScreenDetails`). The browser asks permission once, and each output opens with a click.
- Safari and Firefox can't choose a screen, in any version as of November 2026. There Screens Web looks and works the same for setting up and preparing, and it runs another computer in the same workspace (a Mac, a PC or a Chrome browser), as another Mac does today, with no outputs of its own. It says so when it opens, so nobody finds out during a service.
- Leaving full screen by accident isn't a concern: most operators won't run the operator window full screen.

**NDI and SDI**
- A browser can't send or receive NDI, and can't drive Blackmagic SDI.
- Screens Web leaves NDI out and there is no helper app to install beside it. A church that wants NDI uses Screens Mac or Screens Windows, which have it built in. Web is the easy way in, and desktop is the fully loaded one.
- Capture cards and cameras work in Screens Web as ordinary cameras.

**Sound**
- Inputs: microphones, audio interfaces and capture cards show up as ordinary devices in every browser.
- Outputs: a browser can send sound to one chosen device where it allows that, usually as stereo. It can't route to the separate channels of a mixer the way Settings › Audio does on the Mac. Screens Web offers what the browser reports and says what it can't do.

## Storage

- Nothing is kept only in the browser. A volunteer clearing their browser's data must never lose a service, a song or media, so Screens Cloud holds everything, and Screens Web needs a Screens Cloud workspace.
- The browser keeps a copy of media only so it doesn't download again. Each copy is found by the file's ID and version, never by its name, so renaming a file changes nothing and a changed file is downloaded fresh. If the copy is cleared, it downloads again.
- When a change arrives from another computer, the browser sees the new version and replaces its copy. During a service the change reaches the audience at the next cue, as it does on the Mac.

## Usage

- A **Usage** button sits in the toolbar on the right, beside Ask AI. Only Screens Web has it.
- It is a ring that fills as the organization uses its plan, with the percentage used inside it: blue, then yellow as it gets close, then red at the limit. Clicking it shows what has been used.
- Usage counts what is stored and what is downloaded from Screens Cloud. Files download once per browser, so downloads are usually small next to storage; a fair-use limit on downloads is only a safety net.
- Usage has a command (`get_usage`), like everything else.
- Prices, plans and limits are kept out of this repository. The service reads them from Screens Cloud.
