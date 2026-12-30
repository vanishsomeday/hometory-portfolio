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
