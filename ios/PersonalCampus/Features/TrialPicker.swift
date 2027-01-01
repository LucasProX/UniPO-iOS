import SwiftUI
import UniPOCore
import UniPOUI

/// Installed only in the personal build. A real campus never offers role selection.
struct TrialEntryButton: View {
    var showDetail = false
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        UniNavigationLink { TrialPicker().toolbar(.hidden, for: .tabBar) } label: {
            if showDetail {
                HStack(spacing: 12) {
                    ServiceGlyph(.switchUser, size: 22, ink: UniColor.link)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("体验校园").uniFont(15, weight: .medium).foregroundStyle(UniColor.ink)
                        Text("资料只保存在这台设备上").uniFont(12).foregroundStyle(UniColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if typeSize < .xxLarge {
                        Text("切换身份").uniFont(13, weight: .medium).foregroundStyle(UniColor.link)
                    }
                    Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(UniColor.tertiary)
                }
                .multilineTextAlignment(.leading).padding(.horizontal, 16).padding(.vertical, 13)
                .contentShape(Rectangle())
            } else {
                HStack(spacing: 6) {
                    ServiceGlyph(.switchUser, size: 19)
                    Text("体验校园").font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.85)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
        }
        .accessibilityLabel("体验校园，切换身份")
        .accessibilityIdentifier("trial.identities")
    }
}

private enum IdentityLane: String, CaseIterable {
    case everyone = "全部"
    case staff = "有工作台"
    case students = "普通同学"

    func includes(_ user: TrialIdentity) -> Bool {
        switch self {
        case .everyone: return true
        case .staff: return user.active
        case .students: return !user.active
        }
    }
}

struct TrialPicker: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var position
    @State private var roster = TrialEnvironment.shared.identities
    @State private var lane: IdentityLane = .everyone
    @State private var errorText: String?
    @State private var connecting = false

