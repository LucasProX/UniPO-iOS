import SwiftUI
import UniPOCore
import UniPOUI
import CoreImage.CIFilterBuiltins

/// The code and the scanner never compete for presentation. The parent
/// starts the scanner after this card has left its window.
struct IntroductionPassCard: View {
    let close: (Bool) -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var type
    @AccessibilityFocusState private var heading: Bool
    @State private var shown = false
    @State private var closing = false

    var body: some View {
        GeometryReader { bounds in
            let height = min(max(0, bounds.size.height - 12), type.isAccessibilitySize ? 785 : 623)
            ZStack(alignment: .bottom) {
                Color.black.opacity(shown ? 0.26 : 0).ignoresSafeArea()
                    .onTapGesture { leave(false) }.accessibilityHidden(true)
                VStack(spacing: 0) {
                    HStack {
                        Text("我的名片码").font(.title3.weight(.semibold))
                            .accessibilityAddTraits(.isHeader).accessibilityFocused($heading)
                        Spacer(minLength: 4)
                        UniBarButton(.close) { leave(false) }
                            .accessibilityIdentifier("profile.qr.close")
                    }
                    .padding(.leading, 22).padding(.trailing, 10).padding(.top, 10)
                    .contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance: 16).onEnded { value in
                        if value.translation.height > 55 { leave(false) }
                    })
                    IntroductionPassView(compact: true)
                    Button { leave(true) } label: {
                        Label("扫描好友码", systemImage: "viewfinder")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(UniColor.actionInk)
                            .background(UniColor.actionFill, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                    }
                    .buttonStyle(TactileButton(scale: 0.98))
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .accessibilityIdentifier("profile.qr.scan")
                }
                .frame(maxWidth: 490).frame(height: height)
                .background(UniColor.surface, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                .padding(.horizontal, 10).padding(.bottom, 6)
                .offset(y: shown || reduce ? 0 : height + bounds.safeAreaInsets.bottom + 10)
                .opacity(reduce && !shown ? 0 : 1)
                .accessibilityAction(.escape) { leave(false) }
                .allowsHitTesting(shown && !closing)
                .opacity(phase == .active ? 1 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .onAppear {
            guard !closing else { return }
            withAnimation(reduce ? nil : UniMotion.expand) { shown = true }
            heading = true
        }
        .onChange(of: phase) { _, state in if state == .background { leave(false) } }
    }

    private func leave(_ scan: Bool) {
        guard !closing else { return }
        closing = true
        let owner = TeamViewer(auth)
        withAnimation(reduce ? nil : UniMotion.fold) { shown = false } completion: {
            close(scan && owner == TeamViewer(auth) && phase == .active)
        }
    }
}

struct IntroductionPassView:View {
    var compact = false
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
                            }.font(.subheadline).foregroundStyle(.secondary).padding(.vertical,compact ? 8 : 15)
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
                    .shadow(color:.black.opacity(compact ? 0 : 0.055),radius:17,y:9)
                    .padding(.horizontal,enlarged ? 6 : compact ? 12 : 22)
                    if !enlarged {
                        Text(compact ? "仅限本校同学使用，关闭后仍有效。" : "请同校同学用「扫一扫」查看你的公开主页。\n离开后仍有效。刷新或收回可让旧码失效。")
                            .multilineTextAlignment(.center).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth:452,minHeight:compact ? nil : max(0,box.size.height-32))
                .frame(maxWidth:.infinity).padding(.vertical,compact ? 2 : 16)
            }
        }
        .background {
            if !compact {
                LinearGradient(colors:[UniColor.link.opacity(0.12),UniColor.paper],startPoint:.top,endPoint:.bottom).ignoresSafeArea()
            }
        }
        .navigationTitle("我的名片码").navigationBarTitleDisplayMode(.inline)
        .uniConfirmationDialog("收回名片码？",isPresented:$confirm,titleVisibility:.visible) {
            Button("收回",role:.destructive) { Task { await revoke() } }
        } message: { Text("未使用的码会立即失效，已经看过你主页的同学仍能在校内找到你。") }
        .task(id:revision) { await generate() }
        .task(id: TeamViewer(auth)) {
            let owner = TeamViewer(auth)
            let next = try? await APIClient.shared.socialPassport().card
            if owner == TeamViewer(auth), !Task.isCancelled { plate = next }
        }
        .onChange(of: TeamViewer(auth)) { _, _ in
            image = nil
            pass = nil
            deadline = nil
            plate = nil
            dismiss()
        }
        .uniAlert("暂时无法收回",isPresented:Binding(get:{ issue != nil },set:{ if !$0 { issue = nil } })) {
            Button("知道了") {}
        } message: { Text(issue ?? "") }
    }

    @ViewBuilder private var header:some View {
        if let user = auth.profile {
            HStack(spacing:12) {
                UniAvatar(url:user.avatarUrl,name:user.nickname,size:compact ? 44 : 58,shape:.circle)
                VStack(alignment:.leading,spacing:4) {
                    Text(user.nickname).font(.title2.bold()).lineLimit(1)
                    StudentMarks(uid:user.publicUid,direct:plate,level:true,expanded:true)
                }
                Spacer()
            }
            .padding(compact ? 12 : 21)
            .background {
                if !compact {
                    Image(scheme == .dark ? "profile_night" : "profile_air")
                        .resizable().scaledToFill()
                        .mask(LinearGradient(colors:[.white,.white,.clear],startPoint:.top,endPoint:.bottom))
                }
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
                    .frame(maxWidth:enlarged ? 440 : compact ? 238 : 265).padding(.top,enlarged ? 16 : 0)
            }.buttonStyle(TactileButton(scale:0.985)).accessibilityLabel(enlarged ? "缩小名片码" : "放大名片码")
                .accessibilityIdentifier("profile.qr.image")
        } else if loading {
            UniBusy("正在生成名片码").frame(height:227)
        } else {
            UniFeedback(status,systemImage:"qrcode",description:Text("刷新后可再次出示"))
        }
    }

    @MainActor private func generate() async {
        loading = true
        image = nil; pass = nil; enlarged = false; deadline = nil
        let owner = TeamViewer(auth)
        let start = clock.now
        do {
            let value = try await APIClient.shared.issueIntroduction()
            guard owner == TeamViewer(auth), !Task.isCancelled else { return }
            guard let text = value.display(space:CardEnvironment.space) else { throw APIError.invalidURL }
            let bitmap = try await Task.detached(priority: .userInitiated) { () throws -> CGImage in
                let filter = CIFilter.qrCodeGenerator()
                filter.message = Data(text.utf8)
                filter.correctionLevel = "M"
                guard let result = filter.outputImage?.transformed(by:CGAffineTransform(scaleX:13,y:13)),
                      let bitmap = CIContext().createCGImage(result,from:result.extent) else { throw ToolIssue("无法生成名片码") }
                return bitmap
            }.value
            guard owner == TeamViewer(auth), !Task.isCancelled else { return }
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
            guard !Task.isCancelled, owner == TeamViewer(auth) else { return }
            loading = false
            status = error.localizedDescription
        }
    }
    @MainActor private func revoke() async {
        guard let card = pass,!withdrawing else { return }
        let owner = TeamViewer(auth)
        withdrawing = true
        defer { withdrawing = false }
        do {
            try await APIClient.shared.withdrawIntroduction(card)
            guard owner == TeamViewer(auth), !Task.isCancelled else { return }
            self.pass = nil; image = nil; enlarged = false; deadline = nil; status = "名片码已收回"
        } catch { if owner == TeamViewer(auth) { issue = error.localizedDescription } }
    }
}
