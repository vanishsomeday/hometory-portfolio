"use strict";
const $ = (s) => document.querySelector(s),
  el = (tag, text) => {
    const n = document.createElement(tag);
    if (text != null) n.textContent = text;
    return n;
  };
const views = {
  home: ["오늘의 살림", "M3 11 12 3 21 11V21H15V14H9V21H3Z"],
  fridge: ["냉장노트", "M5 3H19V21H5ZM5 10H19M9 6V7M9 13V16"],
  money: ["살림지갑", "M20 7H4V4L17 2V7M4 7V21H20V7M20 12H15V16H20"],
  season: ["제철 재료", "M5 19C1 8 9 6 21 3C20 15 17 22 5 19ZM3 21L15 10"],
  walk: ["동네 산책", "M3 5L9 3 15 6 21 4V19L15 21 9 18 3 20ZM9 3V18M15 6V21"],
};
for (const [key, [label, path]] of Object.entries(views)) {
  const a = el("a");
  a.href = "#" + key;
  a.innerHTML =
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round" aria-hidden="true"><path d="' +
    path +
    '"/></svg>';
  a.append(key === "home" ? "홈" : label);
  $("nav").append(a);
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
function resetChat() {
  historyRows = [];
  $("#messages").replaceChildren();
  $("#messages").hidden = true;
  $("#welcome").hidden = false;
  $("#reset").hidden = true;
  $("#question").value = "";
}
function changeAccount(session) {
  epoch++;
  photoCache.clear();
  window.dispatchEvent(new Event("accountchange"));
  $("#receiptOpen").hidden = !session;
  $("#resume").hidden = true;
  auth = session;
  household.connect(session);
  refreshing = null;
  busy = false;
  resetChat();
  $("#ask button").disabled = false;
  $("#reset").disabled = false;
  $("#search").oninput = null;
  for (const id of [
    "#alert",
    "#trips",
    "#foods",
    "#ledger",
    "#items",
    "#amounts",
    "#left",
  ])
    $(id).replaceChildren();
  $("#search").value = "";
  $("#origin").value = "";
  $("#minutes").value = 30;
  $("#bar").hidden = true;
  $("#mode").textContent = auth ? "계정 연결됨" : "예시 데이터";
  $("#account").textContent = auth ? "로그아웃" : "로그인";
  render();
}
async function request(path, body, token, onDelta) {
  const r = await fetch(path, {
    method: body ? "POST" : "GET",
    headers: {
      ...(path.startsWith("/web/session/") ? { "X-Chagok-Web": "1" } : {}),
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
$("#account").onclick = async () => {
  if (!requireUser()) return;
  const token = auth.access_token;
  if (
    hasPendingStock() &&
    !confirm("저장이 진행 중입니다. 저장을 확인하지 않고 로그아웃할까요?")
  )
    return;
  $("#account").disabled = true;
  try {
    await webSession("logout");
    changeAccount(null);
    channel?.postMessage("logout");
    await request("/auth/logout", {}, token);
  } catch {
    $("#alert").textContent = auth
      ? "연결을 확인하고 로그아웃을 다시 시도해 주세요."
      : "이 기기에서 로그아웃했습니다. 서버 종료 여부는 확인하지 못했습니다.";
  } finally {
    $("#account").disabled = false;
  }
};
$("#close").onclick = () => dialog.close();
dialog.onclose = () => {
  $("#password").value = "";
  $("#error").textContent = "";
};
$("#login").onsubmit = async (e) => {
  e.preventDefault();
  const button = $("#login button");
  button.disabled = true;
  $("#close").disabled = true;
  $("#error").textContent = "로그인 중…";
  try {
    const session = await webSession("login", {
      email: $("#email").value.trim(),
      password: $("#password").value,
    });
    channel?.postMessage("login");
    const draft = $("#question").value;
    dialog.close();
    $("#email").value = "";
    changeAccount(session);
    $("#question").value = draft;
  } catch (e) {
    $("#error").textContent =
      e.status === 401 ? "이메일과 비밀번호를 확인해 주세요." : e.message;
  } finally {
    $("#close").disabled = false;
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
async function fillPhotos(rows) {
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
        entry.querySelector(".placeholder")?.replaceWith(image);
        const credit = el("small");
        link(credit, "사진 · " + photo.credit, photo.source);
        entry.querySelector("div").append(credit);
      };
      image.src = photo.url;
    }
  }
}
function displayUnit(item) {
  if (item.unit_hint == null) return item.unit;
  return item.unit_hint ? item.unit_hint + " (추정)" : " (단위 미확인)";
}
function show(data) {
  $("#resume").hidden = !data.pending;
  $("#resume").dataset.key = data.pending || "";
  const stock = data.stock.filter((x) =>
    x.name.toLowerCase().includes($("#search").value.trim().toLowerCase()),
  );
  const items = $("#items");
  items.replaceChildren();
  const rows = new Map();
  for (const x of stock.slice(0, current === "home" ? 4 : undefined)) {
    const hint = x.check_date
      ? (x.expiry_type === "check"
          ? "확인 "
          : x.estimated
            ? "추정 "
            : "기한 ") + x.check_date
      : "";
    const entry = row(
      x.name,
      [x.location, hint].filter(Boolean).join(" · "),
      x.quantity + displayUnit(x),
      true,
    );
    if (auth && x.id && x.revision) bindStock(entry, x);
    items.append(entry);
    if (auth && entry.querySelector(".placeholder")) {
      if (!rows.has(x.name)) rows.set(x.name, []);
      rows.get(x.name).push(entry);
    }
  }
  void fillPhotos(rows);
  if (!stock.length) items.append(el("p", "표시할 재료가 없어요."));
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
  $("#ledger").replaceChildren(
    ...data.ledger.map((x) => household.expenseRow(x)),
  );
  if (!data.ledger.length)
    $("#ledger").append(el("p", "기록된 지출이 없어요."));
  $("#search").oninput = () => show(data);
}
async function render() {
  current = Object.hasOwn(views, location.hash.slice(1))
    ? location.hash.slice(1)
    : "home";
  const home = current === "home",
    id = ++version;
  $("#date").textContent = new Date().toLocaleDateString("ko-KR", {
    month: "long",
    day: "numeric",
    weekday: "long",
    timeZone: "Asia/Seoul",
  });
  $("h1").textContent = views[current][0];
  document.title = "차곡 · " + views[current][0];
  for (const a of document.querySelectorAll("nav a")) {
    if (a.hash === "#" + current) a.setAttribute("aria-current", "page");
    else a.removeAttribute("aria-current");
  }
  $("#talk").hidden = !home;
  $(".columns").classList.toggle("full", !home);
  $("#stock").hidden = !home && current !== "fridge";
  $("#wallet").hidden = !home && current !== "money";
  $("#season").hidden = current !== "season";
  $("#walk").hidden = current !== "walk";
  for (const a of document.querySelectorAll(".heading a")) a.hidden = !home;
  $("#search").hidden = home;
  if (home) $("#search").value = "";
  $("#alert").textContent = "";
  if (!home && !["fridge", "money"].includes(current)) return;
  try {
    const data = auth ? await api("/web/home?short=" + home) : sample;
    if (data && id === version) show(data);
  } catch (e) {
    if (id === version) $("#alert").textContent = e.message;
  }
}
window.addEventListener("hashchange", () => {
  scrollTo(0, 0);
  render();
});
window.addEventListener("focus", () => {
  if (auth && !busy) render();
});
function action(label, fn) {
  let a = el("button", label);
  a.onclick = fn;
  return a;
}
function bubble(text, mine = false) {
  $("#welcome").hidden = true;
  $("#reset").hidden = false;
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
function answer(card, text, b) {
  const options = card.data.options || [];
  if (card.type === "checklist")
    card.message = household.schedule(card);
  const turn = {
    question: text,
    answer: card.message.slice(0, 700),
    kind: card.type,
    choices: options.map((x) => x.label),
    constraints: card.data.constraints || [],
    minutes: card.data.minutes ?? null,
  };
  historyRows = [...historyRows, turn].slice(-8);
  b.textContent = card.message;
  household.record(card, text);
  if (card.type === "receipt") {
    const expense = card.data.expense;
    const request = crypto.randomUUID();
    b.append(action(expense ? "지출 확인 및 수정" : "영수증 등록", () => {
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
    household.stockReview(card.data.changes, b);
  for (const x of card.actions)
    b.append(action(x.label, () => send(x.label, x.id)));
  if (card.type === "walk")
    b.append(
      action("출발지와 시간 확인", () => {
        $("#origin").value = card.data.origin;
        $("#minutes").value = card.data.minutes;
        location.hash = "walk";
      }),
    );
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
  for (const x of options)
    b.append(
      action(x.label, () => {
        turn.selected = x.label;
        detail.replaceChildren(el("h3", x.label));
        const r = x.recipe;
        if (r) {
          detail.append(
            el("p", [r.minutes + "분", ...r.available, ...r.extra].join(" · ")),
          );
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
        detail.scrollIntoView({ block: "nearest" });
      }),
    );
  b.append(detail);
  $("#messages").scrollTop = $("#messages").scrollHeight;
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
  $("#ask button").disabled = true;
  $("#reset").disabled = true;
  if (!retry) $("#question").value = "";
  if (!retry) bubble(text, true);
  const b = retry || bubble("토리가 답변을 준비하고 있어요…");
  if (retry) b.textContent = "다시 답해 볼게요…";
  let started = false;
  const segmenter = Intl.Segmenter && new Intl.Segmenter("ko");
  async function reveal(text) {
    const letters = segmenter
      ? Array.from(segmenter.segment(text), (x) => x.segment)
      : Array.from(text);
    const step = Math.max(1, Math.ceil(letters.length / 70));
    const log = $("#messages");
    for (let i = 0; i < letters.length; i += step) {
      if (epoch !== id || !b.isConnected) return;
      const follow = log.scrollHeight - log.scrollTop - log.clientHeight < 48;
      if (!started) b.textContent = "";
      started = true;
      if (
        document.hidden ||
        matchMedia("(prefers-reduced-motion: reduce)").matches
      ) {
        b.textContent += letters.slice(i).join("");
        return;
      }
      b.textContent += letters.slice(i, i + step).join("");
      if (follow) log.scrollTop = log.scrollHeight;
      await new Promise((resolve) => setTimeout(resolve, 14));
    }
  }
  try {
    const c = await api(
      "/chat",
      {
        request_id: crypto.randomUUID(),
        history: historyRows,
        ...(command ? { action: command } : { message: text }),
      },
      reveal,
    );
    if (c) answer(c, text, b);
  } catch (e) {
    b.textContent = e.message;
    if (id === epoch && b.isConnected)
      b.append(action("다시 보내기", () => send(text, command, b)));
  } finally {
    if (id === epoch) {
      busy = false;
      $("#ask button").disabled = false;
      $("#reset").disabled = false;
    }
  }
}
$("#ask").onsubmit = (e) => {
  e.preventDefault();
  const text = $("#question").value.trim();
  send(text, text === "냉장고 털기" ? "clear_fridge" : null);
};
$("#reset").onclick = resetChat;
for (const b of document.querySelectorAll("[data-ask]"))
  b.onclick = () =>
    send(
      b.dataset.ask,
      b.dataset.ask === "냉장고 털기" ? "clear_fridge" : null,
    );
$("#monthly").onclick = async (e) => {
  if (!requireUser()) return;
  const btn = e.currentTarget;
  btn.disabled = true;
  const out = $("#foods");
  out.textContent = "조회 중…";
  try {
    const result = await api("/external/month");
    if (!result) return;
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
    if (!result.items.length)
      out.textContent = ["empty", "ok", "snapshot"].includes(result.status)
        ? "추천할 제철 재료가 없어요."
        : "지금은 조회할 수 없습니다.";
  } catch (e) {
    out.textContent = e.message;
  } finally {
    btn.disabled = false;
  }
};
$("#route").onsubmit = async (e) => {
  e.preventDefault();
  if (!requireUser()) return;
  const form = e.currentTarget,
    out = $("#trips");
  form.querySelector("button").disabled = true;
  out.textContent = "경로를 찾고 있어요…";
  try {
    const result = await api("/external/walk", {
      origin: $("#origin").value.trim(),
      minutes: Number($("#minutes").value),
    });
    if (!result) return;
    out.replaceChildren();
    for (const t of result.items) {
      let d = el("details");
      d.append(
        el(
          "summary",
          t.origin +
            " · " +
            t.name +
            " 왕복 약 " +
            t.minutes +
            "분 · " +
            t.meters +
            "m",
        ),
      );
      for (const [name, steps] of [
        ["가는 길", t.outbound],
        ["돌아오는 길", t.inbound],
      ]) {
        d.append(el("h3", name));
        const list = el("ol");
        for (const s of steps) list.append(el("li", s));
        d.append(list);
      }
      out.append(d);
    }
    if (!result.items.length)
      out.textContent =
        result.status === "empty"
          ? "조건에 맞는 경로가 없습니다."
          : "지금은 조회할 수 없습니다.";
  } catch (e) {
    out.textContent = e.message;
  } finally {
    form.querySelector("button").disabled = false;
  }
};

dialog.oncancel = (e) => {
  if ($("#close").disabled) e.preventDefault();
};
async function boot() {
  const start = epoch;
  try {
    const session = await webSession("restore");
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
