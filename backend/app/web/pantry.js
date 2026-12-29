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
    group.lots.sort((a, b) =>
      (a.check_date || "9999").localeCompare(b.check_date || "9999") ||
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
function pantryRow({ name, lots, amount }) {
  const first = lots[0];
  const value = first.unit === "보유분" ? "보유" : (amount / 1000).toLocaleString("ko-KR") + displayUnit(first);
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
      lotLabel(lot), lot.unit === "보유분" ? "보유" : lot.quantity + displayUnit(lot));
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
