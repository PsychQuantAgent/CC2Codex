import AppKit
import BridgeCore

@MainActor
enum Approval {
    static func ask(_ request: ActionConsent) -> Bool {
        // 沒有可供本人操作的圖形介面時拒絕。沒有略過對話框的參數或環境變數。
        guard CGSessionCopyCurrentDictionary() != nil else { return false }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "允許這一次操作？"
        alert.informativeText =
            "\(request.action)\n\(request.source) › \(request.entry)\n\n請確認來源可信。允許後可能讀寫檔案或連線到服務。每次都會重新詢問。"
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 388, height: 120))
        text.string = "工作目錄\n" + request.directory + "\n\n" + request.detail
        text.isEditable = false
        text.isSelectable = true
        text.backgroundColor = .textBackgroundColor
        text.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        text.textContainerInset = NSSize(width: 5, height: 6)
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 390, height: 124))
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        alert.accessoryView = scroll
        alert.addButton(withTitle: "取消").keyEquivalent = "\r"
        alert.addButton(withTitle: "允許這次").keyEquivalent = ""
        app.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }
}
