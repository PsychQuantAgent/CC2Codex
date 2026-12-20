import BridgeCore
import SwiftUI

struct MainWindow: View {
    @Bindable var model: Workspace

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                Sidebar(model: model)
                    .frame(minWidth: 238, idealWidth: 252, maxWidth: 270)
                    .background(.bar)
                PluginList(model: model)
                    .frame(minWidth: 264, idealWidth: 334, maxWidth: 360)
                Group {
                    if let current = model.current {
                        PluginDetail(row: current, model: model)
                            .id(current.id)
                    } else if model.busy {
                        ProgressView("正在載入外掛…").frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let error = model.error {
                        ContentUnavailableView(
                            "無法讀取外掛", systemImage: "externaldrive.badge.exclamationmark",
                            description: Text(error))
                    } else {
                        ContentUnavailableView(
                            "沒有符合的外掛", systemImage: "magnifyingglass",
                            description: Text("試試其他關鍵字或選擇所有市集。"))
                    }
                }
                .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
            }
            ActivityBar(model: model)
        }
        .navigationTitle("CC2Codex")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.refresh()
                } label: {
                    Label("重新整理", systemImage: "arrow.clockwise")
                }
                .disabled(model.busy).help("重新讀取 Claude Code 與 Codex 的本機清單")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.synchronize()
                } label: {
                    Label(model.writing ? "正在同步" : "同步至 Codex", systemImage: "arrow.triangle.2.circlepath")
                        .labelStyle(.titleAndIcon)
                }
                .disabled(!model.canSync)
                .buttonStyle(.borderedProminent)
                .help("同步所有啟用中的技能與命令，保留既有 Codex 外掛")
            }
        }
        .onChange(of: model.filter) { model.adjustSelection() }
        .onChange(of: model.marketplace) { model.adjustSelection() }
        .onChange(of: model.search) { model.adjustSelection() }
        .alert("取消所有連結？", isPresented: $model.confirmRemoval) {
            Button("取消所有連結", role: .destructive) { model.disconnect() }
            Button("保留", role: .cancel) {}
        } message: {
            Text("只會移除 CC2Codex 建立的市集與指令。原本的 Codex 及 Claude Code 外掛均會保留。")
        }
        .alert(
            "暫停這個外掛？",
            isPresented: Binding(
                get: { model.confirmPause != nil },
                set: { if !$0 { model.confirmPause = nil } }), presenting: model.confirmPause
        ) { row in
            Button("暫停並同步") { model.pause(row) }
            Button("取消", role: .cancel) {}
        } message: { row in
            Text("同步時會移除 \(row.source.name) 在 Codex 的指令。之後可從「已停用」恢復。")
        }
    }
}

