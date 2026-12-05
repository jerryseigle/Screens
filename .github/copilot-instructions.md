# Screens instructions

Follow the project rules in [AGENTS.md](../AGENTS.md) and the [design system](../docs/design-system.md) on every change. Read the design system before changing the interface, adding a command or adding files.

The rules that matter most:

- Set up in the Settings window, run in the main window. Give every action one home on screen.
- Use the shared styles and components in `Apple/Workspace/WorkspaceStyle.swift` (`Desk.*`). Never hard-code colors, font sizes or corners.
- Red means live, green means next or ready, blue means selected.
- Every control has a command in the shared command layer, and the control and the command behave the same.
- One feature, one file. `Apple/Core` and `Apple/Show` hold no interface code.
- Write on screen in plain words for a volunteer.
