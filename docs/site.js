// Copy buttons: put the text of the element named in data-copy on the clipboard.
for (const button of document.querySelectorAll("[data-copy]")) {
  const label = button.textContent;
  button.addEventListener("click", async () => {
    const text = document.getElementById(button.dataset.copy).textContent.trim();
    try {
      await navigator.clipboard.writeText(text);
      button.textContent = "Copied";
    } catch {
      button.textContent = "Select and copy";
    }
    setTimeout(() => (button.textContent = label), 1600);
  });
}

// The answer in the picture of the island types itself out, the way it does in the app.
const typed = document.getElementById("typed");
const answer = "Sunny and around eighteen, so a light jacket will do. No rain on the page, skip the umbrella.";
if (typed) {
  if (matchMedia("(prefers-reduced-motion: reduce)").matches) {
    typed.textContent = answer;
  } else {
    let shown = 0;
    const tick = () => {
      shown = shown >= answer.length + 90 ? 0 : shown + 1; // hold the full line a moment, then start over
      typed.textContent = answer.slice(0, shown);
      setTimeout(tick, 34);
    };
    tick();
  }
}
