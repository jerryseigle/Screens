// Checks that setting up in the cloud gives what a Mac gives: the same edits from the same library, with every answer
// and every saved record compared. IDs made along the way and times differ, so they are compared by where they appear.
// Run with Scripts/check-cloud-engine.sh.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { readFileSync } from "node:fs";
import { createInterface } from "node:readline";
import { WASI } from "node:wasi";

const [macProgram, wasm, biblePath] = process.argv.slice(2);
const mac = spawn(macProgram, [biblePath], { stdio: ["pipe", "pipe", "inherit"] });
const lines = createInterface({ input: mac.stdout })[Symbol.asyncIterator]();
const askMac = async (line) => {
  mac.stdin.write(`${line}\n`);
  const { value, done } = await lines.next();
  assert(!done, "The Mac's side stopped.");
  return JSON.parse(value);
};

const module = await WebAssembly.compile(readFileSync(wasm));
async function engine() {
  const wasi = new WASI({ version: "preview1" });
  const instance = await WebAssembly.instantiate(module, wasi.getImportObject());
  wasi.initialize(instance);
  const { room, ask, answer, memory } = instance.exports;
  const send = (message) => {
    const bytes = new TextEncoder().encode(JSON.stringify(message)), at = room(bytes.length);
    new Uint8Array(memory.buffer).set(bytes, at);
    const count = ask(at, bytes.length), from = answer();
    const value = JSON.parse(new TextDecoder().decode(new Uint8Array(memory.buffer, from, count)));
    assert(!value.error, value.error);
    return value;
  };
  return { send, memory };
}

/// Lists that are sets in Screens, so their order means nothing and changes each time it runs.
const unordered = new Set(["visibleLayers"]);

