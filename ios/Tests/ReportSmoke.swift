import Foundation

@main struct ReportSmoke {
  static func main() throws {
    let samples: [(Int, LotTiming.Level)] = [
      (-1, .urgent), (0, .urgent), (1, .urgent), (3, .urgent), (4, .middle),
      (6, .middle), (7, .early), (10, .early),
    ]
    for (days, level) in samples {
      precondition(LotTiming(days: days, span: 10, check: false, estimated: false).level == level)
    }
    precondition(LotTiming(days: 1, span: 1, check: false, estimated: true).label == "추정 소비기한 내일까지")
    precondition(LotTiming(days: 0, span: nil, check: true, estimated: true).label == "오늘 확인")
    precondition(LotTiming(days: 8, span: 30, check: false, estimated: false).level == .urgent)
    precondition(LotTiming(days: 5, span: 4, check: false, estimated: false).level == .middle)
    let sample =
      #"{"end":"2026-12-29","week_total":300,"total":1700,"budgets":{"weekly":0},"categories":[["식비",1500],["기타",200]]}"#
    let wallet = try JSONDecoder().decode(WalletReport.self, from: Data(sample.utf8))
    precondition(wallet.categories.first?.amount == 1500)
    precondition(WalletReport.balance(wallet.budgets["weekly"], wallet.week_total) == "300원 초과")
    let data = try wallet.payload(month: "", week: "0")
    let body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    precondition(body["monthly"] is NSNull && body["weekly"] as? Int == 0)
    precondition(body["as_of"] as? String == wallet.end)
    let list =
      #"{"shopping":["우유"],"hidden":["두부"],"suggestions":[{"name":"계란","reason":"2개 남았어요"}]}"#
    let shopping = try JSONDecoder().decode(ShoppingReport.self, from: Data(list.utf8))
    precondition(shopping.suggestions.first?.id == "계란" && shopping.shopping == ["우유"])
    print("Report checks passed")
  }
}
