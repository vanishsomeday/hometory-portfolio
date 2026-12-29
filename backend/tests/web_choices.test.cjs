const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

function chat() {
  const nodes = new Map();
  const element = tag => ({
    tag, children: [],
    append(...items) { this.children.push(...items); },
    replaceChildren(...items) { this.children = items; },
    focus() { this.focused = true; },
    scrollIntoView() {},
  });
  const get = key => {
    if (!nodes.has(key)) nodes.set(key, element(key));
    return nodes.get(key);
  };
  const ctx = vm.createContext({
    window: { addEventListener() {} },
    document: { querySelector: get, createElement: element },
    household: { record() {} },
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, "../app/web/site.js"), "utf8"), ctx);
  vm.runInContext("activeThread = {}", ctx);
  const reply = card => {
    const article = element("article");
    ctx.answer({ data: {}, sources: [], actions: [], ...card }, "질문", article);
    return article;
  };
  return { get, ctx, reply };
}

test("actions live above the composer and preserve the command when clicked", () => {
  const { ctx, reply, get } = chat();
  const article = reply({ type: "meal_selection", message: "어떤 요리를 찾아볼까요?",
    actions: [{ id: "cook", label: "집에서 요리" }, { id: "clear_fridge", label: "냉장고 털기" }] });
  assert.equal(article.textContent, "어떤 요리를 찾아볼까요?");
  assert.equal(article.children.length, 0);
  const list = get("#choiceList");
  assert.deepEqual(list.children.map(b => b.textContent), ["집에서 요리", "냉장고 털기"]);
  let sent;
  ctx.send = (...args) => { sent = args; };
  list.children[1].onclick();
  assert.deepEqual(sent, ["냉장고 털기", "clear_fridge"]);
  ctx.showChoices();
  assert.equal(get("#choicePanel").hidden, true);
  assert.equal(list.children.length, 0);
});

test("choosing a comparison closes the panel and another option can be reviewed locally", () => {
  const { get, reply } = chat();
  const article = reply({ type: "comparison", message: "골라 보세요.",
    data: { options: [{ label: "가", detail: "첫 설명" }, { label: "나", detail: "두 번째 설명" }] } });
  const [detail, reopen] = article.children;
  assert.equal(reopen.hidden, true);
  get("#choiceList").children[0].onclick();
  assert.equal(get("#choicePanel").hidden, true);
  assert.equal(detail.children[1].textContent, "첫 설명");
  assert.equal(reopen.hidden, false);
  reopen.onclick();
  get("#choiceList").children[1].onclick();
  assert.equal(detail.children[1].textContent, "두 번째 설명");
});

test("only a request for input activates the panel for a plain text answer", () => {
  const { ctx, get, reply } = chat();
  ctx.showChoices();
  reply({ type: "chat", message: "답변" });
  assert.equal(get("#choicePanel").hidden, true);
  reply({ type: "chat", state: "needs_input", message: "몇 명인가요?" });
  assert.equal(get("#choicePanel").hidden, false);
  get("#typeAnswer").onclick();
  assert.equal(get("#question").focused, true);
});