/// JSON with its keys in order, and each made-up ID and date replaced by when it was first seen.
function plain(value, seen) {
  const sorted = (entry) => Array.isArray(entry) ? entry.map(sorted) : entry && typeof entry === "object" ? Object.fromEntries(Object.keys(entry).sort().map((key) => [key, unordered.has(key) && Array.isArray(entry[key]) ? [...entry[key]].sort() : sorted(entry[key])])) : entry;
  const opened = (entry) => Array.isArray(entry) ? entry.map(opened) : entry && typeof entry === "object" ? Object.fromEntries(Object.entries(entry).map(([key, inside]) => [key, opened(inside)]))
    : typeof entry === "string" && /^[{[]/.test(entry) ? (() => { try { return opened(JSON.parse(entry)); } catch { return entry; } })() : typeof entry === "number" ? Number(entry.toPrecision(10)) : entry;
  return JSON.stringify(sorted(opened(value)))
    .replace(/[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}/g, (id) => { const key = id.toLowerCase(); if (!seen.has(key)) seen.set(key, `id${seen.size}`); return seen.get(key); })
    .replace(/\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ/g, "time");
}

const content = (said) => said.result.structuredContent ?? said.result.content;
const start = await askMac("records");
const { send, memory } = await engine();
send({ do: "computers", computers: [{ id: "HOME", name: "Home Mac" }, { id: "CHURCH", name: "Church Mac" }] });
send({ do: "open", name: "Main", records: start });
send({ do: "bible", file: JSON.parse(readFileSync(biblePath)) });
const kept = new Map(Object.entries(start));
const macSeen = new Map(), cloudSeen = new Map();
// The library they start from has the same IDs on both.
plain(start, macSeen); plain(start, cloudSeen);
let id = 0, compared = 0;
const slow = [];

function same(cloud, mac, what) {
  if (cloud === mac) return;
  const at = Math.max(0, [...cloud].findIndex((letter, index) => letter !== [...mac][index]) - 150);
  assert.fail(`${what}.\nCloud: …${cloud.slice(at, at + 400)}\nMac:   …${mac.slice(at, at + 400)}`);
}

/// Runs a command on both and compares. Arguments that name an ID are made from each side's own earlier answers.
async function both(name, make = () => ({}), { fails = false } = {}) {
  id++;
  const request = (side) => JSON.stringify({ jsonrpc: "2.0", id, method: "tools/call", params: { name, arguments: make(side) } });
  const macSaid = await askMac(request("mac")), began = performance.now();
  const answered = send({ do: "ask", request: request("cloud"), room: 1e9 });
  slow.push([performance.now() - began, name]);
  assert(answered.answer, `${name} isn't in the cloud.`);
  const cloudSaid = JSON.parse(answered.answer);
  for (const change of answered.changes ?? []) change.deleted ? kept.delete(change.key) : kept.set(change.key, change.data);
  if (fails !== "either") assert.equal(Boolean(cloudSaid.result.isError), fails, `${name} in the cloud: ${JSON.stringify(cloudSaid).slice(0, 400)}`);
  same(plain(content(cloudSaid), cloudSeen), plain(content(macSaid), macSeen), `${name} answers differently`);
  compared++;
  last = { mac: content(macSaid), cloud: content(cloudSaid) };
  return last;
}
let last;
const sameRecords = async (when) => {
  const theirs = await askMac("records");
  const sort = (records) => Object.values(records).map((text) => plain(text, new Map())).sort();
  same(sort(Object.fromEntries(kept)).join("\n"), sort(theirs).join("\n"), `The saved records differ after ${when}`);
};

// A service, built as a chatbot would.
await both("new_service", () => ({ title: "Christmas Eve", scheduled_date: "2026-12-24" }));
await both("import_lyrics_text", () => ({ text: "Silent Night\n\nVerse 1\nSilent night, holy night\nAll is calm, all is bright\n\nChorus\nSleep in heavenly peace\n\nVerse 2\nShepherds quake at the sight 🎄", include_credits_slide: true }));
await both("import_chordpro_text", () => ({ text: "{title: Joy}\n{key: G}\n{soc}\n[G]Joy to the [D]world\n{eoc}\n{sov}\nLet [C]earth receive\n{eov}", lines_per_slide: 1 }));
let service = await both("get_service");
const item = (side, title) => service[side].service.items.find((entry) => entry.title.includes(title));
const slide = (side, title, index) => item(side, title).slides[index];
await both("get_song_chart", (side) => ({ item_id: item(side, "Joy").id, key: "A" }));
await both("set_song_key", (side) => ({ item_id: item(side, "Joy").id, key: "A", transpose_chart: true }));
await both("save_arrangement", (side) => ({ item_id: item(side, "Silent").id, name: "Short", choose: true }));
await both("create_presentation", () => ({ title: "Welcome", kind: "announcement", section: "Before" }));
service = await both("get_service");
await both("add_slide", (side) => ({ item_id: item(side, "Welcome").id, text: "Welcome home\nWe’re glad you’re here", label: "Hello" }));
service = await both("get_service");
const words = (side) => slide(side, "Welcome", item(side, "Welcome").slides.length - 1);
await both("format_text", (side) => ({ object_id: words(side).objects.at(-1).id, find: "home", bold: true, color: "#FF9900" }));
await both("edit_text", (side) => ({ object_id: words(side).objects.at(-1).id, font_size: 96, x: 0.4 }));
await both("duplicate_slide", (side) => ({ slide_id: words(side).id }));
await both("split_slide", (side) => ({ slide_id: words(side).id, at: 12 }));
await both("set_slide_notes", (side) => ({ slide_id: words(side).id, stage_notes: "Smile" }));
await both("set_slide_label", (side) => ({ slide_ids: [words(side).id], label: "Spoken Word" }));
await both("move_presentation", (side) => ({ item_id: item(side, "Welcome").id, to_index: 0 }));
await both("move_presentation", () => ({ item_id: "nothing", to_index: 0 }), { fails: true });
await sameRecords("the service");

// Scripture. How verses fill slides is measured here without fonts, so this is where they could part.
for (const reference of ["John 3:16-18", "Psalm 23", "Jn 11:35", "Romans 8", "Esther 8:9", "Matt 5 3 12"]) {
  await both("get_scripture_passage", () => ({ reference, translation: "kjv" }));
}
await both("get_scripture_passage", () => ({ reference: "John 99", translation: "kjv" }), { fails: true });
await both("search_scripture", () => ({ query: "shepherd's", translation: "kjv" }));
await both("search_scripture", () => ({ query: "THE LORD IS my", translation: "kjv", limit: 7, offset: 3 }));

// The show.
const timer = await both("create_timer", () => ({ name: "Walk in", duration_seconds: 300 }));
await both("create_macro", (side) => ({ name: "Start", color: "#0A84FF", actions: [{ command: "start_timer", arguments: { timer_id: timer[side].timer_id } }, { command: "wait", arguments: { seconds: 2 } }] }));
await both("create_message", () => ({ name: "Nursery", template: "Parent of {child}, please come to the nursery" }));
await both("create_overlay", () => ({ name: "Lower", style: "banner", text: "Pastor" }));
await both("create_saved_section", () => ({ name: "Tag again", color: "#AA00FF" }));
await both("set_service_times", () => ({ service_times: [], grace_minutes: 5 }));
const theme = await both("create_presentation_theme", () => ({ name: "Advent" }));
await both("get_presentation_theme", (side) => ({ theme_id: theme[side].theme_id }));
await both("create_lower_third", () => ({ name: "Stream", style: "bar" }));
await both("create_stage_layout", () => ({ design: "band", name: "Band" }));
await both("add_output", () => ({ name: "Stream" }));
await both("list_outputs");
await both("save_look_preset", () => ({ name: "Sunday" }));
await both("run_commands", () => ({ commands: [{ command: "create_timer", arguments: { name: "Sermon" } }, { command: "create_saved_label", arguments: { name: "Read together" } }] }));
await both("run_commands", () => ({ commands: [{ command: "create_timer", arguments: { name: "Gone" } }, { command: "delete_timer", arguments: { timer_id: "none" } }] }), { fails: true });
await both("set_up_computer", () => ({ computer_id: "CHURCH", command: "set_director", arguments: { enabled: true, follows: "service" } }));
await both("set_up_computer", () => ({ computer_id: "CHURCH", command: "create_timer", arguments: { name: "No" } }), { fails: true });
await both("get_computer_setups", () => ({ computer_id: "CHURCH" }));
assert.equal(last.cloud.computers[0].director.enabled, true, "Director is on for the church.");
await both("take_back_change", () => ({ change_id: "1" }), { fails: "either" });
await both("redo", () => ({}), { fails: "either" });
{
  // By itself it would have to guess whose, so it says how.
  const said = JSON.parse(send({ do: "ask", request: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "set_director", arguments: { enabled: true } } }), room: 1e9 }).answer);
  assert(said.result.isError && /set_up_computer.*Church Mac \(CHURCH\)/.test(said.result.content[0].text), JSON.stringify(said));
}
await sameRecords("the show");
await both("undo"); await both("undo"); await both("redo");
await both("take_back_change", () => ({ change_id: "3" }));
await sameRecords("undoing");

