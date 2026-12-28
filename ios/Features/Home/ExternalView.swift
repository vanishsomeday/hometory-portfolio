import CoreLocation
import SwiftUI

private struct Lookup<Item: Decodable & Sendable>: Decodable, Sendable {
  let status: String
  let items: [Item]
  let day: String?
  let confirmed: [String]?
  let as_of: String?
  var notice: String {
    switch status {
    case "ok": return ""
    case "snapshot": return "실시간 확인이 어려워 농사로 공개 목록을 표시합니다."
    case "unconfigured": return "서버에 조회용 키가 아직 등록되지 않았어요."
    case "empty": return "조건에 맞는 자료가 없어요."
    default: return "제공기관에 연결하지 못했어요. 잠시 후 다시 시도해 주세요."
    }
  }
}

struct MonthlyView: View {
  let model: ChatModel
  let home: FoodHome
  @State private var result: Lookup<String>?
  @State private var busy = false
  @State private var error = ""
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        HStack {
          VStack(alignment: .leading, spacing: 7) {
            Text("이달의 제철 식재료").font(.title3.bold()).foregroundStyle(Color.inkOrange)
            Text("재료를 눌러 만들 수 있는 요리를 확인하세요.").font(.subheadline).foregroundStyle(Color.noteInk)
          }
          Spacer(minLength: 4)
          Text(Date.now.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).month()))
            .font(.subheadline.bold()).fixedSize().padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(Color.pineInk).background(Color.springLeaf, in: Capsule())
        }
        if let result {
          if !result.items.isEmpty {
            SeasonalGrid(names: result.items, model: model)
          } else if result.status == "ok" || result.status == "empty" {
            Text("이번 달에 새로 추천할 재료가 없어요.").padding().raised()
          }
          if !result.notice.isEmpty && result.status != "empty" { Text(result.notice) }
          if let budget = home.preferences.weekly {
            LabeledContent("이번 주 남은 식비", value: "\((budget-home.spent).formatted())원").font(
              .headline)
          }
          VStack(alignment: .leading, spacing: 6) {
            Text("농촌진흥청 농사로 · 공공데이터포털")
            if let day = result.as_of { Text("목록 기준일 · " + day) }
            if let day = result.day, let names = result.confirmed, !names.isEmpty {
              Text("확인일 " + day + " · " + names.joined(separator: ", "))
            }
          }.font(.footnote).foregroundStyle(Color.noteInk)
        }
        if busy { ProgressView("제철 재료를 찾고 있어요").frame(maxWidth: .infinity) }
        if !error.isEmpty { Text(error) }
      }.padding(20)
    }.background(Color.paper).navigationTitle("냉장노트")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        Button {
          Task { await load() }
        } label: {
          Label("다시 조회", systemImage: "arrow.clockwise")
        }.disabled(busy)
      }
      .refreshable { await load() }.task { if result == nil { await load() } }
  }
  private func load() async {
    guard !busy else { return }
    busy = true
    error = ""
    result = nil
    defer { busy = false }
    do { result = try await model.food("external/month") } catch {
      self.error = error.localizedDescription
    }
  }
}

