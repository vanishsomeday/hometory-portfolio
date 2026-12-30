"use strict";
function calendarSpending(amount) {
  if (!(amount > 0)) return null;
  const exact = (-amount).toLocaleString("ko-KR");
  const short = (-amount).toLocaleString("ko-KR", {
    notation: "compact", maximumSignificantDigits: 2,
  });
  return { exact, short, full: exact + "원" };
}

function expiryLevel(item, days) {
  if (item.expiry_type === "check") return "check";
  if (days <= 1) return "urgent";
  const span = (Date.parse(item.check_date) - Date.parse(item.purchased_at)) / 86400000;
  // A missing or future purchase date cannot define a usable interval.
  // Use the 3/6-day cutoffs in that case, without inventing a purchase date.
  const duration = span >= days ? span : 10;
  if (days * 3 <= duration) return "urgent";
  return days * 3 <= duration * 2 ? "middle" : "early";
}

function calendarTiming(item, today) {
  // Both keys are Korean calendar dates. Ignore the device's time zone and DST.
  const days = (Date.parse(item.check_date) - Date.parse(today)) / 86400000;
  const check = item.expiry_type === "check";
  const level = expiryLevel(item, days);
  const kind = check ? "확인일" : item.estimated || item.expiry_type === "estimate"
    ? "추정 소비기한" : "소비기한";
  const when = days < 0 ? `${-days}일 경과`
    : days === 0 ? (check ? "오늘 확인" : "오늘까지")
    : days === 1 ? (check ? "내일 확인" : "내일까지")
    : check ? `${days}일 후 확인` : `${days}일 남음`;
  return { kind, level, when };
}

