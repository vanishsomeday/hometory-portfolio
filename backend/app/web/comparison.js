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

// One reader per wallet render, shared by comparison and the open history list.
function expenseMonthReader() {
  const months = new Map();
  return (month) => {
    if (!months.has(month)) {
      const [year, number] = month.split("-").map(Number);
      const pending = auth ? api("/expenses/period", {
        first_day: month + "-01",
        last_day: new Date(Date.UTC(year, number, 0)).toISOString().slice(0, 10),
      }) : Promise.resolve([]);
      months.set(month, pending.then((rows) => rows?.map((item) => {
        const lines = item.lines || [];
        return { ...item, lines, total: lines.reduce((sum, line) => sum + line.amount, 0) };
      })).catch((error) => {
        months.delete(month);
        throw error;
      }));
    }
    return months.get(month);
  };
}

function spendingComparison(data, readMonth = expenseMonthReader()) {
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
    let rows;
    try {
      rows = await readMonth(month);
    } catch {
      if (id === requestId)
        result.replaceChildren(el("span", "비교 내역을 불러오지 못했어요."), action("다시 시도", update));
      return;
    }
    if (!rows || id !== requestId) return;

    const within = ([start, end]) => (item) => start <= item.day && item.day <= end;
    const history = rows.filter(within(past));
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

function expenseHistory(end, readMonth, filters) {
  const first = new Date(end);
  first.setUTCDate(0);
  const previous = first.toISOString().slice(0, 7);
  const section = el("div");
  const heading = el("div");
  heading.className = "heading";
  const title = el("h3");
  const summary = el("b");
  summary.setAttribute("aria-live", "polite");
  heading.append(title, summary);
  const controls = el("div");
  controls.className = "ledger-filters";
  const month = el("input");
  month.type = "month";
  month.max = previous;
  month.placeholder = "YYYY-MM";
  month.setAttribute("aria-label", "과거 결제 연월");
  month.value = filters.month || previous;
  const search = el("input");
  search.type = "search";
  search.placeholder = "상호·품목 검색";
  search.setAttribute("aria-label", search.placeholder);
  search.value = filters.query || "";
  const reset = action("지난달로", () => {
    month.value = previous;
    search.value = "";
    void load();
  });
  controls.append(month, search, reset);
  const list = el("div");
  section.append(heading, controls, list);

  let rows;
  let request = 0;
  function draw() {
    filters.query = search.value;
    if (!rows) return;
    const term = search.value.trim().toLowerCase();
    const matches = rows.filter((item) => !term ||
      [item.merchant, ...item.lines.map(line => line.name)]
        .some(value => value?.toLowerCase().includes(term)));
    summary.textContent = matches.length + "건 · " + won(matches.reduce((sum, x) => sum + x.total, 0));
    list.replaceChildren(...matches.map(item => household.expenseRow({
      ...item, items: item.lines.map(line => line.name).join(", "),
    })));
    if (!matches.length)
      list.append(el("p", rows.length ? "검색 결과가 없어요." : "이달에 등록한 지출이 없어요."));
  }

  async function load() {
    const id = ++request;
    rows = null;
    summary.textContent = "";
    const value = month.value;
    if (!/^[1-9]\d{3}-(0[1-9]|1[0-2])$/.test(value) || value > previous) {
      title.textContent = "과거 결제 내역";
      list.textContent = "지난달 또는 그 이전의 연월을 선택해 주세요.";
      return;
    }
    filters.month = value === previous ? "" : value;
    filters.query = search.value;
    const [year, number] = value.split("-");
    title.textContent = value === previous ? "지난달 결제 내역" : year + "년 " + Number(number) + "월 결제 내역";
    list.textContent = "결제 내역을 불러오고 있어요…";
    try {
      const result = await readMonth(value);
      if (id !== request || !result) return;
      rows = result;
    } catch {
      if (id !== request) return;
      const retry = action("다시 시도", load);
      retry.className = "retry";
      list.replaceChildren(el("p", "결제 내역을 불러오지 못했어요."), retry);
      return;
    }
    draw();
  }
  month.onchange = load;
  search.oninput = draw;
  void load();
  return section;
}
