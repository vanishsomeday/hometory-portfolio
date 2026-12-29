"use strict";
const receiptDialog = $("#receipt"),
  review = $("#review"),
  lines = $("#lines"),
  photo = $("#photo"),
  receiptStatus = $("#receiptStatus");
let receiptId,
  operation = 0,
  upload,
  lockedPayload,
  submitting = false;
function receiptStage(stage) {
  for (const name of ["pick", "review", "saved"])
    $("#" + name).hidden = name !== stage;
  $("#recover").hidden = true;
  receiptStatus.textContent = "";
  receiptDialog.scrollTop = 0;
}
function startReceipt() {
  operation++;
  receiptId = crypto.randomUUID();
  lockedPayload = null;
  upload = null;
  photo.value = "";
  $("#originalImage").removeAttribute("src");
  $("#originalReceipt").hidden = true;
  $("#originalReceipt").open = false;
  $("#preview").removeAttribute("src");
  $("#preview").hidden = true;
  $("#scan").disabled = true;
  $("#manual").disabled = false;
  photo.disabled = false;
  review.reset();
  lines.replaceChildren();
  review.querySelector("fieldset").disabled = false;
  $("#confirm").textContent = "확인 후 등록";
  $("#summary").textContent = "";
  receiptStage("pick");
  receiptDialog.showModal();
}
$("#receiptOpen").onclick = $("#addReceipt").onclick = startReceipt;
$("#again").onclick = startReceipt;
$("#viewStock").onclick = () => {
  receiptDialog.close();
  location.hash = "fridge";
  render();
};
function leaveReceipt() {
  if (submitting) return;
  if (!review.hidden && !confirm("아직 저장하지 않은 편집 내용을 닫을까요?"))
    return;
  operation++;
  receiptDialog.close();
  render();
}
$("#receipt .dismiss").onclick = leaveReceipt;
receiptDialog.oncancel = (e) => {
  e.preventDefault();
  leaveReceipt();
};
window.addEventListener("accountchange", () => {
  operation++;
  receiptDialog.close();
  upload = null;
  lockedPayload = null;
  submitting = false;
  photo.value = "";
  $("#originalImage").removeAttribute("src");
  $("#originalReceipt").hidden = true;
  $("#originalReceipt").open = false;
  $("#preview").removeAttribute("src");
  lines.replaceChildren();
  review.reset();
  $("#receipt .dismiss").disabled = false;
});
photo.onchange = async () => {
  const id = ++operation,
    file = photo.files[0];
  upload = null;
  $("#scan").disabled = true;
  $("#preview").hidden = true;
  receiptStatus.textContent = "";
  if (!file) return;
  try {
    if (file.size > 25 * 1024 * 1024) throw Error();
    const image = await createImageBitmap(file);
    const scale = Math.min(1, 1920 / Math.max(image.width, image.height)),
      canvas = document.createElement("canvas");
    canvas.width = Math.max(1, Math.round(image.width * scale));
    canvas.height = Math.max(1, Math.round(image.height * scale));
    const ctx = canvas.getContext("2d");
    ctx.fillStyle = "white";
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    ctx.drawImage(image, 0, 0, canvas.width, canvas.height);
    image.close();
    let jpeg;
    for (const quality of [0.86, 0.72, 0.56, 0.4]) {
      jpeg = canvas.toDataURL("image/jpeg", quality).split(",")[1];
      if (jpeg.length <= 2800000) break;
    }
    if (!jpeg || jpeg.length > 2800000) throw Error();
    if (operation !== id) return;
    receiptId = crypto.randomUUID();
    upload = jpeg;
    const preview = $("#preview");
    preview.src = "data:image/jpeg;base64," + jpeg;
    preview.hidden = false;
    $("#scan").disabled = false;
  } catch {
    if (id === operation)
      receiptStatus.textContent =
        "사진을 읽을 수 없어요. 25MB 이하 JPG 또는 PNG를 선택하세요.";
  }
};
async function inspectReceipt(send) {
  const id = ++operation;
  $("#recover").hidden = true;
  photo.disabled = $("#scan").disabled = $("#manual").disabled = true;
  receiptStatus.textContent = "영수증의 품목과 금액을 읽고 있어요…";
  try {
    if (send) await api("/receipts", { request_id: receiptId, jpeg: upload });
    for (let i = 0; i < 32 && operation === id; i++) {
      const data = await api("/receipts/" + receiptId);
      if (!data || operation !== id) return;
      if (data.status === "completed" && data.result) {
        editReceipt(data.result);
        return;
      }
      if (data.status !== "running") throw Error("failed");
      await new Promise((resolve) => setTimeout(resolve, 2200));
    }
    throw Error();
  } catch (e) {
    if (operation !== id) return;
    $("#recover").hidden = e.message === "failed" || e.status === 422;
    receiptStatus.textContent =
      "분석을 확인할 수 없어요. 결과를 다시 확인하거나 직접 입력해 주세요.";
    photo.disabled = $("#manual").disabled = false;
    $("#scan").disabled = !upload;
  }
}
$("#scan").onclick = () => inspectReceipt(true);
$("#recover").onclick = () => inspectReceipt(false);
$("#resume").onclick = () => {
  startReceipt();
  receiptId = $("#resume").dataset.key;
  inspectReceipt(false);
};
$("#manual").onclick = () => {
  operation++;
  receiptId = crypto.randomUUID();
  editReceipt({ day: koreaDay() });
};
function editReceipt(data) {
  receiptStage("review");
  if (upload) {
    $("#originalImage").src = $("#preview").src;
    $("#originalReceipt").hidden = false;
  }
  review.elements.merchant.value = data.merchant || "";
  review.elements.day.value = data.day || "";
  review.elements.total.value = data.total ?? "";
  for (const item of data.items?.length ? data.items : [{}]) addLine(item);
}
function addLine(item = {}) {
  const line = $("#itemLine").content.firstElementChild.cloneNode(true);
  const f = line.elements;
  line.dataset.original = item.original || "";
  f.namedItem("name").value = item.name || item.original || "";
  f.amount.value = item.amount ?? "";
  f.quantity.value = item.quantity ?? 1;
  f.unit.value = item.unit || (item.name || item.original ? "" : "개");
  f.food.checked = item.food ?? true;
  f.stock.checked = item.stock ?? true;
  f.location.value = item.location || "냉장고";
  function dateLabel(type, value) {
    line.dataset.type = type;
    f.expiry.value = value;
    line.querySelector(".storage span").textContent =
      type === "estimate"
        ? "추정 소비기한"
        : type === "check"
          ? "확인 권장일"
          : "소비기한";
  }
  function estimate(days) {
    if (line.dataset.type === "label") return;
    const name = f.namedItem("name").value.replaceAll(" ", "");
    const chilled = ["냉장", "냉장고", "냉장실"].includes(
      f.location.value.trim(),
    );
    const limits = new Map([
      ["두부", 3],
      ["계란", 21],
      ["달걀", 21],
      ["생계란", 21],
      ["생달걀", 21],
      ["생닭", 1],
      ["생닭고기", 1],
      ["다진소고기", 1],
      ["다진쇠고기", 1],
      ["다진돼지고기", 1],
      ["닭가슴살", 1],
      ["소고기", 3],
      ["돼지고기", 3],
      ["삶은계란", 7],
      ["삶은달걀", 7],
    ]);
    const bound = chilled ? limits.get(name) : undefined;
    if (!name || (bound === undefined && !Number.isInteger(days))) {
      dateLabel("", "");
      return;
    }
    const duration = Math.min(bound ?? 365, days ?? 365);
    dateLabel(duration ? "estimate" : "check", koreaDay(duration));
  }
  estimate(item.storage_days);
  f.expiry.oninput = () => {
    line.dataset.type = "label";
    line.querySelector(".storage span").textContent = "소비기한";
  };
  f.namedItem("name").oninput = f.location.oninput = () => estimate();
  f.stock.onchange = () => {
    line.querySelector(".storage").hidden = !f.stock.checked;
  };
  f.stock.onchange();
  line.querySelector(".remove").onclick = () => {
    line.remove();
    totals();
  };
  lines.append(line);
  totals();
}
function totals() {
  let total = 0;
  Array.from(lines.children).forEach((line, i) => {
    line.querySelector("strong").textContent = "품목 " + (i + 1);
    total += Number(line.elements.amount.value);
  });
  $("#sum").textContent = "품목 합계 " + won(total);
  const mismatch =
    review.elements.total.value !== "" &&
    total !== Number(review.elements.total.value);
  if (mismatch) $("#sum").textContent += " · 결제액과 달라요";
  $("#addLine").disabled = lines.children.length >= 30;
  $("#confirm").disabled = submitting || !lines.children.length || mismatch;
}
review.oninput = totals;
$("#addLine").onclick = () => addLine();
function lineData(line) {
  const f = line.elements;
  return {
    name: f.namedItem("name").value.trim(),
    original: line.dataset.original || null,
    quantity: Number(f.quantity.value),
    unit: f.unit.value.trim(),
    amount: Number(f.amount.value),
    food: f.food.checked,
    stock: f.stock.checked,
    location: f.location.value.trim(),
    expiry_date: (f.stock.checked && f.expiry.value) || null,
    expiry_type:
      f.stock.checked && f.expiry.value ? line.dataset.type || "label" : null,
  };
}
review.onsubmit = async (e) => {
  e.preventDefault();
  if (submitting || $("#confirm").disabled) return;
  const id = operation;
  const payload = lockedPayload ?? {
    request_id: receiptId,
    merchant: review.elements.merchant.value.trim(),
    day: review.elements.day.value,
    total: Number(review.elements.total.value),
    items: Array.from(lines.children, lineData),
  };
  submitting = true;
  lockedPayload = payload;
  $("#receipt .dismiss").disabled =
    review.querySelector("fieldset").disabled =
    $("#confirm").disabled =
      true;
  receiptStatus.textContent = "등록 중…";
  try {
    const result = await api("/receipts/confirm", payload);
    if (!result || id !== operation) return;
    receiptStage("saved");
    $("#summary").textContent =
      payload.merchant +
      " · " +
      won(payload.total) +
      " · 재고 " +
      payload.items.filter((x) => x.stock).length +
      "건";
    upload = null;
    photo.value = "";
    $("#originalImage").removeAttribute("src");
    $("#originalReceipt").hidden = true;
    $("#originalReceipt").open = false;
    $("#preview").removeAttribute("src");
    render();
  } catch (error) {
    if (id !== operation) return;
    if (error.status === 422) {
      lockedPayload = null;
      review.querySelector("fieldset").disabled = false;
      receiptStatus.textContent =
        "품목명과 수량, 날짜, 금액을 다시 확인해 주세요.";
    } else if (error.status === 409) {
      receiptStatus.textContent =
        "이미 처리된 영수증입니다. 냉장노트와 지출 내역을 확인해 주세요.";
      $("#confirm").textContent = "이미 처리됨";
    } else {
      receiptStatus.textContent =
        "등록 결과가 불확실합니다. 같은 요청으로 다시 확인하세요.";
      $("#confirm").textContent = "같은 요청으로 확인";
    }
  } finally {
    if (operation === id) {
      submitting = false;
      $("#receipt .dismiss").disabled = false;
      totals();
      if ($("#confirm").textContent === "이미 처리됨")
        $("#confirm").disabled = true;
    }
  }
};
