import SwiftUI
import PhotosUI
import CoreLocation
import UIKit
import UniPOCore
import UniPOUI

struct CampusComposer: View {
    let kind: CampusKind
    let parent: CampusItem?
    let resubmission: CampusItem?
    let requested: PublicationCopy.Record?
    let onSubmitted: () -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CampusDraft
    @State private var subtitle = ""
    @State private var choices = ""
    @State private var fixedChoices = ["",""]
    @State private var extras = false
    @State private var deadline = Date().addingTimeInterval(7 * 86400)
    @State private var price = ""
    @State private var wait = 5
    @State private var rating = 5
    @State private var point: CLLocationCoordinate2D?
    @State private var photo: PhotosPickerItem?
    @State private var jpeg: Data?
    @State private var processing = false
    @State private var saving = false
    @State private var issue: String?
    @State private var page: CampusEditorSession?
    @State private var accepted = false
    @State private var previewing = false
    @State private var local: PublicationCopy.Record?
    @State private var baseline: PollCopy?
    @State private var opened: PollCopy?
    @State private var confirmExit = false
    @State private var needsPhoto = false
    @State private var copyWarning: String?
    @State private var deadlineAdjusted = false
    @State private var submitted = false
    @State private var restored = false

    private var active: Bool { page?.isActive(page,in:auth) == true }

    init(kind: CampusKind, parent: CampusItem? = nil, suggested: String = "",
         resubmission:CampusItem? = nil, requested: PublicationCopy.Record? = nil,
         onSubmitted: @escaping () -> Void) {
        self.kind = kind
        self.parent = parent
        self.resubmission = resubmission
        self.requested = requested
        self.onSubmitted = onSubmitted
        var initial = CampusDraft(kind: kind, parentId: parent?.id)
        if kind.categories.contains(suggested) { initial.category = suggested }
        _draft = State(initialValue: initial)
    }

    private var copy: PollCopy {
        var current = draft
        current.options = nil
        current.endsAt = nil
        current.subtitle = subtitle.isEmpty ? nil : subtitle
        return PollCopy(source:resubmission?.id,form:current,deadline:deadline,
                        choices:draft.quickPoll ? fixedChoices : choices.components(separatedBy:.newlines),
                        needsPhoto:needsPhoto || (jpeg != nil && draft.imageId == nil))
    }

    private func restore() {
        guard page == nil else { return }
        guard let ticket = CampusEditorSession(auth) else { dismiss(); return }
        page = ticket
        // Include restored fields and any automatic deadline correction. A
        // preview pop must not turn the current edits into the opening state.
        defer { opened = copy }
        guard kind == .poll else { return }
        let space = ticket.space
        do {
            let slot = PublicationCopy.poll(copy).slot
            local = try PublicationCopy.restore(slot,space:space,requested:requested,in:.shared)
            var existing = resubmission.flatMap { PollCopy(resubmitting:$0) }
            if case .poll(let saved)? = local?.value { existing = saved; restored = true }
            if let value = existing {
                draft = value.form
                subtitle = value.form.subtitle ?? ""
                if value.form.quickPoll { fixedChoices = value.choices }
                else { choices = value.choices.joined(separator:"\n") }
                let oldDeadline = restored ? value.deadline : resubmission?.endsAt.flatMap(BulletinDraft.parse)
                deadlineAdjusted = oldDeadline.map { $0 <= Date() } == true
                deadline = deadlineAdjusted ? Date().addingTimeInterval(7 * 86400) : value.deadline
                needsPhoto = value.needsPhoto
                if let original = resubmission, let oldID = draft.imageId, oldID != original.imageId {
                    draft.imageId = nil
                    needsPhoto = true
                }
                extras = needsPhoto || draft.imageId != nil || !draft.body.isEmpty
            }
            baseline = copy
        } catch { copyWarning = "无法恢复这份草稿，请返回草稿箱刷新。当前修改不会保存。" }
    }

    private func persist(_ next:PollCopy) {
        guard kind == .poll,let baseline,!saving,!submitted,copyWarning == nil,active,let space = page?.space,
              next == copy, next != baseline else { return }
        do {
            if !next.hasContent {
                // Deleting the last character while revising a recovered
                // draft is not a request to remove that draft from the shelf.
                guard !restored else { return }
                if let local { try PrivateNotebook.shared.remove(local,space:space,shelf:.publications) }
                local = nil
            } else if local?.value != .poll(next) {
                local = try PublicationCopy.poll(next).save(space,previous:local,in:.shared)
            }
            self.baseline = next
        } catch { copyWarning = "本机草稿已更新或存储空间不足。当前修改尚未保存。" }
    }