struct MarketView: View {
  struct Quote: Decodable, Sendable {
    let day, variety, grade: String
    let reference, paid, difference: Int
  }
  struct Query: Encodable, Equatable {
    var day = "", name = "", region = "서울"
    var grams: Double?
    var amount: Int?
  }
  let model: ChatModel
  let home: FoodHome?
  let purchased: String
  @State private var query: Query
  @State private var info = ""
  @State private var busy = false
  @State private var quotes = [Quote]()
  @State private var selected: Int?
  @FocusState private var entering: Bool
  init(model: ChatModel, line: ReceiptLine, day: String, home: FoodHome? = nil) {
    self.model = model
    self.home = home
    var q = Query()
    q.day = FoodInput.validDay(day) ? day : ReceiptLine.day.string(from: Date())
    q.name = line.name ?? ""
    q.amount = line.amount
    purchased = (line.quantity?.formatted() ?? "") + (line.unit ?? "")
    if let count = line.quantity, let unit = line.unit?.lowercased(), ["g", "kg"].contains(unit) {
      q.grams = count * (unit == "kg" ? 1000 : 1)
    }
    _query = State(initialValue: q)
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Text("식재료 시세 비교").font(.headline).foregroundStyle(Color.apricot)
        Text("같은 무게로 맞춰 \(query.region)에서 보통 얼마에 파는지 비교해요.").font(.footnote)
        VStack(alignment: .leading, spacing: 10) {
          Text("무엇을 샀나요?").font(.footnote).foregroundStyle(.secondary)
          HStack {
            TextField("예를 들어 대파", text: $query.name).font(.title3.bold()).focused($entering)
            if !purchased.isEmpty { Text(purchased) }
          }
          if let home, !home.stock.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
              HStack {
                ForEach(Array(Set(home.stock.map(\.name))).sorted(), id: \.self) { name in
                  Button(name) {
                    query.name = name
                    query.grams = nil
                    query.amount = nil
                  }.buttonStyle(.bordered)
                }
              }
            }
          }
        }.padding(16).raised(10)
        VStack(alignment: .leading, spacing: 12) {
          Text("무게").bold()
          HStack {
            TextField("포장에 적힌 무게", value: $query.grams, format: .number.grouping(.never))
              .keyboardType(.decimalPad).focused($entering)
            Text("g")
          }.padding(12).background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 9))
          Text("결제 금액").bold()
          HStack {
            TextField("이 재료에 쓴 금액", value: $query.amount, format: .number.grouping(.never))
              .keyboardType(.numberPad).focused($entering)
            Text("원")
          }.padding(12).background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 9))
          Picker("구매 지역", selection: $query.region) {
            ForEach(
              "서울 부산 대구 인천 광주 대전 울산 수원 강릉 춘천 청주 전주 포항 제주 의정부 순천 안동 창원 용인 세종 성남 고양 천안 김해".components(
                separatedBy: " "), id: \.self
            ) { Text($0).tag($0) }
          }.pickerStyle(.menu).labelsHidden().frame(maxWidth: .infinity, alignment: .trailing)
            .overlay(alignment: .leading) { Text("구매 지역") }
          DatePicker(
            "구매일",
            selection: Binding(
              get: { ReceiptLine.day.date(from: query.day) ?? Date() },
              set: { query.day = ReceiptLine.day.string(from: $0) }), in: ...Date(),
            displayedComponents: .date)
        }.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 10))
        if (query.grams ?? 0) <= 0 {
          Text("한 단이나 한 봉지는 무게가 달라요. 포장지에서 g 표시를 찾아보세요. 1kg은 1,000g이에요.").font(.footnote)
        }
        Button {
          entering = false
          Task { await load() }
        } label: {
          Text(busy ? "가격을 찾고 있어요…" : "내가 산 가격 비교하기").houseAction()
        }.buttonStyle(.plain)
        if !info.isEmpty { Text(info) }
        if !quotes.isEmpty {
          Text("포장지와 맞는 항목이 있나요?").bold()
          ForEach(quotes.indices, id: \.self) { index in
            let x = quotes[index]
            Button {
              selected = index
            } label: {
              HStack {
                Text(x.variety + " · " + x.grade + "등급")
                Spacer()
                Text((Double(x.reference) * (query.grams ?? 0) / 1000).rounded().formatted() + "원")
                if selected == index { Image(systemName: "checkmark") }
              }.padding(14).background(.white, in: RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain)
          }
          if let selected, quotes.indices.contains(selected) {
            let quote = quotes[selected]
            VStack(alignment: .leading, spacing: 8) {
              Text(
                quote.difference == 0
                  ? "시세와 같은 가격이에요."
                  : "시세보다 " + abs(quote.difference).formatted() + "원 "
                    + (quote.difference < 0 ? "저렴하게 샀어요." : "더 냈어요.")
              ).bold()
              Text(
                "aT 소매가격 · \(query.region) · \(quote.day) · 1kg당 \(quote.reference.formatted())원"
              ).font(.footnote)
            }.padding(16).background(
              Color.apricot.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
          } else {
            Text("품종이나 등급을 모르면 위 가격 범위만 참고하세요.").font(.footnote)
          }
        }
      }.padding(20).disabled(busy)
    }.scrollDismissesKeyboard(.interactively).background(Color.paper)
      .navigationTitle("냉장노트").navigationBarTitleDisplayMode(.inline)
      .safeAreaInset(edge: .bottom) {
        if let home {
          NavigationLink {
            MonthlyView(model: model, home: home)
          } label: {
            Text("이 달의 제철 식재료 보기").houseAction(primary: false)
          }.buttonStyle(.plain).padding(.horizontal, 20).background(Color.paper)
        }
      }
      .onChange(of: query) {
        info = ""
        quotes = []
        selected = nil
      }
  }
  private func load() async {
    guard !busy else { return }
    guard !query.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      info = "식재료 이름을 입력해 주세요."
      return
    }
    guard (query.grams ?? 0) > 0, (query.amount ?? 0) > 0 else {
      info = "무게와 실제 결제 금액이 있어야 비교할 수 있어요."
      return
    }
    busy = true
    info = ""
    selected = nil
    quotes = []
    defer { busy = false }
    do {
      let r: Lookup<Quote> = try await model.food("external/price", JSONEncoder().encode(query))
      quotes = r.items
      if quotes.isEmpty {
        info = r.status == "empty" ? "최근 일주일 동안 같은 이름과 무게 단위로 조사한 가격이 없어요." : "지금은 시세를 불러올 수 없어요."
      }
    } catch { info = error.localizedDescription }
  }
}
@MainActor final class StartLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  @Published var point: CLLocationCoordinate2D?
  @Published var info = ""
  private var pending = false
  override init() {
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
  }
  func request() {
    pending = true
    point = nil
    info = "위치를 확인하고 있어요."
    if manager.authorizationStatus == .notDetermined {
      manager.requestWhenInUseAuthorization()
    } else {
      resolve()
    }
  }
  private func resolve() {
    guard pending else { return }
    switch manager.authorizationStatus {
    case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
    case .notDetermined: break
    default:
      cancel()
      info = "위치 권한이 없어요. 출발 장소를 입력해 주세요."
    }
  }
  func cancel() {
    pending = false
    point = nil
    info = ""
    manager.stopUpdatingLocation()
  }
  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    Task { @MainActor in self.resolve() }
  }
  nonisolated func locationManager(
    _ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]
  ) {
    let p = locations.last?.coordinate
    Task { @MainActor in
      guard self.pending else { return }
      self.pending = false
      self.point = p
      self.info = "현재 위치를 출발지로 선택했어요."
    }
  }
  nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    Task { @MainActor in
      guard self.pending else { return }
      self.cancel()
      self.info = "위치를 찾지 못했어요. 출발 장소를 입력해 주세요."
    }
  }
}

