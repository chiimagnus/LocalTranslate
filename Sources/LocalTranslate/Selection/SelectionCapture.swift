import AppKit
import ApplicationServices

/// Read the live selection before Tinycast opens its result window. Some web
/// views expose the marker range on an AXWebArea rather than the focused node.
@MainActor
enum SelectionCapture {
    enum Failure: LocalizedError {
        case permission, sourceChanged, noSelection, ambiguous
        var errorDescription: String? {
            switch self {
            case .permission: "本地读取程序没有辅助功能权限；未请求额外权限。"
            case .sourceChanged: "来源 App、窗口或焦点已改变，请在原位置重新触发。"
            case .noSelection: "来源 App 未提供可读取的选区。"
            case .ambiguous: "无法唯一确认当前网页的选区，请在原位置重新触发。"
            }
        }
    }

    static func capture(bundleID: String) throws -> String {
        guard AXIsProcessTrusted() else { throw Failure.permission }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == bundleID,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { throw Failure.sourceChanged }

        let application = AXUIElementCreateApplication(app.processIdentifier)
        let window = element(attribute(application, kAXFocusedWindowAttribute))

        // Chromium-based browsers activate their native accessibility tree when
        // an assistive client queries the application's role. Query it before
        // asking for focus; a web renderer may need time to publish its tree.
        _ = attribute(application, kAXRoleAttribute)
        let deadline = ContinuousClock.now + .seconds(2)
        let focusDeadline = ContinuousClock.now + .milliseconds(750)
        var focused = focusedElement(in: application, window: window)
        while focused == nil, ContinuousClock.now < focusDeadline {
            Thread.sleep(forTimeInterval: 0.05)
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                  sameElement(window, element(attribute(application, kAXFocusedWindowAttribute)))
            else { throw Failure.sourceChanged }
            focused = focusedElement(in: application, window: window)
        }

        // Prefer the focus chain. The web selection belongs to the web area,
        // even when the focused element is a paragraph, link or inline control.
        var cursor = focused
        for _ in 0..<16 {
            guard let current = cursor, ContinuousClock.now < deadline else { break }
            guard let role = attribute(current, kAXRoleAttribute) as? String else {
                throw Failure.noSelection
            }
            let subrole = attribute(current, kAXSubroleAttribute) as? String
            if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
                throw Failure.noSelection
            }
            switch selectedText(current) {
            case .text(let text):
                return try checked(text, source: app, window: window, focused: focused)
            case .blank:
                throw Failure.noSelection
            case .unavailable:
                // An unreadable or empty editor selection is not permission to
                // read another editor's selection left behind in the window.
                if ["AXTextField", "AXTextArea", "AXComboBox", "AXWebArea"].contains(role) {
                    throw Failure.noSelection
                }
            }
            if let window, CFEqual(current, window) { break }
            cursor = element(attribute(current, kAXParentAttribute))
        }

        // If no precise focused node exists, accept only a single web area
        // in the focused structural subtree. Never select an unrelated pane
        // just because it is the first one reporting non-empty selected text.
        guard let root = focused ?? window else { throw Failure.noSelection }
        let area = try soleWebArea(in: root, deadline: deadline)
        guard case .text(let text) = selectedText(area) else { throw Failure.noSelection }
        let confirmed = try soleWebArea(in: root, deadline: deadline)
        guard CFEqual(area, confirmed), case .text(let current) = selectedText(confirmed),
              current.utf8.elementsEqual(text.utf8) else { throw Failure.sourceChanged }
        return try checked(text, source: app, window: window, focused: focused)
    }

    private static func focusedElement(in application: AXUIElement, window: AXUIElement?) -> AXUIElement? {
        element(attribute(application, kAXFocusedUIElementAttribute))
            ?? window.flatMap { element(attribute($0, kAXFocusedUIElementAttribute)) }
    }

    private static func sameElement(_ lhs: AXUIElement?, _ rhs: AXUIElement?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case (let lhs?, let rhs?): CFEqual(lhs, rhs)
        default: false
        }
    }

    private static func checked(
        _ text: String, source: NSRunningApplication, window: AXUIElement?, focused: AXUIElement?
    ) throws -> String {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == source.processIdentifier
        else { throw Failure.sourceChanged }
        let application = AXUIElementCreateApplication(source.processIdentifier)
        let currentWindow = element(attribute(application, kAXFocusedWindowAttribute))
        guard sameElement(window, currentWindow),
              sameElement(focused, focusedElement(in: application, window: currentWindow)),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == source.processIdentifier
        else { throw Failure.sourceChanged }
        return text
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(element, 0.2)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success
        else { return nil }
        return value
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private enum Selection {
        case text(String), blank, unavailable
    }

    private static func selectedText(_ element: AXUIElement) -> Selection {
        if let text = attribute(element, kAXSelectedTextAttribute) as? String,
           !text.isEmpty {
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .blank : .text(text)
        }
        // Both AppKit's range API and WebKit/Blink's opaque marker range are
        // queried on the element that owns the range, not another node.
        for (rangeName, stringName) in [
            (kAXSelectedTextRangeAttribute, kAXStringForRangeParameterizedAttribute),
            (kAXSelectedTextMarkerRangeAttribute, kAXStringForTextMarkerRangeParameterizedAttribute)
        ] {
            guard let range = attribute(element, rangeName) else { continue }
            var value: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(
                element, stringName as CFString, range, &value
            ) == .success,
            let text = value as? String, !text.isEmpty
            else { continue }
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .blank : .text(text)
        }
        return .unavailable
    }

    private static func soleWebArea(in root: AXUIElement, deadline: ContinuousClock.Instant) throws -> AXUIElement {
        var queue: [AXUIElement] = [root]
        var visited = Set<AXUIElement>()
        var candidate: AXUIElement?
        while !queue.isEmpty {
            let node = queue.removeFirst()
            guard !visited.contains(node) else { continue }
            guard visited.count < 128, ContinuousClock.now < deadline else { throw Failure.ambiguous }
            visited.insert(node)
            if attribute(node, "AXHidden") as? Bool == true { continue }
            guard let role = attribute(node, kAXRoleAttribute) as? String else { throw Failure.ambiguous }
            if role == "AXWebArea" {
                guard candidate == nil else { throw Failure.ambiguous }
                candidate = node
                // A web area's contents cannot identify a different active page.
                continue
            }
            guard ["AXWindow", "AXGroup", "AXScrollArea", "AXSplitGroup",
                   "AXTabGroup", "AXLayoutArea", "AXUnknown"].contains(role)
            else { continue }
            var value: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &value)
            if status == .noValue || status == .attributeUnsupported { continue }
            guard status == .success, let children = value as? [AXUIElement] else {
                throw Failure.ambiguous
            }
            guard children.count <= 128 - min(128, queue.count) else { throw Failure.ambiguous }
            queue.append(contentsOf: children)
        }
        guard let candidate else { throw Failure.noSelection }
        return candidate
    }
}
