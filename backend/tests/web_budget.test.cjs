const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

test("budget labels distinguish unset, zero, 만 and 억", () => {
  const api = {
    window: {},
    matchMedia: () => ({ addEventListener() {} }),
    installMenuDrag: () => () => {},
    $: () => ({ children: [], setAttribute() {} }),
  };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../app/web/house.js"), "utf8"), api);
  assert.equal(api.budgetInWords(null), "미설정");
  assert.equal(api.budgetInWords(0), "0원");
  assert.equal(api.budgetInWords(100000), "10만 원");
  assert.equal(api.budgetInWords(1000000), "100만 원");
  assert.equal(api.budgetInWords(999999999), "9억 9,999만 9,999원");
});
