const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const api = {};
vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../app/web/comparison.js"), "utf8"), api);
const periods = (day) => structuredClone(api.comparisonPeriods(day));

test("December comparisons distinguish dates, calendar weeks and full months", () => {
  const [same, week, last, year] = periods("2026-12-16");
  assert.deepEqual(same.slice(1), [["2026-12-01", "2026-12-16"], ["2026-11-01", "2026-11-16"]]);
  assert.deepEqual(week.slice(1), [["2026-12-14", "2026-12-16"], ["2026-11-09", "2026-11-11"]]);
  assert.deepEqual(last[2], ["2026-11-01", "2026-11-30"]);
  assert.deepEqual(year[2], ["2025-12-01", "2025-12-31"]);
  assert.deepEqual(periods("2026-12-30")[1][2], ["2026-11-23", "2026-11-25"]);
});

test("month ends, year boundaries and missing weekdays", () => {
  assert.equal(periods("2028-03-31")[0][2][1], "2028-02-29");
  assert.equal(periods("2027-03-31")[0][2][1], "2027-02-28");
  assert.equal(periods("2029-02-12")[3][2][1], "2028-02-29");
  assert.deepEqual(periods("2027-01-04")[2][2], ["2026-12-01", "2026-12-31"]);
  assert.equal(periods("2026-12-01")[1][2], false);
  assert.equal(periods("2027-03-31")[1][2], false);
});

test("late previous-month response cannot overwrite last year's details", async () => {
  const calls = [];
  const el = (tag, text) => ({
    tag, text, children: [], selectedIndex: 0,
    append(...nodes) { this.children.push(...nodes); },
    replaceChildren(...nodes) { this.children = nodes; },
    setAttribute() {},
  });
  Object.assign(api, {
    el, auth: true, won: (amount) => amount + "원",
    api: (_, body) => new Promise(resolve => calls.push({ body, resolve })),
    appendPurchases: (container, rows) => container.append(...rows),
  });
  const section = api.spendingComparison({
    end: "2026-12-16", expenses: [{ day: "2026-12-15", total: 9000 }],
  });
  const [heading, result] = section.children;
  const select = heading.children[1];
  select.selectedIndex = 3;
  const pending = select.onchange();
  assert.equal(calls[1].body.last_day, "2025-12-31");
  calls[1].resolve([{ day: "2025-12-31", lines: [{ amount: 8000 }, { amount: 3000 }] }]);
  await pending;
  calls[0].resolve([{ day: "2026-11-30", lines: [{ amount: 1000 }] }]);
  await Promise.resolve();
  assert.equal(result.children[2].text, "2000원 덜 썼어요.");
  select.selectedIndex = 0;
  await select.onchange();
  assert.equal(result.children[2].text, "비교 기간에 등록한 지출이 없어요.");
  select.selectedIndex = 2;
  await select.onchange();
  assert.equal(result.children[2].text, "8000원 더 썼어요.");
  assert.equal(calls.length, 2);
});

test("open history shares the full previous month and ignores stale filter results", async () => {
  const calls = [];
  const el = (tag, text) => ({
    tag, text, children: [],
    append(...nodes) { this.children.push(...nodes); },
    replaceChildren(...nodes) { this.children = nodes; },
    setAttribute() {},
  });
  Object.assign(api, {
    el, auth: true, won: n => n + "원", action: (text, onclick) => ({ text, onclick }),
    household: { expenseRow: item => item },
    api: (_, body) => new Promise(resolve => calls.push({ body, resolve })),
  });
  const read = api.expenseMonthReader();
  const previous = read("2026-12");
  const section = api.expenseHistory("2027-01-03", read, {});
  const [heading, controls, list] = section.children;
  const [month, search, reset] = controls.children;
  assert.equal(month.value, "2026-12");
  assert.equal(calls.length, 1);
  assert.equal(calls[0].body.last_day, "2026-12-31");
  calls[0].resolve([
    { merchant: "마트", day: "2026-12-31", lines: [{name:"우유", amount:3000}, {name:"두부", amount:2000}] },
    { merchant: "카페", day: "2026-12-01", lines: [{name:"차", amount:4000}] },
  ]);
  await previous;
  await new Promise(setImmediate);
  assert.equal(list.children.length, 2);
  assert.equal(heading.children[0].textContent, "지난 결제 내역");
  search.value = "두부";
  search.oninput();
  assert.equal(heading.children[1].textContent, "1건 · 5000원");
  search.value = "카페";
  search.oninput();
  assert.equal(list.children[0].total, 4000);
  month.value = "2024-02";
  const late = month.onchange();
  assert.equal(calls[1].body.last_day, "2024-02-29");
  reset.onclick();
  calls[1].resolve([]);
  await late;
  assert.equal(search.value, "");
  assert.equal(list.children.length, 2);
  assert.equal(calls.length, 2);
});
