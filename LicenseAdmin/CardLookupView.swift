import SwiftUI
import UIKit

// MARK: - 查询卡密

/// 两个用法：
/// 1. 手上有一张码（哪怕不是这台手机生成的），输进去看它用在哪、什么时候激活、机型、最后联网
/// 2. 忘了当初保存的码 —— 直接从云端把这个账号下所有激活过的卡密拉回来
struct CardLookupView: View {
    @ObservedObject var store: CardKeyStore
    let presetCode: String?

    @Environment(\.dismiss) private var dismiss

    @State private var input: String
    @State private var searched = false
    @State private var detail: String?

    init(store: CardKeyStore, presetCode: String?) {
        self.store = store
        self.presetCode = presetCode
        _input = State(initialValue: presetCode ?? "")
    }

    private var trimmed: String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSearch: Bool { trimmed.count >= 6 }

    private var result: CodeStatus? {
        guard canSearch else { return nil }
        return store.status(for: trimmed)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        TextField("STM-XXXXX-XXXXX-XXXXX", text: $input)
                            .font(.system(size: 14, design: .monospaced))
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .onSubmit { search() }

                        if !input.isEmpty {
                            Button {
                                input = ""
                                searched = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Color.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        search()
                    } label: {
                        HStack(spacing: 8) {
                            if store.statusLoading {
                                ProgressView().controlSize(.small).tint(.white)
                            }
                            Text(store.statusLoading ? "正在查…" : "查这张卡密")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(canSearch ? Color.accentColor : Color.accentColor.opacity(0.4))
                        )
                        .foregroundStyle(Color.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSearch || store.statusLoading)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                } header: {
                    Text("查一张卡密")
                } footer: {
                    Text("输进去就能看到它绑在哪台手机、什么时候激活、什么机型、最后一次联网是哪天。忘了保存的码也能这样查。")
                }

                if searched {
                    Section {
                        if let status = result {
                            NavigationLink {
                                CardCodeDetailView(code: status.code, store: store, showsDoneButton: false)
                            } label: {
                                lookupRow(status)
                            }
                        } else if store.statusLoading {
                            Text("正在查…")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("这个码查不到", systemImage: "questionmark.circle")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Color.orange)
                                Text("可能是打错一位、或者是别的账号生成的。用下面「云端所有卡密」翻一遍更快。")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    } header: {
                        Text("查询结果")
                    } footer: {
                        if let error = store.statusError {
                            Text("没连上：\(error)")
                        }
                    }
                }

                Section {
                    if store.cloudCodes.isEmpty {
                        if store.cloudLoading {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在从云端读…").font(.system(size: 13))
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("还没读出来")
                                    .font(.system(size: 14))
                                Text("点下面的「从云端读一遍」。这些码存在云端，只要激活过就一直在。")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    } else {
                        ForEach(store.cloudCodes) { status in
                            NavigationLink {
                                CardCodeDetailView(code: status.code, store: store, showsDoneButton: false)
                            } label: {
                                lookupRow(status)
                            }
                        }
                    }

                    Button {
                        Task { await store.loadCloudCodes(reset: true) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.clockwise")
                            Text(store.cloudCodes.isEmpty ? "从云端读一遍" : "重新读一遍")
                        }
                        .font(.system(size: 14, weight: .medium))
                    }
                    .disabled(store.cloudLoading)

                    if !store.cloudCodes.isEmpty && !store.cloudComplete {
                        Button {
                            Task { await store.loadCloudCodes(reset: false) }
                        } label: {
                            Text("再读下一批")
                                .font(.system(size: 14, weight: .medium))
                        }
                        .disabled(store.cloudLoading)
                    }
                } header: {
                    HStack {
                        Text("云端所有卡密（\(store.cloudCodes.count) 张）")
                        Spacer()
                        if !store.cloudCodes.isEmpty {
                            Text("点一张看详情")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondary)
                        }
                    }
                } footer: {
                    Text("这些是已经被人用掉的卡密，存在云端，手机上的记录删了也还在。看到不想给的，点进去停用或作废。")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("查询卡密")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                if !trimmed.isEmpty { search() }
                if store.cloudCodes.isEmpty { await store.loadCloudCodes(reset: true) }
            }
            .refreshable { await store.loadCloudCodes(reset: true) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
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
        }
    }

    private func search() {
        guard canSearch else { return }
        searched = true
        Task { await store.loadStatuses(codes: [trimmed]) }
    }

    private func lookupRow(_ status: CodeStatus) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(status.code)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Text(status.badge)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(badgeColor(status))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(badgeColor(status).opacity(0.14)))
            }

            HStack(spacing: 6) {
                Text(status.modelText)
                Text("·")
                Text(status.bound ? "最后联网 \(status.seenText)" : "还没人用")
            }
            .font(.system(size: 11))
            .foregroundStyle(Color.secondary)
            .lineLimit(1)
        }
        .padding(.vertical, 3)
    }

    private func badgeColor(_ status: CodeStatus) -> Color {
        if status.revoked == true { return .red }
        if status.blocked == true { return .orange }
        if !status.bound { return .secondary }
        if status.expired == true { return .orange }
        return .green
    }
}
