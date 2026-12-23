// The small Screens on the home page and the Screens page. A visitor takes slides live, moves to the next one and clears layers, and the
// colors mean what they mean in the app: red is live and green is next.
const SLIDES = [
  { words: "Welcome!", big: true, art: "sun" },
  { words: "Amazing grace! how sweet the sound,\nThat saved a wretch like me!", art: "hills" },
  { words: "I once was lost, but now am found,\nWas blind, but now I see." },
  { words: "The LORD is my shepherd;\nI shall not want.", note: "Psalm 23:1, King James Version", art: "waves" },
  { words: "Potluck today", big: true, note: "12:30 in the fellowship hall. Bring your appetite.", art: "party" },
  { words: "Go in peace", big: true, art: "sun" },
];
const ART = {
  sun: '<rect width="160" height="90" fill="#ff6b2c"/><circle cx="80" cy="92" r="62" fill="#ff8f3f"/><circle cx="80" cy="92" r="44" fill="#ffb84d"/><circle cx="80" cy="92" r="26" fill="#ffe08a"/>',
  hills: '<rect width="160" height="90" fill="#5b3fc4"/><circle cx="122" cy="26" r="11" fill="#ff9cc6"/><path d="M0 62 38 34l30 26 34-34 58 40v24H0z" fill="#42299e"/><path d="M0 78 46 56l40 20 40-18 34 16v16H0z" fill="#2c1a75"/>',
  waves: '<rect width="160" height="90" fill="#0b7285"/><path d="M0 34q20-14 40 0t40 0 40 0 40 0v56H0z" fill="#095c6b"/><path d="M0 54q20-14 40 0t40 0 40 0 40 0v36H0z" fill="#074a57"/><path d="M0 74q20-14 40 0t40 0 40 0 40 0v16H0z" fill="#053640"/>',
  party: '<rect width="160" height="90" fill="#d42e7f"/><g fill="#ff9cc6"><circle cx="18" cy="16" r="6"/><circle cx="142" cy="72" r="9"/><circle cx="62" cy="80" r="4"/></g><g fill="#ffd23f"><path d="m132 10 14 6-12 9z"/><path d="m14 66 16 4-11 12z"/><path d="m88 6 9 3-7 7z"/></g><g fill="#ff6b2c"><rect x="40" y="6" width="12" height="12" rx="3" transform="rotate(20 46 12)"/><rect x="112" y="76" width="10" height="10" rx="3" transform="rotate(35 117 81)"/></g>',
};

const demo = document.getElementById("demo");
const [art, words, name] = ["art", "words", "name"].map((part) => demo.querySelector(`.screen .${part}`));
const list = demo.querySelector(".slides");
const live = { slide: 1, picture: "hills", tag: false };
let place = 1;

list.innerHTML = SLIDES.map((_, index) => `<button type="button" data-slide="${index}"></button>`).join("");
[...list.children].forEach((button, index) => { button.textContent = SLIDES[index].words; });

function show() {
  const slide = SLIDES[live.slide];
  if (slide) {
    words.textContent = slide.words;
    if (slide.note) words.append(Object.assign(document.createElement("small"), { textContent: slide.note }));
    words.classList.toggle("big", Boolean(slide.big));
  }
  words.classList.toggle("off", !slide);
  if (live.picture) art.innerHTML = `<svg viewBox="0 0 160 90" preserveAspectRatio="xMidYMid slice" aria-hidden="true">${ART[live.picture]}</svg>`;
  art.classList.toggle("off", !live.picture);
  name.classList.toggle("off", !live.tag);
  [...list.children].forEach((button, index) => {
    button.className = index === live.slide ? "live" : index === place + 1 ? "next" : "";
    button.setAttribute("aria-pressed", index === live.slide);
  });
  const set = (id, on, always) => {
    const button = demo.querySelector(`[data-do=${id}]`);
    button.classList.toggle("on", on);
    if (!always) button.disabled = !on;
  };
  set("slide", Boolean(slide)); set("picture", Boolean(live.picture)); set("tag", live.tag, true);
  set("all", Boolean(slide || live.picture || live.tag));
  demo.querySelector("[data-do=next]").textContent = place + 1 < SLIDES.length ? "Next" : "Start over";
}

function take(index) {
  place = live.slide = index;
  // A slide without a picture of its own leaves the one that is playing, as Screens does.
  if (SLIDES[index].art) live.picture = SLIDES[index].art;
  show();
}

demo.addEventListener("click", (event) => {
  const button = event.target.closest("button");
  if (!button) return;
  if (button.dataset.slide) return take(Number(button.dataset.slide));
  switch (button.dataset.do) {
    case "next": return take((place + 1) % SLIDES.length);
    case "slide": live.slide = null; break;
    case "picture": live.picture = null; break;
    case "tag": live.tag = !live.tag; break;
    case "all": live.slide = live.picture = null; live.tag = false; break;
  }
  show();
});
demo.addEventListener("keydown", (event) => {
  if (event.key !== "ArrowRight" && event.key !== "ArrowLeft") return;
  event.preventDefault();
  take(Math.min(SLIDES.length - 1, Math.max(0, place + (event.key === "ArrowRight" ? 1 : -1))));
});
show();