const foodCalendar = (() => {
  const root = $("#calendar");
  let selected = koreaDay();
  let request = 0;
  const iso = (date) => date.toISOString().slice(0, 10);
  const pad = (n) => String(n).padStart(2, "0");
  const levels = { urgent: "임박·경과", middle: "중간", early: "여유", check: "확인일", used: "사용 완료" };
  const priority = Object.keys(levels);
  let midnight;

  function addDots(cell, entries) {
    const dots = el("span");
    dots.className = "lot-dots";
    dots.setAttribute("aria-hidden", "true");
    const descriptions = [];
    for (const { item, level, kind, when } of entries.slice(0, 3)) {
      const dot = el("span");
      dot.dataset.level = level;
      dot.title = [item.name, kind, when, levels[level]].join(" · ");
      descriptions.push(dot.title);
      dots.append(dot);
    }
    cell.setAttribute("aria-description", descriptions.join(", "));
    cell.append(dots);
  }

  async function load(stock) {
    const id = ++request;
    const today = koreaDay();
    const first = selected.slice(0, 8) + "01";
    const [year, month] = first.split("-").map(Number);
    const last = iso(new Date(Date.UTC(year, month, 0)));
    const totals = new Map();
    if (!auth || first > today) {
      if (!auth && first <= today && today <= last) totals.set(today, sample.spent);
      draw(stock, totals);
      return;
    }
    draw(stock, totals, "loading");
    const period = { first_day: first, last_day: last < today ? last : today };
    const [expenses, history] = await Promise.allSettled([
      api("/expenses/period", period), api("/web/calendar/used", period),
    ]);
    if (id !== request || current !== "calendar") return;
    for (const record of expenses.value || []) {
      const amount = (record.lines || []).reduce((sum, line) => sum + line.amount, 0);
      if (amount > 0) totals.set(record.day, (totals.get(record.day) || 0) + amount);
    }
    const missing = [];
    if (!expenses.value) missing.push("지출");
    if (!history.value) missing.push("사용 이력");
    draw(stock, totals, missing.join("과 "), history.value || []);
  }

  function draw(stock, totals, status, history = []) {
    const today = koreaDay();
    clearTimeout(midnight);
    const tomorrow = Date.parse(today + "T00:00:00+09:00") + 86400000;
    midnight = setTimeout(() => {
      if (current === "calendar") void load(stock);
    }, tomorrow - Date.now() + 100);
    const [year, month, day] = selected.split("-").map(Number);
    const byDate = new Map();
    for (const item of stock) {
      if (!(item.quantity > 0)) continue;
      const key = item.check_date;
      if (!key) continue;
      if (!byDate.has(key)) byDate.set(key, []);
      byDate.get(key).push({ item, ...calendarTiming(item, today) });
    }
    for (const item of history) {
      if (!byDate.has(item.day)) byDate.set(item.day, []);
      byDate.get(item.day).push({ item, level: "used", kind: "사용 완료", when: item.day });
    }
    // Keep the first three dots in the same order as the full list below.
    for (const entries of byDate.values()) {
      entries.sort((a, b) => priority.indexOf(a.level) - priority.indexOf(b.level));
    }
    function choose(key) {
      const sameMonth = key.slice(0, 7) === selected.slice(0, 7);
      selected = key;
      if (sameMonth) draw(stock, totals, status, history);
      else void load(stock);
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
      action("오늘", () => choose(koreaDay())));
    const grid = el("div");
    grid.className = "month-grid";
    for (const label of "일월화수목금토") grid.append(el("small", label));
    const start = new Date(Date.UTC(year, month - 1, 1)).getUTCDay();
    for (let i = 0; i < start; i++) grid.append(el("span"));
    const last = new Date(Date.UTC(year, month, 0)).getUTCDate();
    for (let n = 1; n <= last; n++) {
      const key = selected.slice(0, 8) + pad(n);
      const entries = byDate.get(key) || [];
      const cell = action("", () => choose(key));
      cell.dataset.day = key;
      cell.setAttribute("aria-pressed", String(selected === key));
      if (key === today) cell.setAttribute("aria-current", "date");
      const amount = totals.get(key);
      const spending = calendarSpending(amount);
      cell.setAttribute("aria-label", key + " · 재료 " + entries.length + "건" +
        (spending ? " · 지출 " + spending.full : ""));
      cell.append(el("span", n));
      if (entries.length) addDots(cell, entries);
      if (spending) {
        const label = el("small");
        label.className = "day-spending";
        label.title = spending.full;
        label.classList.toggle("large", amount >= 100000);
        label.classList.toggle("huge", amount >= 10000000);
        label.append(el("span", spending.exact), el("span", spending.short));
        cell.append(label);
      }
      grid.append(cell);
    }
    const legend = el("p");
    legend.className = "month-key";
    for (const [level, label] of Object.entries(levels)) {
      const key = el("span", label);
      key.dataset.level = level;
      legend.append(key);
    }
    const items = byDate.get(selected) || [];
    const photos = new Map();
    const details = el("div");
    details.setAttribute("aria-live", "polite");
    const expense = calendarSpending(totals.get(selected));
    const title = el("h3", month + "월 " + day + "일 · 재료 " + items.length + "건");
    if (expense) title.append(withIcon(el("strong", "지출 " + expense.full), "Wallet"));
    details.append(title);
    if (!items.length) details.append(el("p", "이날 확인할 재료가 없어요."));
    for (const { item: x, kind, level, when } of items) {
      if (level === "used") {
        const line = row(x.name, "", levels.used, true);
        line.dataset.level = level;
        details.append(line);
        continue;
      }
      const line = row(x.name, "",
        x.unit === "보유분" ? "보유" : x.quantity + displayUnit(x), true);
      const info = line.querySelector("small");
      const timing = el("strong", when);
      timing.className = "lot-timing";
      timing.dataset.level = level;
      if (level !== "check") timing.title = levels[level];
      if (level !== "check" || selected < today) info.append(kind + " ");
      info.append(timing);
      if (selected < today) info.append(" ·\u00a0상태 확인");
      if (x.location) info.append(" ·\u00a0" + x.location);
      if (auth && x.id && x.revision) bindStock(line, x);
      if (auth && line.querySelector(".placeholder")) {
        if (!photos.has(x.name)) photos.set(x.name, []);
        photos.get(x.name).push(line);
      }
      details.append(line);
    }
    const names = new Set();
    for (const { item: x, level } of items) {
      if (level === "used" || selected < today || x.expiry_type === "check") continue;
      if ([...names,x.name].join(", ").length <= 360) names.add(x.name);
    }
    if (names.size) details.append(withIcon(action("이 재료로 요리 추천받기", () => {
      $("#question").value = [...names].join(", ") + " 활용해서 만들 수 있는 요리를 추천해 줘";
      location.hash = "home";
      $("#question").focus();
    }), "Cook"));
    const activeDay = root.contains(document.activeElement) && document.activeElement.dataset.day;
    root.replaceChildren(toolbar, grid, legend, details);
    if (activeDay === selected)
      grid.querySelector('[aria-pressed="true"]')?.focus({preventScroll:true});
    if (status && status !== "loading") {
      const warning = el("p", status + " 조회에 실패했어요. ");
      warning.append(action("다시 시도", () => load(stock)));
      grid.after(warning);
    } else if (status === "loading") {
      grid.after(el("small", "지출 조회 중…"));
    }
    if (!auth) root.prepend(el("small", "예시 재료 · 로그인하면 내 냉장노트와 연결돼요."));
    void fillPhotos(photos);
  }
  return {
    draw(stock) {
      void load(auth ? stock : stock.map((x, i) => ({
        ...x, check_date: koreaDay([0,0,2,5,-1][i]), estimated: i === 1 || i === 2,
        expiry_type: i === 3 ? "check" : "label",
      })));
    },
    reset() { clearTimeout(midnight); request++; selected = koreaDay(); root.replaceChildren(); },
  };
})();
