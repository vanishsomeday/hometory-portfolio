const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const api = { $: () => ({}), koreaDay: () => "2026-12-29" };
vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../app/web/calendar.js"), "utf8"), api);

test("calendar outflows show a single minus in cells, compact labels and details", () => {
  const amount = 28800;
  const spending = api.calendarSpending(amount);
  assert.equal(spending.exact, "-28,800");
  assert.equal(spending.full, "-28,800원");
  assert.equal(api.calendarSpending(1250000).short, "-130만");
  assert.equal(api.calendarSpending(100000000).short, "-1억");
});

test("calendar omits days with no spending and never shows negative zero", () => {
  for (const amount of [undefined, null, 0, -0]) assert.equal(api.calendarSpending(amount), null);
});

test("grid caps dots at three and only requests photos for the full selected list", async () => {
  function el(tag, text) {
    return {
      tag, text, children: [], dataset: {}, classList: { toggle() {} },
      setAttribute(key, value) { this[key] = value; },
      append(...nodes) { this.children.push(...nodes); },
      replaceChildren(...nodes) { this.children = nodes; },
      contains() { return false; },
      after() {},
      querySelector() { return el("small"); },
    };
  }
  const root = el("section");
  const stock = [];
  for (const [n, count] of [[26, 1], [27, 2], [28, 3], [29, 5]]) {
    for (let i = 0; i < count; i++) {
      stock.push({ name: n + "-" + i, check_date: "2026-12-" + n, quantity: 1,
        expiry_type: i === 0 ? "check" : "label" });
    }
  }
  let photos;
  const context = {
    $: () => root, el, document: {}, koreaDay: api.koreaDay, current: "calendar",
    clearTimeout() {}, setTimeout() {}, auth: true, api: async () => [],
    action: label => el("button", label), withIcon: node => node, displayUnit: () => "개",
    row: name => el("row", name), fillPhotos: rows => { photos = [...rows.keys()]; },
  };
  const calendar = vm.runInNewContext(
    fs.readFileSync(path.join(__dirname, "../app/web/calendar.js"), "utf8") + "\nfoodCalendar",
    context,
  );
  calendar.draw(stock);
  await Promise.resolve();
  const [, grid, , details] = root.children;
  const cells = grid.children.filter(x => x.dataset.day);
  for (const [n, count] of [[25, 0], [26, 1], [27, 2], [28, 3], [29, 3]]) {
    const dots = cells[n - 1].children.find(x => x.className === "lot-dots");
    assert.equal(dots?.children.length || 0, count);
    assert.ok(!dots || dots.children.every(x => x.tag === "span" && x.dataset.level));
  }
  assert.match(cells[28]["aria-label"], /재료 5건/);
  assert.equal(cells[28].children[1].children[0].dataset.level, "urgent");
  assert.equal(details.children.filter(x => x.tag === "row").length, 5);
  assert.deepEqual(photos, ["29-1", "29-2", "29-3", "29-4", "29-0"]);
});

test("expiry wording and calendar colour agree across the new year", () => {
  for (const [date, when, level] of [
    ["2026-12-28", "1일 경과", "urgent"],
    ["2026-12-29", "오늘까지", "urgent"],
    ["2026-12-30", "내일까지", "urgent"],
    ["2026-12-31", "2일 남음", "urgent"],
    ["2027-01-01", "3일 남음", "urgent"],
    ["2027-01-02", "4일 남음", "middle"],
  ]) {
    const status = api.calendarTiming({ check_date: date, days_left: 99 }, api.koreaDay());
    assert.deepEqual({ ...status }, { when, level, kind: "소비기한" });
  }
});

test("a ten-day lot moves through three discrete levels, including the due date", () => {
  const lot = { purchased_at: "2026-12-25", check_date: "2027-01-04" };
  const levels = [];
  for (let remaining = 10; remaining >= -1; remaining--) {
    const date = new Date(Date.parse(lot.check_date) - remaining * 86400000);
    levels.push(api.calendarTiming(lot, date.toISOString().slice(0, 10)).level);
  }
  assert.deepEqual(levels, [
    "early", "early", "early", "early", "middle", "middle", "middle",
    "urgent", "urgent", "urgent", "urgent", "urgent",
  ]);
});

test("lots due on the same date use their own purchase date and exact thirds", () => {
  const lot = { check_date: "2027-01-04", expiry_type: "estimate" };
  for (const [purchased_at, level] of [
    ["2026-12-29", "early"],  // 6/6
    ["2026-12-26", "middle"], // 6/9
    ["2026-12-17", "urgent"], // 6/18
  ]) {
    const timing = api.calendarTiming({ ...lot, purchased_at }, api.koreaDay());
    assert.equal(timing.level, level);
    assert.equal(timing.kind, "추정 소비기한");
  }
});

test("today and tomorrow stay urgent for short shelf lives", () => {
  const purchased_at = api.koreaDay();
  for (const check_date of [purchased_at, "2026-12-30"]) {
    assert.equal(api.calendarTiming({ purchased_at, check_date }, purchased_at).level, "urgent");
  }
});

test("use fixed thresholds only when the purchase interval is unavailable", () => {
  for (const purchased_at of [null, "", "invalid", "2027-01-12"]) {
    for (const [check_date, level] of [
      ["2027-01-01", "urgent"], ["2027-01-04", "middle"], ["2027-01-05", "early"],
    ]) {
      assert.equal(api.calendarTiming({ purchased_at, check_date }, api.koreaDay()).level, level);
    }
  }
});

test("distinguish printed and estimated dates on the same day", () => {
  for (const props of [{ estimated: true }, { expiry_type: "estimate" }]) {
    const status = api.calendarTiming({ ...props, check_date: api.koreaDay() }, api.koreaDay());
    assert.equal(status.kind, "추정 소비기한");
    assert.equal(status.when, "오늘까지");
  }
});

test("inspection reminders never imply expiry, even across leap day", () => {
  const item = { check_date: "2028-03-01", estimated: true, expiry_type: "check" };
  for (const [today, when] of [
    ["2028-02-28", "2일 후 확인"],
    ["2028-02-29", "내일 확인"],
    ["2028-03-01", "오늘 확인"],
    ["2028-03-03", "2일 경과"],
  ]) {
    const status = api.calendarTiming(item, today);
    assert.deepEqual({ ...status }, { when, level: "check", kind: "확인일" });
  }
});
