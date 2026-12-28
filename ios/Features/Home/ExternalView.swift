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
    let day: String
    let reference, paid, difference: Int
    let percent: Double
  }
  struct Query: Encodable, Equatable {
    var day = "", name = "", region = "서울", variety = "", grade = ""
    var category = 200
    var grams: Double?
    var amount: Int?
  }
  let model: ChatModel
  @State private var query: Query
  @State private var info = ""
  @State private var busy = false
  init(model: ChatModel, line: ReceiptLine, day: String) {
    self.model = model
    var q = Query()
    q.day = day
    q.name = line.name ?? ""
    q.amount = line.amount
    if let count = line.quantity, let unit = line.unit?.lowercased(), ["g", "kg"].contains(unit) {
      q.grams = count * (unit == "kg" ? 1000 : 1)
    }
    _query = State(initialValue: q)
  }
  var body: some View {
    Form {
      Section("aT 소매가격 · " + query.day) {
        TextField("품목", text: $query.name)
        Picker("조사 지역", selection: $query.region) {
          Text("선택").tag("")
          ForEach(
            "서울 부산 대구 인천 광주 대전 울산 수원 강릉 춘천 청주 전주 포항 제주 의정부 순천 안동 창원 용인 세종 성남 고양 천안 김해".components(
              separatedBy: " "), id: \.self
          ) { Text($0).tag($0) }
        }
        Picker("분류", selection: $query.category) {
          ForEach(Array(["식량작물", "채소류", "특용작물", "과일류", "축산물", "수산물"].enumerated()), id: \.offset) {
            i, x in Text(x).tag(100 * (i + 1))
          }
        }
        TextField("품종 · 공공데이터포털 표기", text: $query.variety)
        TextField("등급 · 예시 상, 중", text: $query.grade)
        LabeledContent("총중량 (g)") {
          TextField("그램", value: $query.grams, format: .number.grouping(.never)).keyboardType(
            .decimalPad)
        }
        TextField("구매일 YYYY-MM-DD", text: $query.day)
        TextField("할인 후 결제액 (원)", value: $query.amount, format: .number.grouping(.never))
          .keyboardType(.numberPad)
      }
      Section {
        Text("구매일에 자료가 없으면 이전 7일까지 확인합니다. 품종이나 무게가 불분명하면 비교를 건너뛰세요. 영수증은 그대로 저장할 수 있어요.").font(
          .footnote)
        if busy { ProgressView() } else { Button("시세 비교") { Task { await load() } } }
        if !info.isEmpty { Text(info) }
      }
    }.houseSurface().navigationTitle("소매 시세 비교").navigationBarTitleDisplayMode(.inline).disabled(
      busy
    ).onChange(of: query) { info = "" }
  }
  private func load() async {
    guard !query.region.isEmpty, !query.day.isEmpty, !query.name.isEmpty, !query.grade.isEmpty,
      !query.variety.isEmpty, (query.grams ?? 0) > 0, (query.amount ?? 0) > 0
    else {
      info = "영수증의 날짜와 금액, 비교 조건을 확인해 주세요."
      return
    }
    busy = true
    info = ""
    defer { busy = false }
    do {
      let r: Lookup<Quote> = try await model.food("external/price", JSONEncoder().encode(query))
      if let x = r.items.first {
        info =
          "aT · \(query.region) · \(x.day)\n1kg당 시세 \(x.reference.formatted())원 · 구매가 \(x.paid.formatted())원\n시세 대비 \(x.percent)% · 총 \(x.difference.formatted())원 차이"
      } else {
        info = r.notice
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
  }
  let model: ChatModel
  @StateObject private var location = StartLocation()
  @State private var origin = ""
  @State private var minutes = 30
  @State private var trips = [Trip]()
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
        Text("조회할 때 출발 장소 또는 좌표를 서버와 TMAP에 전달합니다. 장소명은 첫 검색 결과가 출발지이므로 결과에서 확인해 주세요.").font(
          .footnote)
      }
      Button {
        Task { await load() }
      } label: {
        Text("왕복 코스 조회").houseAction()
      }.buttonStyle(.plain).listRowInsets(EdgeInsets()).listRowBackground(Color.clear).disabled(
        origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && location.point == nil)
      if busy { ProgressView("왕복 시간을 계산하고 있어요") }
      if !info.isEmpty { Text(info) }
      ForEach(trips.indices, id: \.self) { i in
        let x = trips[i]
        Section(i == 0 ? "목표 시간에 가장 가까운 코스" : "다른 코스") {
          DisclosureGroup(
            isExpanded: Binding(
              get: { expanded == i },
              set: { open in
                expanded = open ? i : nil
                if open { onSelect("\(x.name) 왕복 약 \(x.minutes)분 · \(x.meters)m", minutes, origin) }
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
            VStack(alignment: .leading) {
              Text(x.origin + " → " + x.name + " → " + x.origin)
              Text("약 \(x.minutes)분 · \(x.meters.formatted())m").font(.headline)
              Text("구간별 길 안내").font(.caption)
            }
          }
        }
      }
    }.houseSurface().navigationTitle("동네 산책").navigationBarTitleDisplayMode(.inline).disabled(busy)
      .onDisappear { location.cancel() }
  }
  private func clear() {
    expanded = nil
    info = ""
    trips = []
  }
  private func load() async {
    busy = true
    clear()
    defer { busy = false }
    let q = Query(
      origin: origin, minutes: minutes, lat: location.point?.latitude,
      lon: location.point?.longitude)
    do {
      let r: Lookup<Trip> = try await model.food("external/walk", JSONEncoder().encode(q))
      trips = r.items.filter { trip in
        let seconds = trip.seconds ?? trip.minutes * 60
        return (q.minutes * 48...q.minutes * 60).contains(seconds)
      }
      info =
        trips.isEmpty && ["ok", "empty"].contains(r.status)
        ? "왕복 \(q.minutes)분에 맞는 길을 찾지 못했어요. 출발지나 시간을 바꿔 보세요." : r.notice
    } catch { info = error.localizedDescription }
  }
}
