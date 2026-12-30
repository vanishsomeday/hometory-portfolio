"use strict";
const $ = (s) => document.querySelector(s),
  el = (tag, text) => {
    const n = document.createElement(tag);
    if (text != null) n.textContent = text;
    return n;
  };
const views = {
  home: "새 채팅",
  fridge: "냉장노트",
  money: "살림지갑",
  calendar: "캘린더",
  season: "제철 재료",
};
const viewIcons = {
  fridge: "DiaryFridge", money: "DiaryAcorn", calendar: "MenuCalendar", season: "FoodMandarin",
};
const periodIcons = { monthly: "MenuCalendar", weekly: "Clock" };
function withIcon(node, asset) {
  if (asset) {
    const icon = el("img");
    icon.className = "symbol";
    icon.src = "/static/" + asset + ".svg";
    icon.alt = "";
    node.prepend(icon);
  }
  return node;
}
const sample = {
  stock: [
    ["두부", 1, "모", "냉장"],
    ["계란", 6, "개", "냉장"],
    ["소면", 1, "봉", "실온"],
    ["간장", 1, "병", "실온"],
    ["즉석밥", 2, "개", "실온"],
  ].map(([name, quantity, unit, location]) => ({
    name,
    quantity,
    unit,
    location,
  })),
  weekly: 70000,
  spent: 24600,
  remaining: 45400,
  ledger: [
    { merchant: "동네 마트", items: "두부, 계란 외 3건", total: 15800 },
    { merchant: "점심 식사", items: "김밥과 우동", total: 8800 },
  ],
};
const won = (n) => n.toLocaleString("ko-KR") + "원";
let auth = null,
  epoch = 0,
  historyRows = [],
  busy = false,
  current,
  version = 0,
  refreshing;
const dialog = $("dialog");
const channel =
  typeof BroadcastChannel === "function"
    ? new BroadcastChannel("chagok-auth")
    : null;
function webSession(action, body = {}) {
  const run = () => request("/web/session/" + action, body);
  return navigator.locks
    ? navigator.locks.request("chagok-session", run)
    : run();
}
if (channel)
  channel.onmessage = () => {
    dialog.close();
    changeAccount(null);
  };

