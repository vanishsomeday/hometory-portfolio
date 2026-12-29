"use strict";

// Move a neighbour when the leading edge crosses its midpoint.
function menuPosition(slots, from, dy) {
  const { top, height } = slots[from];
  const y = Math.max(slots[0].top, Math.min(slots.at(-1).bottom - height, top + dy));
  const middle = (slot) => slot.top + slot.height / 2;
  let to = from;
  if (dy < 0) {
    while (to > 0 && y < middle(slots[to - 1])) to--;
  } else {
    while (to < slots.length - 1 && y + height > middle(slots[to + 1])) to++;
  }
  const slotTop = to > from ? slots[to].bottom - height : slots[to].top;
  return { to, offset: y - top, slotTop: slotTop - slots[0].top };
}

// Keep DOM order stable while the pointer is captured. Commit only on release.
function installMenuDrag(nav, commit) {
  const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)");
  let drag = null;
  let suppressClick = false;

  function finish(save = false) {
    if (!drag) return;
    const { item, pointerId, rows, from, to, moving } = drag;
    drag = null;
    if (item.hasPointerCapture(pointerId)) item.releasePointerCapture(pointerId);
    if (!moving) return;
    suppressClick = true;
    const before = rows.map((row) => row.getBoundingClientRect().top);
    nav.classList.remove("sorting");
    item.classList.remove("dragging");
    nav.style.removeProperty("--slot-top");
    nav.style.removeProperty("--slot-height");
    for (const row of rows) row.style.removeProperty("transform");
    if (save && from !== to) {
      const order = rows.slice();
      order.splice(from, 1);
      order.splice(to, 0, item);
      commit(order);
    }
    if (!reduceMotion.matches && nav.isConnected) {
      rows.forEach((row, i) => {
        const offset = before[i] - row.getBoundingClientRect().top;
        if (offset) row.animate(
          [{ transform: "translateY(" + offset + "px)" }, { transform: "none" }],
          { duration: 160, easing: "ease-out" },
        );
      });
    }
  }

  nav.addEventListener("dragstart", (e) => e.preventDefault());
  nav.addEventListener("pointerdown", (e) => {
    if (!e.isPrimary || e.button !== 0 || drag) return;
    suppressClick = false;
    const item = e.target.closest("a, button");
    if (!item || !nav.classList.contains("sortable") || e.ctrlKey || e.metaKey || e.shiftKey || e.altKey) return;
    const rows = [...nav.children];
    for (const row of rows) row.getAnimations().forEach((animation) => animation.finish());
    const from = rows.indexOf(item);
    item.setPointerCapture(e.pointerId);
    drag = {
      item, rows, from, to: from, pointerId: e.pointerId, y: e.clientY,
      slots: rows.map((row) => row.getBoundingClientRect()), moving: false,
    };
  });

  nav.addEventListener("pointermove", (e) => {
    if (!drag || e.pointerId !== drag.pointerId) return;
    const { item, rows, from, slots } = drag;
    const dy = e.clientY - drag.y;
    if (!drag.moving && Math.abs(dy) < 7) return;
    const { height } = slots[from];
    const { to, offset, slotTop } = menuPosition(slots, from, dy);
    item.style.transform = "translateY(" + offset + "px)";
    if (drag.moving && drag.to === to) return;
    drag.moving = true;
    drag.to = to;
    nav.classList.add("sorting");
    item.classList.add("dragging");
    nav.style.setProperty("--slot-top", slotTop + "px");
    nav.style.setProperty("--slot-height", height + "px");
    rows.forEach((row, i) => {
      if (row === item) return;
      const shift = i < from && i >= to ? height : i > from && i <= to ? -height : 0;
      row.style.transform = "translateY(" + shift + "px)";
    });
  });

  nav.addEventListener("click", (e) => {
    if (suppressClick && e.detail !== 0) {
      e.preventDefault();
      e.stopImmediatePropagation();
      suppressClick = false;
    }
  }, true);
  nav.addEventListener("pointerup", (e) => {
    if (drag?.pointerId === e.pointerId) finish(true);
  });
  const cancel = () => finish();
  for (const type of ["pointercancel", "lostpointercapture"]) {
    nav.addEventListener(type, (e) => {
      if (drag?.pointerId === e.pointerId) cancel();
    });
  }
  document.addEventListener("keydown", (e) => {
    if (drag && e.key === "Escape") {
      e.preventDefault();
      cancel();
    }
  });
  window.addEventListener("blur", cancel);
  window.addEventListener("resize", cancel);
  return cancel;
}
