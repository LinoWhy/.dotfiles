import Carbon
import Foundation

func reportChange() {
    guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
          let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return }
    let id = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    guard id != CommandLine.arguments.last else { return }
    print(id)
    exit(0)
}

let parent = getppid()
guard parent > 1 else { exit(1) }
let lifetime = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: .main)
lifetime.setEventHandler { exit(0) }
lifetime.resume()

// Subscribe before checking to cover changes between launches.
let change = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
DistributedNotificationCenter.default().addObserver(forName: change, object: nil, queue: .main) { _ in reportChange() }
reportChange()
RunLoop.main.run()
