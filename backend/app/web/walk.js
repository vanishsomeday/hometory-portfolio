"use strict";

const walks = (() => {
  const form = $("#route"), out = $("#trips"), submit = form.querySelector("button");
  const place = $("#origin"), minutes = $("#minutes"), status = $("#walkStatus");
  let serial = 0, heading = Math.floor(Math.random() * 8);
  let pending = false;
  function clear() {
    serial++;
    pending = submit.disabled = false;
    submit.textContent = "산책길 찾기";
    out.replaceChildren();
    status.textContent = "";
  }
  window.addEventListener("accountchange", clear);
  form.oninput = clear;
  form.onsubmit = (event) => {
    event.preventDefault();
    search();
  };
  async function search(waypoint) {
    if (pending || !requireUser() || !form.reportValidity()) return;
    if (!place.value.trim()) {
      status.textContent = "출발할 장소나 역 이름을 입력해 주세요.";
      return;
    }
    const id = ++serial;
    pending = submit.disabled = true;
    status.textContent = "왕복 시간과 걷는 길을 확인하고 있어요…";
    const params = { origin: place.value.trim(), minutes: minutes.valueAsNumber, heading };
    if (waypoint) params.waypoint = waypoint;
    else heading = (heading + 3) % 8;
    try {
      const data = await api("/external/walk", params);
      if (id !== serial || !data) return;
      if (!data.items?.length) {
        status.textContent = ["empty", "ok"].includes(data.status)
          ? "걸을 수 있는 코스를 찾지 못했어요. 시간이나 반환점을 바꿔 보세요."
          : "지금은 경로를 조회할 수 없어요. 잠시 뒤 다시 시도해 주세요.";
        if (out.children.length) status.textContent += " 이전 경로를 유지했어요.";
        return;
      }
      const cards = data.items.map((t) => routeCard(t, params.minutes));
      out.replaceChildren(...cards);
      submit.textContent = "다른 방향으로 찾기";
      status.textContent = "검색된 출발지와 도로 상황을 확인하고 걸어 주세요.";
    } catch (error) {
      if (id === serial) status.textContent = error.message;
    } finally {
      if (id === serial) pending = submit.disabled = false;
    }
  }
  function routeCard(t, goal) {
    const card = el("article");
    const title = el("h3", t.origin + " → " + t.name);
    card.append(title, el("strong", "왕복 " + t.minutes + "분 · " + t.meters.toLocaleString("ko-KR") + "m"));
    if (t.minutes > goal) card.append(el("p", "목표보다 " + (t.minutes - goal) + "분 더 걸려요."));
    const paths = [t.outLines || [], t.backLines || []];
    if (paths.every((leg) => leg.some((line) => line.length >= 2))) {
      routeMap(card, paths);
    } else card.append(el("p", "경로선이 없어 구간별 안내만 표시해요."));
    const directions = el("details");
    directions.append(el("summary", "구간별 길 안내"));
    for (const [label, steps, meters] of [
      ["가는 길", t.outbound, t.outMeters], ["돌아오는 길", t.inbound, t.backMeters],
    ]) {
      directions.append(el("h4", label + (meters ? " · " + meters + "m" : "")));
      const list = el("ol");
      for (const step of steps || []) list.append(el("li", step));
      directions.append(list.children.length ? list : el("p", "이 구간은 상세 안내가 없어요."));
    }
    if (Number.isFinite(t.turnLat) && Number.isFinite(t.turnLon))
      link(directions, "지도에서 반환점 열기", "https://maps.apple.com/?ll=" + t.turnLat + "," + t.turnLon + "&q=반환점");
    card.append(directions);
    return card;
  }

  // Project the actual TMAP segments into the same Web Mercator plane as the optional tiles.
  function routeMap(card, paths) {
    const canvas = el("canvas"), legend = el("div"), controls = el("div");
    const note = el("small", "배경 지도를 켜면 해당 지역의 지도 조각을 OpenStreetMap에 요청해요.");
    const credit = el("small");
    legend.className = "walk-controls";
    controls.className = "walk-controls";
    canvas.width = 1024;
    canvas.height = 768;
    canvas.tabIndex = 0;
    canvas.setAttribute("aria-label", "산책 경로도. 지도에서 반환점을 누르거나 방향키로 옮기세요.");
    const ctx = canvas.getContext("2d");
    ctx.scale(2, 2);
    const projected = paths.map((leg) => leg.map((line) => line.map(([lon, lat]) => [
      (lon + 180) / 360, (1 - Math.asinh(Math.tan(lat * Math.PI / 180)) / Math.PI) / 2,
    ])));
    const all = projected.flat(2);
    const xs = all.map(([x]) => x), ys = all.map(([, y]) => y);
    const minX = Math.min(...xs), maxX = Math.max(...xs), minY = Math.min(...ys), maxY = Math.max(...ys);
    const scale = Math.min(2 ** 27, 390 / (maxX - minX), 268 / (maxY - minY));
    const left = (minX + maxX) / 2 - 256 / scale, top = (minY + maxY) / 2 - 192 / scale;
    const point = ([x,y]) => [(x - left) * scale, (y - top) * scale];
    const start = point(all[0]), turn = point(projected[0].flat().at(-1));
    let selected = null, mode = 0, backdrop = false;
    const tiles = [];
    function pin([x,y], title, color) {
      ctx.fillStyle = color;
      ctx.strokeStyle = "white";
      ctx.lineWidth = 3;
      ctx.beginPath();
      ctx.arc(x,y,9,0,Math.PI*2);
      ctx.fill();
      ctx.stroke();
      ctx.font = "bold 19px sans-serif";
      ctx.textAlign = "center";
      const w = ctx.measureText(title).width + 22;
      const cx = Math.max(w/2, Math.min(512-w/2, x)), cy = y < 52 ? y+14 : y-48;
      ctx.beginPath();
      ctx.roundRect(cx-w/2,cy,w,34,9);
      ctx.fill();
      ctx.fillStyle = "white";
      ctx.fillText(title,cx,cy+24);
    }
    function draw() {
      ctx.fillStyle = "#f4f2e9";
      ctx.fillRect(0,0,512,384);
      if (backdrop) for (const [img,x,y,size] of tiles) {
        if (img.naturalWidth) ctx.drawImage(img,x,y,size+0.5,size+0.5);
      }
      ctx.lineCap = ctx.lineJoin = "round";
      projected.forEach((leg,i) => {
        if (mode && mode !== i+1) return;
        for (const line of leg) {
          ctx.beginPath();
          line.forEach((p,j) => j ? ctx.lineTo(...point(p)) : ctx.moveTo(...point(p)));
          ctx.setLineDash(i ? [10,12] : []);
          ctx.strokeStyle = "#fff";
          ctx.lineWidth = i ? 7 : 10;
          ctx.stroke();
          ctx.strokeStyle = i ? "#126299" : "#c64b05";
          ctx.lineWidth = i ? 4 : 6;
          ctx.stroke();
        }
      });
      ctx.setLineDash([]);
      pin(start,"출발","#20201e");
      if (selected) pin(selected,"새 반환점","#28694e");
      else pin(turn,"반환점","#a43f06");
    }
    function loadTiles() {
      const z = Math.min(19, Math.floor(Math.log2(scale / 256)));
      const n = 2 ** z, size = scale / n;
      for (let x = Math.floor(left*n); x < (left+512/scale)*n; x++) {
        for (let y = Math.floor(top*n); y < (top+384/scale)*n; y++) {
          const img = new Image();
          img.referrerPolicy = "origin";
          img.onload = draw;
          img.onerror = () => { if (backdrop) note.textContent = "일부 배경 지도를 불러오지 못했어요. 산책 경로선은 그대로 볼 수 있어요."; };
          tiles.push([img,(x/n-left)*scale,(y/n-top)*scale,size]);
          img.src = "https://tile.openstreetmap.org/" + z + "/" + x + "/" + y + ".png";
        }
      }
    }
    const background = action("배경 지도 켜기", () => {
      backdrop = !backdrop;
      if (backdrop && !tiles.length) loadTiles();
      background.textContent = backdrop ? "배경 지도 끄기" : "배경 지도 켜기";
      credit.hidden = !backdrop;
      draw();
    });
    credit.hidden = true;
    link(credit,"© OpenStreetMap contributors","https://www.openstreetmap.org/copyright");
    ["왕복","가는 길","돌아오는 길"].forEach((label,i) => {
      const btn = action(label, () => {
        mode = i;
        for (const b of legend.children) b.setAttribute("aria-pressed",String(b===btn));
        draw();
      });
      btn.setAttribute("aria-pressed",String(i===0));
      legend.append(btn);
    });
    const use = action("이 지점으로 다시 찾기", () => {
      if (!selected) return;
      const x = left + selected[0]/scale, y = top + selected[1]/scale;
      search({lon: 360*x-180, lat: Math.atan(Math.sinh(Math.PI*(1-2*y))) * 180/Math.PI});
    });
    use.disabled = true;
    function choose(x,y) {
      selected = [Math.max(8, Math.min(504,x)), Math.max(8,Math.min(376,y))];
      use.disabled = false;
      draw();
    }
    canvas.onclick = (e) => choose(e.offsetX * 512 / canvas.clientWidth, e.offsetY * 384 / canvas.clientHeight);
    canvas.onkeydown = (e) => {
      const move = {ArrowRight:[1,0],ArrowLeft:[-1,0],ArrowDown:[0,1],ArrowUp:[0,-1]}[e.key];
      if (!move) return;
      e.preventDefault();
      const [x,y] = selected || turn;
      choose(x+move[0]*8,y+move[1]*8);
    };
    controls.append(background,use);
    card.append(legend,canvas,credit,el("p","지도에서 원하는 반환점을 누른 뒤 다시 찾아보세요. 새 지점은 조회할 때 TMAP에 전송돼요."),controls,note);
    draw();
  }
  return { clear };
})();
