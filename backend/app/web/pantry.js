"use strict";

// Match the iOS display key. The original lot name and unit must go back to the DB.
function foodName(value) {
  const clean = value.trim();
  return clean === "달걀" ? "계란" : clean;
}
function pantryGroups(stock) {
  const groups = new Map();
  for (const item of stock) {
    const name = foodName(item.name);
    const key = JSON.stringify([name, item.unit, item.unit_hint ?? null]);
    if (!groups.has(key)) groups.set(key, { name, lots: [], amount: 0 });
    const group = groups.get(key);
    group.lots.push(item);
    group.amount += Math.round(item.quantity * 1000);
  }
  for (const group of groups.values()) {
    // food_home sends recent registrations first. Keep same-day lots FIFO too.
    group.lots.reverse().sort((a, b) =>
      (a.purchased_at || "9999").localeCompare(b.purchased_at || "9999"));
  }
  return [...groups.values()];
}
function lotLabel(item) {
  const hint = item.check_date
    ? (item.expiry_type === "check" ? "확인 " : item.estimated ? "추정 " : "기한 ") + item.check_date
    : "";
  return [item.location, hint].filter(Boolean).join(" · ");
}
function displayUnit(item) {
  if (item.unit_hint == null) return item.unit;
  return item.unit_hint ? item.unit_hint + " (추정)" : " (단위 미확인)";
}
// Combine display rows only. Consumption and edits still use the original units and lots.
function pantryDisplay(stock) {
  const rows = new Map();
  for (const group of pantryGroups(stock)) {
    const name = group.name.replace(/\s*\d+(?:\.\d+)?\s*(?:kg|g|ml|l|그램|리터)$/i, "").trim() || group.name;
    const key = name.replace(/\s/g, "").toLowerCase();
    if (!rows.has(key)) rows.set(key, { name, lots: [], values: [] });
    const display = rows.get(key);
    const item = group.lots[0];
    const amount = item.unit === "보유분" ? "보유" : (group.amount / 1000).toLocaleString("ko-KR") + displayUnit(item);
    const size = group.name.slice(name.length).trim();
    display.values.push([size, amount].filter(Boolean).join(" "));
    display.lots.push(...group.lots);
  }
  const order = new Map(stock.map((lot, i) => [lot, i]));
  for (const display of rows.values())
    display.lots.sort((a, b) => (a.purchased_at || "9999").localeCompare(b.purchased_at || "9999") || order.get(b) - order.get(a));
  return [...rows.values()];
}
function pantryRow({ name, lots, values }) {
  const first = lots[0];
  const value = values.join(" · ");
  const locations = new Set(lots.map((lot) => lot.location));
  const info = locations.size > 1
    ? [locations.size + "곳에 보관", lotLabel({ ...first, location: "" })].filter(Boolean).join(" · ")
    : lotLabel(first);
  const entry = row(name, info, value, true);
  if (lots.length === 1) {
    if (auth && first.id && first.revision) bindStock(entry, first);
    return { entry, container: entry };
  }
  const parts = el("div");
  parts.className = "purchase-lots";
  parts.hidden = true;
  for (const lot of lots) {
    const line = row(lot.purchased_at ? lot.purchased_at + " 구매" : "구매일 미입력",
      [lot.name !== name ? lot.name : "", lotLabel(lot)].filter(Boolean).join(" · "),
      lot.unit === "보유분" ? "보유" : lot.quantity + displayUnit(lot));
    if (auth && lot.id && lot.revision) bindStock(line, lot);
    parts.append(line);
  }
  const toggle = action(lots.length + "건 보기", () => {
    parts.hidden = !parts.hidden;
    toggle.textContent = parts.hidden ? lots.length + "건 보기" : "접기";
    toggle.setAttribute("aria-expanded", String(!parts.hidden));
  });
  toggle.className = "soft";
  toggle.setAttribute("aria-expanded", "false");
  toggle.setAttribute("aria-label", name + " 구매별 수량과 날짜");
  entry.append(toggle);
  const block = el("div");
  block.append(entry, parts);
  return { entry, container: block };
}

// Work in thousandths to match the batch API. Never infer an unknown unit.
function allocateUsage(group, quantity) {
  if (!group || !Number.isFinite(quantity) || quantity <= 0) return null;
  let remaining = Math.round(quantity * 1000);
  if (remaining / 1000 !== quantity || remaining > group.amount) return null;
  const result = [];
  for (const lot of group.lots) {
    const units = Math.min(remaining, Math.round(lot.quantity * 1000));
    if (!units) continue;
    result.push({ kind: "use", name: lot.name, unit: lot.unit,
      quantity: units / 1000, expected: lot.quantity, lot: lot.id,
      revision: lot.revision, location: lot.location || "" });
    remaining -= units;
    if (!remaining) break;
  }
  return remaining ? null : result;
}

async function loadRestock(id) {
  const root = $("#restock");
  const live = () => id === version && current === "fridge" && auth;
  const message = el("small");
  function control(name, title, choice) {
    const button = action(title, async () => {
      if (!live()) return;
      const buttons = root.querySelectorAll("button");
      buttons.forEach((item) => { item.disabled = true; });
      try {
        await api("/food/restock", { name, action: choice });
        if (live()) await loadRestock(id);
      } catch (e) {
        if (!live()) return;
        message.textContent = e.status === 409 ? "목록 공간이 부족해요. 기존 항목을 정리해 주세요." : e.message;
        buttons.forEach((item) => { item.disabled = false; });
      }
    });
    button.className = choice === "list" ? "soft" : "plain-action";
    button.setAttribute("aria-label", name + " " + title);
    if (choice === "later") button.title = "7일 동안 추천을 쉬어요";
    return button;
  }
  function saved(name, title) {
    const line = el("div");
    line.className = "saved-item";
    line.append(el("span", name), control(name, title, "remove"));
    return line;
  }
  try {
    const data = await api("/food/restock");
    if (!live() || !data) return;
    root.replaceChildren(withIcon(el("h2", "토리의 장보기 예보"), "Bag"));
    if (data.shopping.length) {
      root.append(el("h3", "장보기 목록"));
      for (const name of data.shopping) root.append(saved(name, "목록에서 빼기"));
    }
    if (data.suggestions.length) {
      root.append(el("h3", "슬슬 살 때예요"));
      for (const { name, reason } of data.suggestions) {
        const line = el("div");
        const info = el("div");
        const choices = el("div");
        line.className = "suggestion";
        info.append(el("b", name), el("small", reason));
        choices.append(control(name, "장보기 추가", "list"),
          control(name, "아직 있어요", "later"), control(name, "추천 안 받기", "mute"));
        line.append(info, choices);
        root.append(line);
      }
    } else if (!data.shopping.length) {
      root.append(el("small", "지금은 추천할 재료가 없어요. 세 번 이상 구매한 재료의 주기와 재고를 살펴봐요."));
    }
    if (data.hidden.length) {
      const details = el("details");
      details.append(el("summary", "보류한 재료 " + data.hidden.length + "개"));
      for (const name of data.hidden) details.append(saved(name, "다시 추천받기"));
      root.append(details);
    }
    root.append(message);
  } catch {
    if (!live()) return;
    root.replaceChildren(el("small", "장보기 예보를 불러오지 못했어요."),
      action("다시 시도", () => loadRestock(id)));
  }
  root.hidden = false;
}