struct WalkingView: View {
  struct Trip: Decodable, Sendable {
    let name, origin: String
    let minutes, meters: Int
    let outbound, inbound: [String]?
    let outMeters, backMeters, seconds: Int?
    let turnLat, turnLon: Double?
    let outLines, backLines: [[[Double]]]?
  }
  let onSelect: (String, Int, String) -> Void
  init(
    model: ChatModel, origin: String = "", minutes: Int = 30,
    onSelect: @escaping (String, Int, String) -> Void = { _, _, _ in }
  ) {
    self.model = model
    _origin = State(initialValue: origin)
    _minutes = State(initialValue: minutes)
    self.onSelect = onSelect
  }
  @State private var expanded: Int?
  @ViewBuilder private func directions(_ label: String, _ meters: Int?, _ steps: [String]?)
    -> some View
  {
    Text(label + (meters.map { " · " + $0.formatted() + "m" } ?? "")).font(.headline)
    if let steps, !steps.isEmpty {
      ForEach(steps.indices, id: \.self) { j in Text("\(j+1). " + steps[j]) }
    } else {
      Text("이 구간의 상세 안내가 제공되지 않았어요.")
    }
  }
  struct Query: Encodable {
    let origin: String
    let minutes: Int
    let lat, lon: Double?
    let heading: Int
    let waypoint: [String: Double]?
  }
  let model: ChatModel
  @StateObject private var location = StartLocation()
  @State private var origin = ""
  @State private var minutes = 30
  @State private var trips = [Trip]()
  @State private var heading = Int.random(in: 0..<8)
  @State private var routeID = UUID()
  @State private var custom = false
  @State private var chosen: Int?
  @State private var info = ""
  @State private var busy = false
  var body: some View {
    Form {
      Section {
        Label("왕복 \(minutes)분 이내", systemImage: "figure.walk").font(.title2.bold())
        Text("출발지로 돌아오는 시간까지 계산해요. 실제 시간은 걷는 속도와 신호에 따라 달라져요.").font(.footnote).foregroundStyle(
          .secondary)
        Stepper("목표 시간 \(minutes)분", value: $minutes, in: 5...240, step: 5).onChange(of: minutes) {
          clear()
        }
      }
      Section("출발지") {
        TextField("지역과 장소명 또는 역 이름", text: $origin).onChange(of: origin) {
          if !origin.isEmpty { location.cancel() }
          clear()
        }
        Button("현재 위치 선택") {
          origin = ""
          clear()
          location.request()
        }
        if !location.info.isEmpty { Text(location.info) }
        Text("조회할 때 출발지와 직접 고른 반환점을 서버와 TMAP에 전달해요. 장소명은 첫 검색 결과가 출발지이므로 결과에서 확인해 주세요.").font(
          .footnote)
      }
      Button {
        Task { await load() }
      } label: {
        Text(trips.isEmpty ? "왕복 코스 조회" : "다른 방향으로 다시 찾기").houseAction()
      }.buttonStyle(.plain).listRowInsets(EdgeInsets()).listRowBackground(Color.clear).disabled(
        origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && location.point == nil)
      if busy { ProgressView("왕복 시간을 계산하고 있어요") }
      if !info.isEmpty { Text(info) }
      ForEach(trips.indices, id: \.self) { i in
        let x = trips[i]
        Section(custom ? "직접 고른 반환점" : i == 0 ? "목표 시간에 가장 가까운 코스" : "다른 코스") {
          Text(x.origin + " → " + x.name).font(.headline)
          Text("왕복 약 \(x.minutes)분 · \(x.meters.formatted())m").bold()
          if custom && x.minutes > minutes {
            Text("목표보다 약 \(x.minutes-minutes)분 더 걸려요.").foregroundStyle(.red)
          }
          WalkMap(trip: x) { pin in Task { await load(pin) } }.id("\(routeID)-\(i)")
          Button(chosen == i ? "선택한 코스" : "이 코스 선택") {
            chosen = i
            onSelect("\(x.name) 왕복 약 \(x.minutes)분 · \(x.meters)m", minutes, origin)
            expanded = i
          }

          DisclosureGroup(
            isExpanded: Binding(
              get: { expanded == i },
              set: { open in
                expanded = open ? i : nil

              })
          ) {
            if let lat = x.turnLat, let lon = x.turnLon,
              let url = URL(string: "https://maps.apple.com/?ll=\(lat),\(lon)&q=반환점")
            {
              Link("지도에서 반환점 보기", destination: url).foregroundStyle(Color.pineInk)
            }
            directions("가는 길", x.outMeters, x.outbound)
            directions("돌아오는 길", x.backMeters, x.inbound)
          } label: {
            Text("구간별 길 안내")
          }
        }
      }
    }.houseSurface().navigationTitle("동네 산책").navigationBarTitleDisplayMode(.inline).disabled(busy)
      .onDisappear { location.cancel() }
  }
  private func clear() {
    expanded = nil
    info = ""
    chosen = nil
    custom = false
    trips = []
  }
  private func load(_ pin: CLLocationCoordinate2D? = nil) async {
    guard !busy else { return }
    busy = true
    info = ""
    expanded = nil
    defer { busy = false }
    let q = Query(
      origin: origin, minutes: minutes, lat: location.point?.latitude,
      lon: location.point?.longitude, heading: heading,
      waypoint: pin.map { ["lat": $0.latitude, "lon": $0.longitude] })
    if pin == nil { heading = (heading + 3) % 8 }
    do {
      let r: Lookup<Trip> = try await model.food("external/walk", JSONEncoder().encode(q))
      let matches = r.items.filter { trip in
        if pin != nil { return trip.name.hasPrefix("직접 선택한 반환점") }
        let seconds = trip.seconds ?? trip.minutes * 60
        return (q.minutes * 48...q.minutes * 60).contains(seconds)
      }
      guard !matches.isEmpty else {
        info =
          ["ok", "empty"].contains(r.status)
          ? (pin == nil ? "시간에 맞는 새 길이 없어요. 다른 방향을 찾아보세요." : "선택한 곳까지 걸어갈 길을 찾지 못했어요.") : r.notice
        return
      }
      chosen = nil
      trips = matches
      custom = pin != nil
      routeID = UUID()
    } catch { info = error.localizedDescription }
  }
}
