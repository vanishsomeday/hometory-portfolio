"use strict";
const receiptDialog = $("#receipt"),
  review = $("#review"),
  lines = $("#lines"),
  photo = $("#photo"),
  receiptStatus = $("#receiptStatus");
let receiptId,
  operation = 0,
  upload,
  submitted,
  submitting = false;
function receiptStage(stage) {
  for (const name of ["pick", "review", "saved"])
    $("#" + name).hidden = name !== stage;
  $("#recover").hidden = true;
  receiptStatus.textContent = "";
  receiptDialog.scrollTop = 0;
}
function startReceipt() {
  stopCamera();
  $("#openCamera span").textContent = "카메라로 촬영";
  operation++;
  receiptId = crypto.randomUUID();
  submitted = false;
  upload = null;
  photo.value = "";
  $("#originalImage").removeAttribute("src");
  $("#originalReceipt").hidden = true;
  $("#originalReceipt").open = false;
  $("#preview").removeAttribute("src");
  $("#preview").hidden = true;
  $("#scan").disabled = true;
  $("#recover").disabled = false;
  setPickingDisabled(false);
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
  stopCamera();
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
  stopCamera();
  operation++;
  receiptDialog.close();
  upload = null;
  submitted = false;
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
function setPickingDisabled(disabled) {
  for (const control of [photo, $("#choosePhoto"), $("#openCamera"), $("#manual")])
    control.disabled = disabled;
}

// Files and camera frames share the same upload size limit. Only #scan sends the image.
function preparePhoto(image, width, height) {
  if (!width || !height) throw Error();
  const scale = Math.min(1, 1920 / Math.max(width, height));
  const canvas = document.createElement("canvas");
  canvas.width = Math.max(1, Math.round(width * scale));
  canvas.height = Math.max(1, Math.round(height * scale));
  const ctx = canvas.getContext("2d");
  ctx.fillStyle = "white";
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  ctx.drawImage(image, 0, 0, canvas.width, canvas.height);
  let jpeg;
  for (const quality of [0.86, 0.72, 0.56, 0.4]) {
    jpeg = canvas.toDataURL("image/jpeg", quality).split(",")[1];
    if (jpeg.length <= 2800000) break;
  }
  if (!jpeg || jpeg.length > 2800000) throw Error();
  receiptId = crypto.randomUUID();
  upload = jpeg;
  const preview = $("#preview");
  preview.src = "data:image/jpeg;base64," + jpeg;
  preview.hidden = false;
  $("#scan").disabled = false;
  $("#recover").hidden = true;
  receiptStatus.textContent = "";
}

$("#choosePhoto").onclick = () => photo.click();
photo.onchange = async () => {
  const file = photo.files[0];
  if (!file) return;
  const id = ++operation;
  photo.value = "";
  receiptStatus.textContent = "";
  setPickingDisabled(true);
  $("#scan").disabled = $("#recover").disabled = true;
  let image;
  try {
    if (file.size > 25 * 1024 * 1024) throw Error();
    image = await createImageBitmap(file);
    if (id !== operation) return;
    preparePhoto(image, image.width, image.height);
    $("#openCamera span").textContent = "카메라로 촬영";
  } catch {
    if (id === operation)
      receiptStatus.textContent =
        "사진을 읽을 수 없어요. 25MB 이하 JPG 또는 PNG를 선택하세요.";
  } finally {
    image?.close();
    if (id === operation) {
      setPickingDisabled(false);
      $("#recover").disabled = false;
      $("#scan").disabled = !upload;
    }
  }
};

const cameraView = $("#cameraView"), cameraPane = $("#cameraPane");
let cameraRequest = 0;
function stopCamera() {
  // A permission prompt can resolve after cancel, logout, or a new request.
  cameraRequest++;
  cameraView.srcObject?.getTracks().forEach((track) => track.stop());
  cameraView.srcObject = null;
  cameraView.hidden = true;
  $("#takePhoto").disabled = true;
  if (cameraPane.hidden) return;
  cameraPane.hidden = true;
  $("#pick").hidden = false;
}

function returnToPicker(message = "") {
  if (cameraPane.hidden) return;
  stopCamera();
  receiptStatus.textContent = message;
  $("#openCamera").focus();
}

$("#openCamera").onclick = async () => {
  if (!cameraPane.hidden || !receiptDialog.open) return;
  if (!navigator.mediaDevices?.getUserMedia) {
    receiptStatus.textContent = "이 환경에서는 카메라를 열 수 없어요. HTTPS로 접속하거나 사진을 선택해 주세요.";
    return;
  }
  const request = ++cameraRequest;
  $("#pick").hidden = true;
  cameraPane.hidden = false;
  receiptDialog.scrollTop = 0;
  receiptStatus.textContent = "";
  $("#cameraHint").textContent = "브라우저에서 카메라 사용을 허용해 주세요.";
  $("#cancelCamera").focus();
  try {
    const stream = await navigator.mediaDevices.getUserMedia({
      audio: false,
      video: {
        facingMode: { ideal: "environment" },
        width: { ideal: 1920 },
        height: { ideal: 1080 },
      },
    });
    if (request !== cameraRequest || !receiptDialog.open || document.hidden) {
      stream.getTracks().forEach((track) => track.stop());
      if (request === cameraRequest) stopCamera();
      return;
    }
    cameraView.srcObject = stream;
    const [track] = stream.getVideoTracks();
    if (!track || track.readyState === "ended") throw Error();
    track.onended = () => {
      if (request === cameraRequest) returnToPicker("카메라 연결이 끊겼어요. 다시 열거나 사진을 선택해 주세요.");
    };
    cameraView.hidden = false;
    await cameraView.play();
    if (request !== cameraRequest) return;
    $("#cameraHint").textContent = "개인정보를 가리고 영수증 전체가 선명하게 보일 때 촬영해 주세요.";
    $("#takePhoto").disabled = false;
  } catch (error) {
    if (request !== cameraRequest) return;
    const reason = {
      NotAllowedError: "카메라 권한이 꺼져 있어요. 브라우저 사이트 설정과 기기의 카메라 권한을 확인해 주세요.",
      NotFoundError: "연결된 카메라가 없어요.",
      NotReadableError: "다른 앱에서 카메라를 사용 중인지 확인해 주세요.",
    };
    returnToPicker((reason[error.name] || "카메라를 열 수 없어요.") + " 사진을 선택하거나 직접 입력할 수 있어요.");
  }
};
$("#cancelCamera").onclick = () => returnToPicker();
$("#takePhoto").onclick = () => {
  try {
    if (cameraView.readyState < 2) throw Error();
    preparePhoto(cameraView, cameraView.videoWidth, cameraView.videoHeight);
    returnToPicker();
    $("#openCamera span").textContent = "다시 촬영";
    $("#scan").focus();
  } catch {
    returnToPicker("촬영하지 못했어요. 다시 시도하거나 사진을 선택해 주세요.");
  }
};
receiptDialog.addEventListener("close", () => {
  if (receiptDialog.open) return;
  stopCamera();
  upload = null;
  $("#preview").removeAttribute("src");
  $("#originalImage").removeAttribute("src");
});
document.addEventListener("visibilitychange", () => {
  if (document.hidden) returnToPicker("화면을 벗어나 카메라를 껐어요.");
});
window.addEventListener("pagehide", stopCamera);

async function inspectReceipt(send) {
  const id = ++operation;
  $("#recover").hidden = true;
  setPickingDisabled(true);
  $("#scan").disabled = true;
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
    setPickingDisabled(false);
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
const storageLimits = new Map();
fetch("/static/storage.json")
  .then(response => response.json())
  .then(groups => {
    for (const { locations, rules } of groups) {
      const limits = new Map();
      for (const rule of rules)
        for (const name of rule.names) limits.set(name, rule.purchase);
      for (const location of locations) storageLimits.set(location, limits);
    }
    if (!submitted)
      for (const line of lines.children) line.dispatchEvent(new Event("storage-ready"));
  })
  .catch(() => {}); // Manual labels and the server-side checks still work offline.

function updateReceiptDate(line, purchase) {
  if (line.dataset.type === "label" || !line.dataset.duration) return;
  const days = Number(line.dataset.duration);
  line.elements.expiry.value = purchase
    ? new Date(Date.parse(purchase) + days * 86400000).toISOString().slice(0, 10)
    : "";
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
  function dateLabel(type, duration) {
    line.dataset.type = type;
    line.dataset.duration = String(duration);
    f.expiry.value = "";
    updateReceiptDate(line, review.elements.day.value);
    line.querySelector(".storage span").textContent =
      type === "estimate"
        ? "추정 소비기한"
        : type === "check"
          ? "확인 권장일"
          : "소비기한";
  }
  function estimate(days) {
    if (line.dataset.type === "label") return;
    const name = f.namedItem("name").value.replace(/\s/g, "")
      .replace(/\d+(?:\.\d+)?(?:kg|g|ml|l|그램|리터)$/i, "");
    const bound = storageLimits.get(f.location.value.trim())?.get(name);
    if (!name || (bound === undefined && !Number.isInteger(days))) {
      dateLabel("", "");
      return;
    }
    const duration = Math.min(bound ?? 365, days ?? 365);
    dateLabel(duration ? "estimate" : "check", duration);
  }
  let suggested = item.storage_days;
  line.addEventListener("storage-ready", () => estimate(suggested));
  estimate(suggested);
  f.expiry.oninput = () => {
    line.dataset.type = "label";
    line.querySelector(".storage span").textContent = "소비기한";
  };
  f.namedItem("name").oninput = f.location.oninput = () => {
    suggested = undefined;
    estimate();
  };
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
review.oninput = (event) => {
  if (event.target === review.elements.day) {
    for (const line of lines.children) updateReceiptDate(line, event.target.value);
  }
  totals();
};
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
  // Rebuild edited fields but keep the request ID for duplicate protection.
  const payload = {
    request_id: receiptId,
    merchant: review.elements.merchant.value.trim(),
    day: review.elements.day.value,
    total: Number(review.elements.total.value),
    items: Array.from(lines.children, lineData),
  };
  submitting = true;
  submitted = true;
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
    if (error.status !== 409) {
      review.querySelector("fieldset").disabled = false;
      $("#confirm").textContent = "확인 후 등록";
    }
    if (error.status === 422) {
      submitted = false;
      receiptStatus.textContent =
        "품목명과 수량, 날짜, 금액을 다시 확인해 주세요.";
    } else if (error.status === 409) {
      receiptStatus.textContent =
        "이미 처리되거나 제외된 영수증입니다. 창을 닫고 지출 내역을 확인해 주세요.";
      $("#confirm").textContent = "이미 처리됨";
    } else {
      receiptStatus.textContent =
        "저장 여부를 확인하지 못했어요. 지출 내역을 확인한 뒤 이 화면에서 수정하거나 다시 시도하세요.";
      $("#confirm").textContent = "다시 시도";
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
