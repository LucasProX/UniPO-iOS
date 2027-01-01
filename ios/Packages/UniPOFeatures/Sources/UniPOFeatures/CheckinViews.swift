import SwiftUI
import UIKit
import VisionKit
import AVFoundation
import CoreImage.CIFilterBuiltins
import UniPOCore
import UniPOUI

// MARK: - 参与者签到

struct CheckinTarget: Identifiable {
    let activityID: Int64
    var token: String?
    var id: Int64 { activityID }
}

/// 扫码与输入现场码都只准备凭证。查看活动后由本人确认。
struct CheckinSheet: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let target: CheckinTarget
    var onDone: (ActivityView) -> Void = { _ in }

    @State private var code = ""
    @State private var scanning = false
    @State private var manualAfterScan = false
    @State private var preparedActivity: Int64?
    @State private var scanned: String?
    @State private var activity: ActivityView?
    @State private var loading = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var result: ActivityCheckinResult?
    @State private var composing = false
    @FocusState private var codeFocused: Bool

    var body: some View {
        NavigationStack {
            Group {
                ScrollView { if let result { success(result) } else { form } }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(UniColor.paper)
            .navigationTitle("活动签到")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .topBarTrailing) { Button(result == nil ? "取消" : "完成") { dismiss() } }
            }
            .task(id: target.activityID) {
                // A full-screen camera hides this form. Returning must not restore
                // the original URL token over a freshly scanned or cleared one.
                guard preparedActivity != target.activityID else { return }
                preparedActivity = target.activityID
                scanned = target.token
                await preview()
            }
            .onChange(of: auth.authenticationRevision) { _, _ in dismiss() }
            .onChange(of: auth.profile?.schoolId) { _,_ in dismiss() }
            .fullScreenCover(isPresented: $scanning, onDismiss: {
                if manualAfterScan { manualAfterScan = false; codeFocused = true }
            }) {
                CheckinCamera(cancel: { scanning = false }, manual: manualEntry) { payload in
                    guard scanning else { return }
                    guard let link = CheckinLink(string: payload), link.activityID == target.activityID else {
                        manualEntry("这不是本活动的签到码，请重新扫描或输入四位现场码。")
                        return
                    }
                    scanning = false
                    scanned = link.token
                    code = ""
                    codeFocused = false
                    errorMessage = nil
                }
            }
        }
    }

    private func manualEntry(_ message: String?) {
        guard scanning else { return }
        scanned = nil
        errorMessage = message
        manualAfterScan = true
        scanning = false
    }

    @ViewBuilder
    private var form: some View {
        VStack(spacing: 18) {
            if let activity {
                Text(activity.title).font(.title2.bold()).multilineTextAlignment(.center)
                Label(ActivityTime.range(activity.startsAt, activity.endsAt), systemImage: "clock").font(.subheadline)
                Label(activity.location, systemImage: "mappin.and.ellipse").font(.subheadline)
                if activity.checkedIn {
                    Label("已完成签到", systemImage:"checkmark.circle.fill").foregroundStyle(UniColor.link)
                } else if !activity.isRegistered || activity.checkinRevoked || !activity.checkinOpen {
                    Text(activity.checkinRevoked ? "签到已撤销，请联系组织者" :
                         (!activity.isRegistered ? "请先确认报名是否通过" : "当前不在签到时间内"))
                    Button("刷新状态") { Task { await preview() } }
                } else {
                    if scanned != nil {
                        Label("已识别现场码，请核对活动", systemImage:"checkmark.circle").foregroundStyle(UniColor.link)
                        Button("改用四位现场码") { scanned = nil; codeFocused = true }
                    } else {
                        TextField("4 位数字", text: $code)
                            .keyboardType(.numberPad).textContentType(.oneTimeCode)
                            .uniFont(32, weight: .bold, design: .monospaced)
                            .multilineTextAlignment(.center).frame(height: 70)
                            .background(UniColor.paper, in: RoundedRectangle(cornerRadius: UniRadius.card))
                            .focused($codeFocused)
                            .onChange(of: code) { _, value in
                                let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(4))
                                if digits != value { code = digits }
                                if digits.count == 4 { codeFocused = false }
                                errorMessage = nil
                            }
                            .accessibilityLabel("现场签到码")
                    }
                    Button {
                        let token = scanned
                        let value = token == nil ? code : nil
                        Task { await submit(token: token, code: value) }
                    } label: {
                        Text("确认签到").font(.body.bold()).frame(maxWidth:.infinity,minHeight:48)
                    }
                    .buttonStyle(UniPrimaryButtonStyle()).disabled(isSubmitting || (scanned == nil && code.count != 4))
                    if DataScannerViewController.isSupported {
                        Button("扫描现场二维码", systemImage: "qrcode.viewfinder") {
                            codeFocused = false
                            scanning = true
                        }
                        .disabled(isSubmitting)
                        .accessibilityIdentifier("checkin.scan")
                    }
                }
            } else if !loading {
                Button("重新获取活动") { Task { await preview() } }
            }
            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(UniColor.danger).multilineTextAlignment(.center)
            }
            if loading || isSubmitting { UniBusy() }
        }
    }

    private func preview() async {
        guard !loading, auth.isAuthenticated else { return }
        loading = true
        errorMessage = nil
        defer { loading = false }
        let session = TeamViewer(auth)
        do {
            let value = try await APIClient.shared.activity(id: target.activityID)
            if !Task.isCancelled, session == TeamViewer(auth), value.id == target.activityID {
                activity = value
                try ActivityDiaryChange.receive(value,auth:auth,viewer:session,announce:false)
            }
        } catch { if !Task.isCancelled, session == TeamViewer(auth) { errorMessage = error.localizedDescription } }
    }

    private func success(_ result: ActivityCheckinResult) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.seal.fill")
                .uniFont(64)
                .foregroundStyle(UniColor.blue)
                .symbolEffectIfAvailable(reduceMotion: reduceMotion)
            Text(result.alreadyCheckedIn ? "你已经签到过了" : "签到成功")
                .uniFont(24, weight: .heavy).foregroundStyle(UniColor.ink)
            Text(result.activity.title).uniFont(14).foregroundStyle(UniColor.secondary)
            if result.rewardXp > 0 || result.rewardCoins > 0 {
                HStack(spacing: 12) {
                    if result.rewardXp > 0 { reward("+\(result.rewardXp)", "经验", "bolt.fill") }
                    if result.rewardCoins > 0 { reward("+\(result.rewardCoins)", "金币", "circle.hexagongrid.fill") }
                }
                Text(result.alreadyCheckedIn ? "奖励已在首次签到时发放" : "奖励已到账")
                    .uniFont(12, weight: .semibold).foregroundStyle(UniColor.tertiary)
            }
            Button { composing = true } label: {
                Label("发帖记录现场", systemImage: "square.and.pencil")
                    .uniFont(15, weight: .semibold)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(UniAction())
            .tint(UniColor.blue)
            .padding(.top, 8)
        }
        .padding(.top, 40)
        .fullScreenCover(isPresented: $composing) {
            ComposeSheet(initialLink: .activity(PostLinkRef(id: result.activity.id, title: result.activity.title)))
                .environment(auth)
        }
    }

    private func reward(_ value: String, _ unit: String, _ icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(UniColor.gold)
            Text(value).uniFont(26, weight: .heavy).foregroundStyle(UniColor.ink)
            Text(unit).uniFont(11, weight: .semibold).foregroundStyle(UniColor.secondary)
        }
        .frame(width: 110, height: 110)
        .background(UniColor.surface, in: RoundedRectangle(cornerRadius: UniRadius.card, style: .continuous))
    }

    private func submit(token: String?, code: String?) async {
        guard auth.isAuthenticated else { auth.requireLogin(); return }
        guard !isSubmitting, activity?.id == target.activityID else { return }
        let session = TeamViewer(auth)
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            let value = try await APIClient.shared.checkin(activityID: target.activityID, token: token, code: code)
            guard !Task.isCancelled, session == TeamViewer(auth),
                  value.activity.id == target.activityID, value.activity.checkedIn else { return }
            try? ActivityDiaryChange.receive(value.activity,auth:auth,viewer:session,announce:true)
            result = value
            onDone(value.activity)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            guard session == TeamViewer(auth), !Task.isCancelled else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "签到失败，请重试"
            if code != nil { self.code = "" }
        }
    }
}