function requireUser() {
  if (auth) return true;
  dialog.showModal();
  return false;
}
const threads = [];
let activeThread, threadKey, opening;
function rememberThread() {
  if (!threadKey) return;
  try { sessionStorage.setItem(threadKey, activeThread?.id || ""); } catch {}
}
async function loadHistory(account, id) {
  if (id !== epoch || !auth) return;
  threadKey = "hometory.thread." + account;
  const key = threadKey;
  try {
    const rows = await api("/web/history/threads");
    if (id !== epoch || key !== threadKey) return;
    let selected;
    try { selected = sessionStorage.getItem(key); } catch {}
    await restoreThreads(rows, selected, id);
    if (activeThread) rememberThread();
  } catch {
    if (id === epoch) $("#alert").textContent = "이전 대화를 불러오지 못했어요. 잠시 후 새로고침해 주세요.";
  }
}
async function saveChoice(request_id, selected) {
  const id = epoch;
  try {
    await api("/web/history/choice", { thread: activeThread.id, request_id, selected });
  } catch {
    if (id === epoch) $("#alert").textContent = "선택한 항목을 저장하지 못했어요.";
  }
}
async function openThread(thread, automatic = false) {
  if (busy) return;
  opening = thread;
  if (activeThread === thread) return;
  const id = epoch;
  let saved;
  if (thread.archived) {
    const pages = [];
    let before;
    try {
      do {
        const params = new URLSearchParams({ thread: thread.id });
        if (before) params.set("before", before);
        const page = await api("/web/history?" + params);
        if (id !== epoch || opening !== thread || busy || (automatic && $("#question").value)) return;
        pages.push(page.turns);
        before = page.before;
      } while (before);
      saved = pages.reverse().flat();
      if (!saved.length) throw Error("empty history");
    } catch {
      if (id === epoch && opening === thread)
        $("#alert").textContent = "이 대화를 불러오지 못했어요. 새로고침해 주세요.";
      return;
    }
  }
  resetChat();
  activeThread = thread;
  if (saved) {
    // Build only the selected conversation. Never replay a write or a model call.
    const log = $("#messages");
    const content = document.createDocumentFragment();
    for (const row of saved) {
      showChoices();
      const question = el("article", row.question);
      question.className = "mine";
      const reply = el("article");
      content.append(question, reply);
      answer(row.card, row.question, reply, row);
    }
    delete thread.archived;
    log.append(content);
    log.hidden = false;
    $("#welcome").hidden = true;
    log.scrollTop = log.scrollHeight;
  } else {
    historyRows = thread.history;
    $("#messages").append(thread.content);
    $("#messages").hidden = false;
    $("#welcome").hidden = true;
    showChoices(thread.pending);
  }
  showRecent();
}
async function restoreThreads(rows, selected, id) {
  if (id !== epoch || !auth) return;
  const existing = new Set(threads.map(t => t.id));
  const restored = rows.filter(row => !existing.has(row.thread)).map(row => ({
    id: row.thread, title: row.title, archived: true,
    content: document.createDocumentFragment(),
  }));
  threads.push(...restored);
  showRecent();
  const target = selected === "" ? null : restored.find(t => t.id === selected) || restored[0];
  if (target && !activeThread && !busy && !$("#question").value) await openThread(target, true);
}
function showRecent() {
  for (const id of ["#brandHome", "#headerHome", "#newChat", "#reset"])
    $(id).disabled = busy;
  if (current) {
    const title = current === "home" && activeThread ? "채팅" : views[current];
    document.title = "홈토리 · " + title;
  }
  $("#recent").hidden = !threads.length;
  $("#recent div").replaceChildren(...threads.map((thread) => {
    const button = action(thread.title, async () => {
      if (busy) return;
      household.closeOverlay();
      const id = epoch;
      await openThread(thread);
      if (id !== epoch || activeThread !== thread) return;
      rememberThread();
      location.hash = "home";
      showRecent();
      requestAnimationFrame(() => { $("#messages").scrollTop = $("#messages").scrollHeight; });
    });
    button.disabled = busy;
    if (thread === activeThread && current === "home") button.setAttribute("aria-current", "true");
    return button;
  }));
}
function resetChat() {
  opening = null;
  if (activeThread) {
    activeThread.content.append(...$("#messages").childNodes);
    activeThread.history = historyRows;
    activeThread = null;
  }
  historyRows = [];
  showChoices();
  $("#messages").replaceChildren();
  $("#messages").hidden = true;
  $("#welcome").hidden = false;
  $("#question").value = "";
  resizeQuestion();
  showRecent();
}
let presentationTimer;
function changeAccount(session) {
  clearTimeout(presentationTimer);
  if (session?.presentation) {
    presentationTimer = setTimeout(() => location.reload(), session.expires_in * 1000);
  }
  epoch++;
  ledgerFilters = {};
  threadKey = null;
  photoCache.clear();
  $("#photoCredits").hidden = true;
  $("#photoCredits div").replaceChildren();
  window.dispatchEvent(new Event("accountchange"));
  $("#receiptOpen").hidden = !session;
  $("#resume").hidden = true;
  auth = session;
  household.connect(session);
  refreshing = null;
  busy = false;
  threads.length = 0;
  resetChat();
  foodCalendar.reset();
  $("#send").disabled = false;
  $("#search").oninput = null;
  for (const id of [
    "#alert",
    "#foods",
    "#ledger",
    "#monthReport",
    "#items",
    "#restock",
    "#amounts",
    "#left",
  ])
    $(id).replaceChildren();
  $("#search").value = "";
  $("#bar").hidden = true;
  $("#mode").hidden = !!auth;
  render();
}
async function request(path, body, token, onDelta) {
  const r = await fetch(path, {
    method: body ? "POST" : "GET",
    headers: {
      ...(path === "/web/session/restore" && body?.presentation ? { "X-Presentation": "start" } : {}),
      ...(path.startsWith("/web/session/") ? { "X-Chagok-Web": "1" } : {}),
      ...(path === "/chat" && activeThread?.id ? { "X-Conversation-Id": activeThread.id } : {}),
      ...(token ? { Authorization: "Bearer " + token } : {}),
      ...(body ? { "Content-Type": "application/json" } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(90000),
  });
  if (!r.ok)
    throw Object.assign(
      new Error(
        r.status === 401
          ? "로그인이 필요합니다."
          : r.status === 403
            ? "팀 계정 권한을 확인해 주세요."
            : r.status === 422
              ? "입력한 값을 확인해 주세요."
              : "요청을 처리하지 못했어요. 잠시 후 다시 시도해 주세요.",
      ),
      { status: r.status },
    );
  if (r.status === 204) return;
  if (path != "/chat") return r.json();
  return readChat(r, onDelta, body.message);
}
async function readChat(response, onDelta, question) {
  const reader = response.body.pipeThrough(new TextDecoderStream()).getReader();
  let pending = "",
    received = false;
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      const events = (pending + value).split(/\r?\n\r?\n/);
      pending = events.pop();
      for (const block of events) {
        const [event, line] = block.split(/\r?\n/);
        if (!line?.startsWith("data: ")) continue;
        const data = JSON.parse(line.slice(6));
        if (event === "event: text_delta" && data.text) {
          received = true;
          await onDelta?.(data.text);
        } else if (event === "event: component") {
          const clean = (value) =>
            (value || "").replace(/\s/g, "").replace(/[?!。！？.]+$/, "");
          if (
            data.type === "chat" &&
            (!clean(data.message) || clean(data.message) === clean(question))
          )
            throw Error("답을 제대로 받지 못했어요. 다시 시도해 주세요.");
          if (!received && data.type !== "confirmation")
            await onDelta?.(data.message);
          return data;
        } else if (event === "event: error") {
          if (data.code === "output_limit")
            throw Error("답변이 길어 중간에 끊겼어요. 질문을 나눠서 보내 주세요.");
          if (data.code === "incomplete")
            throw Error("답변이 끝까지 도착하지 않았어요. 다시 보내 주세요.");
          if (data.code === "invalid_model_output")
            throw Error("답변 형식을 확인하지 못했어요. 다시 보내 주세요.");
          throw Error("답변을 만들지 못했어요. 다시 질문해 주세요.");
        }
      }
    }
    throw Error("답변이 끊겼어요. 다시 질문해 주세요.");
  } finally {
    await reader.cancel().catch(() => {});
  }
}
async function api(path, body, onDelta) {
  const id = epoch;
  if (!auth) throw Error("로그인이 필요합니다.");
  try {
    let data;
    const token = auth.access_token;
    try {
      data = await request(path, body, token, onDelta);
    } catch (e) {
      if (id !== epoch || e.status !== 401) throw e;
      if (token === auth.access_token) {
        refreshing ??= webSession("restore").finally(() => {
          if (id === epoch) refreshing = null;
        });
        const renewed = await refreshing;
        if (id !== epoch) return;
        if (!renewed)
          throw Object.assign(new Error("로그인이 필요합니다."), {
            status: 401,
          });
        auth = renewed;
      }
      data = await request(path, body, auth.access_token, onDelta);
    }
    if (id === epoch) return data;
  } catch (e) {
    if (id !== epoch) return;
    if (e.status === 401) {
      changeAccount(null);
      requireUser();
    }
    throw e;
  }
}
async function logout(event) {
  const button = event.currentTarget;
  const token = auth.access_token;
  if (
    hasPendingStock() &&
    !confirm("저장이 진행 중입니다. 저장을 확인하지 않고 로그아웃할까요?")
  )
    return;
  button.disabled = true;
  try {
    await webSession("logout");
    changeAccount(null);
    channel?.postMessage("logout");
    await request("/auth/logout", {}, token);
  } catch {
    $("#housePanel").close();
    $("#alert").textContent = auth
      ? "연결을 확인하고 로그아웃을 다시 시도해 주세요."
      : "이 기기에서 로그아웃했습니다. 서버 종료 여부는 확인하지 못했습니다.";
  } finally {
    button.disabled = false;
  }
}
$("#close").onclick = () => dialog.close();
function resetLink() {
  $("#demoResult").hidden = true;
  $("#demoURL").value = "";
  $("#copyDemo").textContent = "링크 복사";
}
$("#copyDemo").onclick = async () => {
  const url = $("#demoURL");
  url.select();
  try {
    await navigator.clipboard.writeText(url.value);
    $("#copyDemo").textContent = "복사했어요";
  } catch {
    $("#error").textContent = "선택된 링크를 직접 복사해 주세요.";
  }
};
$("#login").oninput = resetLink;
dialog.onclose = () => {
  resetLink();
  $("#password").value = "";
  $("#error").textContent = "";
};
$("#login").onsubmit = async (e) => {
  e.preventDefault();
  const button = $("#login button");
  const demo = e.submitter === $("#makeDemo");
  resetLink();
  button.disabled = $("#makeDemo").disabled = true;
  $("#close").disabled = true;
  $("#error").textContent = demo ? "링크 만드는 중…" : "로그인 중…";
  try {
    const session = await webSession(demo ? "demo-link" : "login", {
      email: $("#email").value.trim(),
      password: $("#password").value,
    });
    if (demo) {
      $("#password").value = "";
      $("#demoURL").value = location.origin + "/#demo=" + session.code;
      $("#demoNotice").textContent = Math.floor(session.expires_in / 60) +
        "분 안에 시연할 컴퓨터의 시크릿 창에서 여세요. 링크를 연 사람은 이 계정의 데이터를 보고 수정할 수 있어요. 시연 후 로그아웃하세요.";
      $("#demoResult").hidden = false;
      $("#error").textContent = "";
      $("#copyDemo").focus();
      return;
    }
    channel?.postMessage("login");
    const draft = $("#question").value;
    dialog.close();
    $("#email").value = "";
    changeAccount(session);
    $("#question").value = draft;
    resizeQuestion();
  } catch (e) {
    $("#error").textContent =
      e.status === 401 ? "이메일과 비밀번호를 확인해 주세요." : e.message;
  } finally {
    $("#close").disabled = $("#makeDemo").disabled = false;
    button.disabled = false;
  }
};
function row(title, info, value, picture) {
  const r = el("div");
  r.className = "row";
  if (picture) {
    if (["두부", "계란", "달걀"].includes(title)) {
      let img = el("img");
      img.src = "/static/" + (title === "두부" ? "Tofu" : "Eggs") + ".png";
      img.alt = "";
      r.append(img);
    } else {
      let n = el("span", title[0]);
      n.className = "placeholder";
      r.append(n);
    }
  }
  const d = el("div");
  d.append(el("b", title), el("small", info));
  r.append(d, el("b", value));
  return r;
}
const photoCache = new Map();
async function fillPhotos(rows, credits = null) {
  const id = epoch;
  const missing = [...rows.keys()].filter((name) => !photoCache.has(name));
  for (let start = 0; start < missing.length; start += 50) {
    const names = missing.slice(start, start + 50);
    const batch = api("/food/photos", { names }).catch(() => null);
    for (const name of names) photoCache.set(name, batch);
  }
  for (const [name, entries] of rows) {
    const batch = await photoCache.get(name);
    if (id !== epoch) return;
    if (!batch) photoCache.delete(name);
    if (!batch || !Object.hasOwn(batch, name)) continue;
    const photo = batch[name];
    for (const entry of entries) {
      if (!entry.isConnected) continue;
      const image = el("img");
      image.alt = "";
      image.referrerPolicy = "no-referrer";
      image.onload = () => {
        if (id !== epoch || !entry.isConnected) return;
        entry.querySelector(".placeholder")?.replaceWith(image);
        const credit = el("small");
        link(credit, (credits ? name : "사진") + " · " + photo.credit, photo.source);
        if (credits) {
          credits.querySelector("div").append(credit);
          credits.hidden = false;
        } else entry.querySelector("div")?.append(credit);
      };
      image.src = photo.url;
    }
  }
}
function exampleMonth() {
  const end = koreaDay();
  return {
    start: end.slice(0, 8) + "01",
    end,
    week_start: koreaDay(-((new Date(end).getUTCDay() + 6) % 7)),
    week_total: sample.spent,
    budgets: {},
    recent: sample,
    total: sample.spent,
    categories: [["식비", sample.spent]],
    expenses: sample.ledger.map((x) => ({
      ...x, day: end, lines: [{ name: x.items, amount: x.total }],
    })),
  };
}

