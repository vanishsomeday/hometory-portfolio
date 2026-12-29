const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const path = require("node:path");

function page(getUserMedia) {
  const nodes = new Map();
  const $ = id => {
    if (!nodes.has(id)) nodes.set(id, {
      focus() {}, play() {}, addEventListener() {}, removeAttribute() {},
      replaceChildren() {}, reset() {}, close() { this.open = false; },
    });
    return nodes.get(id);
  };
  $("#lines").children = [];
  $("#receipt").open = true;
  $("#cameraPane").hidden = true;
  $("#takePhoto").disabled = true;
  const events = {};
  const listen = (name, fn) => { events[name] = fn; };
  const document = {
    addEventListener: listen,
    createElement: () => ({
      getContext: () => ({ fillRect() {}, drawImage() {} }),
      toDataURL: () => "data:image/jpeg;base64,abcd",
    }),
  };
  const context = {
    fetch: async () => ({ json: async () => [] }),
    $, document, window: { addEventListener: listen },
    navigator: { mediaDevices: { getUserMedia } },
    crypto: { randomUUID: () => "receipt" },
  };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../app/web/receipts.js"), "utf8"), context);
  return { $, events, document, updateReceiptDate: context.updateReceiptDate };
}

test("receipt estimates follow the purchase date and preserve manual labels", () => {
  const { updateReceiptDate } = page();
  const line = { dataset: { duration: "3", type: "estimate" }, elements: { expiry: {} } };
  updateReceiptDate(line, "2015-11-03");
  assert.equal(line.elements.expiry.value, "2015-11-06");
  updateReceiptDate(line, "");
  assert.equal(line.elements.expiry.value, "");
  updateReceiptDate(line, "2028-02-27");
  assert.equal(line.elements.expiry.value, "2028-03-01");
  Object.assign(line.dataset, { type: "check", duration: "0" });
  updateReceiptDate(line, "2026-12-20");
  assert.equal(line.elements.expiry.value, "2026-12-20");
  line.dataset.type = "label";
  updateReceiptDate(line, "2026-12-15");
  assert.equal(line.elements.expiry.value, "2026-12-20");
});

function camera() {
  const track = { readyState: "live", stop() { this.readyState = "ended"; } };
  return { track, getTracks: () => [track], getVideoTracks: () => [track] };
}

test("only a click requests video, and capture stops the stream before analysis", async () => {
  const stream = camera();
  let requests = 0;
  const { $ } = page(async constraints => {
    requests++;
    assert.equal(constraints.audio, false);
    assert.ok(constraints.video);
    return stream;
  });
  assert.equal(requests, 0);
  await $("#openCamera").onclick();
  assert.equal(requests, 1);
  assert.equal($("#takePhoto").disabled, false);
  Object.assign($("#cameraView"), { readyState: 4, videoWidth: 1920, videoHeight: 1080 });
  $("#takePhoto").onclick();
  assert.equal(stream.track.readyState, "ended");
  assert.equal($("#cameraView").srcObject, null);
  assert.equal($("#preview").src, "data:image/jpeg;base64,abcd");
  assert.equal($("#scan").disabled, false);
  assert.equal($("#receiptStatus").textContent, "");
});

test("a cancelled permission request cannot replace a later stream", async () => {
  let release;
  const first = camera(), next = camera();
  const { $ } = page(() => release ? next : new Promise(resolve => { release = resolve; }));
  const pending = $("#openCamera").onclick();
  $("#cancelCamera").onclick();
  await $("#openCamera").onclick();
  release(first);
  await pending;
  assert.equal(first.track.readyState, "ended");
  assert.equal($("#cameraView").srcObject, next);
  $("#cancelCamera").onclick();
  assert.equal(next.track.readyState, "ended");
});

test("access denial returns to the picker without discarding a preview", async () => {
  const { $ } = page(async () => { throw Object.assign(Error(), { name: "NotAllowedError" }); });
  $("#preview").src = "previous";
  await $("#openCamera").onclick();
  assert.match($("#receiptStatus").textContent, /권한/);
  assert.equal($("#pick").hidden, false);
  assert.equal($("#preview").src, "previous");
});

for (const name of ["visibilitychange", "pagehide", "accountchange"]) {
  test(name + " releases the camera", async () => {
    const stream = camera();
    const { $, events, document } = page(async () => stream);
    await $("#openCamera").onclick();
    document.hidden = true;
    events[name]();
    assert.equal(stream.track.readyState, "ended");
    assert.equal($("#cameraView").srcObject, null);
    assert.equal($("#cameraPane").hidden, true);
  });
}
