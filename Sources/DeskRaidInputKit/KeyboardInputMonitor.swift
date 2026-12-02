import AppKit
import CoreGraphics

@MainActor
public protocol KeyboardMonitoring: AnyObject {
    var onKey: ((InputStroke) -> Void)? { get set }
    var onClick: ((InputStroke) -> Void)? { get set }
    /// One trackpad gesture or scroll outside the app, counted once; the stroke's
    /// `isSynthetic` flags software-posted ones.
    var onGesture: ((InputStroke) -> Void)? { get set }
    var isRunning: Bool { get }
    func start() -> Bool
    func stop()
}

@MainActor
public final class KeyboardInputMonitor: KeyboardMonitoring {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var gestureTap: CFMachPort?
    private var gestureSource: CFRunLoopSource?
    private var gestures = GestureCounter()
    deinit {
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopSourceInvalidate(source) }
        if let gestureTap { CFMachPortInvalidate(gestureTap) }
        if let gestureSource { CFRunLoopSourceInvalidate(gestureSource) }
    }
    /// Whether our own app is the active one. Injected because the helper has no `NSApp`: it
    /// answers with the frontmost application's PID, and the app keeps the AppKit answer.
    public var isAppActive: @MainActor () -> Bool
    /// Whether the topmost window at a Quartz point (origin at the primary display's top-left) is
    /// one of ours. Injected for the same reason: the helper answers by owner PID.
    public var isOwnWindow: @MainActor (CGPoint) -> Bool

    /// Both defaults are the `NSApp`-based answers below, so a consumer that does not pass them
    /// behaves exactly as before.
    public init(isAppActive: @escaping @MainActor () -> Bool = { NSApp?.isActive ?? false },
                isOwnWindow: @escaping @MainActor (CGPoint) -> Bool = KeyboardInputMonitor.ownWindow(at:)) {
        self.isAppActive = isAppActive
        self.isOwnWindow = isOwnWindow
    }
    public var onKey: ((InputStroke) -> Void)?
    public var onClick: ((InputStroke) -> Void)?
    public var onGesture: ((InputStroke) -> Void)?
    public var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    public static func shouldHandleGlobally(targetPID: Int64, ownPID: Int64, appIsActive: Bool) -> Bool {
        // The early tap can carry a stale target PID. While our app is active,
        // AppKit's local monitor owns input regardless of that annotation.
        !appIsActive && targetPID != ownPID
    }

    /// A click belongs to the window under the pointer, not to the active app:
    /// right-clicking our window leaves another app active, and the local
    /// monitor already counts that click.
    public static func shouldHandleClickGlobally(targetPID: Int64, ownPID: Int64, overOwnWindow: Bool) -> Bool {
        // HID/session taps run before routing has settled, so a positive PID
        // can still name the previously active app. Our window takes priority:
        // AppKit's local monitor will receive and count this click.
        !overOwnWindow && targetPID != ownPID
    }

    /// Whether the topmost window at a Quartz point (origin at the primary
    /// display's top-left) is one of ours, menu bar item included.
    // This is the app's answer and the default `isOwnWindow`; the helper injects the
    // CGWindowListCopyWindowInfo lookup by owner PID that S0.3 measured against these seven
    // probe points, so both processes ask the same question of the same window server.
    public static func ownWindow(at point: CGPoint) -> Bool {
        guard let primary = NSScreen.screens.first else { return false }
        let number = NSWindow.windowNumber(at: NSPoint(x: point.x, y: primary.frame.maxY - point.y),
                                           belowWindowWithWindowNumber: 0)
        return number > 0 && NSApp?.window(withWindowNumber: number) != nil
    }

    public func start() -> Bool {
        if isRunning { return true }
        stop()
        guard CGPreflightListenEventAccess() else { return false }
        let mask = [CGEventType.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        // Listen at the earliest point first: the HID tap sees keys before any session
        // tap (Raycast, Alfred, BetterTouchTool) or system hotkey routing can claim them.
        // Fall back to the head of the session if macOS refuses a HID tap.
        // Target PID is not annotated yet at either point, so ownership falls back to app activity.
        let callback: CGEventTapCallBack = { _, type, event, pointer in
            guard let pointer else { return Unmanaged.passUnretained(event) }
            // This source is installed exclusively on the main run loop.
            MainActor.assumeIsolated {
                let monitor = Unmanaged<KeyboardInputMonitor>.fromOpaque(pointer).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if CGPreflightListenEventAccess(), let tap = monitor.tap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                } else {
                    let targetPID = event.getIntegerValueField(.eventTargetUnixProcessID)
                    let ownPID = Int64(ProcessInfo.processInfo.processIdentifier)
                    switch type {
                    case .keyDown, .flagsChanged:
                        if KeyboardInputMonitor.shouldHandleGlobally(targetPID: targetPID, ownPID: ownPID,
                                                                     appIsActive: monitor.isAppActive()),
                           let key = NSEvent(cgEvent: event), let stroke = InputStroke(event: key) { monitor.onKey?(stroke) }
                    case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                        if KeyboardInputMonitor.shouldHandleClickGlobally(
                               targetPID: targetPID, ownPID: ownPID,
                               overOwnWindow: monitor.isOwnWindow(event.location)),
                           let click = NSEvent(cgEvent: event), let stroke = InputStroke(event: click) { monitor.onClick?(stroke) }
                    default: break
                    }
                }
            }
            // Listen-only: never consume, alter or re-post the user's key.
            return Unmanaged.passUnretained(event)
        }
        let info = Unmanaged.passUnretained(self).toOpaque()
        let makeTap = { (location: CGEventTapLocation) in
            CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .listenOnly,
                              eventsOfInterest: mask, callback: callback, userInfo: info)
        }
        guard let port = makeTap(.cghidEventTap) ?? makeTap(.cgSessionEventTap),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return false }
        tap = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        startGestures()
        return isRunning
    }

    /// Raw window-server types the trackpad uses: 29 carries pinch, rotate and swipe (`NSEvent` names which),
    /// 30 the Dock's swipes between Spaces and into Mission Control. Neither has a `CGEventType` case.
    private static let gestureType: UInt32 = 29
    private static let dockSwipeType: UInt32 = 30

    /// Scrolls and gestures on a tap of their own, at session level where the window server has already
    /// turned touches into gestures. Best effort: keys and clicks never depend on it.
    private func startGestures() {
        let mask = [CGEventType.scrollWheel.rawValue, Self.gestureType, Self.dockSwipeType]
            .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1) }
        let callback: CGEventTapCallBack = { _, type, event, pointer in
            guard let pointer else { return Unmanaged.passUnretained(event) }
            MainActor.assumeIsolated {
                let monitor = Unmanaged<KeyboardInputMonitor>.fromOpaque(pointer).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if CGPreflightListenEventAccess(), let tap = monitor.gestureTap { CGEvent.tapEnable(tap: tap, enable: true) }
                } else {
                    monitor.handleGesture(type: type, event: event)
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return }
        gestureTap = port
        gestureSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func handleGesture(type: CGEventType, event: CGEvent) {
        guard onGesture != nil else { return }
        let input: GestureCounter.Input
        switch type.rawValue {
        case CGEventType.scrollWheel.rawValue:
            input = .scroll(phase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
                            momentum: event.getIntegerValueField(.scrollWheelEventMomentumPhase))
        case Self.dockSwipeType:
            input = .gesture
        case Self.gestureType:
            // Type 29 also carries plain touches and gesture bounds: only the gestures themselves count.
            guard let kind = NSEvent(cgEvent: event)?.type, [.magnify, .rotate, .swipe, .smartMagnify].contains(kind) else { return }
            input = .gesture
        default:
            return
        }
        // Counted first: scrolls arrive many times a second, and only a gesture's start pays for the window lookup.
        // A gesture over our own windows scrolls them; it is not an attack.
        let ownPID = Int64(ProcessInfo.processInfo.processIdentifier)
        guard gestures.counts(input, at: ProcessInfo.processInfo.systemUptime),
              KeyboardInputMonitor.shouldHandleClickGlobally(targetPID: event.getIntegerValueField(.eventTargetUnixProcessID),
                                                             ownPID: ownPID, overOwnWindow: isOwnWindow(event.location))
        else { return }
        let kind: InputStroke.GestureKind
        switch input {
        case .scroll(let phase, let momentum): kind = .scroll(phase: phase, momentum: momentum)
        case .gesture: kind = .discrete
        }
        let synthetic = SyntheticInput.isSynthetic(sourcePID: event.getIntegerValueField(.eventSourceUnixProcessID))
        onGesture?(InputStroke.gesture(kind, synthetic: synthetic, timestamp: ProcessInfo.processInfo.systemUptime))
    }

    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
        tap = nil
        if let gestureTap { CGEvent.tapEnable(tap: gestureTap, enable: false); CFMachPortInvalidate(gestureTap) }
        if let gestureSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), gestureSource, .commonModes) }
        gestureSource = nil
        gestureTap = nil
    }
}
