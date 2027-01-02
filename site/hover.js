/* Benchmarks page, with a mouse: the name and the ratios of the benchmark below the pointer. Without this script the page lacks nothing else. */
if (matchMedia("(hover: hover)").matches) {
  const data = document.createElement("script");
  data.src = "cases.js";
  data.onload = names;
  document.head.append(data);
}
function names() {
  const speed = (v, who) => v == null ? who + " can't run it" : (v >= 100 ? v.toFixed(0) : v >= 10 ? v.toFixed(1) : v.toFixed(2)) + "× " + who;
  for (const chart of document.querySelectorAll(".sorted")) {
    const at = +chart.dataset.at, svg = chart.querySelector("svg");
    const shown = CASES.filter(c => c[at] != null).sort((a, b) => a[at] - b[at]);
    const tip = document.createElement("div"), line = document.createElement("s");
    tip.className = "tip";
    tip.hidden = line.hidden = true;
    chart.append(line, tip);
    chart.addEventListener("pointermove", e => {
      const r = svg.getBoundingClientRect(), left = r.left - chart.getBoundingClientRect().left;
      const i = Math.floor((e.clientX - r.left) / r.width * shown.length), c = shown[i];
      tip.hidden = line.hidden = !c;
      if (!c) return;
      const name = document.createElement("strong");
      name.textContent = c[0] || "unnamed benchmark";
      tip.replaceChildren(name, document.createElement("br"), `${speed(c[1], "stock Lua")}, ${speed(c[2], "LuaJIT")}`);
      const x = left + (i + 0.5) / shown.length * r.width;
      line.style.left = x + "px";
      tip.style.left = Math.max(0, Math.min(chart.clientWidth - tip.offsetWidth, x - tip.offsetWidth / 2)) + "px";
    });
    chart.addEventListener("pointerleave", () => { tip.hidden = line.hidden = true; });
  }
}
