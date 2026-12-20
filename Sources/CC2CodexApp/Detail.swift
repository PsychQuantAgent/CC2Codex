import BridgeCore
import SwiftUI

struct PluginDetail: View {
    let row: PluginView
    let model: Workspace
    @State private var copied: String?
    @State private var filter = "all"
    @State private var query = ""

    private var entries: [Entry] {
        row.source.entries.filter { entry in
            (filter == "all" || entry.kind.rawValue == filter)
                && (query.isEmpty || entry.name.localizedCaseInsensitiveContains(query)
                    || entry.summary.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [.indigo, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "puzzlepiece.extension.fill")
                        .font(.system(size: 23, weight: .medium)).foregroundStyle(.white)
                }.frame(width: 54, height: 54).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.source.name).font(.title2.bold()).lineLimit(2)
                        .truncationMode(.middle).textSelection(.enabled)
                    Text("\(row.source.marketplace)  ·  \(row.source.version)")
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).font(.callout)
                }
                Spacer()
                if row.canPause {
                    if row.connection == .paused {
                        Button("恢復並同步") { model.resume(row) }.disabled(!model.canSync)
                    } else {
                        Button("暫停…") { model.confirmPause = row }.disabled(!model.canSync)
                    }
                }
            }.padding(.horizontal, 24).padding(.top, 24)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: row.connection.symbol).foregroundStyle(row.connection.tint)
                    Text(row.connection.rawValue).fontWeight(.semibold)
                    Spacer()
                    if !row.source.entries.isEmpty {
                        Text("已載入 \(row.verifiedCount) / \(row.source.entries.count)").monospacedDigit()
                    }
                }
                Text(row.reason).font(.callout).foregroundStyle(.secondary).fixedSize(
                    horizontal: false, vertical: true)
                if row.isAdapted {
                    Divider()
                    if row.source.entries.contains(where: { $0.kind.needsPermission }) {
                        Label("每次執行前會詢問，取消就不啟動。", systemImage: "hand.raised.fill")
                            .foregroundStyle(.secondary).font(.callout)
                    } else {
                        Text("只會讀取文字指引或執行替代計算，不載入原始模組。")
                            .foregroundStyle(.secondary).font(.callout)
                    }
                } else if !row.source.components.isEmpty {
                    Divider()
                    Text("未自動啟用　\(row.source.components.map(\.rawValue).joined(separator:"、"))")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 13))
            .padding(.horizontal, 24).padding(.vertical, 18)

            if row.source.entries.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: row.connection.symbol).font(.largeTitle).foregroundStyle(row.connection.tint)
                    Text(row.connection == .disabled ? "外掛已停用" : "目前沒有可用指令").font(.headline)
                    Text(emptyMessage).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .frame(maxWidth: 320).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity)
                Spacer()
            } else {
                HStack {
                    Text(row.isAdapted ? "額外指令" : "技能與命令").font(.headline)
                    Spacer()
                    if row.source.entries.contains(where: { $0.kind == .command }) {
                        Picker("類別", selection: $filter) {
                            Text("全部").tag("all")
                            Text("技能").tag("skill")
                            Text("命令").tag("command")
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 175)
                    }
                }.padding(.horizontal, 24).padding(.bottom, 10)
                if row.source.entries.count > 6 {
                    TextField("在此外掛中搜尋", text: $query)
                        .textFieldStyle(.roundedBorder).padding(.horizontal, 24).padding(.bottom, 10)
                }
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(entries) { entry in
                            let invocation = row.invocation(entry)
                            let ready = row.verified.contains(entry.id) || row.native.contains(entry.id)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .top, spacing: 8) {
                                    Text(invocation).font(.system(.callout, design: .monospaced).weight(.medium))
                                        .textSelection(.enabled).lineLimit(3)
                                    Spacer(minLength: 2)
                                    if entry.kind != .skill {
                                        Text(entry.kind.label).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(invocation, forType: .string)
                                        copied = entry.id
                                    } label: {
                                        Image(systemName: copied == entry.id ? "checkmark" : "doc.on.doc")
                                            .frame(width: 20, height: 16)
                                    }
                                    .buttonStyle(.borderless).disabled(!ready)
                                    .accessibilityLabel("複製 \(entry.name)")
                                    .help(ready ? "複製叫用名稱" : "完成同步後即可複製")
                                }
                                Text(entry.summary).font(.callout).foregroundStyle(.secondary)
                                    .lineLimit(2).help(entry.summary).textSelection(.enabled)
                            }
                            .padding(.vertical, 14)
                            Divider()
                        }
                        if entries.isEmpty {
                            ContentUnavailableView("找不到相符的指令", systemImage: "magnifyingglass")
                        }
                    }.padding(.horizontal, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copied = nil }
        }
    }

    private var emptyMessage: String {
        switch row.connection {
        case .disabled: "請先在來源啟用，重新整理後再同步。"
        case .missing: "請用 Claude Code 確認是否已成功安裝，再重新整理。"
        default: "若已開啟「替外掛補上 Codex 指令」，這個外掛可能需要其他工具，或使用了尚未支援的格式。"
        }
    }
}