// Everything that only reads and needs nothing chosen.
const tools = send({ do: "tools" }).tools;
const elsewhere = new Set(["list_action_types", "check_media", "list_font_families"]);
for (const tool of tools) {
  if (!tool.annotations?.readOnlyHint || tool.inputSchema.required?.length || elsewhere.has(tool.name)) continue;
  if (tool.name === "list_bible_books") await both(tool.name, () => ({ translation: "kjv" }));
  // Some need one of several things chosen. Both sides then refuse in the same words.
  else await both(tool.name, () => ({}), { fails: "either" });
}
// The same description, inputs and results for every command.
const offered = (await askMac(JSON.stringify({ jsonrpc: "2.0", id: 0, method: "tools/list" }))).result.tools;
const byName = new Map(offered.map((tool) => [tool.name, tool]));
for (const tool of tools) assert.equal(plain(tool, new Map()), plain(byName.get(tool.name), new Map()), `${tool.name} is described differently.`);
assert.equal(offered.length, tools.length);

// How verses fill slides. The cloud knows only how wide letters are, so a long passage may divide a little differently.
send({ do: "bibles", bibles: [{ id: "kjv", name: "King James Version", abbreviation: "KJV" }], request: "{}" });
let slides = 0, alike = 0;
const parted = [];
for (const reference of ["John 3:16-18", "Psalm 23", "John 11:35", "Romans 8", "Esther 8:9", "Genesis 1", "Psalm 119:1-40", "Matthew 5", "Isaiah 53", "1 Corinthians 13", "Philippians 4", "Revelation 21", "Ephesians 1", "Luke 2:1-20", "Daniel 5:1-23"]) {
  const theirs = await askMac(`slides ${reference}`);
  const { item_id } = content(JSON.parse(send({ do: "ask", request: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "add_scripture_passage", arguments: { reference } } }), room: 0 }).answer));
  const plan = content(JSON.parse(send({ do: "ask", request: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "get_service", arguments: {} } }), room: 0 }).answer)).service;
  const ours = plan.items.find((entry) => entry.id === item_id).slides.map((slide) => slide.objects.map((object) => object.text));
  slides += theirs.length;
  const same = theirs.filter((slide) => ours.some((other) => JSON.stringify(other) === JSON.stringify(slide))).length;
  alike += same;
  if (same !== theirs.length) parted.push(reference);
}
assert(alike >= slides * 0.9, `Only ${alike} of ${slides} Bible slides are the same. They part in ${parted.join(", ")}.`);
mac.stdin.end();

