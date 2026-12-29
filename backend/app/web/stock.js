"use strict";
const stockQueue = new Map();
const editDialog = $("#edit"),
  editForm = $("#editForm"),
  fields = editForm.elements;
let editing = null;
function koreaDay(days = 0) {
  return new Date(Date.now() + 9 * 3600000 + days * 86400000)
    .toISOString()
    .slice(0, 10);
}
function hasPendingStock() {
  return [...stockQueue.values()].some((s) => s.writing || s.timer || s.retry);
}
function bindStock(entry, x) {
  const q = stockQueue.get(x.id);
  const btn = action(q?.error ? "저장 확인" : q ? "저장 중" : "수정", () =>
    openStock(x),
  );
  btn.className = "soft";
  btn.setAttribute("aria-label", x.name + " 수량과 날짜 수정");
  entry.append(btn);
  if (q)
    entry.querySelector(":scope > b").textContent =
      q.next.quantity + displayUnit({ ...x, unit: q.next.unit });
}
function stockValues(x) {
  return {
    quantity: x.quantity,
    unit: x.unit,
    purchased_at: x.purchased_at || null,
    opened_at: x.opened_at || null,
    expiry_date: x.expiry_date || null,
  };
}
function openStock(x) {
  const state = stockQueue.get(x.id) || {
    base: x,
    next: stockValues(x),
    epoch,
  };
  editing = state;
  $("#editTitle").textContent = x.name;
  const units =
    state.base.unit === "보유분"
      ? [
          "보유분",
          "개",
          "모",
          "팩",
          "봉",
          "병",
          "통",
          "장",
          "인분",
          "g",
          "kg",
          "mL",
          "L",
        ]
      : [state.base.unit];
  fields.unit.replaceChildren(
    ...units.map((u) => new Option(displayUnit({ ...x, unit: u }), u)),
  );
  fields.unit.disabled = units.length === 1;
  for (const [key, value] of Object.entries(state.next))
    fields.namedItem(key).value = value ?? "";
  fields.purchased_at.max = fields.opened_at.max = koreaDay();
  fields.opened_at.setCustomValidity("");
  fields.quantity.setCustomValidity("");
  const adjusted = x.expiry_type !== "label" && x.check_date && x.check_date !== x.expiry_date;
  $("#dateKind").textContent = adjusted
    ? (x.expiry_type === "check" ? "확인일 " : "추정 소비기한 ") + x.check_date
      + (x.expiry_date ? " · 아래는 등록 당시 날짜" : " · 포장지 날짜 입력")
    : x.expiry_type === "estimate"
      ? "추정 소비기한 · 포장지 날짜로 수정 가능"
      : x.expiry_type === "check"
        ? "확인 권장일 · 포장지 날짜로 수정 가능"
        : "소비기한";
  stockStatus(state);
  editDialog.showModal();
}
function stockStatus(s) {
  if (editing !== s) return;
  $("#editStatus").textContent =
    s.error ||
    (s.writing || s.timer ? "자동 저장 중…" : "변경하면 자동으로 저장됩니다.");
  $("#retryStock").hidden = !s.error;
  $("#retryStock").textContent = s.conflict
    ? "최신 재고 불러오기"
    : "다시 시도";
}
function queueEdit() {
  const s = editing;
  if (!s) return;
  const next = {
    quantity: fields.quantity.valueAsNumber,
    unit: fields.unit.value,
    purchased_at: fields.purchased_at.value || null,
    opened_at: fields.opened_at.value || null,
    expiry_date: fields.expiry_date.value || null,
  };
  fields.opened_at.setCustomValidity(
    next.purchased_at && next.opened_at && next.opened_at < next.purchased_at
      ? "구매일 이후로 선택하세요."
      : "",
  );
  fields.quantity.setCustomValidity(
    next.unit === "보유분" && next.quantity !== s.base.quantity
      ? "수량 단위를 선택해 주세요."
      : "",
  );
  if (!editForm.checkValidity()) {
    $("#editStatus").textContent =
      "수량은 0.001 이상, 소수점 셋째 자리까지 입력하고 날짜와 단위를 확인해 주세요.";
    return;
  }
  if (s.conflict) return;
  s.next = next;
  stockQueue.set(s.base.id, s);
  clearTimeout(s.timer);
  s.timer = setTimeout(() => flushStock(s), 520);
  stockStatus(s);
}
async function flushStock(s) {
  clearTimeout(s.timer);
  s.timer = null;
  if (s.epoch !== epoch || s.writing || s.conflict) return;
  s.writing = true;
  s.error = "";
  stockStatus(s);
  try {
    while (
      s.retry ||
      JSON.stringify(s.next) !== JSON.stringify(stockValues(s.base))
    ) {
      const payload = s.retry ?? {
        lot: s.base.id,
        revision: s.base.revision,
        expected: s.base.quantity,
        request_id: crypto.randomUUID(),
        ...s.next,
      };
      s.retry = payload;
      const data = await api("/food/stock", payload);
      if (!data || s.epoch !== epoch) return;
      s.base = {
        ...s.base,
        ...stockValues(payload),
        revision: payload.request_id,
      };
      s.retry = null;
    }
    clearTimeout(s.timer);
    s.timer = null;
    stockQueue.delete(s.base.id);
  } catch (e) {
    if (s.epoch !== epoch) return;
    s.conflict = e.status === 409;
    if (e.status === 422) s.retry = null;
    s.error = s.conflict
      ? "다른 기기에서 수정했어요. 최신 재고를 불러온 뒤 다시 수정해 주세요."
      : e.status === 422
        ? "수량과 구매일, 개봉일을 확인해 주세요."
        : "저장 결과를 확인하지 못했어요. 다시 시도해 주세요.";
  } finally {
    s.writing = false;
    if (s.epoch === epoch) {
      stockStatus(s);
      render();
    }
  }
}
editForm.oninput = queueEdit;
function closeStock() {
  if (
    !editForm.checkValidity() &&
    !confirm("올바르지 않은 입력은 저장되지 않아요. 닫을까요?")
  )
    return;
  const s = editing;
  editing = null;
  editDialog.close();
  if (s && s.timer) flushStock(s);
}
editForm.onsubmit = (e) => {
  e.preventDefault();
  closeStock();
};
$("#edit .dismiss").onclick = closeStock;
editDialog.oncancel = (e) => {
  e.preventDefault();
  closeStock();
};
$("#retryStock").onclick = () => {
  if (editing.conflict) {
    stockQueue.delete(editing.base.id);
    editing = null;
    editDialog.close();
    render();
  } else if (editForm.reportValidity()) flushStock(editing);
};
window.addEventListener("accountchange", () => {
  for (const s of stockQueue.values()) clearTimeout(s.timer);
  stockQueue.clear();
  editing = null;
  editDialog.close();
  editForm.reset();
});
window.addEventListener("beforeunload", (e) => {
  if (hasPendingStock()) {
    e.preventDefault();
    e.returnValue = true;
  }
});
