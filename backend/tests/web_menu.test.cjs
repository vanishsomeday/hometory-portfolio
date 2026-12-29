const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const api = {};
vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../app/web/menu.js"), "utf8"), api);
const { menuPosition } = api;

function slots(heights) {
  let bottom = 70;
  return heights.map((height) => {
    const top = bottom;
    bottom += height;
    return { top, bottom, height };
  });
}
const rows = slots([44, 44, 44, 44, 44]);

test("a menu item keeps its slot until it crosses the next midpoint", () => {
  assert.equal(menuPosition(rows, 2, 22).to, 2);
  assert.equal(menuPosition(rows, 2, 23).to, 3);
  assert.equal(menuPosition(rows, 2, -22).to, 2);
  assert.equal(menuPosition(rows, 2, -23).to, 1);
});

test("fast drags can skip rows but cannot move past the main menu", () => {
  const first = menuPosition(rows, 4, -400);
  assert.deepEqual([first.to, first.offset, first.slotTop], [0, -176, 0]);
  const last = menuPosition(rows, 0, 400);
  assert.deepEqual([last.to, last.offset, last.slotTop], [4, 176, 176]);
});

test("a taller neighbour changes the threshold and the destination position", () => {
  const wrapped = slots([44, 64, 44]);
  assert.equal(menuPosition(wrapped, 0, 31).to, 0);
  assert.equal(menuPosition(wrapped, 0, 33).slotTop, 64);
  assert.equal(menuPosition(wrapped, 2, -33).slotTop, 44);
});
