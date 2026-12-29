"use strict";
const household = (() => {
  const drawer = $("#drawer"),
    panel = $("#housePanel"),
    body = $("#panelContent");
  let key,
    profile,
    journal = [],
    saving = false;
  const defaults = [
    "공과금 계량기 사진 남기기",
    "집 상태와 하자 기록",
    "전입신고 일정 확인",
    "인터넷 설치 확인",
    "분리배출 장소 확인",
  ];
  const notice = (text) => ($("#panelNotice").textContent = text);
  function open(title) {
    drawer.close();
    $("#panelTitle").textContent = title;
    notice("");
    body.replaceChildren();
    if (!panel.open) panel.showModal();
    panel.scrollTop = 0;
  }
  function field(parent, label, value, type = "text", max = 80) {
    const wrap = el("label", label),
      input = el("input");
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
  function persist(next) {
    if (!key) return false;
    try {
      localStorage.setItem(key, JSON.stringify(next));
      profile = next;
      $("#nickname").textContent = profile.name || "차곡";
      return true;
    } catch {
      notice(
        "이 브라우저에 저장할 수 없어요. 저장 공간과 권한을 확인해 주세요.",
      );
      return false;
    }
  }
  async function connect(session) {
    key = profile = null;
    journal = [];
    drawer.close();
    panel.close();
    body.replaceChildren();
    $("#drawerAccount span").textContent = session ? "로그아웃" : "로그인";
    $("#nickname").textContent = "차곡";
    if (!session) return;
    const id = epoch;
    try {
      const account = await api("/me");
      if (epoch !== id || !account?.user_id) return;
      key = "chagok.home.v1." + account.user_id;
      profile = JSON.parse(localStorage.getItem(key)) || {
        name: "",
        items: defaults.map((title) => ({
          title,
          done: false,
          day: koreaDay(),
        })),
      };
      $("#nickname").textContent = profile.name || "차곡";
      if (
        !profile.seen &&
        !document.querySelector("dialog[open]") &&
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
    open("처음 안내와 설정");
    body.append(
      el(
        "p",
        "안녕하세요, 토리예요! ‘우유 두 팩 샀어’처럼 말하면 수량을 확인한 뒤 냉장노트에 담을 수 있어요.",
      ),
      el(
        "p",
        "살림지갑에서 결제 내역을 수정하고, 토리로그에서 대화를 주제별로 다시 볼 수 있어요.",
      ),
    );
    if (!auth) {
      body.append(
        action("로그인", () => {
          panel.close();
          requireUser();
        }),
      );
      return;
    }
    if (!profile) return notice("계정 정보를 불러온 뒤 다시 열어 주세요.");
    const name = field(body, "어떻게 불러 드릴까요?", profile.name, "text", 16);
    name.required = false;
    const save = () =>
      persist({ ...profile, name: name.value.trim(), seen: true });
    body.append(
      el("small", "이름과 체크리스트는 이 브라우저에 계정별로 저장돼요."),
      action("입주 체크리스트 열기", () => {
        if (save()) checklist();
      }),
      action("저장하고 홈으로", () => {
        if (save()) {
          panel.close();
          location.hash = "home";
        }
      }),
    );
  }
  function checklist() {
    drawer.close();
    if (!requireUser()) return;
    open("입주 체크리스트 · 생활 일정");
    if (!profile) return notice("계정 정보를 불러온 뒤 다시 열어 주세요.");
    function update(items) {
      if (persist({ ...profile, items })) checklist();
    }
    function edit(item, index) {
      open(index < 0 ? "할 일 추가" : "할 일 수정");
      const form = el("form"),
        name = field(form, "할 일", item.title),
        day = field(form, "날짜", item.day, "date");
      form.append(el("button", "저장"));
      form.onsubmit = (e) => {
        e.preventDefault();
        if (!name.value.trim()) return notice("할 일을 입력해 주세요.");
        const items = [...profile.items];
        items[index < 0 ? items.length : index] = {
          ...item,
          title: name.value.trim(),
          day: day.value,
        };
        update(items);
      };
      body.append(form, action("취소", checklist));
      if (index >= 0)
        body.append(
          action("항목 삭제", () => {
            if (confirm("이 항목을 삭제할까요?"))
              update(profile.items.filter((_, i) => i !== index));
          }),
        );
    }
    profile.items.forEach((item, i) => {
      const line = el("div");
      line.className = "row";
      const box = field(line, item.title, item.done, "checkbox");
      box.onchange = () => {
        if (
          !persist({
            ...profile,
            items: profile.items.map((x, j) =>
              i === j ? { ...x, done: box.checked, completedAt: box.checked ? koreaDay() : null } : x,
            ),
          })
        )
          box.checked = !box.checked;
      };
      line.append(
        el("small", item.day),
        action("수정", () => edit(item, i)),
      );
      body.append(line);
    });
    body.append(
      action("내 항목 추가", () =>
        edit({ title: "", day: koreaDay(), done: false }, -1),
      ),
    );
  }
  function topic(kind, text) {
    const known = {
      inventory: "냉장고",
      confirmation: "냉장고",
      recipe: "식사",
      delivery: "식사",
      meal_selection: "식사",
      budget: "지출",
      receipt: "지출",
      checklist: "생활",
      walk: "생활",
    };
    if (known[kind]) return known[kind];
    const q = text.replace(/\s/g, "");
    if (
      /식비|잔액|예산|지출|가계부|결제|가격|얼마|원썼|영수증|월세|카드값/.test(
        q,
      )
    )
      return "지출";
    if (
      /냉장고털기|레시피|메뉴|뭐먹|뭐해먹|배달|식사|요리|조리법|저녁|점심|아침|만들까|배고/.test(
        q,
      )
    )
      return "식사";
    if (/산책|청소|세탁|누수|일정|입주|정리|곰팡이/.test(q)) return "생활";
    if (
      /냉장|냉동|재고|재료|소비기한|유통기한|보관|남았|샀어|추가해|계란|달걀|우유|두부/.test(
        q,
      )
    )
      return "냉장고";
    if (
      historyRows.length > 1 &&
      /^(그럼|다른|그거|그건|그걸|더알려|다시|계속)/.test(q)
    )
      return journal.at(-1)?.category || "생활";
    return "생활";
  }
  function record(card, text) {
    const category = topic(card.type, text);
    journal.push({
      category,
      question: card.type === "walk" ? "산책 경로 추천" : text,
      answer: [
        card.message,
        ...(card.data.options || []).map((x) => x.label),
      ].join("\n"),
    });
  }
  function historyView(filter = "전체") {
    drawer.close();
    if (!requireUser()) return;
    open("토리로그");
    const tabs = el("div");
    tabs.className = "filters";
    for (const label of ["전체", "냉장고", "식사", "지출", "생활"]) {
      const btn = action(label, () => historyView(label));
      btn.setAttribute("aria-pressed", String(filter === label));
      tabs.append(btn);
    }
    body.append(
      tabs,
      el(
        "small",
        "이 탭에서 나눈 대화예요. 새로고침하거나 로그아웃하면 사라져요.",
      ),
    );
    const entries = journal.filter(
      (x) => filter === "전체" || x.category === filter,
    );
    if (!entries.length)
      body.append(el("p", "아직 이 주제로 나눈 이야기가 없어요."));
    for (const item of entries.reverse()) {
      const details = el("details");
      details.append(
        el("summary", item.category + " · " + item.question),
        el("p", item.answer),
      );
      body.append(details);
    }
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
    open("지출 수정");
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
        form.append(el("p", "같은 단위의 재료는 확인일이 가까운 구매분부터 사용해요."));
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
        });
      };
    });
    bubble.append(button);
  }
  $("#openMenu").onclick = () => drawer.showModal();
  $("#exitDrawer").onclick = () => drawer.close();
  drawer.onclick = (e) => {
    if (
      e.target.closest("a") ||
      e.clientX < drawer.getBoundingClientRect().left
    )
      drawer.close();
  };
  $("#exitPanel").onclick = () => panel.close();
  panel.oncancel = (e) => {
    if (saving) e.preventDefault();
  };
  $("#introOpen").onclick = intro;
  $("#moveOpen").onclick = checklist;
  $("#journalMenu").onclick = $("#journalOpen").onclick = () => historyView();
  $("#drawerAccount").onclick = () => {
    drawer.close();
    $("#account").click();
  };
  const Speech = window.SpeechRecognition || window.webkitSpeechRecognition;
  if (Speech) {
    const mic = action("음성 입력", () => {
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
        mic.textContent = "듣기 중지";
      } catch {
        stop();
      }
    });
    let active;
    function stop() {
      const old = active;
      active = null;
      old?.abort();
      mic.textContent = "음성 입력";
    }
    mic.type = "button";
    mic.title = "브라우저 음성 인식으로 입력합니다. 확인 후 보내 주세요.";
    $("#suggest").prepend(mic);
    window.addEventListener("accountchange", stop);
    window.addEventListener("hashchange", stop);
    $("#ask").addEventListener("submit", stop);
  }
  function schedule(card) {
    if (!profile) return card.message;
    const { lookup, start, end } = card.data;
    const rows = profile.items.filter((item) => !item.done && item.day);
    if (lookup === "bedding") {
      const bedding = profile.items.filter((x) => /이불|침구/.test(x.title) && /빨|세탁/.test(x.title));
      const last = bedding.filter((x) => x.done && x.completedAt).map((x) => x.completedAt).sort().at(-1);
      const next = bedding.filter((x) => !x.done && x.day).map((x) => x.day).sort()[0];
      return (last ? "최근 이불 세탁 완료일은 " + last + "이에요." : card.message) +
        (next ? "\n다음 세탁 일정은 " + next + "이에요." : "");
    }
    if (lookup === "week") {
      const due = rows.filter((x) => start <= x.day && x.day <= end)
        .sort((a,b) => a.day.localeCompare(b.day));
      return card.message + "\n입주 체크리스트 · 생활 일정\n" +
        (due.map((x) => x.day + " " + x.title).join("\n") || "남은 항목이 없어요.");
    }
    return card.message;
  }
  return { connect, expenseRow, record, stockReview, schedule };
})();
