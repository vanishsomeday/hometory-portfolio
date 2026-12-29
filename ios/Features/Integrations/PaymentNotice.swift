import CryptoKit
import Foundation

enum PaymentError: LocalizedError {
  case unclear, login
  var errorDescription: String? {
    switch self {
    case .unclear: return "승인 문자에서 한 건의 원화 결제액을 확인할 수 없어요. 직접 입력해 주세요."
    case .login: return "홈토리를 열어 로그인한 뒤 다시 실행해 주세요."
    }
  }
}
struct PaymentNotice {
  let amount: Int
  let key: UUID
  init(_ raw: String) throws {
    guard raw.contains("승인"),
      !["취소", "거절", "실패", "예정", "환불", "승인번호", "인증번호"].contains(where: raw.contains)
    else { throw PaymentError.unclear }
    let pattern = try NSRegularExpression(
      pattern: #"(?<![0-9,.-])([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)\s*원"#)
    let matches = pattern.matches(in: raw, range: NSRange(raw.startIndex..., in: raw))
    guard matches.count == 1, let m = matches.first, let r = Range(m.range(at: 1), in: raw),
      let n = Int(raw[r].replacingOccurrences(of: ",", with: "")), (1...999_999_999).contains(n)
    else { throw PaymentError.unclear }
    amount = n
    let bytes = Array(SHA256.hash(data: Data(raw.utf8)))
    key = UUID(
      uuid: (
        bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8],
        bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
      ))
  }
}
