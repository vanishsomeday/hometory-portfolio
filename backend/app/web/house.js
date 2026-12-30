"use strict";
function budgetInWords(amount) {
  if (amount == null) return "미설정";
  const parts = [];
  const hundredMillions = Math.floor(amount / 100000000);
  const tenThousands = Math.floor(amount / 10000) % 10000;
  if (hundredMillions) parts.push(hundredMillions + "억");
  if (tenThousands) parts.push(tenThousands.toLocaleString("ko-KR") + "만");
  const rest = amount % 10000;
  if (rest || !parts.length) parts.push(rest.toLocaleString("ko-KR"));
  return parts.join(" ") + (amount && !rest ? " 원" : "원");
}

const household = (() => {
  const drawer = $("#drawer"),
    panel = $("#housePanel"),
    body = $("#panelContent");
  let key,
    profile,
    saving = false;
  const notice = (text) => ($("#panelNotice").textContent = text);
  function open(title, icon, large = false) {
    panel.classList.toggle("settings-panel", large);
    closeOverlay();
    $("#panelTitle").textContent = title;
    withIcon($("#panelTitle"), icon);
    notice("");
    body.replaceChildren();
    if (!panel.open) panel.showModal();
    panel.scrollTop = 0;
  }
  function field(parent, label, value, type = "text", max = 80, icon) {
    const wrap = el("label"),
      input = el("input");
    wrap.append(icon ? withIcon(el("span", label), icon) : label);
    input.type = type;
    if (type === "checkbox") input.checked = !!value;
    else {
      input.value = value ?? "";
      input.required = true;
      input.maxLength = max;
      if (type === "number") {
        input.min = "0";
        input.max = "999999999";
      }
    }
    wrap.append(input);
    parent.append(wrap);
    return input;
  }
  const nav = $("#mainNav");
  const menuId = (node) => node.dataset.menuKey || node.hash || node.id;
  const menuItems = new Map([...nav.children].map((node) => [menuId(node), node]));
  function applyMenu(stored = profile?.menu) {
    const order = Array.isArray(stored) ? stored.filter((id) => menuItems.has(id)) : [];
    for (const id of new Set([...order, ...menuItems.keys()])) nav.append(menuItems.get(id));
  }
  function saveMenu(order) {
    if (auth && !persist({ ...profile, menu: order })) {
      if (!panel.open) $("#alert").textContent = "메뉴 순서를 저장하지 못했어요.";
      return false;
    }
    applyMenu(order);
    return true;
  }
  const cancelMenuDrag = installMenuDrag(nav, (items) => saveMenu(items.map(menuId)));
  function editMenu() {
    const icon = $("#editMenu svg").cloneNode(true);
    open("메뉴 순서 변경");
    $("#panelTitle").prepend(icon);
    const list = el("div");
    list.className = "menu-order";
    const order = [...nav.children].map(menuId);
    function draw() {
      list.replaceChildren();
      order.forEach((id, i) => {
        const line = el("div");
        const name = menuItems.get(id).textContent.trim();
        line.append(menuItems.get(id).querySelector("img, svg").cloneNode(true), el("b", name));
        for (const step of [-1, 1]) {
          const target = i + step;
          const move = action(step < 0 ? "↑" : "↓", () => {
            [order[i], order[target]] = [order[target], order[i]];
            draw();
            const buttons = list.children[target].querySelectorAll("button");
            const preferred = buttons[step < 0 ? 0 : 1];
            (preferred.disabled ? list.children[target].querySelector("button:enabled") : preferred).focus();
            notice(name + " · " + (target + 1) + "번째");
          });
          move.setAttribute("aria-label", name + (step < 0 ? " 위로" : " 아래로"));
          move.disabled = target < 0 || target >= order.length;
          line.append(move);
        }
        list.append(line);
      });
    }
    draw();
    body.append(list, el("small", auth
      ? "이 브라우저에서 계정별로 저장돼요."
      : "로그인 전에는 현재 화면에서만 순서가 유지돼요."),
      action("기본 순서로", () => {
        order.splice(0, order.length, ...menuItems.keys());
        draw();
        notice("");
      }),
      action("순서 저장", () => {
        if (saveMenu(order)) panel.close();
      }));
    list.querySelector("button:enabled").focus();
  }

  function showName() {
    const name = profile?.name?.trim();
    $("#nickname").textContent = name || "초보 홈토리";
    $("#welcome h2").textContent =
      (name ? name.replace(/님$/, "") + "님, " : "") + "무엇을 도와드릴까요?";
  }
  function persist(next) {
    if (!key) return false;
    try {
      localStorage.setItem(key, JSON.stringify(next));
      profile = next;
      showName();
      return true;
    } catch {
      notice(
        "이 브라우저에 저장할 수 없어요. 저장 공간과 권한을 확인해 주세요.",
      );
      return false;
    }
  }
  async function connect(session) {
    cancelMenuDrag();
    nav.classList.toggle("sortable", !session);
    key = profile = null;
    applyMenu();
    closeOverlay();
    panel.close();
    body.replaceChildren();
    showName();
    if (!session) return;
    const id = epoch;
    try {
      const account = await api("/me");
      if (epoch !== id || !account?.user_id) return;
      loadHistory(account.user_id, id);
      key = "chagok.home.v1." + account.user_id;
      try {
        profile = JSON.parse(localStorage.getItem(key)) || {};
      } catch {
        profile = {};
      }
      profile.name = account.display_name ?? profile.name ?? "";
      showName();
      applyMenu();
      nav.classList.add("sortable");
      if (
        !profile.seen &&
        !document.querySelector("dialog:modal") &&
        !busy &&
        !$("#question").value &&
        current === "home"
      )
        intro();
    } catch {
      if (id === epoch)
        $("#alert").textContent = "이 기기의 설정을 열지 못했어요.";
    }
  }
  function intro() {
    open("처음 안내");
    if (profile && !profile.seen) persist({ ...profile, seen: true });
    body.append(
      el(
        "p",
        "안녕하세요, 토리예요! ‘우유 두 팩 샀어’처럼 말하면 수량을 확인한 뒤 냉장노트에 담을 수 있어요.",
      ),
      el(
        "p",
        "대화에서 알려 준 음식 취향과 가전은 계정에 저장해 다음 대화에서 AI가 참고해요. ‘기억 보여줘’로 확인하거나 ‘오븐 기억 지워줘’처럼 지울 수 있어요.",
      ),
    );
    body.append(action("설정 열기", settings));
  }
  function settingsPage(title) {
    open(title, "MenuSettings", true);
    const back = action("설정으로 돌아가기", settings);
    body.append(back);
    back.focus();
  }
  function displayNameForm() {
    const id = epoch;
    const form = el("form");
    form.className = "display-name";
    const input = field(form, "표시 이름", profile?.name, "text", 16);
    input.required = false;
    input.autocomplete = "off";
    input.placeholder = "초보 홈토리";
    const save = el("button", "이름 저장");
    save.type = "submit";
    save.disabled = true;
    const hint = el("small", "최대 16자 · 비우고 저장하면 기본 이름으로 돌아가요.");
    hint.setAttribute("role", "status");
    form.append(save, hint);
    input.oninput = () => {
      save.disabled = input.value.trim() === (profile?.name || "");
      hint.textContent = input.value.trim()
        ? "메뉴와 새 채팅 인사말에 표시돼요."
        : "저장하면 ‘초보 홈토리’로 돌아가요.";
    };
    form.onsubmit = async event => {
      event.preventDefault();
      if (save.disabled || id !== epoch) return;
      input.disabled = save.disabled = true;
      hint.textContent = "저장 중…";
      try {
        const result = await api("/web/display-name", { name: input.value.trim() });
        if (id !== epoch || !result) return;
        profile = { ...profile, name: result.display_name };
        showName();
        input.value = profile.name;
        hint.textContent = "이름을 저장했어요.";
      } catch {
        hint.textContent = "이름을 저장하지 못했어요. 다시 시도해 주세요.";
        save.disabled = false;
      } finally {
        input.disabled = false;
      }
    };
    body.append(form);
  }
  function equipmentSettings() {
    settingsPage("마이 설정");
    displayNameForm();
    body.append(el("h3", "우리 집 가전·조리도구"));
    const account = epoch, area = el("section"), status = el("small");
    area.className = "equipment";
    area.setAttribute("aria-label", "보유 상태");
    status.setAttribute("role", "status");
    const submit = action("저장하기", save);
    submit.className = "equipment-save";
    submit.disabled = true;
    body.append(area, status, submit);
    const active = () => account === epoch && area.isConnected && panel.open;
    let changes = [];
    async function load() {
      area.replaceChildren(el("small", "계정에서 불러오는 중…"));
      status.textContent = "";
      submit.disabled = true;
      try {
        const data = await api("/web/equipment");
        if (active()) render(data);
      } catch {
        if (active()) area.replaceChildren(el("p", "가전과 기억을 불러오지 못했어요."), action("다시 불러오기", load));
      }
    }
    function render({ facts, groups, limit }) {
      const names = new Set(Object.values(groups).flat());
      const variants = {
        쿡탑: ["가스레인지", "전기레인지", "인덕션"],
        세탁기: ["드럼세탁기", "통돌이세탁기"],
        밥솥: ["전기밥솥"],
      };
      const hidden = new Set(["냄비", "찜기", "프라이팬", ...Object.values(variants).flat()]);
      const keys = name => [name, ...(variants[name] || [])];
      const other = Object.entries(facts).filter(([key]) => !names.has(key));
      const draft = new Map();
      const scroll = area.scrollTop;
      function refresh() {
        changes = [];
        let count = Object.keys(facts).length;
        for (const [name, state] of draft) {
          // Check every legacy type together so another device's edit cannot be lost.
          for (const key of keys(name)) {
            const previous = facts[key] || null;
            const next = key === name ? state : null;
            changes.push({ name: key, previous, state: next });
            count += Number(!!next) - Number(!!previous);
          }
        }
        submit.disabled = !changes.length || count > limit;
        status.textContent = count > limit
          ? "기억 한도 " + limit + "개를 넘었어요. 선택을 줄이거나 기존 항목을 초기화해 주세요."
          : draft.size ? draft.size + "개 변경 · 저장하기를 누르면 계정에 반영돼요."
          : "보유한 항목을 선택해 주세요.";
      }
      area.replaceChildren();
      const resets = el("details");
      resets.append(el("summary", "보유 기록 초기화"));
      for (const label of Object.keys(groups).sort().reverse()) {
        const grid = el("div");
        grid.className = "equipment-grid";
        area.append(el("h3", label), grid);
        for (const name of groups[label]) {
          if (hidden.has(name)) continue;
          const states = keys(name).map(key => facts[key]);
          const previous = states.includes("있음") ? "있음" : states.includes("없음") ? "없음" : null;
          let value = previous;
          const title = name === "쿡탑" ? "가스레인지·전기레인지·인덕션" : name;
          const tile = action(title, () => {
            const next = value === "있음" ? "없음" : "있음";
            update(!previous && next === "없음" ? null : next);
          });
          if (name === "쿡탑") tile.className = "range-tile";
          const reset = previous && action(title, () => update(value === null ? previous : null));
          if (reset) resets.append(reset);
          function update(next) {
            value = next;
            tile.setAttribute("aria-pressed", String(value === "있음"));
            if (reset) reset.textContent = title + (value === null ? " 초기화 취소" : " 초기화");
            if (value === previous) draft.delete(name);
            else draft.set(name, value);
            refresh();
          }
          update(previous);
          grid.append(tile);
        }
      }
      if (resets.childElementCount > 1) area.append(resets);
      if (other.length) area.append(el("h3", "토리가 기억한 내용"), el("p", other.map(pair => pair.join(" ")).join(" · ")));
      area.scrollTop = scroll;
    }
    async function save() {
      if (submit.disabled || !changes.length || !active()) return;
      submit.disabled = true;
      for (const button of area.querySelectorAll("button")) button.disabled = true;
      status.textContent = "저장 중…";
      try {
        const data = await api("/web/equipment/batch", { changes });
        if (!active()) return;
        render(data);
        status.textContent = "저장했어요.";
      } catch (error) {
        if (!active()) return;
        if (error.status === 409) {
          status.replaceChildren(el("span", "다른 곳에서 변경됐어요. "),
            action("최신 상태 다시 불러오기", load));
          return;
        }
        for (const button of area.querySelectorAll("button")) button.disabled = false;
        submit.disabled = false;
        status.textContent = "저장하지 못했어요. 선택을 확인하고 다시 시도해 주세요.";
      }
    }
    load();
  }
  function settings() {
    open("설정", "MenuSettings", true);
    if (auth) body.append(action("마이 설정", equipmentSettings));
    body.append(action("처음 안내 다시 보기", intro));
    body.append(withIcon(action("고객센터", help), "MenuInfo"));
    if (!auth || profile) {
      body.append($("#menuSettings").content.cloneNode(true));
      $("#editMenu").onclick = editMenu;
    }
    if (auth) {
      const signOut = withIcon(action("로그아웃", logout), "MenuLogout");
      signOut.classList.add("sign-out");
      body.append(signOut);
    } else {
      body.append(action("로그인", () => { panel.close(); requireUser(); }));
    }
    const status = el("small", "서버 연결 확인 중…");
    body.append(status);
    function checkHealth() {
      status.textContent = "서버 연결 확인 중…";
      fetch("/health", { cache: "no-store", signal: AbortSignal.timeout(10000) })
      .then(async (response) => {
        if (!response.ok || (await response.json()).status !== "ok") throw Error();
        status.textContent = "서버 연결됨";
      })
      .catch(() => {
        status.replaceChildren("서버 연결을 확인하지 못했어요. ", action("다시 확인", checkHealth));
      });
    }
    checkHealth();
    if (profile && !profile.seen) persist({ ...profile, seen: true });
  }
  function help() {
    open("고객센터", "MenuInfo");
    body.append(action("설정으로 돌아가기", settings), el("h3", "자주 묻는 질문"));
    for (const [question, answer] of [
      ["음성으로 재료를 추가하려면요?", "홈에서 음성 입력을 누르고 ‘우유 한 팩 샀어’처럼 말하세요. 입력한 문장을 보낸 뒤 품목과 수량을 확인하고 저장하세요."],
      ["마이크가 작동하지 않아요", "브라우저의 사이트 설정에서 홈토리의 마이크 권한을 확인하세요. 음성 인식을 지원하는 브라우저에서만 음성 입력이 보여요."],
      ["토리로그가 사라지면 재고도 사라지나요?", "토리로그와 장부는 따로 저장돼요. 로그아웃한 뒤 같은 계정으로 로그인하면 웹 대화와 장부를 다시 볼 수 있어요."],
      ["로그인이나 연결이 안 돼요", "설정에서 서버 연결 상태를 확인하세요. 계정 문제가 계속되면 계정을 발급한 팀 관리자에게 문의하세요."],
    ]) {
      const entry = el("details");
      entry.append(el("summary", question), el("p", answer));
      body.append(entry);
    }
  }
  function journalEntry(card, text) {
    const category = {
      inventory: "냉장고", confirmation: "냉장고", checklist: "냉장고",
      meal_selection: "식사", recipe: "식사", budget: "지출", receipt: "지출",
    }[card.type] || "생활";
    return {
      category,
      question: text,
      answer: [
        card.message,
        ...(card.data.options || []).map((x) => x.label),
      ].join("\n"),
    };
  }
  function historyView(filter = "전체") {
    closeOverlay();
    if (!requireUser()) return;
    open("토리로그", "DiaryChat");
    const tabs = el("div");
    tabs.className = "filters";
    const filters = { 전체: null, 냉장고: "DiaryFridge", 식사: "Meal", 지출: "Wallet", 생활: "MenuHome" };
    for (const [label, icon] of Object.entries(filters)) {
      const btn = action(label, () => historyView(label));
      btn.setAttribute("aria-pressed", String(filter === label));
      tabs.append(withIcon(btn, icon));
    }
    body.append(
      tabs,
      el(
        "small",
        "최근 대화방 100개를 저장해요. 100개를 넘으면 마지막 대화가 가장 오래된 방부터 삭제돼요. 냉장노트와 대화 기억은 유지돼요.",
      ),
    );
    const list = el("div");
    const more = action("이전 문답 더 보기", load);
    body.append(list, more);
    let before;
    const id = epoch;
    async function load() {
      more.disabled = true;
      more.textContent = "불러오는 중…";
      try {
        do {
          const page = await api("/web/history" + (before ? "?before=" + before : ""));
          if (id !== epoch || !list.isConnected || !panel.open) return;
          before = page.before;
          for (const row of page.turns.reverse()) {
            const item = journalEntry(row.card, row.question);
            if (filter !== "전체" && item.category !== filter) continue;
            const details = el("details");
            details.append(
              el("summary", item.category + " · " + item.question),
              el("p", item.answer),
            );
            list.append(details);
          }
        } while (before && !list.children.length);
        if (!list.children.length) list.append(el("p", "아직 이 주제로 나눈 이야기가 없어요."));
        more.hidden = !before;
        more.textContent = "이전 문답 더 보기";
      } catch {
        more.textContent = "대화를 다시 불러오기";
      } finally {
        more.disabled = false;
      }
    }
    load();
  }
  async function commit(form, path, payload, finished) {
    if (saving) return;
    const id = epoch;
    saving = true;
    $("#exitPanel").disabled = true;
    for (const input of form.elements) input.disabled = true;
    notice("저장하고 있어요…");
    try {
      const ok = await api(path, payload);
      if (id !== epoch) return;
      if (!ok) throw Error("저장 결과를 확인할 수 없어요.");
      finished();
      panel.close();
      await render();
    } catch (e) {
      if (id === epoch)
        notice(
          e.status === 409
            ? "내역이 바뀌었어요. 닫고 최신 내역을 다시 열어 주세요."
            : e.message,
        );
    } finally {
      saving = false;
      $("#exitPanel").disabled = false;
      for (const input of form.elements) input.disabled = false;
    }
  }
  function editBudget(data) {
    if (!requireUser()) return;
    open("예산 설정", "Wallet");
    const form = el("form");
    const fields = [];
    for (const [key, label, spent] of [
      ["monthly", "이번 달 예산", data.total],
      ["weekly", "이번 주 예산", data.week_total],
    ]) {
      const input = field(form, label + " (원)", data.budgets[key], "text", 11, periodIcons[key]);
      input.inputMode = "numeric";
      input.required = false;
      input.placeholder = "미설정";
      const steps = el("div");
      steps.className = "budget-steps";
      steps.setAttribute("role", "group");
      steps.setAttribute("aria-label", label + " 더하기");
      const increments = [100000, 50000, 10000].map((delta) => {
        const button = action("+" + budgetInWords(delta), () => {
          const amount = calculate()[key] ?? 0;
          if (button.disabled) return;
          input.value = String(amount + delta);
          calculate();
        });
        button.type = "button";
        steps.append(button);
        return { button, delta };
      });
      const words = el("strong");
      words.className = "budget-words";
      words.setAttribute("aria-live", "polite");
      const preview = el("output");
      preview.setAttribute("aria-live", "polite");
      form.append(steps, words, preview);
      fields.push({ key, input, spent, preview, words, increments });
    }
    function calculate() {
      const values = { as_of: data.end };
      for (const { key, input, spent, preview, words, increments } of fields) {
        const raw = input.value.trim();
        const valid = !raw || /^(?:[0-9]{1,9}|[0-9]{1,3}(?:,[0-9]{3}){1,2})$/.test(raw);
        const amount = raw ? Number(raw.replaceAll(",", "")) : null;
        const error = valid ? "" : "0부터 999,999,999까지 원 단위로 입력해 주세요.";
        input.setCustomValidity(error);
        words.textContent = valid ? budgetInWords(amount) : "";
        for (const { button, delta } of increments) {
          button.disabled = !valid || (amount ?? 0) + delta > 999999999;
        }
        preview.textContent = error || "지출 " + won(spent) + " · " + balanceText(amount, spent);
        preview.className = !valid || (amount != null && spent > amount) ? "over" : "";
        values[key] = amount;
      }
      return values;
    }
    form.oninput = calculate;
    calculate();
    form.append(
      el("small", "식비를 포함한 전체 지출 기준이에요. 월 예산은 매월 1일, 주 예산은 월요일에 새로 시작해요. 비워서 저장하면 해당 예산이 해제돼요."),
      el("button", "예산 저장"),
    );
    form.onsubmit = (event) => {
      event.preventDefault();
      const values = calculate();
      if (form.reportValidity()) commit(form, "/web/budgets", values, () => {}).then(calculate);
    };
    body.append(form);
  }

  function expenseRow(x) {
    const entry = row(
      x.merchant || "구매",
      [x.day, x.items].filter(Boolean).join(" · "),
      won(x.total),
    );
    if (auth && x.day) entry.append(action("수정", () => editExpense(x)));
    return entry;
  }
  async function editExpense(x) {
    open("지출 수정", "Bag");
    const loading = el("p", "결제 내역을 불러오고 있어요…");
    body.append(loading);
    try {
      const rows = await api("/expenses/period", {
        first_day: x.day,
        last_day: x.day,
      });
      if (!loading.isConnected || !panel.open) return;
      const matches = rows.filter(
        (record) =>
          record.merchant === x.merchant &&
          record.lines.reduce((total, line) => total + line.amount, 0) ===
            x.total,
      );
      if (!matches.length)
        throw Error("이 내역이 바뀌었어요. 목록에서 새로 확인해 주세요.");
      if (matches.length > 1) {
        loading.textContent =
          "같은 날 같은 금액을 결제했어요. 수정할 내역을 골라 주세요.";
        for (const record of matches)
          body.append(
            action(
              record.lines.map((l) => l.name + " " + won(l.amount)).join(" · "),
              () => expenseForm(record),
            ),
          );
      } else expenseForm(matches[0]);
    } catch (e) {
      if (loading.isConnected) loading.textContent = e.message;
    }
  }
  function expenseForm(item) {
    const form = el("form");
    const merchant = field(form, "상호", item.merchant, "text", 60),
      day = field(form, "결제일", item.day, "date");
    const fixed = field(form, "고정지출", item.fixed, "checkbox");
    const lines = item.lines.map((line) => {
      const group = el("fieldset");
      form.append(group);
      return {
        id: line.id,
        name: field(group, "품목명", line.name),
        amount: field(group, "금액 (원)", line.amount, "number"),
        food: field(group, "식비에 포함", line.food, "checkbox"),
      };
    });
    const total = el("strong");
    form.oninput = () =>
      (total.textContent =
        "합계 " +
        won(lines.reduce((sum, line) => sum + Number(line.amount.value), 0)));
    form.oninput();
    form.append(
      total,
      el("small", "냉장노트의 재고는 바뀌지 않아요."),
      el("button", "수정 내용 저장"),
    );
    form.onsubmit = (e) => {
      e.preventDefault();
      const payload = {
        ...item,
        merchant: merchant.value.trim(),
        day: day.value,
        fixed: fixed.checked,
        lines: lines.map((l) => ({
          id: l.id,
          name: l.name.value.trim(),
          amount: l.amount.valueAsNumber,
          food: l.food.checked,
        })),
      };
      if (!payload.merchant || payload.lines.some((l) => !l.name))
        return notice("상호와 품목명을 입력해 주세요.");
      const renamed = payload.lines.some(
        (l, i) => l.name !== item.lines[i].name,
      );
      commit(
        form,
        renamed ? "/expenses/revise" : "/expenses/edit",
        payload,
        () => {},
      );
    };
    body.replaceChildren(form);
  }
  function stockReview(changes, bubble) {
    for (const item of changes)
      bubble.append(
        el(
          "p",
          item.name +
            " · " +
            (item.quantity ?? "수량 확인") +
            (item.unit || "") +
            " " +
            (item.kind === "use" ? "사용" : "추가"),
        ),
      );
    const request_id = crypto.randomUUID();
    const uses = changes.some((x) => x.kind === "use");
    const button = action("수량 확인 및 수정", async () => {
      if (hasPendingStock()) return alert("재고 수정이 끝난 뒤 다시 열어 주세요.");
      open(uses ? "재료 사용량 확인" : "냉장노트에 추가");
      const form = el("form");
      body.append(form);
      let groups = [];
      if (uses) {
        notice("보유량을 확인하고 있어요…");
        try {
          const home = await api("/web/home?short=false");
          if (!home || !form.isConnected) return;
          groups = pantryGroups(home.stock.filter((x) => x.id && x.revision &&
            x.unit !== "보유분" && x.unit_hint == null && x.quantity > 0));
          notice("");
          if (!groups.length) {
            notice("먼저 냉장노트에서 재료와 단위를 확인해 주세요.");
            return;
          }
        } catch (error) {
          if (form.isConnected) notice(error.message);
          return;
        }
        form.append(el("p", "같은 단위의 재료는 먼저 구매한 순서대로 차감해요."));
      }
      const lines = changes.map((x) => {
        const fieldset = el("fieldset");
        fieldset.append(el("legend", x.kind === "use" ? x.name + " 사용" : "재료 추가"));
        form.append(fieldset);
        const quantity = field(fieldset, "수량", x.quantity, "number");
        quantity.min = "0.001";
        quantity.max = "999999";
        quantity.step = "0.001";
        if (x.kind === "add") {
          const name = field(fieldset, "재료명", x.name, "text", 60);
          const unit = field(fieldset, "단위", x.unit, "text", 20);
          const location = field(fieldset, "보관 장소", x.location || "냉장고", "text", 30);
          return { name, unit, location, quantity };
        }
        const label = el("label", "사용할 재료");
        const select = el("select");
        select.required = true;
        select.add(new Option("재료와 단위를 선택하세요", ""));
        for (const [i, g] of groups.entries()) {
          const unit = g.lots[0].unit;
          select.add(new Option(g.name + " · " + g.amount / 1000 + unit + " 보유", String(i)));
          if (g.name === foodName(x.name) && unit === x.unit) select.value = String(i);
        }
        label.append(select);
        fieldset.prepend(label);
        const balance = el("small");
        fieldset.append(balance);
        return { select, quantity, balance };
      });
      const save = el("button", "확인 후 저장");
      form.append(save);
      function preview() {
        const picked = new Set();
        const items = [];
        const changes = [];
        let valid = true;
        for (const line of lines) {
          const quantity = line.quantity.valueAsNumber;
          if (!line.select) {
            const name = line.name.value.trim(), unit = line.unit.value.trim();
            items.push({ kind: "add", name, quantity, unit, location: line.location.value.trim() });
            changes.push(name + " +" + quantity + unit);
            if (!name || !unit) valid = false;
            continue;
          }
          const group = groups[line.select.value];
          const portions = allocateUsage(group, quantity);
          const duplicate = picked.has(group);
          line.balance.textContent = "";
          if (!portions || duplicate) {
            valid = false;
            if (group) line.balance.textContent = duplicate ? "같은 재료가 두 번 선택됐어요." : "보유량 안에서 수량을 입력해 주세요.";
            continue;
          }
          picked.add(group);
          items.push(...portions);
          const unit = group.lots[0].unit;
          const left = (group.amount - Math.round(quantity * 1000)) / 1000;
          changes.push(group.name + " −" + quantity + unit + " · 남은 양 " + left + unit);
          line.balance.textContent = "사용 후 " + left + unit + " 남아요. " +
            portions.map((p) => {
              const lot = group.lots.find((x) => x.id === p.lot);
              return [lot.purchased_at, lotLabel(lot), p.quantity + unit].filter(Boolean).join(" · ");
            }).join(" / ");
        }
        if (items.length > 30) notice("한 번에 구매분 30건까지 저장할 수 있어요.");
        else notice("");
        save.disabled = !valid || items.length > 30 || !form.checkValidity();
        return { items, changes };
      }
      form.oninput = preview;
      form.onchange = preview;
      preview();
      form.onsubmit = (e) => {
        e.preventDefault();
        const plan = preview();
        if (save.disabled) return;
        commit(form, "/food/batch", { request_id, items: plan.items }, () => {
          bubble.textContent = "냉장노트에 저장했어요.\n" + plan.changes.join("\n");
          if (activeThread?.pending?.owner === bubble) showChoices();
        });
      };
    });
    return button;
  }
  const wide = matchMedia("(min-width: 800px)");
  function closeOverlay() {
    if (drawer.matches(":modal")) drawer.close();
  }
  function syncMenu() {
    if (!drawer.open) cancelMenuDrag();
    $("#openMenu").setAttribute("aria-expanded", String(drawer.open));
  }
  function layoutMenu() {
    if (drawer.open) drawer.close();
    if (wide.matches) drawer.show();
    syncMenu();
  }
  wide.addEventListener("change", layoutMenu);
  layoutMenu();
  $("#openMenu").onclick = () => {
    if (wide.matches) drawer.show();
    else drawer.showModal();
    drawer.scrollTop = 0;
    syncMenu();
  };
  drawer.onclose = syncMenu;
  $("#exitDrawer").onclick = () => {
    drawer.close();
    $("#openMenu").focus();
  };
  drawer.onclick = (e) => {
    if (e.target.closest("a") ||
        (e.target === drawer && e.clientX >= drawer.getBoundingClientRect().right))
      closeOverlay();
  };
  $("#exitPanel").onclick = () => panel.close();
  panel.oncancel = (e) => {
    if (saving) e.preventDefault();
  };
  $("#settingsOpen").onclick = settings;
  $("#journalMenu").onclick = () => historyView();
  const Speech = window.SpeechRecognition || window.webkitSpeechRecognition;
  if (Speech) {
    const mic = $("#mic");
    mic.hidden = false;
    mic.onclick = () => {
      if (!requireUser() || busy) return;
      if (active) {
        active.stop();
        return;
      }
      const currentEpoch = epoch;
      const voice = new Speech();
      voice.lang = "ko-KR";
      voice.onresult = (e) => {
        if (epoch !== currentEpoch || voice !== active) return;
        const words = e.results[0][0].transcript;
        const field = $("#question");
        field.value = [field.value, words].filter(Boolean).join(" ");
        resizeQuestion();
        field.focus();
      };
      voice.onerror = () => {
        if (voice === active)
          $("#alert").textContent =
            "목소리를 듣지 못했어요. 다시 말하거나 글로 입력해 주세요.";
      };
      voice.onend = () => {
        if (active === voice) stop();
      };
      try {
        active = voice;
        voice.start();
        mic.setAttribute("aria-pressed", "true");
        mic.setAttribute("aria-label", "듣기 중지");
      } catch {
        stop();
      }
    };
    let active;
    function stop() {
      const old = active;
      active = null;
      old?.abort();
      mic.setAttribute("aria-pressed", "false");
      mic.setAttribute("aria-label", "음성 입력");
    }
    mic.title = "브라우저 음성 인식으로 입력합니다. 확인 후 보내 주세요.";
    $("#reset").addEventListener("click", stop);
    $("#newChat").addEventListener("click", stop);
    window.addEventListener("accountchange", stop);
    window.addEventListener("hashchange", stop);
    $("#ask").addEventListener("submit", stop);
  }
  return { closeOverlay, connect, editBudget, editExpense, expenseRow, stockReview };
})();
