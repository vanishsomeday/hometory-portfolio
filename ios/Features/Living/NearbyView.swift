import MapKit
import SwiftUI

@MainActor private final class NearbySearch: ObservableObject {
  struct Place: Identifiable {
    let item: MKMapItem
    let metres: Int
    let id = UUID()
  }
  @Published var places: [Place] = []
  @Published var status = ""
  @Published var camera: MapCameraPosition = .automatic
  private var generation = UUID()
  func search(region: String, point: CLLocationCoordinate2D?, query: String) async {
    generation = UUID()
    let ticket = generation
    status = "검색 중…"
    places = []
    do {
      let center: CLLocation
      if let point {
        center = CLLocation(latitude: point.latitude, longitude: point.longitude)
      } else {
        guard !region.isEmpty else {
          status = "지역을 입력하거나 현재 위치를 선택하세요."
          return
        }
        let regionRequest = MKLocalSearch.Request()
        regionRequest.naturalLanguageQuery = region
        let area = try await MKLocalSearch(request: regionRequest).start()
        guard let first = area.mapItems.first?.placemark.location else { throw APIError.invalid }
        center = first
      }
      let request = MKLocalSearch.Request()
      request.region = MKCoordinateRegion(
        center: center.coordinate, latitudinalMeters: 2200, longitudinalMeters: 2200)
      request.naturalLanguageQuery = query
      request.resultTypes = .pointOfInterest
      let result = try await MKLocalSearch(request: request).start()
      guard ticket == generation else { return }
      camera = .region(request.region)
      places = result.mapItems.compactMap { item in
        guard let meters = item.placemark.location?.distance(from: center), meters <= 1000 else {
          return nil
        }
        return Place(item: item, metres: Int(meters))
      }.sorted { $0.metres < $1.metres }
      status = places.isEmpty ? "1km 안에서 찾지 못했어요." : "반경 1km · 거리순"
    } catch { if ticket == generation { status = "검색 결과가 없어요. 지역이나 검색어를 확인하세요." } }
  }
}
struct NearbyView: View {
  @StateObject private var location = StartLocation()
  @StateObject private var search = NearbySearch()
  @State private var area = ""
  @State private var query = "편의점"
  @State private var map = false
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        TextField("지역 이름", text: $area).textFieldStyle(.roundedBorder).onChange(of: area) {
          if !area.isEmpty { location.cancel() }
        }
        Button("현재 위치 사용") {
          area = ""
          location.request()
        }
        if !location.info.isEmpty { Text(location.point == nil ? location.info : "현재 위치 선택됨") }
        ScrollView(.horizontal, showsIndicators: false) {
          HStack {
            ForEach(["편의점", "마트", "약국", "병원", "음식점", "카페", "세탁소"], id: \.self) { kind in
              Button(kind) {
                query = kind
                run()
              }.padding(10).background(kind == query ? Color.apricot : .white, in: Capsule())
            }
          }
        }
        TextField("검색어", text: $query).textFieldStyle(.roundedBorder).onSubmit(run)
        Button("동네 검색", action: run).houseAction()
        Text(search.status)
        Toggle("지도에서 보기", isOn: $map)
        if map && !search.places.isEmpty {
          Map(position: $search.camera) { ForEach(search.places) { p in Marker(item: p.item) } }
            .frame(height: 260)
        }
        ForEach(search.places) { p in
          Button {
            p.item.openInMaps()
          } label: {
            LabeledContent(p.item.name ?? query, value: "\(p.metres)m ›").padding().raised()
          }
        }
        Text("영업시간은 방문 전 매장에 확인해 주세요.").font(.footnote)
      }.padding()
    }.background(Color.paper).navigationTitle("우리 동네 상권").navigationBarTitleDisplayMode(.inline)
  }
  private func run() {
    Task { await search.search(region: area, point: location.point, query: query) }
  }
}
