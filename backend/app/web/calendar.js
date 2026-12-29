"use strict";
const foodCalendar = (() => {
  const root = $("#calendar");
  let selected = koreaDay();
  const iso = (date) => date.toISOString().slice(0, 10);
  const pad = (n) => String(n).padStart(2, "0");
  const kind = (item) => item.expiry_type === "check" ? "확인일"
    : item.estimated ? "추정 소비기한" : "소비기한";

  function draw(stock) {
    const today = koreaDay();
    const [year, month, day] = selected.split("-").map(Number);
    const byDate = new Map();
    for (const item of stock) {
      if (!(item.quantity > 0)) continue;
      const key = item.check_date;
      if (!key) continue;
      if (!byDate.has(key)) byDate.set(key, []);
      byDate.get(key).push(item);
    }
    function choose(key) {
      selected = key;
      draw(stock);
      root.querySelector('[aria-pressed="true"]')?.focus({preventScroll:true});
    }
    const shift = (n) => choose(iso(new Date(Date.UTC(year, month - 1 + n, 1))));
    const toolbar = el("div");
    toolbar.className = "month-tools";
    const prev = action("‹", () => shift(-1));
    const next = action("›", () => shift(1));
    prev.setAttribute("aria-label", "이전 달");
    next.setAttribute("aria-label", "다음 달");
    toolbar.append(prev, el("h2", year + "년 " + month + "월"), next,
      action("오늘", () => choose(today)));
    const grid = el("div");
    grid.className = "month-grid";
    for (const label of "일월화수목금토") grid.append(el("small", label));
    const start = new Date(Date.UTC(year, month - 1, 1)).getUTCDay();
    for (let i = 0; i < start; i++) grid.append(el("span"));
    const last = new Date(Date.UTC(year, month, 0)).getUTCDate();
    const photos = new Map();
    for (let n = 1; n <= last; n++) {
      const key = selected.slice(0, 8) + pad(n);
      const entries = byDate.get(key) || [];
      const cell = action("", () => choose(key));
      cell.dataset.day = key;
      cell.setAttribute("aria-pressed", String(selected === key));
      if (key === today) cell.setAttribute("aria-current", "date");
      cell.setAttribute("aria-label", key + " · 재료 " + entries.length + "건");
      cell.append(el("span", n));
      if (entries.length) {
        const item = entries[0];
        const badge = el("div");
        badge.className = "lot-badge";
        const thumb = row(item.name, "", "", true).firstElementChild;
        const level = item.expiry_type === "check" ? "check"
          : key < today ? "past" : key <= koreaDay(3) ? "soon" : "later";
        badge.dataset.level = level;
        badge.classList.toggle("estimate", kind(item) === "추정 소비기한");
        badge.append(thumb);
        if (entries.length > 1) badge.append(el("small", "+" + (entries.length - 1)));
        cell.append(badge);
        if (auth && thumb.className === "placeholder") {
          if (!photos.has(item.name)) photos.set(item.name, []);
          photos.get(item.name).push(badge);
        }
      }
      grid.append(cell);
    }
    const legend = el("p", "빨강 경과 · 주황 3일 이내 · 초록 4일 이상 · 회색 확인일 · 점선 추정 소비기한");
    legend.className = "month-key";
    const items = byDate.get(selected) || [];
    const details = el("div");
    details.setAttribute("aria-live", "polite");
    details.append(el("h3", month + "월 " + day + "일 · " + items.length + "건"));
    if (!items.length) details.append(el("p", "이날 확인할 재료가 없어요."));
    for (const x of items) {
      const label = kind(x) + (selected < today ? " 경과 · 상태 확인" : "");
      const line = row(x.name, [label, x.location].filter(Boolean).join(" · "),
        x.unit === "보유분" ? "보유" : x.quantity + displayUnit(x), true);
      if (auth && x.id && x.revision) bindStock(line, x);
      if (auth && line.querySelector(".placeholder")) {
        if (!photos.has(x.name)) photos.set(x.name, []);
        photos.get(x.name).push(line);
      }
      details.append(line);
    }
    const names = new Set();
    for (const x of items) {
      if (selected < today || x.expiry_type === "check") continue;
      if ([...names,x.name].join(", ").length <= 360) names.add(x.name);
    }
    if (names.size) details.append(action("이 재료로 요리 추천받기", () => {
      $("#question").value = [...names].join(", ") + " 활용해서 만들 수 있는 요리를 추천해 줘";
      location.hash = "home";
      $("#question").focus();
    }));
    root.replaceChildren(toolbar, grid, legend, details);
    if (!auth) root.prepend(el("small", "예시 재료 · 로그인하면 내 냉장노트와 연결돼요."));
    void fillPhotos(photos);
  }
  return {
    draw(stock) {
      draw(auth ? stock : stock.map((x, i) => ({
        ...x, check_date: koreaDay([0,0,2,5,-1][i]), estimated: i === 1 || i === 2,
        expiry_type: i === 3 ? "check" : "label",
      })));
    },
    reset() { selected = koreaDay(); root.replaceChildren(); },
  };
})();
