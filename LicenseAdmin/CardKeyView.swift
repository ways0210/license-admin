import SwiftUI
import UIKit

// MARK: - 生成卡密

struct CardKeyView: View {
    @ObservedObject var store: CardKeyStore
    @ObservedObject var lock: AppLock

    @State private var type: CardType = .month
    @State private var count = 1
    @State private var shown: CardBatch?
    @State private var showSettings = false
    @State private var showLookup = false
    @State private var showBanned = false

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("档位", selection: $type) {
                        ForEach(CardType.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    Stepper(value: $count, in: 1...100) {
                        HStack {
                            Text("张数")
                            Spacer()
                            Text("\(count) 张 · \(type.shortText)")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.secondary)
                        }
                    }

                    Button {
                        Task { await store.generate(type: type, count: count) }
                    } label: {
                        HStack(spacing: 8) {
                            if store.generating {
                                ProgressView().controlSize(.small).tint(.white)
                            }
                            Text(store.generating ? "正在生成…" : "生成 \(count) 张\(type.title)")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(store.generating ? Color.accentColor.opacity(0.45) : Color.accentColor)
                        )
                        .foregroundStyle(Color.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(store.generating)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    .listRowBackground(Color.clear)
                } header: {
                    Text("生成卡密")
                } footer: {
                    Text("一码一机。生成后发给对方，对方在随身听授权页填进去就激活；月卡 30 天、季卡 90 天、年卡 365 天、永久不过期。")
                }

                Section {
                    if store.batches.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("还没生成过")
                                .font(.system(size: 14))
                            Text("上面选好档位和张数，点一下按钮就出来了")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(store.batches) { batch in
                            batchRow(batch)
                                .contentShape(Rectangle())
                                .onTapGesture { shown = batch }
                                .contextMenu {
                                    Button {
                                        UIPasteboard.general.string = batch.joinedText
                                        store.showToast("这批 \(batch.count) 张已复制")
                                    } label: {
                                        Label("复制这批", systemImage: "doc.on.doc")
                                    }
                                    Button {
                                        store.toggleIssued(batch)
                                    } label: {
                                        Label(batch.issued ? "取消发出标记" : "标记为已发出",
                                              systemImage: batch.issued ? "arrow.uturn.backward" : "checkmark.circle")
                                    }
                                    Button {
                                        shown = batch
                                    } label: {
                                        Label("查看全部", systemImage: "list.bullet")
                                    }
                                    Button(role: .destructive) {
                                        store.delete(batch)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                        }
                        .onDelete { offsets in
                            store.delete(at: offsets)
                        }
                    }
                } header: {
                    HStack {
                        Text("生成记录（\(store.batches.count) 批 / \(store.totalCodes) 张）")
                        Spacer()
                        if store.totalCodes > 0 {
                            Text("点一批看全部")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("生成卡密")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showBanned = true
                    } label: {
                        Image(systemName: "shield.slash")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showLookup = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .task {
                if !store.batches.isEmpty {
                    await store.loadAllStatuses(for: store.batches)
                }
            }
            .onChange(of: store.lastGenerated) { batch in
                guard let batch = batch else { return }
                count = 1
                shown = batch
                Task { await store.loadAllStatuses(for: store.batches) }
            }
            .overlay(alignment: .bottom) {
                if let toast = store.toast {
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.black.opacity(0.78)))
                        .padding(.bottom, 22)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: store.toast)
            .sheet(item: $shown) { batch in
                CardBatchDetailView(batch: batch, store: store)
            }
            .sheet(isPresented: $showSettings) {
                CardKeySettingsView(store: store, lock: lock)
            }
            .sheet(isPresented: $showLookup) {
                CardLookupView(store: store, presetCode: nil)
            }
            .sheet(isPresented: $showBanned) {
                BannedDeviceView(store: store)
            }
            .alert("出错了", isPresented: errorBinding) {
                Button("好", role: .cancel) { store.errorMessage = nil }
                Button("去设置") {
                    store.errorMessage = nil
                    Task {
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        showSettings = true
                    }
                }
            } message: {
                Text(store.errorMessage ?? "")
            }
        }
    }

    private func batchRow(_ batch: CardBatch) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(batch.type.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.primary)
                    Text("× \(batch.count) 张")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondary)
                    if batch.issued {
                        Text("已发出")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.green.opacity(0.14)))
                    }
                }
                Text(batch.timeText)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                if let first = batch.codes.first {
                    Text(batch.count > 1 ? "\(first) …" : first)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)

            usageBadge(batch)

            Image(systemName: "chevron.right")
                .font(.system(size: 12))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    /// 一眼看清这批用了多少：「已用 6 · 剩 4」，单张就写「已用 / 未用」
    @ViewBuilder
    private func usageBadge(_ batch: CardBatch) -> some View {
        let stat = store.usage(of: batch)
        if stat.known == 0 {
            Text("—")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondary.opacity(0.6))
        } else if batch.count == 1 {
            if stat.revoked > 0 {
                badge("已作废", .red)
            } else if stat.used > 0 {
                badge("已用", .green)
            } else {
                badge("未用", .secondary)
            }
        } else {
            VStack(alignment: .trailing, spacing: 2) {
                Text("已用 \(stat.used) · 剩 \(stat.left)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(stat.used > 0 ? Color.green : Color.secondary)
                if stat.revoked > 0 {
                    Text("作废 \(stat.revoked)")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.red)
                } else if stat.known < batch.count {
                    Text("还没读全")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.secondary)
                }
            }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.13)))
    }
}