    private var currentID: Int64? { auth.usingTrialCampus ? auth.profile?.id : nil }
    private var current: TrialIdentity? { roster.first { $0.id == currentID } }
    private var visible: [TrialIdentity] {
        let priority: [Int64] = [1,6,9,12,5,10,11,99,4,2,3,7,8,13,14,15,16,17,18]
        return roster.filter { $0.id != currentID && lane.includes($0) }.sorted {
            if lane == .students {
                if $0.invitations != $1.invitations { return $0.invitations > $1.invitations }
                return $0.id < $1.id
            }
            return (priority.firstIndex(of:$0.id) ?? 100) < (priority.firstIndex(of:$1.id) ?? 100)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                if roster.isEmpty {
                    localRecovery
                } else {
                    currentIdentity
                    selector
                }
                if let errorText, !roster.isEmpty {
                    Label(errorText,systemImage:"exclamationmark.circle")
                        .font(.subheadline).foregroundStyle(UniColor.danger).padding(18)
                }
                ForEach(visible) { person in
                    IdentityRow(person:person) { choose(person) }
                }
                Label("体验内容只保存在这台设备上",systemImage:"iphone")
                    .font(.footnote).foregroundStyle(UniColor.tertiary)
                    .frame(maxWidth:.infinity).padding(.vertical,24)
            }
        }
        .scrollIndicators(.hidden)
        .background(UniColor.surface.ignoresSafeArea())
        .navigationTitle(roster.isEmpty ? "体验校园" : "切换身份").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for:.navigationBar)
        .toolbar {
            UniTopItem(placement:.primaryAction) {
                Button { connecting = true } label: {
                    Text("连接校园").font(.subheadline.weight(.semibold))
                }.accessibilityIdentifier("trial.service")
            }
        }
        .uniNavigationDestination(isPresented:$connecting) { TrialConnectionView { dismiss() } }
        .onAppear { roster = TrialEnvironment.shared.identities }
    }

    private var localRecovery: some View {
        UniFeedback {
            Label("暂时无法读取体验校园", systemImage: "iphone")
        } description: {
            Text(errorText ?? "原有资料已保留。请解锁设备后重试。")
        } actions: {
            if auth.session == nil || auth.usingTrialCampus {
                Button("重新读取") { retryLocalCampus() }
                    .accessibilityIdentifier("trial.retryLocal")
            }
        }
        .padding(.top, 36)
    }

    private func retryLocalCampus() {
        guard roster.isEmpty, auth.session == nil || auth.usingTrialCampus else { return }
        do {
            try auth.switchTrialIdentity(nil)
            roster = TrialEnvironment.shared.identities
            errorText = nil
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }

    @ViewBuilder private var currentIdentity: some View {
        if let current {
            Button { choose(current) } label: {
                HStack(spacing:14) {
                    UniAvatar(url:current.photo,name:current.name,size:54,shape:.circle)
                    VStack(alignment:.leading,spacing:6) {
                        Text(current.name).font(.title3.weight(.semibold)).foregroundStyle(UniColor.ink).lineLimit(2)
                        Text(current.active ? current.desk : "青岚大学 · 本机体验")
                            .font(.subheadline).foregroundStyle(UniColor.secondary)
                    }.layoutPriority(1)
                    Spacer(minLength:0)
                    if !size.isAccessibilitySize {
                        HStack(spacing:4) {
                            Image(systemName:"checkmark").font(.caption.weight(.semibold))
                            Text("当前使用").font(.footnote.weight(.medium))
                        }
                        .foregroundStyle(UniColor.link).fixedSize(horizontal: true, vertical: false)
                    }
                }
                .padding(.horizontal,20).padding(.vertical,16)
                .frame(maxWidth:.infinity,alignment:.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(scale:0.985))
            .accessibilityLabel("当前身份，\(current.name)，\(current.active ? current.desk : "普通同学")")
            .accessibilityIdentifier("trial.choose.\(current.id)")
            .accessibilityAddTraits(.isSelected)
        } else {
            HStack {
                VStack(alignment:.leading,spacing:5) {
                    Text("青岚大学").font(.title2.bold())
                    Text("选一位同学，免登录体验校园。").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if !size.isAccessibilitySize { ServiceGlyph(.school, size: 25) }
            }.padding(.horizontal,20).padding(.vertical,12)
        }
    }

    private var selector: some View {
        ScrollView(.horizontal, showsIndicators:false) {
            HStack(spacing:26) {
                ForEach(IdentityLane.allCases,id:\.self) { entry in
                    let selected = entry == lane
                    Button {
                        withAnimation(still ? nil : UniMotion.change) { lane = entry }
                    } label: {
                        Text(entry.rawValue)
                            .font(.body.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? UniColor.ink : UniColor.secondary)
                            .frame(minHeight:48).contentShape(Rectangle())
                            .overlay(alignment:.bottom) {
                                if selected {
                                    RoundedRectangle(cornerRadius:1.5).fill(UniColor.link).frame(width:22,height:3)
                                        .matchedGeometryEffect(id:"activeLane",in:position)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(.horizontal,21)
        }
        .background(UniColor.surface)
        .overlay(alignment:.bottom) { Divider().opacity(0.45) }
        .padding(.bottom,4)
    }

    private func choose(_ person:TrialIdentity) {
        do {
            if currentID != person.id { try auth.switchTrialIdentity(person.id) }
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}

private struct IdentityRow: View {
    let person: TrialIdentity
    let select: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    // The mark follows the current appointment even when the role changes.
    private var role: ServiceMark {
        if person.desk.contains("表白墙") { return .mail }
        if person.desk.contains("社团") { return .people }
        if person.desk.contains("平台") { return .shield }
        return .school
    }

    private var affiliation: String {
        let words = person.caption.components(separatedBy:" · ").filter { !$0.isEmpty }
        return words.isEmpty ? "青岚大学" : words.joined(separator:" · ")
    }

    var body: some View {
        Button(action:select) {
            HStack(spacing:13) {
                UniAvatar(url:person.photo,name:person.name,size:47,shape:.circle)
                VStack(alignment:.leading,spacing:5) {
                    HStack(spacing:7) {
                        Text(person.name).font(.body.weight(.semibold)).foregroundStyle(UniColor.ink).lineLimit(2)
                        if person.invitations > 0 {
                            Text("有邀请").font(.caption.weight(.medium)).foregroundStyle(UniColor.link)
                        }
                    }
                    Text(affiliation).font(.footnote).foregroundStyle(UniColor.secondary).lineLimit(size.isAccessibilitySize ? nil : 2)
                    if size >= .xxLarge && person.active { responsibility }
                }
                Spacer(minLength:2)
                if size < .xxLarge && person.active { responsibility }
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(.horizontal,20).padding(.vertical,11)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.986))
        .accessibilityIdentifier("trial.choose.\(person.id)")
    }

    private var responsibility: some View {
        HStack(spacing:5) {
            ServiceGlyph(role, size: 16)
            Text(person.desk).font(.footnote.weight(.medium)).lineLimit(size.isAccessibilitySize ? nil : 2)
        }
        .foregroundStyle(UniColor.inkSoft)
    }
}

private struct TrialConnectionView: View {
    @Environment(AuthStore.self) private var auth
    let finish: () -> Void
    @State private var address = TrialEnvironment.shared.offline ? "" : TrialEnvironment.shared.url.absoluteString
    @State private var verified: URL?
    @State private var schools: [SchoolOption] = []
    @State private var testing = false
    @State private var failure: String?
    @State private var request: Task<Void,Never>?
    @FocusState private var entering: Bool
    private var parsed: URL? { TrialEnvironment.schoolURL(address) }

    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                HStack(spacing: 10) {
                    ServiceGlyph(.school, size: 26)
                    Text("连接学校服务").font(.title2.weight(.semibold)).foregroundStyle(UniColor.ink)
                }.padding(.top, 20)
                Text(auth.usingTrialCampus ? "当前在青岚大学体验。连接后可用学校账号登录，体验内容仍留在这台设备上。" :
                        "当前服务为 \(TrialEnvironment.shared.url.host ?? "已连接的校园")。验证新地址后再切换。")
                    .font(.subheadline).foregroundStyle(UniColor.secondary).lineSpacing(4)
                    .fixedSize(horizontal:false,vertical:true).padding(.top,9)
                Text("服务地址").font(.headline).foregroundStyle(UniColor.ink).padding(.top,33)
                addressField.padding(.top,12)
                if let failure {
                    Label(failure,systemImage:"exclamationmark.circle.fill")
                        .font(.footnote).foregroundStyle(UniColor.danger)
                        .fixedSize(horizontal:false,vertical:true).padding(.top,10)
                }
                if let verified, verified == parsed, let school = schools.first {
                    connected(verified, school:school)
                } else {
                    testButton.padding(.top,22)
                }
                HStack(alignment:.firstTextBaseline,spacing:6) {
                    ServiceGlyph(.shield, size: 16)
                    Text("请填写可信的 HTTPS 服务地址。验证时只读取学校列表，不会发送账号和密码。")
                        .font(.footnote).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                }.foregroundStyle(UniColor.tertiary).padding(.top,17)
            }.padding(.horizontal,23).padding(.bottom,36)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(UniColor.surface.ignoresSafeArea())
        .navigationTitle("连接校园").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for:.navigationBar)
        .onDisappear { request?.cancel() }
    }

    private var addressField: some View {
        HStack(spacing:10) {
            if !size.isAccessibilitySize {
                Image(systemName:"globe").font(.body)
                    .foregroundStyle(entering ? UniColor.link : UniColor.secondary)
            }
            TextField("",text:$address,prompt:Text(verbatim:"https://校园服务域名"))
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($entering).disabled(testing).submitLabel(.go)
                .accessibilityLabel("校园服务域名").accessibilityIdentifier("trial.endpoint")
                .onSubmit { if !testing && !address.isEmpty { test() } }
                .onChange(of:address) { _,_ in verified = nil; schools = []; failure = nil }
            if !address.isEmpty && !testing {
                Button { address = ""; entering = true } label: {
                    UniBarGlyph(.clear).foregroundStyle(UniColor.secondary).frame(width:32,height:44).contentShape(Rectangle())
                }.accessibilityLabel("清空地址")
            }
        }
        .padding(.horizontal,15).frame(minHeight:56)
        .background(UniColor.paper,in:RoundedRectangle(cornerRadius:10,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:10,style:.continuous)
            .strokeBorder(failure != nil ? UniColor.danger : entering ? UniColor.link : Color.clear,lineWidth:1.5))
        .animation(still ? nil : UniMotion.feedback,value:entering)
    }

    private var testButton: some View {
        Button { test() } label: {
            HStack(spacing:9) {
                if testing { UniBusy().tint(.white).accessibilityHidden(true) }
                Text(testing ? "正在验证地址…" : "测试连接").font(.body.weight(.semibold))
            }
            .frame(maxWidth:.infinity,minHeight:52)
            .foregroundStyle(address.isEmpty ? UniColor.secondary : Color.white)
            .background(address.isEmpty ? UniColor.mist : UniColor.actionFill,
                        in:RoundedRectangle(cornerRadius:15,style:.continuous))
        }
        .buttonStyle(TactileButton(scale:0.983, preserveBusyLabel:testing))
        .disabled(testing || address.isEmpty)
        .accessibilityIdentifier("trial.testConnection")
    }

    private func connected(_ url:URL, school: SchoolOption) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Label("地址验证通过 · \(schools.count) 所学校",systemImage:"checkmark.circle.fill")
                .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.link)
            Text(school.name + (schools.count > 1 ? " 等" : "")).font(.headline)
            Button { connect(url) } label: {
                HStack(spacing:9) {
                    if testing { UniBusy().tint(.white).accessibilityHidden(true) }
                    Text(testing ? "正在切换…" : "切换到 \(url.host ?? "校园服务")")
                        .font(.body.weight(.semibold)).multilineTextAlignment(.center)
                        .fixedSize(horizontal:false,vertical:true)
                }
                .padding(.horizontal,12).padding(.vertical,8)
                .frame(maxWidth:.infinity,minHeight:52)
                .foregroundStyle(.white).background(UniColor.actionFill,in:RoundedRectangle(cornerRadius:15))
            }
            .buttonStyle(TactileButton(scale:0.985, preserveBusyLabel:testing))
            .disabled(testing).accessibilityIdentifier("trial.connect")
        }
        .padding(.top,20)
    }

    private func test() {
        guard !testing else { return }
        entering = false
        verified = nil
        failure = nil
        schools = []
        guard let base = parsed else {
            failure = "地址无效，请填写以 https:// 开头的服务域名。"
            return
        }
        testing = true
        request = Task {
            defer { testing = false }
            do {
                let list = try await TrialEnvironment.probe(base)
                guard !Task.isCancelled, parsed == base else { return }
                schools = list
                verified = base
            } catch is CancellationError { }
            catch let error as URLError {
                guard !Task.isCancelled else { return }
                switch error.code {
                case .notConnectedToInternet: failure = "当前没有网络连接，可以继续使用体验校园。"
                case .timedOut: failure = "连接超时，请检查网络或稍后重试。"
                case .cannotFindHost,.dnsLookupFailed: failure = "找不到服务域名，请核对拼写。"
                case .secureConnectionFailed,.serverCertificateUntrusted: failure = "服务的安全证书无效，未建立连接。"
                default: failure = "无法连接到这个地址，请检查网络和服务状态。"
                }
            } catch { failure = "未读取到学校列表，请核对 UniPO 服务地址。" }
        }
    }

    private func connect(_ base:URL) {
        guard !testing, parsed == base, verified == base, !schools.isEmpty else { return }
        failure = nil
        testing = true
        request = Task {
            defer { testing = false }
            do {
                try await auth.useSchoolService(base)
                finish()
            } catch { failure = error.localizedDescription }
        }
    }
}
