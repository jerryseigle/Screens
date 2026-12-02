# Command layer and MCP implementation plan

Every action available to a Screens operator must have a command that produces the same result on that platform. Native controls and the MCP server both call the same command handlers. A compatible chatbot discovers what Screens can do from its running MCP server. It can work without access to the Screens source code or simulated clicks.

## Where contributors define commands

Register each distinct operation with the code that implements its feature. Group related commands with features such as displays, slides and media. A toolbar button, menu item and keyboard shortcut that all advance the slide share one registered command. Keep command names, inputs and results consistent across platforms.

The registration is the single source for the information a chatbot needs. Give the command a stable name and describe its purpose, accepted inputs, defaults, result, permissions and possible errors alongside the handler. Include details the types alone cannot convey, such as where a display ID comes from, which units a position uses and whether an edit goes live.

On Mac, the running server generates `tools/list` from the command registrations and executes `tools/call` through those same handlers. iPhone and iPad use the shared handlers in the native app. External chatbot connections are currently available on Mac. [MCP tool definitions and discovery](https://modelcontextprotocol.io/specification/latest/server/tools)

## How changes are checked

The [Mac operator coverage audit](operator-command-coverage.md) records the workflows verified, the repeatable catalog check and the hardware and provider limits.

- A change that adds or changes an operator action identifies the command it uses. Include a parity check through the native control and MCP. This catches a new button that bypasses the command layer, which inspecting the published catalog alone would miss.
- In automated checks, validate the schemas and unique command names. On each platform, compare discoverable tools with the expected commands for that build and operator. Verify the handler accepts the declared inputs and returns the declared result.
- For each proposed change, generate command lists from both the target branch and the proposed revision. Report additions and flag removals, renames, newly required inputs, narrower accepted values and removed result fields. Review how a breaking change affects existing callers. Use the released revision as a further comparison when preparing a release.

## What callers can read and change

- Let callers read the current service, slides and objects, available media and Bible passages, configured displays and what is live on each. Return stable identifiers so later edits still reach the intended object if a volunteer changes the selection.
- Expose every setting the operator can change with the same units, precision and valid range. Use the editor's origin and axis directions for X, Y and Z and include their meaning in the registered inputs.
- Include small workspace interactions in the same change as their controls. For example, a caller can open the Media bin, enter a search, resize thumbnails, or change the operator's colors and spacing. A setting needs a command that applies it and a way to read back the effective value. A preview or status label exposes the state that produced it. Account passwords and system permission prompts stay in their native sign-in or permission flow.
- Send each edit through the same validation, document history and rendering used by the native controls. A volunteer can undo an undoable chatbot edit from the editor and continue editing the result manually. Selecting a draft in Edit uses `select_slide`. Clicking a slide in Run uses `show_slide` immediately. Clicking a bin asset uses `show_media` on the target display. A cue with no assigned media leaves that display’s current media alone.

## Verifying equivalent behavior

Start with equivalent presentations. In one, use native controls to add text, position it precisely, change its color and apply a timed animation. In the other, perform the same edits through MCP. Compare the saved properties and rendered slide at the same point in the animation. Verify that editing the draft leaves the current live slide in place, then send it to one display and verify the result on each output. Undo an MCP edit from the native editor and confirm the server reads back the restored value.