// MARK: - 某一批的详情

struct CardBatchDetailView: View {
    let batch: CardBatch
    @ObservedObject var store: CardKeyStore
    @Environment(\.dismiss) private var dismiss

    @State private var detail: String?
    @State private var pendingRevokeCode: String?
    @State private var pendingRestoreCode: String?
    @State private var pendingBanDevice: String?

    // 批量：一批泄露时不用一张一张点
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var confirmBulkRevoke = false
    @State private var confirmBulkRestore = false

    private var selectedCodes: [String] {
        batch.codes.filter { selected.contains($0) }
    }

    private var selectedText: String {
        selectedCodes.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(batch.codes.enumerated()), id: \.offset) { pair in
                        codeRow(code: pair.element, index: pair.offset)
                    }
                } header: {
                    Text("\(batch.type.title) · \(batch.type.shortText) · \(batch.count) 张")
                } footer: {
                    Text("点一行复制这张码，点右边圆圈看它绑了哪台手机、也能解绑换机。\n往左滑一行，直接作废或停用设备，不用再点进去。\n整批泄露的话，点右上角「批量」全勾上一起作废。")
                }

                Section {
                    ShareLink(item: batch.joinedText) {
                        Label("分享这批卡密", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        UIPasteboard.general.string = batch.joinedText
                        store.showToast("已复制 \(batch.count) 张")
                    } label: {
                        Label("复制全部", systemImage: "doc.on.doc")
                    }
                } footer: {
                    if let error = store.statusError {
                        Text("绑定状态没读到：\(error)")
                    } else {
                        Text("生成时间：\(batch.timeText)")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("生成结果")
            .navigationBarTitleDisplayMode(.inline)
            .task { await store.loadStatuses(for: batch) }
            .refreshable { await store.loadStatuses(for: batch) }
            .safeAreaInset(edge: .bottom) {
                if selecting { bulkBar }
            }
            .toolbar {
                if !selecting {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("批量") {
                            selecting = true
                            selected.removeAll()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if selecting {
                        Button("完成") {
                            selecting = false
                            selected.removeAll()
                        }
                    } else {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let toast = store.toast {
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.black.opacity(0.78)))
                        .padding(.bottom, 22)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: store.toast)
            .alert("作废这张卡密？", isPresented: Binding(
                get: { pendingRevokeCode != nil },
                set: { if !$0 { pendingRevokeCode = nil } }
            )) {
                Button("取消", role: .cancel) { pendingRevokeCode = nil }
                Button("作废", role: .destructive) {
                    guard let code = pendingRevokeCode else { return }
                    pendingRevokeCode = nil
                    Task { _ = await store.setCodeRevoked(code, on: true) }
                }
            } message: {
                Text("这张码彻底不能用，已经绑定的手机也会被踢出去。以后想放回来，左滑点「恢复」就行。")
            }
            .alert("恢复这张卡密？", isPresented: Binding(
                get: { pendingRestoreCode != nil },
                set: { if !$0 { pendingRestoreCode = nil } }
            )) {
                Button("取消", role: .cancel) { pendingRestoreCode = nil }
                Button("恢复") {
                    guard let code = pendingRestoreCode else { return }
                    pendingRestoreCode = nil
                    Task { _ = await store.setCodeRevoked(code, on: false) }
                }
            } message: {
                Text("恢复后这张码还能继续用，但已经过掉的时间不会补回来。")
            }
            .alert("停用这台设备？", isPresented: Binding(
                get: { pendingBanDevice != nil },
                set: { if !$0 { pendingBanDevice = nil } }
            )) {
                Button("取消", role: .cancel) { pendingBanDevice = nil }
                Button("停用", role: .destructive) {
                    guard let device = pendingBanDevice else { return }
                    pendingBanDevice = nil
                    Task { _ = await store.setDeviceBanned(device, on: true) }
                }
            } message: {
                Text("这台手机下次联网就被挡在授权页，而且连新卡密也激活不了。卡密本身还能给别人用。想放回来，去卡密页右上角那个盾牌斜杠的「停用名单」里恢复。")
            }
            .alert("作废选中的 \(selected.count) 张卡密？", isPresented: $confirmBulkRevoke) {
                Button("取消", role: .cancel) {}
                Button("全部作废", role: .destructive) {
                    let codes = selectedCodes
                    Task {
                        _ = await store.setCodesRevoked(codes, on: true)
                        selected.removeAll()
                    }
                }
            } message: {
                Text("这几张码一起废掉，已经绑定的手机也会被踢出去。选错了就再进来点「恢复选中」。")
            }
            .alert("恢复选中的 \(selected.count) 张卡密？", isPresented: $confirmBulkRestore) {
                Button("取消", role: .cancel) {}
                Button("全部恢复") {
                    let codes = selectedCodes
                    Task {
                        _ = await store.setCodesRevoked(codes, on: false)
                        selected.removeAll()
                    }
                }
            } message: {
                Text("恢复后这些码还能接着用，但已经过掉的时间不会补回来。")
            }
            .sheet(item: Binding(
                get: { detail.map { DetailTarget(code: $0) } },
                set: { detail = $0?.code }
            )) { target in
                CardCodeDetailView(code: target.code, store: store)
            }
        }
    }

    /// 一行：左边可勾选，左右都能滑
    private func codeRow(code: String, index: Int) -> some View {
        selectableRow(code: code, index: index)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                trailingSwipe(code: code)
            }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button {
                    UIPasteboard.general.string = code
                    store.showToast("已复制第 \(index + 1) 张")
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
                .tint(.blue)
            }
    }

    @ViewBuilder
    private func trailingSwipe(code: String) -> some View {
        let status = store.status(for: code)
        if status?.revoked == true {
            Button {
                pendingRestoreCode = code
            } label: {
                Label("恢复", systemImage: "arrow.uturn.backward")
            }
            .tint(.green)
        } else {
            Button(role: .destructive) {
                pendingRevokeCode = code
            } label: {
                Label("作废", systemImage: "xmark.seal")
            }
        }
        if let status = status, status.bound, let device = status.device {
            Button {
                pendingBanDevice = device
            } label: {
                Label(status.blocked == true ? "恢复设备" : "停用设备",
                      systemImage: status.blocked == true ? "checkmark.shield" : "hand.raised.slash")
            }
            .tint(status.blocked == true ? .green : .orange)
        }
    }

    /// 选择模式下多一个勾，点整行就是勾上 / 取消
    private func selectableRow(code: String, index: Int) -> some View {
        HStack(spacing: 10) {
            if selecting {
                Image(systemName: selected.contains(code) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundStyle(selected.contains(code) ? Color.accentColor : Color.secondary.opacity(0.45))
            }
            row(code: code, index: index)
                .allowsHitTesting(!selecting)
            if selecting { Spacer(minLength: 0) }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard selecting else { return }
            if selected.contains(code) { selected.remove(code) } else { selected.insert(code) }
        }
    }

    private var bulkBar: some View {
        VStack(spacing: 10) {
            HStack {
                Text("已选 \(selected.count) / \(batch.count) 张")
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                Button(selected.count == batch.count ? "取消全选" : "全选") {
                    if selected.count == batch.count {
                        selected.removeAll()
                    } else {
                        selected = Set(batch.codes)
                    }
                }
                .font(.system(size: 13, weight: .medium))
            }

            HStack(spacing: 8) {
                Button {
                    confirmBulkRevoke = true
                } label: {
                    bulkLabel("作废选中", "xmark.seal", .red)
                }
                .buttonStyle(.plain)
                .disabled(selected.isEmpty)
                .opacity(selected.isEmpty ? 0.45 : 1)

                Button {
                    confirmBulkRestore = true
                } label: {
                    bulkLabel("恢复选中", "arrow.uturn.backward", .green)
                }
                .buttonStyle(.plain)
                .disabled(selected.isEmpty)
                .opacity(selected.isEmpty ? 0.45 : 1)

                ShareLink(item: selectedText) {
                    bulkLabel("导出选中", "square.and.arrow.up", .blue)
                }
                .buttonStyle(.plain)
                .disabled(selected.isEmpty)
                .opacity(selected.isEmpty ? 0.45 : 1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
    }

    private func bulkLabel(_ title: String, _ icon: String, _ color: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
            Text(title)
                .font(.system(size: 11, weight: .medium))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(color.opacity(0.13))
        )
        .foregroundStyle(color)
    }

    private func row(code: String, index: Int) -> some View {
        let status = store.status(for: code)
        return HStack(spacing: 8) {
            Button {
                UIPasteboard.general.string = code
                store.showToast("已复制第 \(index + 1) 张")
            } label: {
                HStack(spacing: 8) {
                    Text("\(index + 1)")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 20, alignment: .trailing)
                    Text(code)
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(Color.primary)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let status = status {
                Text(status.badge)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(badgeColor(status))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(badgeColor(status).opacity(0.14)))
            } else {
                Text(store.statusLoading ? "…" : "—")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 22)
            }

            Button {
                detail = code
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func badgeColor(_ status: CodeStatus) -> Color {
        if !status.bound { return .secondary }
        if status.expired == true { return .orange }
        return .green
    }
}

/// sheet 需要一个 Identifiable，用一个轻的包装
struct DetailTarget: Identifiable {
    let code: String
    var id: String { code }
}

// MARK: - 单张卡密详情 / 解绑

struct CardCodeDetailView: View {
    let code: String
    @ObservedObject var store: CardKeyStore
    /// 从「查询卡密」push 进来时不要自带导航栈，也不要「完成」按钮
    var showsDoneButton: Bool = true

    @Environment(\.dismiss) private var dismiss

    @State private var confirmUnbind = false
    @State private var confirmBanDevice = false
    @State private var confirmRevoke = false
    @State private var working = false

    private var status: CodeStatus? { store.status(for: code) }

    @ViewBuilder
    var body: some View {
        if showsDoneButton {
            NavigationStack { content }
        } else {
            content
        }
    }

    private var content: some View {
        List {
            Section {
                Text(CardKeyStore.displayCode(code))
                    .font(.system(size: 16, design: .monospaced))
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = CardKeyStore.displayCode(code)
                    store.showToast("已复制")
                } label: {
                    Label("复制这张", systemImage: "doc.on.doc")
                }
            } header: {
                Text("卡密")
            }

            Section {
                if let status = status {
                    if status.bound {
                        LabeledContent("状态", value: status.badge)
                        LabeledContent("绑定的设备", value: status.deviceShort)
                        LabeledContent("机型", value: status.modelText)
                        LabeledContent("激活时间", value: status.activatedText)
                        LabeledContent("最后联网", value: status.seenText)
                        LabeledContent("到期", value: status.untilText)
                    } else {
                        LabeledContent("状态", value: status.revoked == true ? "已作废" : "还没人用")
                        Text("发给谁，谁就能在随身听授权页激活，一码一机。")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondary)
                    }
                } else {
                    Text(store.statusLoading ? "正在读状态…" : "没读到这张的状态，下拉刷新一下")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondary)
                }
            } header: {
                Text("这张码用在哪了")
            }

            // 停用 / 作废：卡密没过期也能立刻停掉
            Section {
                if status?.bound == true, let device = status?.device {
                    Button(role: status?.blocked == true ? nil : .destructive) {
                        confirmBanDevice = true
                    } label: {
                        Label(status?.blocked == true ? "恢复这台设备" : "停用这台设备",
                              systemImage: status?.blocked == true ? "checkmark.shield" : "hand.raised.slash")
                    }
                    .disabled(working)
                }
                Button(role: status?.revoked == true ? nil : .destructive) {
                    confirmRevoke = true
                } label: {
                    Label(status?.revoked == true ? "恢复这张卡密" : "作废这张卡密",
                          systemImage: status?.revoked == true ? "arrow.uturn.backward" : "xmark.seal")
                }
                .disabled(working)
            } header: {
                Text("不想让他用了")
            } footer: {
                Text("停用设备：这台机器下次联网就进不去，卡密本身还能给别人用。\n作废卡密：这张码彻底废掉，换手机也激活不了，已经绑定的设备也会被踢掉。\n两种都可以随时恢复。")
            }

            if status?.bound == true {
                Section {
                    Button(role: .destructive) {
                        confirmUnbind = true
                    } label: {
                        HStack {
                            if working { ProgressView().controlSize(.small) }
                            Text(working ? "正在解绑…" : "解绑（换手机用）")
                        }
                    }
                    .disabled(working)
                } footer: {
                    Text("解绑后这张码变回没用过，可以给新手机重新激活；原来那台手机下次打开会被挡在授权页。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("这张卡密")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .alert("解绑这张卡密？", isPresented: $confirmUnbind) {
            Button("取消", role: .cancel) {}
            Button("解绑", role: .destructive) {
                Task {
                    working = true
                    let ok = await store.unbind(code)
                    working = false
                    if ok { dismiss() }
                }
            }
        } message: {
            Text("这张码会变回未使用，原来那台手机会立刻失去授权（下次打开就进不去）。换手机时用这个。")
        }
        .alert(status?.blocked == true ? "恢复这台设备？" : "停用这台设备？",
               isPresented: $confirmBanDevice) {
            Button("取消", role: .cancel) {}
            Button(status?.blocked == true ? "恢复" : "停用",
                   role: status?.blocked == true ? nil : .destructive) {
                guard let device = status?.device else { return }
                Task {
                    working = true
                    _ = await store.setDeviceBanned(device, on: status?.blocked != true)
                    working = false
                    await store.loadStatuses(for: [code])
                }
            }
        } message: {
            Text(status?.blocked == true
                 ? "这台手机恢复后可以重新联网使用，手上的授权还在就不用重输卡密。"
                 : "这台手机下次联网就会被挡在授权页，而且连新卡密也激活不了。卡密本身还能发给别人用。想放它回来，去卡密页右上角那个盾牌斜杠的「停用名单」里恢复。")
        }
        .alert(status?.revoked == true ? "恢复这张卡密？" : "作废这张卡密？",
               isPresented: $confirmRevoke) {
            Button("取消", role: .cancel) {}
            Button(status?.revoked == true ? "恢复" : "作废",
                   role: status?.revoked == true ? nil : .destructive) {
                Task {
                    working = true
                    _ = await store.setCodeRevoked(code, on: status?.revoked != true)
                    working = false
                    await store.loadStatuses(for: [code])
                }
            }
        } message: {
            Text(status?.revoked == true
                 ? "恢复后这张码还能继续用，但已经过的时间不会补回来。"
                 : "作废之后这张码彻底不能用，已经绑定的手机也会被踢出去。操作可以撤销。")
        }
    }
}

// MARK: - 卡密服务设置

struct CardKeySettingsView: View {
    @ObservedObject var store: CardKeyStore
    @ObservedObject var lock: AppLock
    @Environment(\.dismiss) private var dismiss

    @State private var base = ""
    @State private var token = ""
    @State private var cfToken = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://…workers.dev", text: $base)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 13, design: .monospaced))
                } header: {
                    Text("卡密服务地址")
                } footer: {
                    Text("现在用的就是这个。哪天换了新的卡密 Worker，把新地址填进来就行。")
                }

                Section {
                    SecureField("留空就用手填口令 / 下面那把令牌", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 13, design: .monospaced))
                } header: {
                    Text("卡密口令（ADMIN_TOKEN）")
                } footer: {
                    Text("最直接把 Worker 里的 ADMIN_TOKEN 粘进来。留空的话，App 会拿下面那两把令牌去 Worker 设置里把它读出来。")
                }

                Section {
                    SecureField("跟名单那把不一样的令牌，粘这里", text: $cfToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 13, design: .monospaced))
                } header: {
                    Text("卡密专用 Cloudflare 令牌（可选）")
                } footer: {
                    Text("卡密 Worker 如果是用另一把令牌建的，就把那把粘这里。它只存在本机钥匙串，跟「设备名单」那把分开。留空时 App 会退回用名单那把去读口令。")
                }

                AppLockSection(lock: lock)

                Section {
                    Button("恢复默认地址") {
                        base = CardKeyStore.defaultBase
                    }
                    Button("清掉手填的口令") {
                        token = ""
                    }
                    Button("清掉卡密专用令牌") {
                        cfToken = ""
                    }
                }
            }
            .navigationTitle("卡密服务")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                guard !loaded else { return }
                loaded = true
                base = store.serviceBase
                token = store.manualToken
                cfToken = store.cardKeyToken
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.applySettings(base: base, token: token, cloudflareToken: cfToken)
                        dismiss()
                    }
                }
            }
        }
    }
}
