import AppIntents
import Foundation

struct PaymentIntent: AppIntent {
  static var title: LocalizedStringResource = "결제 승인 문자로 지출 기록"
  static var description = IntentDescription(
    "개인 자동화에서 신뢰하는 카드사 문자만 연결하세요. 팀 공용 가계부에 오늘 날짜로 금액만 등록합니다.")
  @Parameter(title: "승인 문자") var message: String
  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    let notice = try PaymentNotice(message)
    let row = ReceiptLine(
      name: "카드 결제", quantity: 1, unit: "건", amount: notice.amount, food: false, stock: false,
      location: "")
    let body = ReceiptForm(
      request_id: notice.key, merchant: "카드 결제", day: ReceiptLine.day.string(from: Date()),
      total: notice.amount, items: [row])
    struct Result: Decodable { let id: UUID }
    let data = try JSONEncoder().encode(body)
    if let model = ChatModel.activeHousehold, model.signedIn {
      let _: Result = try await model.food("receipts/confirm", data)
      model.refreshHousehold()
    } else {
      let api = TeamAPI(base: TeamAPI.production)
      guard let session = SessionStore(host: api.base.absoluteString).load() else {
        throw PaymentError.login
      }
      let _: Result = try await api.json(
        "receipts/confirm", token: session.access_token, payload: data)
    }
    return .result(dialog: "살림지갑에 결제 금액을 기록했어요.")
  }
}