    private var needsExitConfirmation: Bool {
        guard active, !submitted, let opened else { return false }
        switch kind {
        case .poll:
            guard copy != opened || jpeg != nil else { return false }
            return resubmission != nil || copyWarning != nil || (restored && !copy.hasContent)
                || (jpeg != nil && draft.imageId == nil)
        case .cat, .dish, .place:
            return draft.category != opened.form.category || !draft.title.isEmpty || !draft.body.isEmpty
                || !subtitle.isEmpty || !price.isEmpty || wait != 5 || point != nil || jpeg != nil
        default: return false
        }
    }

    private var exitMessage: String {
        guard kind == .poll else { return "这次填写的内容和照片不会保存。" }
        if copyWarning != nil { return "最近的修改未能保存。退出后，草稿箱里已有的内容会保留。" }
        if local == nil { return "这次修改没有存入草稿，原投票不会改变。" }
        if !copy.hasContent { return "当前内容为空，退出会保留上次保存的草稿。" }
        if jpeg != nil && draft.imageId == nil { return "文字和选项已保存。新选的封面尚未上传，下次需要重新选择。" }
        return "修改已存入草稿箱，可以稍后继续编辑。原投票不会改变。"
    }

    private func requestExit() {
        guard !saving, !processing else { return }
        persist(copy)
        if needsExitConfirmation { confirmExit = true }
        else { page = nil; dismiss() }
    }

    private var titlePrompt: String {
        switch kind {
        case .poll: return draft.quickPoll ? "想让大家选什么？" : "想征集什么作品？"
        case .cat: return "猫咪的名字"
        case .dish: return "菜品名称"
        case .place: return "公共地点名称"
        case .entry: return "作品名称"
        case .story: return "故事标题或救助进展"
        case .review: return "一句话评价"
        }
    }

    private var bodyPrompt: String {
        switch kind {
        case .poll: return draft.quickPoll ? "说说为什么发起这次投票（选填）" : "写清主题、评选规则和参与方式"
        case .cat: return "毛色、性格与相处故事，不提供猫咪所在位置"
        case .dish: return "口味、分量与推荐理由"
        case .place: return "开放时间、办理材料、路线、信息出处和核实日期"
        case .entry: return "介绍自己的作品或参赛经历"
        case .story: return "写下故事或已核实的进展，不留私人联系方式"
        case .review: return "分享你的用餐体验，不评价个人"
        }
    }

    private var catSafety: Bool {
        kind == .cat || kind == .story || draft.category == "猫咪评选" || parent?.category == "猫咪评选"
    }

    private var options: [String] {
        if draft.quickPoll { return fixedChoices.map { $0.trimmingCharacters(in:.whitespacesAndNewlines) } }
        return choices.components(separatedBy: .newlines).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
    }

    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var audienceMark

    private var audienceIsCurrent: Bool {
        draft.accepts(auth.profile) && parent?.allowsParticipation(auth.profile) != false
    }

    private var restrictedPhoto: Bool {
        parent?.restrictedPoll == true || draft.audience != .school
    }

    private var ready: Bool {
        guard accepted || draft.quickPoll, !processing, !saving, active, audienceIsCurrent,
              requested == nil || copyWarning == nil,
              !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              draft.quickPoll || !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, draft.body.utf16.count <= 1200,
              draft.title.utf16.count <= 80, subtitle.utf16.count <= 100 else { return false }
        switch kind {
        case .dish: return !subtitle.trimmingCharacters(in: .whitespaces).isEmpty && CampusDraft.price(price) != nil
        case .place: return point != nil && !subtitle.trimmingCharacters(in: .whitespaces).isEmpty
        case .poll:
            if draft.quickPoll { return draft.previewIssue(choices:fixedChoices,deadline:deadline) == nil }
            return deadline > Date() && (options.isEmpty || CampusDraft.validChoices(options))
        default: return true
        }
    }

    @State private var publication: SentPublication?

    var body: some View {
        if let publication { PublicationLanding(receipt: publication) }
        else { editorPage }
    }