function balanceText(limit, spent) {
  if (limit == null) return "예산 미설정";
  const amount = limit - spent;
  return amount < 0 ? won(-amount) + " 초과" : won(amount) + " 남음";
}

function monthReport(data, readMonth) {
  const report = $("#monthReport");
  const date = (day) => day.slice(5).replace("-", ".");
  const heading = el("div");
  heading.className = "budget-heading";
  const hasLimit = Object.keys(data.budgets).length > 0;
  heading.append(
    el("h2", "지출과 예산"),
    withIcon(action(hasLimit ? "예산 수정" : "예산 설정", () => household.editBudget(data)), "Wallet"),
  );
  const periods = el("div");
  periods.className = "budget-periods";
  for (const [key, label, start, spent] of [
    ["monthly", "이번 달", data.start, data.total],
    ["weekly", "이번 주", data.week_start, data.week_total],
  ]) {
    const limit = data.budgets[key];
    const card = el("div");
    card.className = key;
    const balance = el("b", balanceText(limit, spent));
    balance.className = limit == null ? "unset" : spent > limit ? "over" : "available";
    card.append(
      withIcon(el("h3", label + " 지출"), periodIcons[key]),
      el("small", date(start) + " – " + date(data.end)),
      el("strong", won(spent)),
    );
    if (limit != null) {
      const bar = el("progress");
      bar.max = Math.max(limit, 1);
      bar.value = spent;
      bar.setAttribute("aria-label", label + " 예산 사용 비율");
      card.append(bar, el("span", "예산 " + won(limit)));
    }
    card.append(balance);
    periods.append(card);
  }
  report.replaceChildren(heading, periods);
  const comparison = spendingComparison(data, readMonth);
  if (!data.expenses.length) {
    report.append(el("p", "이번 달에 등록한 지출이 없어요."), comparison);
    return;
  }
  const categories = el("div");
  categories.className = "spend-groups";
  categories.append(withIcon(el("h3", "이번 달 항목별 지출"), "Trend"),
    el("small", "상호와 품목명으로 추정한 분류예요."));
  const categoryIcons = {
    식비: "Meal", 생활용품: "Bag", 카페: "Cafe", 교통: "Transit", "과제 재료": "Pencil",
  };
  for (const [category, amount] of data.categories) {
    const line = el("div");
    const bar = el("progress");
    bar.max = data.total || 1;
    bar.value = amount;
    bar.setAttribute("aria-label", category + " 지출 비중");
    line.append(withIcon(el("span", category), categoryIcons[category] || "Wallet"), bar, el("b", won(amount)));
    categories.append(line);
  }
  report.append(categories, comparison, withIcon(el("h3", "이번 달 결제 내역 · " + data.expenses.length + "건"), "Bag"));
  appendPurchases(report, data.expenses);
}

