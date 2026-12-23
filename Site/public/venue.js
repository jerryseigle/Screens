// The stage at the top of the home page: three switches turn its lights, sound and screens on and off.
const venue = document.querySelector("#venue");
venue.addEventListener("click", (event) => {
  const button = event.target.closest("[data-part]");
  if (!button) return;
  const on = button.getAttribute("aria-pressed") !== "true";
  button.setAttribute("aria-pressed", on);
  venue.classList.toggle(`no-${button.dataset.part}`, !on);
});