    private var editorPage: some View {
        NavigationStack {
            Group {
                if kind == .poll { pollForm }
                else if kind == .dish { dishForm }
                else { otherForm }
            }
            .uniNavigationDestination(isPresented: $previewing) { pollPreview }
            .navigationTitle(kind == .poll && !draft.quickPoll ? "征集作品" : kind.createLabel)
            .navigationBarTitleDisplayMode(.inline)
            .disabled(saving)
            .toolbar {
                UniTopItem(placement: .cancellationAction) {
                    Button("取消") { requestExit() }.disabled(saving || processing)
                }
                UniTopItem(placement: .confirmationAction) {
                    if saving { UniBusy() }
                    else if draft.quickPoll {
                        Button("预览") { if ready { previewing = true } }
                            .disabled(!ready).accessibilityIdentifier("campus.poll.preview")
                    }
                    else { Button("提交") { Task { await submit() } }.disabled(!ready) }
                }
            }
            .onAppear { restore() }
            .onChange(of:copy) { _,value in persist(value) }
            .uniAlert("请检查投稿", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("好") {}
            } message: { Text(issue ?? "") }
        }
        .interactiveDismissDisabled(saving || processing || needsExitConfirmation)
        .uniConfirmationDialog("退出编辑？", isPresented: $confirmExit, titleVisibility: .visible) {
            if kind == .poll, local != nil {
                Button("保留已存草稿并退出") { page = nil; dismiss() }
            } else {
                Button("放弃未保存的修改", role: .destructive) { page = nil; dismiss() }
            }
            Button("继续编辑", role: .cancel) {}
        } message: { Text(exitMessage) }
        // This belongs to the sheet. Pushing the live preview hides the form,
        // but must keep this same editor alive until the whole stack leaves.
        .onDisappear { page = nil }
        .onChange(of: TeamViewer(auth)) { _, _ in
            guard page != nil else { return }
            page = nil
            photo = nil
            confirmExit = false
            issue = nil
            dismiss()
        }
    }

    @ViewBuilder private var notice:some View {
        if let copyWarning { Text(copyWarning).font(.footnote).foregroundStyle(UniColor.danger) }
        if restored || resubmission != nil || deadlineAdjusted {
            VStack(alignment:.leading,spacing:5) {
                Label(restored ? "已恢复本机草稿" : "正在修改原投票的副本",systemImage:"doc.on.doc")
                if deadlineAdjusted { Text("原截止时间已过，已暂设为七天后，请确认。") }
                if let source = resubmission, source.category == "投票", !restored,
                   (source.options?.count ?? 0) < 2 { Text("暂时无法恢复全部选项，请重新填写。") }
            }.font(.footnote).foregroundStyle(.secondary).padding(.horizontal,4)
        }
    }

