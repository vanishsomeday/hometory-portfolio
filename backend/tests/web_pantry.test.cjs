const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const path = require("node:path");
const api = {};
vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../app/web/pantry.js"), "utf8"), api);
const { pantryGroups, allocateUsage } = api;

const stock = [
  { id: "a", name: "계란", quantity: 30, unit: "개", revision: "v1" },
  { id: "b", name: "달걀", quantity: 15, unit: "개", revision: "v2", check_date: "2027-01-03" },
];

test("group compatible units only, retaining separate uncertain units", () => {
  const groups = pantryGroups([...stock, { ...stock[0], unit: "판" }, { ...stock[0], unit_hint: "" }]);
  assert.equal(groups.length, 3);
  assert.equal(groups[0].amount / 1000, 45);
});

test("use oldest registration first without purchase dates and preserve original values", () => {
  const plan = allocateUsage(pantryGroups(stock)[0], 17);
  assert.deepEqual(Array.from(plan, x => [x.lot, x.name, x.expected, x.quantity, x.revision]),
    [["b", "달걀", 15, 15, "v2"], ["a", "계란", 30, 2, "v1"]]);
  assert.equal(stock[0].quantity, 30);
});

test("purchase order wins over expiry and opening dates for display and usage", () => {
  const group = pantryGroups([
    { ...stock[1], purchased_at: "2026-12-25", opened_at: "2026-12-26" },
    { ...stock[0], purchased_at: "2026-12-22", check_date: "2027-01-12" },
    { ...stock[0], id: "c", purchased_at: "2026-12-22" },
  ])[0];
  assert.deepEqual(Array.from(group.lots, x => x.id), ["c", "a", "b"]);
  assert.deepEqual(Array.from(allocateUsage(group, 31), x => [x.lot, x.quantity]),
    [["c", 30], ["a", 1]]);
});

test("reject empty, negative, excessive and overprecise usage", () => {
  const group = pantryGroups(stock)[0];
  for (const n of [0, -1, 46, 0.0001, NaN, null]) assert.equal(allocateUsage(group, n), null);
});

test("allocate fractional usage without rounding away the last portion", () => {
  const group = pantryGroups([0.2, 0.1].map((quantity, index) => ({
    name: "두부", unit: "모", quantity, purchased_at: index ? "2026-12-22" : "2026-12-25",
  })))[0];
  assert.deepEqual(Array.from(allocateUsage(group, 0.3), x => x.quantity), [0.1, 0.2]);
});

test("collapse display names while preserving units, package sizes and purchase order", () => {
  const stock = [
    { name: "우유 900ml", unit: "병", quantity: 1, purchased_at: "2026-12-30" },
    { name: "우유", unit: "팩", quantity: 2, purchased_at: "2026-12-22" },
    { name: "우유", unit: "팩", quantity: 1, purchased_at: "2026-12-23" },
  ];
  const [row] = api.pantryDisplay(stock);
  assert.deepEqual(Array.from(row.values), ["900ml 1병", "3팩"]);
  assert.equal(row.lots[0], stock[1]);
  assert.equal(pantryGroups(stock).length, 2);
});