private extension View {
    @ViewBuilder
    func symbolEffectIfAvailable(reduceMotion: Bool) -> some View {
        if reduceMotion { self } else { self.transition(.opacity.combined(with:.scale(scale:0.96)).animation(UniMotion.change)) }
    }
}

// MARK: - 扫码

/// Keep the escape actions outside the camera so they also work before authorization.
private struct CheckinCamera: View {
    let cancel: () -> Void
    let manual: (String?) -> Void
    let onFound: (String) -> Void
    @State private var ready = false

    var body: some View {
        NavigationStack {
            Group {
                if ready {
                    QRScannerSheet(onFailure: unavailable, onFound: onFound)
                } else {
                    UniBusy("正在准备相机")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("对准活动签到码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .cancellationAction) {
                    Button("取消", action: cancel).accessibilityIdentifier("checkin.scan.cancel")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button { manual(nil) } label: {
                    Label("手动输入四位现场码", systemImage: "number.square")
                        .font(.body.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .contentShape(Rectangle())
                }
                .background(UniColor.surface)
                .accessibilityIdentifier("checkin.scan.manual")
            }
            .task {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard !Task.isCancelled else { return }
                guard granted else { manual("未获相机权限，请输入四位现场码。"); return }
                guard QRScannerSheet.isAvailable else { unavailable(); return }
                ready = true
            }
        }
    }

    private func unavailable() { manual("相机暂不可用，请输入四位现场码。") }
}

/// CampusScanner supplies its own cancel button and image/link alternatives.
/// Check-in can instead return directly to the number field.
struct QRScannerSheet: View {
    private let onFound: (String) -> Void
    private let onFailure: (() -> Void)?
    @State private var failed = false

    init(onFound: @escaping (String) -> Void) {
        self.onFailure = nil
        self.onFound = onFound
    }

    init(onFailure: @escaping () -> Void, onFound: @escaping (String) -> Void) {
        self.onFailure = onFailure
        self.onFound = onFound
    }

    static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    var body: some View {
        if failed {
            UniFeedback("相机暂不可用", systemImage: "camera",
                                   description: Text("点取消返回后，可以从图片识别或粘贴校园链接。"))
        } else {
            QRScanFeed(onFound: onFound) {
                if let onFailure { onFailure() }
                else { failed = true }
            }
        }
    }
}

private struct QRScanFeed: UIViewControllerRepresentable {
    let onFound: (String) -> Void
    let onFailure: () -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                   qualityLevel: .balanced, isHighlightingEnabled: true)
        controller.delegate = context.coordinator
        let coordinator = context.coordinator
        // Dispatch after SwiftUI mounts the controller. A failed start may dismiss this view.
        Task { @MainActor [weak controller, weak coordinator] in
            guard let controller, let coordinator else { return }
            coordinator.start(controller)
        }
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        coordinator.stop(controller)
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound, onFailure: onFailure) }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        let onFailure: () -> Void
        private var ended = false

