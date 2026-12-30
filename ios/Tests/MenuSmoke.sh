#!/bin/bash
# macOS-only. Exercise the drawer buttons in a private window with no account or network.
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -f "$d/Drawer.swift" "$d/menu"; rmdir "$d"' EXIT
sed -n '1,/^struct HouseHelp:/{ /^struct HouseHelp:/!p; }' Features/Home/HouseDrawer.swift > "$d/Drawer.swift"
sed -n '/^extension HousePage {/,/^}/p' Features/Home/HouseDrawer.swift >> "$d/Drawer.swift"
sed -n '/^enum HousePage:/,/^}/p' Features/Home/HouseStyle.swift >> "$d/Drawer.swift"
sed -n '/^struct HouseTabs:/,/^}/p' Features/Home/HouseStyle.swift >> "$d/Drawer.swift"
cat >> "$d/Drawer.swift" <<'SWIFT'
@MainActor class ChatModel: ObservableObject {
  struct Room: Identifiable { let thread: UUID; var id: UUID { thread }; let title: String }
  struct Turn: Identifiable { var id = UUID(); var threadID: UUID?; var question: String }
  var menuOrder = HousePage.defaultMenu
  var recentChats = [Turn]()
  var rooms = [Room]()
  var pending: UUID?
  var historyError: String?
  func refreshRooms() async {}
  func saveMenu(_ pages: [HousePage]) { menuOrder = pages }
}
@main struct MenuSmoke {
 @MainActor static func main() {
  _ = NSApplication.shared
  let frame = NSRect(x:0,y:0,width:226,height:950)
  let window = NSWindow(contentRect:frame,styleMask:[.borderless],backing:.buffered,defer:false)
  let model = ChatModel()
  var results = [String]()
  let host = NSHostingView(rootView: HouseDrawer(model:model,name:"Test",busy:false,close:{}) { action in
    switch action {
    case .page(let page): results.append(page.menuTitle)
    case .help: results.append("고객센터")
    case .settings: results.append("설정")
    case .logout: results.append("로그아웃")
    case .newChat: results.append("새 채팅")
    default: break
    }
  })
  window.contentView = host
  window.setContentSize(frame.size)
  window.alphaValue = 0
  window.orderFront(nil)
  host.layoutSubtreeIfNeeded()
  RunLoop.main.run(until:Date().addingTimeInterval(0.3))
  func click(_ x: CGFloat,_ y: CGFloat) {
   for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
    let event = NSEvent.mouseEvent(with:kind, location:NSPoint(x:x,y:host.bounds.height-y),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
    window.sendEvent(event)
    RunLoop.main.run(until:Date().addingTimeInterval(0.035))
   }
  }
  for y: CGFloat in [172,229,283,337,391,445,808,858,908] { click(72,y) }
  print("Menu taps",results)
  if results != ["새 채팅"] + model.menuOrder.map({$0.menuTitle}) + ["고객센터","설정","로그아웃"] { exit(1) }
  var starts = 0
  var page = HousePage.home
  let tabs = HouseTabs(page: Binding(get: { page }, set: { page = $0 })) { starts += 1 }
  let bar = NSHostingView(rootView: tabs.buttonStyle(.plain).frame(width: 390, height: 88))
  window.contentView = bar
  window.setContentSize(NSSize(width: 390, height: 88))
  bar.layoutSubtreeIfNeeded()
  RunLoop.main.run(until: Date().addingTimeInterval(0.2))
  for x: CGFloat in [40, 40, 118, 40] {
    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      window.sendEvent(NSEvent.mouseEvent(with: kind, location: NSPoint(x: x, y: 40),
        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
      RunLoop.main.run(until: Date().addingTimeInterval(0.035))
    }
  }
  print("New chat taps", starts, "return page", page)
  precondition(starts == 3 && page == .stock)
 }
}
SWIFT
xcrun swiftc -parse-as-library Entry/ChagokColors.swift "$d/Drawer.swift" -o "$d/menu"
"$d/menu"
