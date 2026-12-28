import MapKit
import SwiftUI

struct WalkMap: View {
  let trip: WalkingView.Trip
  let choose: (CLLocationCoordinate2D) -> Void
  @State private var pin: CLLocationCoordinate2D?
  @State private var leg = 0
  @State private var camera: MapCameraPosition = .automatic
  private func segments(_ raw: [[[Double]]]?) -> [[CLLocationCoordinate2D]] {
    (raw ?? []).compactMap { line in
      guard line.count > 1,
        line.allSatisfy({
          $0.count == 2 && (124...132).contains($0[0]) && (33...39).contains($0[1])
        })
      else { return nil }
      return line.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) }
    }
  }
  var body: some View {
    let out = segments(trip.outLines)
    let back = segments(trip.backLines)
    if let start = out.first?.first, let turn = out.last?.last, !back.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        Picker("경로 표시", selection: $leg) {
          Text("왕복").tag(0)
          Text("가는 길").tag(1)
          Text("오는 길").tag(2)
        }.pickerStyle(.segmented)
        MapReader { proxy in
          Map(position: $camera, interactionModes: [.pan, .zoom]) {
            if leg != 2 {
              ForEach(out.indices, id: \.self) { i in
                MapPolyline(coordinates: out[i]).stroke(.blue, lineWidth: 6)
              }
            }
            if leg != 1 {
              ForEach(back.indices, id: \.self) { i in
                MapPolyline(coordinates: back[i]).stroke(
                  .orange, style: StrokeStyle(lineWidth: 4, dash: [8, 6]))
              }
            }
            Marker("출발·도착", systemImage: "figure.walk", coordinate: start).tint(.blue)
            Marker("반환점", systemImage: "flag.fill", coordinate: turn).tint(.orange)
            if let pin { Marker("새 반환점", coordinate: pin).tint(.purple) }
          }.onTapGesture { point in pin = proxy.convert(point, from: .local) }
            .mapControls {
              MapCompass()
              MapScaleView()
            }
        }.frame(height: 290).clipShape(RoundedRectangle(cornerRadius: 10))
        HStack {
          Text("━ 가는 길").foregroundStyle(.blue)
          Text("┄ 오는 길").foregroundStyle(.orange)
          Spacer()
          Button("전체 보기") { camera = .automatic }
        }.font(.footnote.bold()).buttonStyle(.borderless)
        if let pin {
          HStack {
            Button("취소") { self.pin = nil }
            Spacer()
            Button("여기까지 왕복 길 찾기") { choose(pin) }.bold()
          }.buttonStyle(.borderless)
        } else {
          Text("지도를 누르면 다른 반환점을 고를 수 있어요.").font(.footnote)
        }
      }
    } else {
      Text("경로 좌표가 없어 지도를 그릴 수 없어요. 구간별 길 안내를 확인해 주세요.").font(.footnote)
    }
  }
}
