import SwiftUI
import UniPOCore
import UniPOUI

import AVFoundation
import PhotosUI
import Vision
import ImageIO

struct CampusScanner: View {
    var friendOnly = false
    @Environment(AuthStore.self) private var auth
    @Environment(\.openURL) private var openURL
    @State private var link = ""
    @State private var notice = ""
    @State private var denied = false
    @State private var image: PhotosPickerItem?
    @State private var scanning = false
    @State private var result: CampusDestination?
    @State private var checkin: CheckinTarget?
    @State private var cameraValue: String?
    @State private var cameraViewer: TeamViewer?
    @State private var candidate = ""
    @State private var caption = ""
    @State private var reading = false
    @State private var resolving = false
    @State private var contact:StudentPlate?
    @State private var showPass = false
    @State private var started = false

    var body: some View {
        UniEditor {
            Section {
                Button {
                    Task { await launch() }
                } label: {
                    VStack(spacing: 15) {
                        Image(systemName: "viewfinder").font(.system(size: 54))
                        Text("打开相机").font(.title3.bold())
                        Text(friendOnly ? "扫描本校同学展示的一次性名片码" : "名片码 · 校园海报 · 活动签到码").font(.footnote)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                    .foregroundStyle(.white).background(Color(hex: 0x262628), in: RoundedRectangle(cornerRadius: 18))
                }.buttonStyle(.plain)
                if auth.isAuthenticated && !friendOnly {
                    Button("我的名片码",systemImage:"qrcode") { showPass = true }
                }
                PhotosPicker(selection: $image, matching: .images) {
                    Label("从图片识别", systemImage: "photo.on.rectangle")
                }
                if reading || resolving { UniBusy(resolving ? "正在核对名片" : "正在识别") }
                if denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                    Button("在系统设置中允许相机") { openURL(settings) }
                }
                if !notice.isEmpty { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
            }
            if !friendOnly {
                Section("校园链接") {
                    TextField("在此粘贴分享链接", text: $link, axis: .vertical).lineLimit(1...3)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .onChange(of: link) { _, text in if text.count > 1300 { link = String(text.prefix(1300)) } }
                    Button("识别链接") {
                        let lines = link.components(separatedBy: .newlines).filter { $0.hasPrefix("unipo://card/") || $0.hasPrefix("unipo://meet/") }
                        inspect(lines.count == 1 ? lines[0] : "")
                    }.disabled(link.isEmpty)
                }
                Section {
                    Button("查看活动与手动签到",systemImage:"ticket") { result = .activities }
                    Button("扫描纸张与识别文字",systemImage:"doc.text.viewfinder") { result = .link(.tool("scan")) }
                } footer: {
                    Text("只在设备上识别。打开活动后需要核对内容并确认签到。")
                }
            }
        }
        .navigationTitle(friendOnly ? "扫描好友码" : "扫一扫")
        .task {
            guard friendOnly, !started, auth.isAuthenticated, QRScannerSheet.isAvailable else { return }
            started = true
            await launch()
        }
        .disabled(resolving)
        .onChange(of: TeamViewer(auth)) { _,_ in
            candidate = ""; contact = nil; showPass = false; link = ""; cameraValue = nil
            cameraViewer = nil
            scanning = false; image = nil; reading = false; notice = ""
        }
        .fullScreenCover(item:$contact) { value in PublicProfileView(uid:value.uid).environment(auth) }
        .fullScreenCover(isPresented:$showPass) { SchoolSheet { IntroductionPassView() }.environment(auth) }
        .fullScreenCover(isPresented: $scanning, onDismiss: {
            defer { cameraValue = nil; cameraViewer = nil }
            if let value = cameraValue, cameraViewer == TeamViewer(auth) { inspect(value) }
        }) {
            NavigationStack {
                QRScannerSheet { raw in
                    guard scanning, cameraViewer == TeamViewer(auth) else { return }
                    cameraValue = raw
                    scanning = false
                }
                    .navigationTitle("对准校园二维码").navigationBarTitleDisplayMode(.inline)
                    .toolbar { UniTopItem(placement: .cancellationAction) { Button("取消") { scanning = false } } }
            }
        }
        .task(id: image) { if let image { await read(image) } }
        .uniAlert("打开" + caption + "？",
               isPresented: Binding(get: { !candidate.isEmpty }, set: { if !$0 { candidate = "" } }),
               presenting: candidate) { value in
            Button("打开") {
                if StudentIntroduction.read(value,space:CardEnvironment.space) != nil {
                    Task { await resolveIntroduction(value) }
                } else if friendOnly { notice = "请扫描本校同学的名片码。" }
                else if let route = CardEnvironment.open(value) { result = .link(route) }
                else if let pass = CheckinLink(string: value) {
                    if auth.isAuthenticated { checkin = CheckinTarget(activityID: pass.activityID, token: pass.token) }
                    else { auth.requireLogin() }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text(caption == "同学主页" ? "确认后会使用这张一次性名片码。不会自动关注、发消息或交换通讯录。" : "将使用当前身份打开，仅可查看有权限的内容。")
        }
        .campusPage($result)
        .fullScreenCover(item: $checkin) { CheckinSheet(target: $0).environment(auth) }
    }

    private func launch() async {
        notice = ""
        let owner = TeamViewer(auth)
        let access = await AVCaptureDevice.requestAccess(for: .video)
        guard !Task.isCancelled, owner == TeamViewer(auth) else { return }
        denied = !access
        guard access, QRScannerSheet.isAvailable else {
            notice = access ? "此设备暂不支持实时扫描，可以选择图片。" : "没有相机权限，仍可从相册识别。"
            return
        }
        cameraViewer = owner
        scanning = true
    }

    private func inspect(_ value: String) {
        if StudentIntroduction.read(value,space:CardEnvironment.space) != nil {
            guard auth.isAuthenticated else { notice = "请先登录本校账号再扫名片码"; return }
            caption = "同学主页"
        } else if friendOnly { notice = "请扫描本校同学的名片码。"; return }
        else if let label = CardEnvironment.open(value)?.shareKind { caption = label }
        else if CheckinLink(string: value) != nil { caption = "活动签到" }
        else { notice = "无法识别本服务的校园二维码，请核对图片和所在校园。"; return }
        notice = ""
        link = ""
        candidate = value
    }

    @MainActor private func resolveIntroduction(_ value:String) async {
        guard !resolving, auth.isAuthenticated else { return }
        let owner = TeamViewer(auth)
        resolving = true
        defer { resolving = false }
        do {
            let peer = try await APIClient.shared.readIntroduction(value,space:CardEnvironment.space)
            guard !Task.isCancelled, owner == TeamViewer(auth) else { return }
            contact = peer
        } catch {
            if owner == TeamViewer(auth) { notice = error.localizedDescription }
        }
    }

    private func read(_ item: PhotosPickerItem) async {
        reading = true
        defer { if item == image { reading = false; image = nil } }
        guard let data = try? await item.loadTransferable(type: Data.self), data.count <= 24 * 1024 * 1024 else {
            if !Task.isCancelled { notice = "请选择小于 24 MB 的清晰图片。" }
            return
        }
        let found = await Task.detached(priority: .userInitiated) { () -> String? in
            let settings: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:2100]
            guard let dataSource = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(dataSource, 0, settings as CFDictionary) else { return nil }
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            try? VNImageRequestHandler(cgImage:thumb, options:[:]).perform([request])
            guard let matches = request.results, matches.count == 1 else { return nil }
            return matches.first?.payloadStringValue
        }.value
        guard !Task.isCancelled, image == item else { return }
        if let found { inspect(found) } else { notice = "请选一张只含一个清晰二维码的图片。" }
    }
}