    private var pollForm: some View {
        WritingSurface {
            notice
            WritingCard(.aqua) {
                if !draft.quickPoll {
                    UniSelectionField("征集主题", selection:$draft.category,
                                      kind.categories.dropFirst().map { ($0,$0) }, inline:true)
                }
                HStack(alignment:.top,spacing:10) {
                    VStack(alignment:.leading,spacing:11) {
                        WritingLabel("chart.bar.xaxis",draft.quickPoll ? "单选 · 每人一票" : "公开征集",.aqua)
                        TextField(titlePrompt,text:$draft.title,axis:.vertical)
                            .font(.title3.bold()).lineLimit(2...5)
                            .accessibilityIdentifier("campus.poll.question")
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    if !typeSize.isAccessibilitySize {
                        Image("ballot_pick").resizable().scaledToFit().frame(width:65,height:65)
                            .accessibilityHidden(true)
                    }
                }
                if WritingLimit(draft.title,limit:80).approaching {
                    UniWritingMeter("标题",text:draft.title,limit:80)
                }
                if draft.quickPoll {
                    Button {
                        withAnimation(still ? nil : UniMotion.transition) { extras.toggle() }
                    } label: {
                        HStack {
                            Label("说明与封面（选填）",systemImage:"photo")
                            Spacer()
                            Image(systemName:"chevron.down").rotationEffect(.degrees(extras ? 180 : 0))
                        }.font(.subheadline).foregroundStyle(UniColor.secondary)
                            .frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityValue(extras ? "已展开" : "已收起")
                }
                if !draft.quickPoll || extras {
                    TextField(bodyPrompt,text:$draft.body,axis:.vertical).lineLimit(2...8)
                    UniWritingMeter("说明",text:draft.body,limit:1200,quiet:true)
                    photoFields
                }
            }
            if draft.quickPoll { choicesCard }
            else {
                WritingCard {
                    WritingLabel("text.badge.plus","预设作品（选填）")
                    TextField("每行一个选项", text:$choices,axis:.vertical).lineLimit(3...8)
                    Text("可以留空，也可以预填 2 到 8 个选项。截止前允许投稿和投票。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            WritingCard {
                audiencePicker
                Divider()
                UniDateField("截止时间", selection:$deadline, in:Date()...Date().addingTimeInterval(90 * 86400),
                             displayedComponents:[.date,.hourAndMinute]).environment(\.timeZone,ActivityTime.zone)
                Text("按北京时间截止。确认投票后不能改选。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !draft.quickPoll { approval }
        }
    }

    private var choicesCard: some View {
        WritingCard {
            HStack {
                WritingLabel("list.bullet","选项")
                Spacer()
                Text("\(fixedChoices.count) / 8").monospacedDigit()
                    .contentTransition(.numericText()).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(fixedChoices.indices,id:\.self) { index in
                HStack(spacing:12) {
                    Text(String("ABCDEFGH".dropFirst(index).prefix(1)))
                        .font(.subheadline.bold()).foregroundStyle(UniColor.inkSoft)
                        .frame(width:32,height:32).background(UniColor.paper,in:Circle()).accessibilityHidden(true)
                    TextField("选项 \(index+1)",text:Binding(get:{
                        fixedChoices.indices.contains(index) ? fixedChoices[index] : ""
                    },set:{ value in
                        if fixedChoices.indices.contains(index) { fixedChoices[index] = value }
                    }),axis:.vertical).lineLimit(1...4).frame(minHeight:44)
                    if fixedChoices.count > 2 {
                        Button {
                            guard fixedChoices.count > 2, fixedChoices.indices.contains(index) else { return }
                            withAnimation(still ? nil : UniMotion.transition) { fixedChoices.remove(at:index) }
                        } label: {
                            Image(systemName:"minus.circle").foregroundStyle(UniColor.tertiary).frame(width:44,height:44)
                        }.buttonStyle(.plain).accessibilityLabel("移除选项 \(index+1)")
                    }
                }.overlay(alignment:.bottom) { Divider().padding(.leading,44) }
                .transition(still ? .identity : .opacity.combined(with:.offset(y:6)))
            }
            if fixedChoices.count < 8 {
                Button {
                    guard fixedChoices.count < 8 else { return }
                    withAnimation(still ? nil : UniMotion.settle) { fixedChoices.append("") }
                } label: {
                    Label("添加选项",systemImage:"plus").font(.subheadline.weight(.semibold))
                        .frame(maxWidth:.infinity,minHeight:44)
                        .background(UniColor.paper,in:RoundedRectangle(cornerRadius:14,style:.continuous))
                }.buttonStyle(.plain)
            }
            if let hint = draft.previewIssue(choices:fixedChoices,deadline:deadline),
               !draft.title.isEmpty || fixedChoices.contains(where:{ !$0.isEmpty }) {
                Text(hint).font(.footnote).foregroundStyle(UniColor.secondary)
                    .accessibilityIdentifier("campus.poll.previewHint")
            }
        }
    }

    private func changeAudience(_ next:PollAudience) {
        guard !saving, !processing else { return }
        do {
            let old = draft.imageId
            try draft.address(next,target:next.target(auth.profile))
            if old != nil, draft.imageId == nil, jpeg == nil {
                needsPhoto = true
                extras = true
            }
        } catch { issue = error.localizedDescription }
    }

    private var audiencePicker: some View {
        VStack(alignment:.leading,spacing:10) {
            WritingLabel("person.2","谁能看见并参与")
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:3)) : AnyLayout(HStackLayout(spacing:3))
            layout {
                ForEach(PollAudience.allCases) { level in
                    let selected = level == draft.audience && audienceIsCurrent
                    Button {
                        withAnimation(still ? nil : UniMotion.release) { changeAudience(level) }
                    } label: {
                        Text(level.title).font(.subheadline.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? UniColor.ink : UniColor.secondary)
                            .frame(maxWidth:.infinity,minHeight:44)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius:12,style:.continuous).fill(UniColor.surface)
                                        .shadow(color:.black.opacity(0.09),radius:3,y:1)
                                        .matchedGeometryEffect(id:"poll.scope",in:audienceMark)
                                }
                            }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(processing || level.target(auth.profile) == nil)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("campus.poll.scope.\(level.rawValue)")
                }
            }.padding(3).background(UniColor.paper,in:RoundedRectangle(cornerRadius:15,style:.continuous))
            if !audienceIsCurrent {
                Text("原范围与你当前的资料不符，请重新选择发布范围。")
                    .font(.footnote).foregroundStyle(UniColor.danger)
            } else {
                Text(draft.audience.detail(auth.profile)).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var dishForm: some View {
        WritingSurface {
            WritingCard(.sun) {
                WritingLabel("fork.knife", "今天吃什么",.sun)
                TextField("菜品名称",text:$draft.title,axis:.vertical)
                    .font(.title2.bold()).lineLimit(1...3).accessibilityIdentifier("campus.dish.title")
                if WritingLimit(draft.title,limit:80).approaching {
                    UniWritingMeter("菜品名称",text:draft.title,limit:80)
                }
                Label {
                    TextField("食堂、楼层与窗口",text:$subtitle,axis:.vertical).lineLimit(1...3)
                } icon: {
                    Image(systemName:"mappin.and.ellipse").foregroundStyle(UniColor.foundLabel)
                }
                if WritingLimit(subtitle,limit:100).approaching {
                    UniWritingMeter("窗口",text:subtitle,limit:100)
                }
                Divider()
                HStack(alignment:.firstTextBaseline,spacing:4) {
                    Text("¥").font(.headline)
                    TextField("0.00",text:$price).keyboardType(.decimalPad).font(.title2.bold()).monospacedDigit()
                        .accessibilityLabel("价格（元）")
                    Text("实付价格").font(.footnote).foregroundStyle(UniColor.secondary)
                        .fixedSize(horizontal:true,vertical:false)
                }
                if !price.isEmpty, CampusDraft.price(price) == nil {
                    Text("请输入 0.01 到 1000 元，最多两位小数。").font(.footnote).foregroundStyle(UniColor.danger)
                }
                UniCounter("排队时长",unit:"分钟",value:$wait,in:0...180)
            }
            WritingCard {
                UniSelectionField("分类",selection:$draft.category,kind.categories.map { ($0,$0) },inline:true)
                Divider()
                WritingLabel("text.quote","为什么值得一试？")
                TextField("口味、分量，或是你的隐藏吃法…",text:$draft.body,axis:.vertical)
                    .lineLimit(4...12).accessibilityLabel(bodyPrompt)
                UniWritingMeter("推荐理由",text:draft.body,limit:1200,quiet:true)
                photoFields
            }
            approval
        }
    }

    private var approval: some View {
        VStack(alignment:.leading,spacing:10) {
            Toggle("我已核实内容并取得必要授权", isOn:$accepted).font(.subheadline)
            Text(kind == .poll ? "审核后在选定范围展示。请勿投稿恶意评比和私人联系方式。" :
                 "通过审核后，本校同学可以看到这道菜。请勿上传未经同意的人像。")
                .font(.footnote).foregroundStyle(.secondary)
        }.padding(.horizontal,6)
    }

    private var otherForm: some View {
        UniEditor {
            if let parent {
                Section { Text(parent.title).uniFont(16, weight:.medium) } header: { Text("所属主题") }
            }
            Section {
                if kind.categories.count > 1 {
                    UniSelectionField("分类", selection:$draft.category, kind.categories.map { ($0,$0) },inline:true)
                }
                TextField(titlePrompt,text:$draft.title,axis:.vertical).lineLimit(1...3)
                if WritingLimit(draft.title,limit:80).approaching {
                    UniWritingMeter("标题",text:draft.title,limit:80)
                }
                if kind == .cat { TextField("别名（可选）",text:$subtitle) }
                if kind == .place { TextField("校区与区域",text:$subtitle) }
                TextField(bodyPrompt,text:$draft.body,axis:.vertical).lineLimit(4...12)
                UniWritingMeter("正文",text:draft.body,limit:1200).frame(maxWidth:.infinity,alignment:.trailing)
            }
            if kind == .place { CampusPinEditor(coordinate:$point) }
            if kind == .review {
                Section("用餐评分") {
                    UniChoiceBar("星级",selection:$rating,values:Array(1...5)) { "\($0) 星" }
                }
            }
            Section { photoFields }
            Section {
                if catSafety {
                    Text("不要公开猫咪实时位置、固定投喂点或联系方式。紧急情况请先联系本校值班人员。")
                        .uniFont(14).foregroundStyle(UniColor.danger)
                }
                Toggle("我已核实内容并取得必要授权",isOn:$accepted)
                if !audienceIsCurrent { Text("你已不在本次征集范围内。").foregroundStyle(UniColor.danger) }
            } footer: { Text("内容经审核后展示，请勿附私人联系方式或未经同意的照片。") }
        }
    }

    private var pollPreview: some View {
        UniEditor {
            Section {
                if let jpeg, let image = UIImage(data:jpeg) {
                    Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:240)
                        .clipShape(RoundedRectangle(cornerRadius:16,style:.continuous))
                } else if draft.imageId != nil {
                    previousPhoto
                } else if needsPhoto {
                    Text("本次不会附带原封面，可返回重选。").font(.footnote).foregroundStyle(.secondary)
                }
                VStack(alignment:.leading,spacing:12) {
                    CampusIllustratedHeading(artwork:jpeg == nil && draft.imageId == nil ? "ballot_pick" : nil,width:72) {
                        Text(draft.title.trimmingCharacters(in:.whitespacesAndNewlines)).font(.title2.bold())
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    if !draft.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        Text(draft.body).font(.body)
                    }
                    Label(draft.audience.title + " · " + draft.audience.detail(auth.profile),systemImage:"person.2")
                        .font(.subheadline.weight(.medium))
                    Label(ActivityTime.short(ActivityTime.iso(deadline))+" 截止 · 北京时间",systemImage:"clock")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding(.vertical,5)
            }
            Section {
                ForEach(options.indices,id:\.self) { index in
                    HStack(spacing:12) {
                        Text(String("ABCDEFGH".dropFirst(index).prefix(1))).font(.subheadline.bold())
                            .foregroundStyle(UniColor.violet).frame(width:30,height:30)
                            .background(UniColor.violet.opacity(0.1),in:Circle()).accessibilityHidden(true)
                        Text(options[index]).fixedSize(horizontal:false,vertical:true)
                    }.frame(minHeight:44)
                }
            } header: { Text("单选") } footer: { Text(CampusDraft.pollNote) }
            Section {
                Button {
                    Task { await submit() }
                } label: {
                    HStack {
                        if saving { UniBusy() }
                        Text("确认并提交审核").font(.headline)
                    }.frame(maxWidth:.infinity,minHeight:44)
                }.disabled(!ready)
            } header: {
                Text("请确认已核实内容并取得必要授权。审核后在选定范围展示。")
                    .textCase(nil)
            }
        }
        .navigationTitle("投票预览")
        .navigationBarTitleDisplayMode(.inline)
        .uniBackProtected(saving)
    }

    @ViewBuilder private var previousPhoto: some View {
        if restrictedPhoto, let id = draft.imageId {
            if audienceIsCurrent {
                CampusPrivateThumbnail(path:"/api/media/\(id)/content",pixels:720,fit:true) {
                    Text("封面暂时无法显示，可以移除后重新选择。").font(.footnote)
                }.frame(maxHeight:220)
            }
        } else if let id = draft.imageId, let url = AppConfig.absoluteURL("/api/media/\(id)/content") {
            RemoteImage(url:url,sizing:.pixels(720)) { state in
                switch state {
                case .success(let image): image.resizable().scaledToFit().frame(maxHeight:220)
                case .failure: Text("封面暂时无法显示，可以移除后重新选择。").font(.footnote)
                default: UniBusy()
                }
            }
        }
    }

    private var photoFields: some View {
        VStack(alignment:.leading,spacing:10) {
            if let jpeg, let image = UIImage(data: jpeg) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220)
            } else if draft.imageId != nil {
                previousPhoto
            } else if needsPhoto {
                Text("原封面无法继续使用，请重新选择照片，或不带封面提交。").font(.footnote).foregroundStyle(.secondary)
            }
            if jpeg != nil || draft.imageId != nil {
                Button("移除照片", role: .destructive) { photo = nil; self.jpeg = nil; draft.imageId = nil; needsPhoto = false }
                    .disabled(processing)
            }
            PhotosPicker(selection: $photo, matching: .images) {
                Label(processing ? "处理照片中…" : (draft.imageId == nil && jpeg == nil ? "从相册选择照片" : "更换照片"), systemImage:"photo.badge.plus")
                    .font(.subheadline.weight(.medium)).frame(maxWidth:.infinity,minHeight:56)
                    .background(UniColor.paper,in:RoundedRectangle(cornerRadius:16,style:.continuous))
            }
            .disabled(processing)
            .onChange(of: photo) { _, item in
                guard let item, let ticket = page, active, !saving else { return }
                processing = true
                Task { await prepare(item, ticket: ticket) }
            }
            Text(kind == .poll ? "草稿会保留文字和选项，未上传的照片需重新选择。" : "会移除照片位置数据，请注意检查背景中的个人信息。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    @MainActor private func prepare(_ selected: PhotosPickerItem, ticket: CampusEditorSession) async {
        guard ticket.isActive(page,in:auth), selected == photo else { return }
        defer {
            if ticket.isActive(page,in:auth), selected == photo { processing = false; photo = nil }
        }
        let bytes = try? await selected.loadTransferable(type: Data.self)
        guard !Task.isCancelled, ticket.isActive(page,in:auth), selected == photo else { return }
        guard let data = bytes,
              let source = UIImage(data: data), source.size.width > 0, source.size.height > 0 else {
            issue = "无法读取这张照片，请重新选择。"
            return
        }
        let scale = min(1, 2048 / max(source.size.width, source.size.height))
        let size = CGSize(width: source.size.width * scale, height: source.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            source.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let replacement = image.jpegData(compressionQuality: 0.84) else {
            issue = "照片转换失败，请换一张。"
            return
        }
        // Commit only after conversion. A failed or stale selection must
        // never clear a recovered image ID or a previous local selection.
        guard !Task.isCancelled, selected == photo, ticket.isActive(page,in:auth) else { return }
        jpeg = replacement
        draft.imageId = nil
        needsPhoto = false
    }

    @MainActor private func submit() async {
        guard !saving, !submitted, let ticket = page, active else { return }
        if kind == .poll && deadline <= Date() {
            previewing = false
            issue = "投票截止时间已过，请重新选择。"
            return
        }
        guard ready, !draft.quickPoll || previewing else { return }
        saving = true
        defer { if ticket.isActive(page,in:auth) { saving = false } }
        draft.subtitle = subtitle.isEmpty ? nil : subtitle
        if kind == .poll { draft.options = options; draft.endsAt = ActivityTime.iso(deadline) }
        if kind == .dish { draft.priceCents = CampusDraft.price(price); draft.waitMinutes = wait }
        if kind == .review { draft.rating = rating }
        if kind == .place { draft.latitude = point?.latitude; draft.longitude = point?.longitude }
        do {
            if let jpeg, draft.imageId == nil {
                let uploaded = try await APIClient.shared.uploadImage(data:jpeg,purpose:restrictedPhoto ? "poll_photo" : "campus",expectedRevision:ticket.revision)
                guard ticket.isActive(page,in:auth) else { return }
                draft.imageId = uploaded.id
            }
            guard audienceIsCurrent else { throw ToolIssue("投票范围已变化，请重新选择。") }
            let submittedCopy = local
            let created = try await APIClient.shared.submitCampus(draft,expectedSchoolId:ticket.space.school,
                                                        expectedRevision:ticket.revision)
            guard ticket.isActive(page,in:auth) else { return }
            guard created.id > 0, created.mine, created.kind == kind, created.parentId == draft.parentId,
                  kind != .poll || (created.audience == draft.audience && (!created.restrictedPoll || created.scopeId == draft.scopeId))
            else { throw ToolIssue("未能确认投稿，请在我的投稿中核对。") }
            if let submittedCopy { try? PrivateNotebook.shared.remove(submittedCopy,space:ticket.space,shelf:.publications) }
            submitted = true
            publication = SentPublication(.entry(created.id), in: auth)
            onSubmitted()
        } catch {
            guard ticket.isActive(page,in:auth) else { return }
            issue = error.localizedDescription
            saving = false
            persist(copy)
        }
    }
}