function appendPurchases(report, expenses) {
  for (const item of expenses) {
    const entry = el("div");
    entry.className = "purchase";
    const receipt = el("details");
    const title = el("summary");
    title.title = "품목별 금액 보기";
    const info = el("span");
    const description = [
      item.day.slice(5).replace("-", "."),
      item.fixed ? "고정지출" : "",
      item.lines.map((x) => x.name).join(", "),
    ].filter(Boolean).join(" · ");
    info.append(el("b", item.merchant || "구매"), el("small", description));
    title.append(info, el("b", won(item.total)));
    receipt.append(title);
    for (const line of item.lines) {
      const pair = el("div");
      pair.append(el("span", line.name), el("span", won(line.amount)));
      receipt.append(pair);
    }
    entry.append(receipt);
    if (auth) entry.append(action("수정", () => household.editExpense(item)));
    report.append(entry);
  }
}

let ledgerFilters = {};
async function loadMonth(id) {
  const report = $("#monthReport");
  $("#recentLedger").hidden = true;
  report.textContent = "이번 달 지출을 불러오고 있어요…";
  try {
    const month = auth ? await api("/web/expenses/month") : exampleMonth();
    if (id === version && month) {
      const readMonth = expenseMonthReader();
      monthReport(month, readMonth);
      $("#ledger").replaceChildren(expenseHistory(month.end, readMonth, ledgerFilters));
      showBudget(month.recent);
      $("#recentLedger").hidden = false;
    }
  } catch {
    if (id === version)
      report.replaceChildren(el("p", "이번 달 지출을 불러오지 못했어요."), action("다시 시도", render));
  }
}