        init(onFound: @escaping (String) -> Void, onFailure: @escaping () -> Void) {
            self.onFound = onFound
            self.onFailure = onFailure
        }

        func start(_ scanner: DataScannerViewController) {
            guard !ended else { return }
            guard QRScannerSheet.isAvailable else { fail(scanner); return }
            do { try scanner.startScanning() }
            catch { fail(scanner) }
        }

        func stop(_ scanner: DataScannerViewController) {
            guard !ended else { return }
            ended = true
            scanner.delegate = nil
            scanner.stopScanning()
        }

        private func fail(_ scanner: DataScannerViewController) {
            guard !ended else { return }
            stop(scanner)
            onFailure()
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            fail(scanner)
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !ended else { return }
            for item in items {
                if case .barcode(let barcode) = item, let payload = barcode.payloadStringValue {
                    stop(scanner)
                    onFound(payload)
                    return
                }
            }
        }
    }
}

// MARK: - 组织者签到码

/// 现场大屏：二维码每 30 秒轮换，4 位签到码备用，实时显示签到人数。屏幕常亮。
struct OrganizerCheckinView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(AuthStore.self) private var auth
    let activity: ActivityView

    @State private var state: ActivityOrganizerCheckin?
    @State private var errorMessage: String?
    @State private var priorIdleSetting: Bool?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Text(activity.title).uniFont(20, weight: .bold).foregroundStyle(UniColor.ink)
                        .multilineTextAlignment(.center)
                    if phase != .active {
                        Label("回到前台后重新获取", systemImage: "lock")
                    } else if let state {
                        if state.windowOpen {
                            if let image = qrImage(state.qrPayload) {
                                Image(uiImage: image)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: 260)
                                    .padding(16)
                                    .background(.white, in: RoundedRectangle(cornerRadius: UniRadius.card, style: .continuous))
                                    .accessibilityLabel("现场签到二维码")
                            }
                            VStack(spacing: 6) {
                                Text("四位现场码").font(.subheadline).foregroundStyle(UniColor.secondary)
                                Text(state.code).uniFont(44, weight: .heavy, design: .monospaced)
                                    .tracking(8).lineLimit(1).minimumScaleFactor(0.5)
                                    .foregroundStyle(UniColor.ink)
                                    .accessibilityLabel(state.code.map(String.init).joined(separator: " "))
                                Text("仅向到场同学展示，请勿转发。").font(.footnote).foregroundStyle(UniColor.secondary)
                            }
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "clock").uniFont(36).foregroundStyle(UniColor.tertiary)
                                Text("当前不在签到时间").font(.headline)
                                if let opens = state.windowOpensAt, let closes = state.windowClosesAt {
                                    Text(ActivityTime.short(opens) + " 至 " + ActivityTime.short(closes))
                                        .font(.subheadline).foregroundStyle(UniColor.secondary)
                                }
                            }.padding(.vertical, 40)
                        }
                        Label("已签到 \(state.checkedInCount) / \(state.registeredCount)", systemImage: "person.crop.circle.badge.checkmark")
                            .font(.headline).foregroundStyle(UniColor.ink)
                    } else if let errorMessage {
                        Text(errorMessage).font(.body).foregroundStyle(UniColor.danger)
                    } else {
                        UniBusy().padding(.top, 60)
                    }
                }
                .padding(24).frame(maxWidth: .infinity)
            }
            .background(UniColor.paper)
            .navigationTitle("签到码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { UniTopItem(placement: .topBarTrailing) { UniBarButton(.close) { dismiss() } } }
            .task(id: "\(phase == .active)-\(activity.id)") {
                state = nil
                if phase == .active, auth.isAuthenticated { await refreshLoop() }
            }
            .onChange(of: auth.authenticationRevision) { _, _ in state = nil; dismiss() }
            .onAppear {
                priorIdleSetting = UIApplication.shared.isIdleTimerDisabled
                UIApplication.shared.isIdleTimerDisabled = true
            }
            .onDisappear {
                state = nil
                if let priorIdleSetting { UIApplication.shared.isIdleTimerDisabled = priorIdleSetting }
            }
        }
    }

    private func refreshLoop() async {
        let revision = auth.authenticationRevision
        while !Task.isCancelled, phase == .active, revision == auth.authenticationRevision {
            do {
                let sent = ProcessInfo.processInfo.systemUptime
                let value = try await APIClient.shared.organizerCheckin(activityID: activity.id)
                guard !Task.isCancelled, phase == .active, revision == auth.authenticationRevision else { return }
                let age = ProcessInfo.processInfo.systemUptime - sent
                let wait = value.windowOpen ? value.visibleSeconds(for: activity.id, now: Date(), requestDuration: age) : 15
                if wait > 0 {
                    errorMessage = nil
                    state = value
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    try Task.checkCancellation()
                    state = nil
                } else {
                    state = nil
                    errorMessage = "现场码已失效，正在重新获取。请核对设备时间。"
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                }
            } catch {
                guard !Task.isCancelled, revision == auth.authenticationRevision else { return }
                state = nil
                errorMessage = (error as? LocalizedError)?.errorDescription ?? "暂时无法获取现场码"
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func qrImage(_ payload: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - 金币

struct WalletScreen: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var wallet: WalletView?
    @State private var entries: [WalletLedgerEntry] = []
    @State private var errorMessage: String?
    @State private var loadingMore = false

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("金币余额").uniFont(12, weight: .semibold).foregroundStyle(UniColor.secondary)
                        Text("\(wallet?.balance ?? 0)")
                            .uniFont(40, weight: .heavy).monospacedDigit().foregroundStyle(UniColor.ink)
                        if let wallet {
                            Text("今日已获得 \(wallet.earnedToday) / \(wallet.dailyCap)")
                                .uniFont(12, weight: .semibold).foregroundStyle(UniColor.tertiary)
                        }
                        Text("参加认证组织者发布的活动并签到即可获得金币，用途即将开放。")
                            .uniFont(12).foregroundStyle(UniColor.secondary)
                    }
                    .padding(.vertical, 6)
                }
                Section("收支明细") {
                    if entries.isEmpty {
                        Text(errorMessage ?? (wallet == nil ? "加载中…" : "还没有金币记录"))
                            .uniFont(13).foregroundStyle(UniColor.secondary)
                    }
                    ForEach(entries) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.reason).uniFont(14).foregroundStyle(UniColor.ink).lineLimit(1)
                                Text(RelativeTime.text(from: entry.createdAt)).uniFont(11, weight: .semibold).foregroundStyle(UniColor.tertiary)
                            }
                            Spacer()
                            Text(entry.amount > 0 ? "+\(entry.amount)" : "\(entry.amount)")
                                .uniFont(16, weight: .bold).monospacedDigit()
                                .foregroundStyle(entry.amount > 0 ? UniColor.gold : UniColor.secondary)
                        }
                        .onAppear { if entry.id == entries.last?.id { Task { await loadMore() } } }
                    }
                }
            }
            .navigationTitle("金币")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { UniTopItem(placement: .topBarTrailing) { UniBarButton(.close) { dismiss() } } }
            .refreshable { await load() }
            .task { await load() }
        }
    }

    private func load() async {
        do {
            let value = try await APIClient.shared.wallet()
            wallet = value
            entries = value.entries
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "金币记录加载失败"
        }
    }

    private func loadMore() async {
        guard let cursor = wallet?.nextCursor, wallet?.hasMore == true, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        if let value = try? await APIClient.shared.wallet(cursor: cursor) {
            wallet = value
            let ids = Set(entries.map(\.id))
            entries += value.entries.filter { !ids.contains($0.id) }
        }
    }
}
