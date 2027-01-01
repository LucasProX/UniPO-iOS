import SwiftUI
import UniPOCore
import UniPOUI
import CoreImage.CIFilterBuiltins

struct IntroductionPassView:View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    @State private var image:UIImage?
    @State private var pass:StudentIntroduction?
    @State private var deadline:ContinuousClock.Instant?
    @State private var seconds = 0
    @State private var plate:StudentPlate?
    @State private var revision = 0
    @State private var status = ""
    @State private var loading = true
    @State private var withdrawing = false
    @State private var confirm = false
    @State private var enlarged = false
    @State private var issue:String?
    private let clock = ContinuousClock()
    private var valid:Bool { pass != nil && seconds > 0 && image != nil }

    var body:some View {
        GeometryReader { box in
            ScrollView {
                VStack(spacing:16) {
                    VStack(spacing:0) {
                        if !enlarged { header }
                        pixels
                        if valid {
                            HStack(spacing:7) {
                                Circle().fill(seconds > 30 ? UniColor.link : UniColor.danger).frame(width:7,height:7)
                                Text(String(format:"仅限一次 · %d:%02d 后失效",seconds / 60,seconds % 60))
                                    .monospacedDigit()
                            }.font(.subheadline).foregroundStyle(.secondary).padding(.vertical,15)
                        }
                        Divider()
                        HStack(spacing:0) {
                            Button {
                                revision += 1
                            } label: {
                                Label("刷新",systemImage:"arrow.clockwise").frame(maxWidth:.infinity,minHeight:53)
                            }
                            if valid {
                                Divider().frame(height:22)
                                Button { confirm = true } label: {
                                    Label("收回",systemImage:"checkmark.shield").frame(maxWidth:.infinity,minHeight:53)
                                }.foregroundStyle(.secondary)
                            }
                        }
                        .font(.body.weight(.medium))
                        .disabled(loading || withdrawing)
                        .buttonStyle(TactileButton())
                    }
                    .background(UniColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius:30,style:.continuous))
                    .shadow(color:.black.opacity(0.055),radius:17,y:9)
                    .padding(.horizontal,enlarged ? 6 : 22)
                    if !enlarged {
                        Text("请同校同学用「扫一扫」查看你的公开主页。\n离开后仍有效。刷新或收回可让旧码失效。")
                            .multilineTextAlignment(.center).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth:452,minHeight:max(0,box.size.height-32))
                .frame(maxWidth:.infinity).padding(.vertical,16)
            }
        }
        .background(LinearGradient(colors:[UniColor.link.opacity(0.12),UniColor.paper],startPoint:.top,endPoint:.bottom).ignoresSafeArea())
        .navigationTitle("我的名片码").navigationBarTitleDisplayMode(.inline)
        .uniConfirmationDialog("收回名片码？",isPresented:$confirm,titleVisibility:.visible) {
            Button("收回",role:.destructive) { Task { await revoke() } }
        } message: { Text("未使用的码会立即失效，已经看过你主页的同学仍能在校内找到你。") }
        .task(id:revision) { await generate() }
        .task(id:auth.authenticationRevision) { plate = try? await APIClient.shared.socialPassport().card }
        .onChange(of:auth.authenticationRevision) { _, _ in dismiss() }
        .uniAlert("暂时无法收回",isPresented:Binding(get:{ issue != nil },set:{ if !$0 { issue = nil } })) {
            Button("知道了") {}
        } message: { Text(issue ?? "") }
    }

    @ViewBuilder private var header:some View {
        if let user = auth.profile {
            HStack(spacing:12) {
                UniAvatar(url:user.avatarUrl,name:user.nickname,size:58,shape:.circle)
                VStack(alignment:.leading,spacing:4) {
                    Text(user.nickname).font(.title2.bold()).lineLimit(1)
                    StudentMarks(uid:user.publicUid,direct:plate,level:true,expanded:true)
                }
                Spacer()
            }
            .padding(21)
            .background {
                Image(scheme == .dark ? "profile_night" : "profile_air")
                    .resizable().scaledToFill()
                    .mask(LinearGradient(colors:[.white,.white,.clear],startPoint:.top,endPoint:.bottom))
            }.clipped()
        }
    }

    @ViewBuilder private var pixels:some View {
        if let image,valid {
            Button {
                withAnimation(still ? nil : UniMotion.transition) { enlarged.toggle() }
            } label: {
                Image(uiImage:image).interpolation(.none).resizable().scaledToFit().padding(18)
                    .background(Color.white,in:RoundedRectangle(cornerRadius:21,style:.continuous))
                    .frame(maxWidth:enlarged ? 440 : 265).padding(.top,enlarged ? 16 : 0)
            }.buttonStyle(TactileButton(scale:0.985)).accessibilityLabel(enlarged ? "缩小名片码" : "放大名片码")
        } else if loading {
            UniBusy("正在生成名片码").frame(height:227)
        } else {
            UniFeedback(status,systemImage:"qrcode",description:Text("刷新后可再次出示"))
        }
    }

    @MainActor private func generate() async {
        loading = true
        image = nil; pass = nil; enlarged = false; deadline = nil
        let authVersion = auth.authenticationRevision
        let start = clock.now
        do {
            let value = try await APIClient.shared.issueIntroduction()
            guard authVersion == auth.authenticationRevision, !Task.isCancelled else { return }
            guard let text = value.display(space:CardEnvironment.space) else { throw APIError.invalidURL }
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(text.utf8)
            filter.correctionLevel = "M"
            guard let result = filter.outputImage?.transformed(by:CGAffineTransform(scaleX:13,y:13)),
                  let bitmap = CIContext().createCGImage(result,from:result.extent) else { throw ToolIssue("无法生成名片码") }
            image = UIImage(cgImage:bitmap)
            pass = value
            loading = false
            let end = start.advanced(by:.seconds(value.lifetimeSeconds))
            deadline = end
            while !Task.isCancelled && deadline == end {
                let remaining = clock.now.duration(to:end)
                if remaining <= .zero {
                    pass = nil; image = nil; enlarged = false; deadline = nil; status = "名片码已过期"; break
                }
                seconds = min(300,Int(remaining.components.seconds)+1)
                try await Task.sleep(for:.seconds(1))
            }
        } catch {
            guard !Task.isCancelled else { return }
            loading = false
            status = error.localizedDescription
        }
    }
    @MainActor private func revoke() async {
        guard let card = pass,!withdrawing else { return }
        withdrawing = true
        defer { withdrawing = false }
        do {
            try await APIClient.shared.withdrawIntroduction(card)
            self.pass = nil; image = nil; enlarged = false; deadline = nil; status = "名片码已收回"
        } catch { issue = error.localizedDescription }
    }
}