function show(data) {
  $("#resume").hidden = !data.pending;
  $("#resume").dataset.key = data.pending || "";
  const term = $("#search").value.trim().toLowerCase();
  const stock = pantryDisplay(data.stock).filter(({name,lots}) =>
    name.toLowerCase().includes(term) || lots.some((x) => x.name.toLowerCase().includes(term)));
  const items = $("#items");
  items.replaceChildren();
  const rows = new Map();
  for (const x of stock) {
    const { entry, container } = pantryRow(x);
    items.append(container);
    if (auth && entry.querySelector(".placeholder")) {
      if (!rows.has(x.name)) rows.set(x.name, []);
      rows.get(x.name).push(entry);
    }
  }
  const credits = $("#photoCredits");
  credits.hidden = true;
  credits.querySelector("div").replaceChildren();
  void fillPhotos(rows, credits);
  if (!stock.length) items.append(el("p", "표시할 재료가 없어요."));
  $("#search").oninput = () => show(data);
}

function showBudget(data) {
  $("#left").textContent =
    data.remaining == null ? "예산 미설정" : won(data.remaining);
  const bar = $("#bar");
  bar.hidden = !data.weekly;
  bar.max = data.weekly || 1;
  bar.value = data.spent;
  $("#amounts").replaceChildren(
    el("span", "지출 " + won(data.spent)),
    el("span", data.weekly == null ? "" : "예산 " + won(data.weekly)),
  );
}
async function render() {
  current = Object.hasOwn(views, location.hash.slice(1))
    ? location.hash.slice(1)
    : "home";
  const home = current === "home",
    id = ++version;
  $("#headerHome").hidden = !home;
  const title = $("#viewTitle");
  title.hidden = home;
  title.textContent = views[current];
  withIcon(title, viewIcons[current]);
  showRecent();
  for (const a of document.querySelectorAll("#drawer a")) {
    if (a.hash === "#" + (current === "season" ? "fridge" : current)) a.setAttribute("aria-current", "page");
    else a.removeAttribute("aria-current");
  }
  $("#talk").hidden = !home;
  $("#addReceipt").hidden = !auth || !["fridge", "money"].includes(current);
  $(".columns").hidden = !["fridge", "money"].includes(current);
  $("#stock").hidden = current !== "fridge";
  $("#restock").hidden = true;
  if (auth && current === "fridge") void loadRestock(id);
  $("#wallet").hidden = current !== "money";
  $("#calendar").hidden = current !== "calendar";
  $("#season").hidden = current !== "season";
  $("#seasonLink").hidden = $("#clearFridge").hidden = current !== "fridge";
  $("#search").hidden = current !== "fridge";
  if (current !== "fridge") $("#search").value = "";
  if (home) resizeQuestion();
  $("#alert").textContent = "";
  if (current === "money") return loadMonth(id);
  ledgerFilters = {};
  if (auth && current === "season") return loadSeason(id);
  if (current !== "fridge" && current !== "calendar") return;
  try {
    const data = auth ? await api("/web/home?short=false") : sample;
    if (data && id === version) {
      if (current === "calendar") foodCalendar.draw(data.stock);
      else show(data);
    }
  } catch (e) {
    if (id === version) $("#alert").textContent = e.message;
  }
}
window.addEventListener("hashchange", () => {
  if (location.hash.startsWith("#demo=")) {
    if (!auth) return location.reload();
    history.replaceState(null, "", location.pathname + "#" + current);
    $("#alert").textContent = "기존 로그인을 유지했어요. 시연 링크는 새 시크릿 창에서 열어 주세요.";
    return;
  }
  scrollTo(0, 0);
  render();
});
window.addEventListener("focus", () => {
  if (auth && !busy && !document.querySelector("dialog:modal")) render();
});
function action(label, fn) {
  let a = el("button", label);
  a.onclick = fn;
  return a;
}
function nearBottom(log) {
  return log.scrollHeight - log.scrollTop - log.clientHeight < 48;
}
// The panel belongs to one conversation. Messages and progress stay in the log.
function showChoices(pending) {
  const previous = activeThread?.pending;
  if (previous?.reopen) previous.reopen.hidden = false;
  if (previous?.summary) previous.summary.hidden = false;
  if (pending?.summary) pending.summary.hidden = true;
  if (pending?.reopen) pending.reopen.hidden = true;
  if (activeThread) activeThread.pending = pending;
  const panel = $("#choicePanel");
  panel.hidden = !pending;
  $("#choiceTitle").textContent = pending?.title || "";
  $("#choiceList").replaceChildren(...(pending?.buttons || []));
  panel.scrollTop = 0;
}
$("#typeAnswer").onclick = () => $("#question").focus();

