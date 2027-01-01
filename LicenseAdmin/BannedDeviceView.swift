import SwiftUI

/// 停用名单：只有手动点「停用这台设备」才会进这里。
/// 作废卡密不会把设备弄进来（那样会让人买了新卡也进不去）。
struct BannedDeviceView: View {
    @ObservedObject var store: CardKeyStore
    @Environment(\.dismiss) private var dismiss

    @State private var pending: BannedDevice?
    @State private var flash: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    content
                } header: {
                    Text("被停用的设备（\(store.bannedDevices.count)）")
                } footer: {
                    Text("停用的设备下次联网就进不去，连新卡密也用不了。确认要放它回来，就点右边的「恢复」。")
                }
            }
            .navigationTitle("停用名单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .refreshable { await store.loadBannedDevices() }
            .task { await store.loadBannedDevices() }
            .overlay(alignment: .bottom) {
                if let flash {
                    Text(flash)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.black.opacity(0.78)))
                        .padding(.bottom, 26)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: flash)
            .alert("恢复这台设备？", isPresented: alertBinding, presenting: pending) { item in
                Button("恢复") {
                    let target = item.device
                    pending = nil
                    Task {
                        let ok = await store.unbanDevice(target)
                        show(ok ? "已恢复，它下次联网就能重新输卡密进来" : "没恢复成功，检查下网络或口令")
                    }
                }
                Button("算了", role: .cancel) { pending = nil }
            } message: { item in
                Text("\(item.shortDevice)\n恢复之后，它就能重新用卡密激活了。")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.bannedLoading && store.bannedDevices.isEmpty {
            HStack(spacing: 10) {
                ProgressView()
                Text("正在读停用名单…")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
        } else if let error = store.bannedError, store.bannedDevices.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("读不出来")
                    .font(.system(size: 15, weight: .semibold))
                Text(error)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Text("往下拉一下可以重试。")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
        } else if store.bannedDevices.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("现在没有停用的设备")
                    .font(.system(size: 15, weight: .semibold))
                Text("作废卡密不会把设备弄进这里，只有手动点了「停用这台设备」才会出现。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } else {
            ForEach(store.bannedDevices) { item in
                row(item)
            }
        }
    }

    private func row(_ item: BannedDevice) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(item.shortDevice)
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                Text("\(item.whyText) · \(item.atText)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("恢复") { pending = item }
                .font(.system(size: 13, weight: .medium))
                .buttonStyle(.borderless)
        }
        .padding(.vertical, 3)
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        )
    }

    private func show(_ text: String) {
        flash = text
        Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if flash == text { flash = nil }
        }
    }
}
