import SwiftUI
import LocalAuthentication

// MARK: - 打开 App 要验证（面容 / 密码）

@MainActor
final class AppLock: ObservableObject {
    /// 她自己在设置里开的开关，存在这台手机里
    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            UserDefaults.standard.set(enabled, forKey: Self.storageKey)
        }
    }

    static let storageKey = "licenseAdmin.lockEnabled"

    @Published var locked: Bool = false
    @Published private(set) var biometryName: String = "面容"
    @Published private(set) var canUseBiometry: Bool = false
    @Published var failedMessage: String?

    private var didBootstrap = false

    init() {
        enabled = UserDefaults.standard.bool(forKey: Self.storageKey)
        refreshCapability()
    }

    func refreshCapability() {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        switch context.biometryType {
        case .faceID:
            biometryName = "面容"
            canUseBiometry = true
        case .touchID:
            biometryName = "指纹"
            canUseBiometry = true
        case .opticID:
            biometryName = "眼睛"
            canUseBiometry = true
        default:
            biometryName = "密码"
            canUseBiometry = false
        }
    }

    /// 打开 App / 从后台回来时调用：开了锁就先盖住
    func bootstrap() {
        refreshCapability()
        guard enabled else {
            locked = false
            return
        }
        locked = true
        didBootstrap = true
        Task { await unlock() }
    }

    /// 切到后台就重新上锁，回来要再验证一次
    func lockIfNeeded() {
        guard enabled else { return }
        locked = true
    }

    /// 验证：有面容先用面容（系统会自动给「输入密码」的退路）
    @discardableResult
    func unlock() async -> Bool {
        guard enabled else {
            locked = false
            return true
        }
        let context = LAContext()
        context.localizedCancelTitle = "先不验证"
        context.localizedFallbackTitle = "用密码"
        // deviceOwnerAuthentication 本身就是「面容/指纹优先，失败可以用设备密码」
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            failedMessage = "这台手机还没设密码，先去「设置 → 面容 ID 与密码」设一个，锁才能用。"
            return false
        }
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                      localizedReason: "验证一下是你本人，再看卡密")
            if ok {
                locked = false
                failedMessage = nil
            }
            return ok
        } catch {
            failedMessage = nil
            return false
        }
    }

    /// 手动点「上锁」
    func lockNow() {
        guard enabled else { return }
        locked = true
    }
}

// MARK: - 锁屏盖层

struct LockScreenView: View {
    @ObservedObject var lock: AppLock
    @State private var working = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                Image(systemName: lock.canUseBiometry ? "faceid" : "lock.fill")
                    .font(.system(size: 52, weight: .light))
                    .foregroundStyle(Color.accentColor)

                VStack(spacing: 6) {
                    Text("随身听授权已上锁")
                        .font(.system(size: 18, weight: .semibold))
                    Text(lock.canUseBiometry
                         ? "用\(lock.biometryName)解锁，或者输手机密码"
                         : "输手机密码解锁")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                }

                Button {
                    Task {
                        working = true
                        await lock.unlock()
                        working = false
                    }
                } label: {
                    HStack(spacing: 8) {
                        if working {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: lock.canUseBiometry ? "faceid" : "key.fill")
                        }
                        Text(working ? "正在验证…" : (lock.canUseBiometry ? "用\(lock.biometryName)解锁" : "输密码解锁"))
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.accentColor)
                    )
                    .foregroundStyle(Color.white)
                }
                .buttonStyle(.plain)
                .disabled(working)
                .padding(.horizontal, 60)

                if let message = lock.failedMessage {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 34)
                }

                Text("验证过一次，切出去再回来还要再验一次。")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary.opacity(0.8))
                    .padding(.top, 4)
            }
            .padding(24)
        }
        .transition(.opacity)
    }
}

// MARK: - 设置里那一块

struct AppLockSection: View {
    @ObservedObject var lock: AppLock

    var body: some View {
        Section {
            Toggle(isOn: Binding(
                get: { lock.enabled },
                set: { value in
                    lock.enabled = value
                    lock.refreshCapability()
                    if value {
                        Task { await lock.unlock() }
                    } else {
                        lock.locked = false
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("打开 App 要验证")
                        .font(.system(size: 14))
                    Text(lock.canUseBiometry ? "优先用\(lock.biometryName)" : "这台手机没有面容，用手机密码")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                }
            }

            if lock.enabled {
                Button {
                    lock.lockNow()
                } label: {
                    Label("现在就锁上", systemImage: "lock.fill")
                }
            }
        } header: {
            Text("安全")
        } footer: {
            Text("开了以后，每次打开这个 App 或者从后台切回来，都要先过一下\(lock.canUseBiometry ? lock.biometryName : "手机密码")。别人拿你手机点进来也看不到卡密。")
        }
    }
}
