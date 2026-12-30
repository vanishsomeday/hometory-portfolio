"use strict";

// The server supplies a Korean calendar date. Use UTC only for calendar arithmetic.
function comparisonPeriods(end) {
  const [year, month, day] = end.split("-").map(Number);
  const at = (offset, d) => new Date(Date.UTC(year, month - 1 + offset, d));
  const iso = (date) => date.toISOString().slice(0, 10);
  const previousDays = at(0, 0).getUTCDate();
  const weekday = (date) => (date.getUTCDay() + 6) % 7;
  const monday = day - weekday(at(0, day));
  const week = Math.floor((day - 1 + weekday(at(0, 1))) / 7);
  const previousMonday = 1 - weekday(at(-1, 1)) + week * 7;
  // At either month boundary only compare weekdays present in both months.
  const first = Math.max(0, 1 - monday, 1 - previousMonday);
  const last = Math.min(day - monday, previousDays - previousMonday);
  const range = (offset, start, finish) => [iso(at(offset, start)), iso(at(offset, finish))];
  const current = range(0, 1, day);
  return [
    ["지난달 같은 날짜까지", current, range(-1, 1, Math.min(day, previousDays))],
    [`지난달 같은 주차 · ${week + 1}주차`, first <= last && range(0, monday + first, monday + last),
      first <= last && range(-1, previousMonday + first, previousMonday + last)],
    ["지난달 전체", current, range(-1, 1, previousDays)],
    ["작년 같은 달 전체", current, range(-12, 1, at(-11, 0).getUTCDate())],
  ];
}

function spendingComparison(data) {
  const section = el("section");
  section.className = "spending-comparison";
  const heading = el("div");
  const select = el("select");
  select.setAttribute("aria-label", "지출 비교 기준");
  const periods = comparisonPeriods(data.end);
  for (const [label] of periods) select.append(el("option", label));
  heading.append(el("h3", "지출 비교"), select);
  const result = el("div");
  result.setAttribute("aria-live", "polite");
  section.append(heading, result);

  const months = new Map();
  let requestId = 0;
  async function update() {
    const id = ++requestId;
    const [, current, past] = periods[select.selectedIndex];
    if (!past) {
      result.textContent = "지난달 같은 주차에 겹치는 요일이 없어요.";
      return;
    }
    result.textContent = "지출을 불러오고 있어요…";
    const month = past[0].slice(0, 7);
    if (!months.has(month)) {
      const [y, m] = month.split("-").map(Number);
      months.set(month, auth ? api("/expenses/period", {
        first_day: month + "-01",
        last_day: new Date(Date.UTC(y, m, 0)).toISOString().slice(0, 10),
      }) : Promise.resolve([]));
    }
    let rows;
    try {
      rows = await months.get(month);
    } catch {
      months.delete(month);
      if (id === requestId)
        result.replaceChildren(el("span", "비교 내역을 불러오지 못했어요."), action("다시 시도", update));
      return;
    }
    if (!rows || id !== requestId) return;

    const within = ([start, end]) => (item) => start <= item.day && item.day <= end;
    const history = rows.filter(within(past)).map((item) => {
      const lines = item.lines || [];
      return { ...item, lines, total: lines.reduce((sum, line) => sum + line.amount, 0) };
    });
    const total = (items) => items.reduce((sum, item) => sum + item.total, 0);
    const now = data.expenses.filter(within(current));
    const a = total(now), b = total(history);
    const row = ([start, end], amount) => {
      const line = el("div");
      const [year, month, day] = start.split("-");
      const dates = `${year}년 ${Number(month)}월 ${Number(day)}`
        + (start === end ? "" : "–" + Number(end.slice(8))) + "일";
      line.append(el("span", dates), el("b", won(amount)));
      return line;
    };
    const message = !history.length ? "비교 기간에 등록한 지출이 없어요."
      : !now.length ? "이번 기간은 등록 내역이 없어 " + won(b) + " 적게 집계돼요."
      : a === b ? "두 기간의 지출이 같아요."
      : won(Math.abs(a - b)) + (a > b ? " 더 썼어요." : " 덜 썼어요.");
    result.replaceChildren(row(current, a), row(past, b), el("strong", message));
    if (history.length) {
      const details = el("details");
      details.append(el("summary", month.replace("-", "년 ") + "월 비교 내역 · " + history.length + "건"));
      appendPurchases(details, history);
      result.append(details);
    }
  }
  select.onchange = update;
  void update();
  return section;
}
