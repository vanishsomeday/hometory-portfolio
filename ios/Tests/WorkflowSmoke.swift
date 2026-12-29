import Foundation

@main struct WorkflowSmoke {
  static func main() throws {
    precondition(Portion.parse("½모")?.0 == 0.5)
    precondition(Portion.parse("1½모")?.0 == 1.5)
    precondition(Portion.parse("반 모")?.1 == "모")
    precondition(Portion.parse("1/0개") == nil)
    precondition(Portion.convert(0.25, from: "kg", to: "g") == 250)
    precondition(Portion.convert(1, from: "개", to: "g") == nil)
    let first = try PaymentNotice("카드 승인 12,500원")
    let second = try PaymentNotice("카드 승인 12,500원")
    precondition(first.key == second.key && first.amount == 12500)
    for msg in ["승인취소 1,000원", "승인 1,000원 잔액 3,000원", "인증번호 123456", "승인거절 5원"] {
      precondition((try? PaymentNotice(msg)) == nil)
    }
    print("Workflow checks passed")
  }
}