function bubble(text, mine = false) {
  $("#welcome").hidden = true;
  const log = $("#messages");
  log.hidden = false;
  const b = el("article", text);
  if (mine) b.className = "mine";
  log.append(b);
  log.scrollTop = log.scrollHeight;
  return b;
}
function link(parent, label, url) {
  const a = el("a", label);
  a.href = url;
  if (a.protocol !== "https:") return;
  a.target = "_blank";
  a.rel = "noopener noreferrer";
  parent.append(a);
}
function answer(card, text, b, restored = null, requestId = restored?.request_id) {
  const single = card.type === "recipe" && card.data.recipe;
  const options = single ? [{ label: single.title, recipe: single }] : card.data.options || [];
  const turn = {
    question: text,
    answer: card.message.slice(0, 700),
    kind: card.type,
    choices: options.map((x) => x.label),
    constraints: card.data.constraints || [],
  };
  historyRows = [...historyRows, turn].slice(-8);
  b.textContent = card.message;
  if (restored && (card.type === "confirmation" || card.type === "receipt")) {
    b.append(el("p", "이전 요청입니다. 저장 여부는 냉장노트와 살림지갑에서 확인해 주세요."));
    return;
  }
  const buttons = [];
  const pending = { buttons, owner: b };
  if (card.type === "chat" && card.state === "needs_input" && options.length) {
    // The chosen reply is a normal, visible turn. Never run an action on restore.
    pending.title = "선택 필요";
    pending.summary = el("p", turn.choices.join(" · "));
    b.append(pending.summary);
    for (const label of turn.choices) {
      buttons.push(action(label, () => {
        if (busy || activeThread?.pending !== pending) return;
        send(label);
      }));
    }
    showChoices(pending);
    return;
  }
  if (card.type === "receipt") {
    const expense = card.data.expense;
    const request = crypto.randomUUID();
    buttons.push(action(expense ? "지출 확인 및 수정" : "영수증 등록", () => {
      startReceipt();
      if (expense) {
        receiptId = request;
        editReceipt({
          merchant: expense.name, total: expense.amount, day: expense.day,
          items: [{ ...expense, stock: false, quantity: 1, unit: "건" }],
        });
      }
    }));
  }
  if (card.type === "confirmation" && card.data.changes?.length)
    buttons.push(household.stockReview(card.data.changes, b));
  for (const x of card.actions)
    buttons.push(action(x.label, () => send(x.label, x.id)));
  for (const [i, s] of card.sources.entries()) {
    if (card.type !== "guide") {
      link(b, s.title || "출처", s.url);
      continue;
    }
    const evidence = el("details");
    evidence.append(el("summary", `[${i + 1}] ${s.title} · ${s.publisher}`));
    evidence.append(el("p", s.excerpt));
    link(evidence, "원문 열기", s.url);
    b.append(evidence);
  }
  const detail = el("div");
  let replaying = !!restored;
  for (const x of options)
    buttons.push(
      action(x.label, () => {
        showChoices(pending.returnTo);
        if (options.length === 1) pending.reopen.remove();
        else pending.reopen.textContent = "다른 후보 보기";
        turn.selected = x.label;
        if (requestId && !replaying) saveChoice(requestId, x.label);
        detail.replaceChildren(el("h3", x.label));
        const r = x.recipe;
        if (r) {
          // The archive stores the original label. Rebuild the same context on replay.
          const ingredientsUsed = [...(r.available || []), ...(r.extra || [])];
          turn.selected = Array.from([x.label, ...ingredientsUsed].join(" · ")).slice(0, 450).join("");
          const ingredients = el("dl");
          ingredients.className = "recipe-ingredients";
          for (const [title, items, owned] of [
            ["보유 재료", r.available, true],
            ["추가 재료", r.extra, false],
          ]) {
            if (!items?.length) continue;
            const row = el("dd");
            for (const item of items)
              row.append(el(owned ? "strong" : "span", item));
            ingredients.append(el("dt", title), row);
          }
          detail.append(el("p", "약 " + r.minutes + "분"), ingredients);
          if (r.stock_note) detail.append(el("p", r.stock_note));
          const list = el("ol");
          for (const step of r.steps) list.append(el("li", step));
          detail.append(list);
          link(
            detail,
            "다른 레시피",
            "https://www.10000recipe.com/recipe/list.html?q=" +
              encodeURIComponent(x.label),
          );
          link(
            detail,
            "요리 영상",
            "https://www.youtube.com/results?search_query=" +
              encodeURIComponent(x.label + " 만드는 법"),
          );
        } else detail.append(el("p", x.detail));
        if (!replaying) detail.scrollIntoView({ block: "nearest" });
      }),
    );
  if (options.length) b.append(detail);
  if (!buttons.length && card.state !== "needs_input") return;
  pending.title = {
    meal_selection: "요리 방식 선택",
    recipe: single ? "레시피 보기" : options.length ? "메뉴 선택" : "입력 필요",
    confirmation: "재료 확인",
    receipt: "입력 필요",
  }[card.type] || (buttons.length ? "선택 필요" : "입력 필요");
  if (options.length) {
    const reopen = action(single ? "레시피 보기" : "선택지 다시 보기", () => {
      if (busy) return;
      const currentPanel = activeThread.pending;
      pending.returnTo = currentPanel?.owner === $("#messages").lastElementChild
        ? currentPanel : currentPanel?.returnTo;
      showChoices(pending);
      buttons[0].focus({ preventScroll: true });
    });
    reopen.className = "review-choices";
    pending.reopen = reopen;
    b.append(reopen);
  }
  showChoices(pending);
  if (restored?.selected) {
    const index = options.findIndex(x => x.label === restored.selected);
    if (index >= 0) buttons[buttons.length - options.length + index].onclick();
  }
  replaying = false;
}
async function send(text, command, retry) {
  if (!text || busy) return;
  if (!auth) {
    $("#question").value = text;
    requireUser();
    return;
  }
  const id = epoch;
  busy = true;
  $("#send").disabled = true;
  if (!activeThread) {
    activeThread = { id: crypto.randomUUID(), title: text, content: document.createDocumentFragment() };
  } else {
    threads.splice(threads.indexOf(activeThread), 1);
  }
  opening = null;
  threads.unshift(activeThread);
  rememberThread();
  showChoices();
  showRecent();
  if (!retry) {
    $("#question").value = "";
    resizeQuestion();
  }
  if (!retry) bubble(text, true);
  const b = retry || bubble("");
  // The first streamed text, final card or error replaces this entire status.
  const waiting = el("span", retry ? "다시 답해 볼게요…" : "토리가 답변을 준비하고 있어요…");
  waiting.className = "reply-wait";
  waiting.setAttribute("role", "status");
  b.replaceChildren(waiting);
  const log = $("#messages");
  log.scrollTop = log.scrollHeight;
  let started = false;
  const segmenter = Intl.Segmenter && new Intl.Segmenter("ko");
  async function reveal(text) {
    const letters = segmenter
      ? Array.from(segmenter.segment(text), (x) => x.segment)
      : Array.from(text);
    const step = Math.max(1, Math.ceil(letters.length / 70));
    for (let i = 0; i < letters.length; i += step) {
      if (epoch !== id || !b.isConnected) return;
      const follow = nearBottom(log);
      if (!started) b.textContent = "";
      started = true;
      if (
        document.hidden ||
        matchMedia("(prefers-reduced-motion: reduce)").matches
      ) {
        b.textContent += letters.slice(i).join("");
        if (follow) log.scrollTop = log.scrollHeight;
        return;
      }
      b.textContent += letters.slice(i, i + step).join("");
      if (follow) log.scrollTop = log.scrollHeight;
      await new Promise((resolve) => setTimeout(resolve, 14));
    }
  }
  try {
    const requestId = crypto.randomUUID();
    const c = await api(
      "/chat",
      {
        request_id: requestId,
        history: historyRows,
        ...(command ? { action: command } : { message: text }),
      },
      reveal,
    );
    if (c) {
      const follow = nearBottom(log);
      answer(c, text, b, null, requestId);
      if (c.history_saved === false)
        b.append(el("small", "이 답변을 대화 기록에 저장하지 못했어요."));
      else threads.splice(100);
      if (follow) log.scrollTop = log.scrollHeight;
    }
  } catch (e) {
    const follow = nearBottom(log);
    b.textContent = e.message;
    if (id === epoch && b.isConnected) {
      b.append(action("다시 보내기", () => send(text, command, b)));
      if (follow) log.scrollTop = log.scrollHeight;
    }
  } finally {
    if (id === epoch) {
      busy = false;
      $("#send").disabled = false;
      showRecent();
    }
  }
}
$("#ask").onsubmit = (e) => {
  e.preventDefault();
  const text = $("#question").value.trim();
  send(text, text === "냉장고 털기" ? "clear_fridge" : null);
};
function resizeQuestion() {
  const field = $("#question");
  const log = $("#messages");
  const follow = !log.hidden && nearBottom(log);
  field.style.height = "auto";
  field.style.height = field.scrollHeight + "px";
  if (follow) log.scrollTop = log.scrollHeight;
}
$("#question").oninput = resizeQuestion;
$("#question").onkeydown = (e) => {
  if (e.key === "Enter" && !e.shiftKey && !e.isComposing && e.keyCode !== 229) {
    e.preventDefault();
    $("#ask").requestSubmit();
  }
};
$("#brandHome").onclick = $("#headerHome").onclick = $("#newChat").onclick = $("#reset").onclick = () => {
  household.closeOverlay();
  resetChat();
  rememberThread();
  const focus = () => $("#question").focus();
  if (current === "home") focus();
  else window.addEventListener("hashchange", focus, { once: true });
  location.hash = "home";
};
$("#clearFridge").onclick = () => {
  if (!requireUser() || busy) return;
  location.hash = "home";
  send("냉장고 털기", "clear_fridge");
};
$("#monthly").onclick = () => loadSeason(version);
async function loadSeason(id) {
  if (!requireUser()) return;
  const btn = $("#monthly");
  btn.hidden = true;
  const out = $("#foods");
  out.textContent = "조회 중…";
  try {
    const result = await api("/external/month");
    if (!result || id !== version) return;
    out.replaceChildren();
    if (result.status === "snapshot")
      out.append(el("p", "저장된 농사로 자료 · " + result.as_of));
    for (const name of result.items)
      out.append(
        action(name, () => {
          location.hash = "home";
          $("#question").value = name + "로 뭐 해 먹을까?";
        }),
      );
    if (!result.items.length) {
      btn.hidden = false;
      out.textContent = ["empty", "ok", "snapshot"].includes(result.status)
        ? "추천할 제철 재료가 없어요."
        : "지금은 조회할 수 없습니다.";
    }
  } catch (e) {
    if (id !== version) return;
    out.textContent = e.message;
    btn.hidden = false;
  }
}
dialog.oncancel = (e) => {
  if ($("#close").disabled) e.preventDefault();
};
async function boot() {
  const start = epoch;
  try {
    const demo = location.hash.startsWith("#demo=");
    const code = location.hash.slice(6);
    if (demo) history.replaceState(null, "", location.pathname);
    let session;
    try {
      session = demo
        ? await webSession("demo", { code })
        : await webSession("restore", { presentation: true });
    } catch (error) {
      if (!demo) throw error;
      session = await webSession("restore");
      if (start !== epoch) return;
      changeAccount(session || null);
      $("#alert").textContent = error.status === 409
        ? "기존 로그인을 유지했어요. 시연 링크는 새 시크릿 창에서 열어 주세요."
        : "시연 링크를 열 수 없어요. 새 링크를 만들거나 직접 로그인해 주세요.";
      return;
    }
    if (start === epoch) changeAccount(session || null);
  } catch (e) {
    if (start !== epoch) return;
    changeAccount(null);
    if (e.status !== 401)
      $("#alert").textContent =
        "자동 로그인에 연결하지 못했어요. 새로고침하거나 다시 로그인해 주세요.";
  } finally {
    $("#boot").remove();
  }
}
window.addEventListener("DOMContentLoaded", boot);
window.addEventListener("pageshow", (e) => {
  if (e.persisted) location.reload();
});

{
  const story = $("#toriStory");
  const title = $("#storyTitle");
  const greeting = title.textContent;
  let taps = 0;
  let previous = 0;
  function showTeam(team) {
    $("#storyIntro").hidden = team;
    $("#storyTeam").hidden = !team;
    title.textContent = team ? "나를 만든 친구들이야!" : greeting;
    story.scrollTop = 0;
    title.focus({ preventScroll: true });
  }
  $("#tori").onclick = () => {
    const now = performance.now();
    taps = now - previous <= 1000 ? taps + 1 : 1;
    previous = now;
    if (taps === 5) {
      taps = 0;
      story.showModal();
      showTeam(false);
    }
  };
  $("#meetTeam").onclick = () => showTeam(true);
  $("#storyBack").onclick = () => showTeam(false);
  $("#storyDone").onclick = () => story.close();
}
