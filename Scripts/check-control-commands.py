#!/usr/bin/env python3
"""Finds controls that no command can work.

Every action a person can take in Screens has a command (docs/design-system.md, section 7). The compiler can't see a
button that skips the command layer, so this reads the interface code and reports:

1. a button, gesture, field or other control whose action never reaches a command;
2. a sheet, popover, alert, tab or section held open by a view's private state, which no command can open or close;
3. a file panel, alert panel or Finder call made outside the files that give those a command;
4. a command name in the interface code that Screens doesn't register.

Anything allowed is in check-control-commands.allow with the reason beside it.

    python3 Scripts/check-control-commands.py commands.json

commands.json is what `Screens --list-commands` prints.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCES = ROOT / "Apple"
ALLOWED = Path(__file__).with_suffix(".allow")

# Where a control's action starts. Each is followed by (...) and or {...}.
CONTROLS = re.compile(r"\bButton\s*[({]|\.onTapGesture\s*[({]|\bset:\s*\{|\.onSubmit\s*[({]|\.onEnded\s*\{"
                      r"|\.dropDestination\s*\(|\.onDrop\s*\(|\.onDoubleClick\s*[({]|\.onMove\s*[({]|\.onDelete\s*[({]"
                      r"|\.accessibilityAction\s*[({]|\.accessibilityAdjustableAction\s*[({]|\.onKeyPress\s*[({]|\.onCommand\s*\(|\.onExitCommand\s*[({]")
# A binding straight to private state for something a person opens, closes or chooses.
HELD_OPEN = re.compile(r"(?:\b(?:isPresented|item|isExpanded|selection|isOn|text|value)\s*:|\bTextField\([^\n]*text:|\.searchable\(text:)\s*\$(\w+)")
PANELS = re.compile(r"\bNSOpenPanel\(\)|\bNSSavePanel\(\)|\bNSAlert\(\)|\.runModal\(\)|NSWorkspace\.shared\.(?:open|activateFileViewerSelecting|selectFile)\b|\bfileImporter\(|\bfileExporter\("
                    r"|\b(?:Share|Help)?Link\(|\bPhotosPicker\(|(?<!\w)openURL\(|NSSharingServicePicker\(")
# Calls that take a command's name first.
RUNS = re.compile(r"\b(?:run|perform|performAsync|dispatch|execute|send|runAsync|runCommand)\(\s*\"([a-z][a-z0-9]*(?:_[a-z0-9]+)+)\"")
WORDS = re.compile(r"\"([a-z][a-z0-9]*(?:_[a-z0-9]+)*)\"")
CALLS = re.compile(r"(?<![\w.])(?:self\.|Self\.)?([a-z]\w*)\s*(?=[({])|\b(?:action|perform):\s*([a-z]\w*)\b(?!\s*[.(])|(?<![\w.])\.onSubmit\(([a-z]\w*)\)")
METHODS = re.compile(r"\b(\w+(?:\.shared)?\.[a-z]\w*)\s*[({]")


def strip_comments(text):
    """Blanks comments, keeping every line where it was."""
    out, i, quoted = [], 0, False
    while i < len(text):
        c = text[i]
        if quoted:
            if c == "\\":
                out.append(text[i:i + 2]); i += 2; continue
            if c == '"' or c == "\n":
                quoted = False
            out.append(c)
        elif c == '"':
            quoted = True; out.append(c)
        elif text.startswith("//", i):
            end = text.find("\n", i)
            i = len(text) if end < 0 else end
            continue
        else:
            out.append(c)
        i += 1
    return "".join(out)


def close(text, start):
    """The index just past the bracket that closes the one at start, ignoring brackets in words."""
    depth, i, quoted = 0, start, False
    while i < len(text):
        c = text[i]
        if quoted:
            if c == "\\": i += 2; continue
            if c == '"' or c == "\n": quoted = False
        elif c == '"': quoted = True
        elif c in "([{": depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0: return i + 1
        i += 1
    return len(text)


def action(text, start, opening):
    """The control's arguments and its first closure, which hold what it does. What follows is its label."""
    end = close(text, opening)
    if text[opening] == "{": return text[start:end]
    after = re.compile(r"\s*\{").match(text, end)
    arguments = text[start:end]
    # With action: among the arguments, the closure after them is only the label.
    if after and not re.search(r"\baction:", arguments): end = close(text, after.end() - 1)
    return text[start:end]