private struct Sidebar: View {
    @Bindable var model: Workspace
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                Label("Codex 已載入", systemImage: "square.stack.3d.up.fill")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text("\(model.snapshot?.verifiedCount ?? 0)")
                        .font(.system(size: 33, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text("/ \(model.snapshot?.entryCount ?? 0) 個技能與指令").foregroundStyle(.secondary)
                        .font(.callout).lineLimit(1).minimumScaleFactor(0.8)
                }
                ProgressView(
                    value: Double(model.snapshot?.verifiedCount ?? 0),
                    total: Double(max(1, model.snapshot?.entryCount ?? 0))
                )
                .tint(.teal).controlSize(.small).accessibilityLabel("技能與命令載入比例")
            }
            .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 10)
            VStack(spacing: 3) {
                ForEach(SectionFilter.allCases) { item in
                    let selected = item == model.filter
                    Button {
                        model.filter = item
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: item.symbol).frame(width: 20)
                            Text(item.rawValue)
                            Spacer(minLength: 3)
                            Text("\(model.all.filter { item.accepts($0) }.count)")
                                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .fontWeight(selected ? .semibold : .regular)
                        .foregroundStyle(selected ? Color.accentColor : Color.primary)
                        .padding(.horizontal, 10).frame(height: 36)
                        .background(
                            selected ? Color.accentColor.opacity(0.14) : .clear,
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(.horizontal, 10)
            Spacer()
            Divider().padding(.horizontal, 14)
            VStack(alignment: .leading, spacing: 10) {
                SyncOptionsPanel(model: model)
                Menu {
                    Button("取消所有連結…", role: .destructive) { model.confirmRemoval = true }
                        .disabled(!model.canDisconnect)
                    Divider()
                    Link("使用說明", destination: URL(string: "https://github.com/PsychQuantAgent/CC2Codex")!)
                } label: {
                    Label("管理連結", systemImage: "gearshape")
                }
                .menuStyle(.borderlessButton).frame(maxWidth: 112, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
    }
}

private struct SyncOptionsPanel: View {
    let model: Workspace

    private var example: PluginView? {
        let choices = model.all.filter { $0.linked && $0.isAdapted }
        return choices.first(where: { $0.source.entries.contains(where: { $0.kind == .lsp }) })
            ?? choices.first(where: { $0.source.entries.contains(where: { $0.kind == .utility }) })
            ?? choices.first
    }

    var body: some View {
        let count = model.snapshot?.adapterCount ?? 0
        let commands = model.snapshot?.extraCommands ?? 0
        VStack(alignment: .leading, spacing: 5) {
            OptionSwitch(
                label: "自動同步外掛清單",
                value: Binding(get: { model.options.autoSync }, set: { value in model.setWatch(value) })
            )
            .help("決定何時更新。關閉後會保留現有連結。")
            Text("App 開著時，你在 Claude Code 安裝、更新或停用外掛，Codex 就會跟著更新。關閉後請按「同步至 Codex」。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider().padding(.vertical, 4)
            OptionSwitch(
                label: "替外掛補上 Codex 指令",
                value: Binding(get: { model.options.manualAdapters }, set: { value in model.setAdapters(value) })
            )
            .help("決定哪些外掛可以叫用。開啟這個選項不會自動執行指令。")
            if model.options.manualAdapters && commands > 0 {
                Text("已替 \(count) 個原本沒有指令的外掛新增 \(commands) 個指令。關閉只會移除這些指令，外掛會保留。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let row = example, let entry = row.source.entries.first {
                    Button {
                        model.search = ""
                        model.marketplace = nil
                        model.filter = .adapted
                        model.selection = row.id
                    } label: {
                        Text("查看範例　\(row.invocation(entry))").lineLimit(1).truncationMode(.middle)
                    }.buttonStyle(.link).font(.caption)
                        .help("顯示指令用法，不會執行指令。")
                }
            } else {
                Text("讓原本沒有指令的外掛也能在 Codex 輸入 $ 叫用。關閉不會刪除外掛。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(!model.canSync)
    }
}

private struct OptionSwitch: View {
    let label: LocalizedStringResource
    @Binding var value: Bool
    var body: some View {
        Toggle(isOn: $value) {
            Text(label).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch).controlSize(.small)
        .accessibilityLabel(Text(label))
    }
}

private struct PluginList: View {
    @Bindable var model: Workspace
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜尋外掛、技能或命令", text: $model.search)
                    .textFieldStyle(.plain)
                if !model.search.isEmpty {
                    Button {
                        model.search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清除搜尋")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 14).padding(.top, 16)
            HStack {
                Menu {
                    Button("所有市集") { model.marketplace = nil }
                    Divider()
                    ForEach(model.markets, id: \.self) { market in
                        Button(market) { model.marketplace = market }
                    }
                } label: {
                    Text(model.marketplace ?? "所有市集").lineLimit(1).truncationMode(.middle)
                }
                .menuStyle(.borderlessButton)
                Spacer()
                Text("\(model.visible.count) 個").font(.caption).foregroundStyle(.secondary).fixedSize()
            }.padding(.horizontal, 18).padding(.vertical, 11)
            Divider()
            List(model.visible, selection: $model.selection) { row in
                HStack(spacing: 10) {
                    Image(systemName: row.connection.symbol).foregroundStyle(row.connection.tint)
                        .font(.body.weight(.semibold)).frame(width: 18)
                        .accessibilityLabel(row.connection.rawValue)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.source.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text(row.source.marketplace).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 2)
                    if !row.source.entries.isEmpty {
                        Text("\(row.source.entries.count)").font(.caption.monospacedDigit()).foregroundStyle(
                            .secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle()).padding(.vertical, 5)
                .tag(row.id).help(row.connection.rawValue + " · " + row.reason)
            }
            .listStyle(.inset)
        }
    }
}

private struct ActivityBar: View {
    let model: Workspace
    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                if model.busy {
                    if let progress = model.progress {
                        ProgressView(value: progress).frame(width: 120).controlSize(.small)
                        Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } else {
                    Image(systemName: model.error == nil ? "checkmark.circle" : "exclamationmark.triangle")
                        .foregroundStyle(model.error == nil ? Color.secondary : Color.orange)
                }
                Text(model.error ?? model.status).lineLimit(2).textSelection(.enabled)
                Spacer()
                if let date = model.snapshot?.updated {
                    Text("上次同步 \(date,format:.dateTime.month().day().hour().minute())").foregroundStyle(.secondary)
                }
                Text("v\(Bridge.version)").foregroundStyle(.tertiary)
            }
            .font(.caption)
            .padding(.horizontal, 18).padding(.vertical, 9)
        }
        .background(.bar)
    }
}