// A large library: 400 songs opened afresh and edited.
const big = await engine();
const first = Object.fromEntries(big.send({ do: "open", name: "Large", records: {} }).changes.map((change) => [change.key, change.data]));
const ask = (on, name, args) => { const said = on.send({ do: "ask", request: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } }), room: 0 }); assert(!JSON.parse(said.answer).result.isError, said.answer.slice(0, 300)); return said; };
const verse = "A line of a hymn that is about this long\nAnd another line under it to sing";
for (let start = 0; start < 400; start += 100) {
  for (const change of ask(big, "run_commands", { commands: Array.from({ length: 100 }, (_, index) => ({ command: "import_lyrics_text", arguments: { text: `Song ${start + index}\n\n${[1, 2, 3, 4].map((number) => `Verse ${number}\n${verse}\n\n${verse}`).join("\n\n")}` } })) }).changes) first[change.key] = change.data;
}
const large = await engine();
let began = performance.now();
large.send({ do: "open", name: "Large", records: first });
const opening = performance.now() - began;
began = performance.now();
ask(large, "create_timer", { name: "One more" });
const editing = performance.now() - began;
console.log(`Verified ${compared} answers and every saved record are the same on a Mac and in the cloud, and ${tools.length} commands are described the same.`);
console.log(`${alike} of ${slides} Bible slides divide the same${parted.length ? `; ${parted.join(", ")} differ` : ""}.`);
console.log(`${Math.round(memory.buffer.byteLength / 1e6)} MB with a Bible open. 400 songs (${Math.round(JSON.stringify(first).length / 1e6)} MB): opened in ${Math.round(opening)} ms, edited in ${Math.round(editing)} ms, ${Math.round(large.memory.buffer.byteLength / 1e6)} MB. Slowest answer: ${slow.sort((a, b) => b[0] - a[0])[0].map((part) => typeof part === "number" ? `${Math.round(part)} ms` : part).join(" ")}.`);