class Source:
    def __init__(self, path):
        self.name = str(path.relative_to(SOURCES))
        self.text = strip_comments(path.read_text())
        self.interface = "import SwiftUI" in self.text or "import AppKit" in self.text
        self.functions = {}
        for found in re.finditer(r"\bfunc\s+(\w+)", self.text):
            opening = self.text.find("(", found.end())
            body = re.compile(r"[^{}\n]*\{").match(self.text, close(self.text, opening)) if opening >= 0 else None
            if body: self.functions.setdefault(found[1], []).append(self.text[body.end() - 1:close(self.text, body.end() - 1)])
        # A variable that is a closure or builds something, such as a Binding, is followed like a function.
        for found in re.finditer(r"\bvar\s+(\w+)\s*:[^={\n]+\{", self.text):
            self.functions.setdefault(found[1], []).append(self.text[found.end() - 1:close(self.text, found.end() - 1)])
        # Work handed in by the view that made this one is checked there.
        self.handed_in = set(re.findall(r"\b(?:let|var)\s+(\w+)\s*:\s*(?:@?\w*\s*)?\(?\(.*?\)\s*(?:async\s*)?(?:throws\s*)?->", self.text))
        self.handed_in |= set(re.findall(r"\b(?:let|var)\s+(\w+)\s*:\s*(?:DeskRun|ShowDeskSheet)\b", self.text))
        self.handed_in |= set(re.findall(r"\b(\w+)\s*:\s*(?:@escaping\s*)?(?:@MainActor\s*)?\([^()\n]*\)\s*->\s*Void", self.text))
        self.handed_in |= set(re.findall(r"\b(\w+)\s*:\s*@escaping\s*(?:DeskRun|ShowDeskSheet)\b", self.text))
        self.private = set(re.findall(r"@(?:State|FocusState|GestureState|AppStorage|SceneStorage)\b[^\n]*?\bvar\s+(\w+)", self.text))

    def line(self, index): return self.text.count("\n", 0, index) + 1


def reaches(text, source, commands, seen=frozenset()):
    """Whether this code gets to a command, following functions in the same file."""
    if any(word in commands for word in WORDS.findall(text)): return True
    for groups in CALLS.findall(text):
        name = next((g for g in groups if g), "")
        if name in source.handed_in and name not in {"run", "perform"}: return True
        if name in seen: continue
        if any(reaches(body, source, commands, seen | {name}) for body in source.functions.get(name, [])): return True
    return False


def allowed():
    """Lines of `kind | where | what | reason`. An entry nobody needs is reported, so the list stays honest."""
    entries = []
    for number, line in enumerate(ALLOWED.read_text().splitlines(), 1):
        if not line.strip() or line.startswith("#"): continue
        parts = [part.strip() for part in line.split("|")]
        if len(parts) != 4 or not all(parts): sys.exit(f"{ALLOWED.name}:{number}: write kind | file | code | reason")
        entries.append(parts + [False])
    return entries


def main():
    commands = {tool["name"] for tool in json.loads(Path(sys.argv[1]).read_text())}
    entries, problems = allowed(), []

    def report(kind, source, index, code, advice):
        code = " ".join(code.split())
        for entry in entries:
            if entry[0] == kind and entry[1] in (source.name, "*") and entry[2] in code:
                entry[4] = True
                named = re.findall(r"\b[a-z]+(?:_[a-z0-9]+)+\b", entry[3])
                missing = [name for name in named if name not in commands]
                if missing: problems.append(f"{ALLOWED.name}: “{entry[2]}” names {missing[0]}, which is not a command.")
                return
        problems.append(f"Apple/{source.name}:{source.line(index)}: {advice}\n    {code[:170]}")

    for path in sorted(SOURCES.rglob("*.swift")):
        source = Source(path)
        if source.interface:
            for found in CONTROLS.finditer(source.text):
                code = action(source.text, found.start(), found.end() - 1)
                # A binding that ignores being set leaves the work to the buttons inside, which are checked too.
                if re.fullmatch(r"set:\s*\{\s*_ in\s*\}", code): continue
                if not reaches(code, source, commands):
                    report("control", source, found.start(), code, "this control runs no command.")
            for found in HELD_OPEN.finditer(source.text):
                if found[1] in source.private:
                    report("state", source, found.start(), found[0], f"{found[1]} is private to the view, so no command can change it.")
        for found in PANELS.finditer(source.text):
            report("panel", source, found.start(), source.text[found.start():].split("\n", 1)[0], "open this from a command.")
        for found in RUNS.finditer(source.text):
            if found[1] not in commands:
                report("name", source, found.start(), found[1], f"there is no command called {found[1]}.")

    problems += [f"{ALLOWED.name}: “{entry[2]}” in {entry[1]} is no longer needed." for entry in entries if not entry[4]]
    if problems:
        print("\n".join(problems))
        sys.exit(f"{len(problems)} controls or commands to fix. Give each control a command, or allow it with a reason in {ALLOWED.name}.")
    print(f"Every control in the interface reaches one of {len(commands)} commands.")


if __name__ == "__main__": main()
