import SwiftUI
import UniPOCore
import UniPOUI

import UniformTypeIdentifiers
import UIKit

struct PathwayCheckView: View {
    let book: PathwayBook
    let topicID:String
    var fromGuide=true
    @Environment(AuthStore.self) private var auth
    @State private var library=GuideChecklist.load()

    var body: some View {
        Group {
            if let map=book.map, let topic=map.topics.first(where:{ $0.id==topicID }),
               let user=auth.profile, let school=user.schoolId, let library,
               let sheet=library.topics[topicID], sheet.steps.count==3 {
                let space=PrivateNotebook.Space(owner:user.id,school:school)
                TimelineView(.periodic(from:.now,by:60)) { clock in
                    GuideTime(rules:[topic.rule].compactMap { $0 }) { time in
                        let current=max(clock.date,time)
                        let edition=GuideProgress.Edition(topic:topic,revision:library.revision,college:user.collegeId,
                            major:user.majorId,entryYear:map.entryYear,now:current)
                        ReadingChecks(book:book,map:map,topic:topic,sheet:sheet,edition:edition,space:space,fromGuide:fromGuide)
                    }
                }
            } else {
                UniFeedback("这份清单暂不可用",systemImage:"checklist",
                    description:Text("返回指南查看原文，或重新核实学校和专业。"))
            }
        }
        .navigationTitle("核对清单").navigationBarTitleDisplayMode(.inline)
    }
}

private struct ReadingChecks: View {
    let book:PathwayBook
    let map:PathwayMap
    let topic:PathwayTopic
    let sheet:GuideChecklist.Sheet
    let edition:GuideProgress.Edition
    let space:PrivateNotebook.Space
    let fromGuide:Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo:.caption) private var marker:CGFloat=25
    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dismiss) private var dismiss
    @State private var stored:GuideProgress.Row?
    @State private var ready=false
    @State private var error:String?
    @State private var asking=false
    @State private var planning=false
    @State private var copied=false
    @State private var sent=false
    private var done:Set<Int> { stored?.value.marks(for:edition) ?? [] }
    private var remaining:Int { sheet.steps.count - done.count }
    private var mine:Bool { auth.profile?.id == space.owner && auth.profile?.schoolId == space.school }
    private var search:String { sheet.search(school:map.school) }

    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                references
                if let error {
                    Text(error).font(.footnote).foregroundStyle(UniColor.danger)
                    Button("重新载入进度",action:load)
                } else if let stored, stored.value.edition != edition {
                    Text("资料、学期或个人背景有变化，请重新核对。").font(.footnote).foregroundStyle(.secondary)
                }
                let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4))
                                                   : AnyLayout(HStackLayout(spacing:8))
                layout {
                    Text("逐项核对").font(.headline).accessibilityAddTraits(.isHeader)
                        .frame(maxWidth:.infinity,alignment:.leading)
                    Text("已核对 \(done.count)/\(sheet.steps.count)").font(.subheadline.bold()).foregroundStyle(studyGreen)
                        .contentTransition(.numericText())
                }
                HStack(spacing:5) {
                    ForEach(sheet.steps.indices,id:\.self) { i in
                        Capsule().fill(done.contains(i) ? studyGreen : Color.secondary.opacity(0.15)).frame(height:4)
                    }
                }.accessibilityHidden(true)
                ForEach(sheet.steps.indices,id:\.self) { i in
                    point(i)
                    if i+1 < sheet.steps.count { Divider().padding(.leading,37) }
                }
                Text(topic.needsLocalCheck ? "勾选仅记录本机进度，不代表符合报名条件。资格和时间以当期原文为准。" :
                    "勾选仅记录本机进度。请以当期原文为准，同学的经验只能作为参考。")
                    .font(.footnote).foregroundStyle(.secondary)
                if remaining>0 && topic.plan?.state != "PLANNED" && topic.plan?.state != "DONE" {
                    Button("把待核对项加入计划") { planning=true }.tint(studyGreen)
                }
                if sent { Label("已提交提问，可在我的发布中查看。",systemImage:"checkmark.circle").font(.footnote) }
            }
            .padding(.horizontal,18).padding(.vertical,12)
        }
        .safeAreaInset(edge:.bottom) {
            Button { if remaining==0 { dismiss() } else { asking=true } } label: {
                Label(remaining==0 ? (fromGuide ? "查看成长指南" : "完成核对") : "整理问法 · \(remaining) 项",
                    systemImage:remaining==0 ? "book" : "bubble.left.and.bubble.right")
                    .frame(maxWidth:.infinity,minHeight:36)
            }.buttonStyle(UniAction(primary:true)).buttonBorderShape(.capsule).tint(UniColor.jadeFill)
                .padding(.horizontal,18).padding(.vertical,9).background(UniColor.surface)
        }
        .fullScreenCover(isPresented:$planning) {
            PathwayPlanEditor(book:book,topic:topic,suggested:"向\(sheet.office)核实\(sheet.name)的\(sheet.focus(done))。")
        }
        .fullScreenCover(isPresented:$asking) {
            GuideQuestionPreview(topic:topic,map:map,sheet:sheet,checked:done) { sent=true }
        }
        .onAppear(perform:load)
        .onChange(of:edition) { _,_ in asking=false; planning=false; load() }
        .onChange(of:space) { _,_ in asking=false; planning=false; stored=nil; dismiss() }
    }

    private var references:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                VStack(alignment:.leading,spacing:6) {
                    Text(sheet.name).font(.title.bold())
                    Text("先查 · "+sheet.office).font(.subheadline.weight(.medium)).foregroundStyle(studyGreen)
                }
                Spacer()
                if typeSize < .xxLarge {
                    Image(systemName:"list.bullet.clipboard").font(.system(size:34,weight:.light)).foregroundStyle(UniColor.link).frame(width:54,height:54).accessibilityHidden(true)
                }
            }
            Button {
                copyGuideText(search)
                copied=true
            } label: {
                HStack(spacing:12) {
                    VStack(alignment:.leading,spacing:5) {
                        Text(copied ? "已复制关键词" : "复制关键词，到官网搜索").font(.caption.weight(.medium)).foregroundStyle(studyGreen)
                        Text(search).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    }.multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName:copied ? "checkmark" : "doc.on.doc").foregroundStyle(studyGreen)
                }.padding(15).background(studyGreen.opacity(0.085),in:RoundedRectangle(cornerRadius:17))
            }.buttonStyle(.plain)
            ViewThatFits(in:.horizontal) {
                HStack { sources }
                VStack(alignment:.leading) { sources }
            }.font(.subheadline.weight(.medium))
        }
    }

    @ViewBuilder private var sources:some View {
        UniNavigationLink("查校内公告") { SchoolBulletinsView(term:topic.bulletinQuery) }
        Spacer(minLength:5)
        if let rule=topic.rule,rule.usable(at:.now),let url=URL(string:rule.sourceUrl), url.scheme?.lowercased()=="https" {
            Link("核对本期原文",destination:url)
        } else if let value=topic.sourceUrl, let url=URL(string:value), url.scheme?.lowercased()=="https" {
            Link("通用参考",destination:url)
        }
    }

    private func point(_ i:Int) -> some View {
        let row=sheet.steps[i]
        let marked=done.contains(i)
        return Button { toggle(i) } label: {
            HStack(alignment:.top,spacing:12) {
                ZStack {
                    Circle().fill(marked ? UniColor.jadeFill : Color.secondary.opacity(0.12))
                    if marked { Image(systemName:"checkmark").font(.caption.bold()).foregroundStyle(Color.white) }
                    else { Text(String(i+1)).font(.caption.bold()).foregroundStyle(.secondary) }
                }.frame(width:marker,height:marker).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:5) {
                    Text(row.label).font(.headline).foregroundStyle(marked ? studyGreen : Color.primary)
                    Text(row.hint).font(.subheadline).foregroundStyle(.secondary).lineSpacing(3)
                }.frame(maxWidth:.infinity,alignment:.leading).multilineTextAlignment(.leading)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!ready)
        .accessibilityValue(marked ? "已核对" : "还需核对")
        .sensoryFeedback(.selection,trigger:marked)
    }

    private func load(){
        ready=false
        guard mine else { stored=nil; return }
        do {
            stored=try GuideProgress.row(for:topic.id,in:space,notes:.shared)
            ready=true
            error=nil
        } catch { self.error="读取本机进度失败，可以重试。" }
    }
    private func toggle(_ i:Int){
        guard ready && mine else { return }
        var next=done
        if next.contains(i) { next.remove(i) } else { next.insert(i) }
        do {
            let updated=try GuideProgress(edition:edition,checked:next).save(in:space,notes:.shared,previous:stored)
            withAnimation(still ? nil : UniMotion.transition) { stored=updated }
            error=nil
        } catch { ready=false; self.error="进度未写入。请检查可用空间，或重新载入其他窗口的修改。" }
    }
}

@MainActor private func copyGuideText(_ text:String) {
    UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier:text]],
        options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(300)])
}

private struct GuideQuestionPreview: View {
    let topic:PathwayTopic
    let map:PathwayMap
    let sheet:GuideChecklist.Sheet
    let checked:Set<Int>
    let sent:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var classmates=false
    @State private var include=false
    @State private var copied:String?
    @State private var composing=false

    var body:some View {
        let background=GuideChecklist.background(map)
        let message=sheet.question(checked:checked,classmates:classmates,background:include ? background : "")
        NavigationStack {
            UniEditor {
                UniChoiceBar("想问谁？",selection:$classmates, [(false,"老师或负责人"),(true,"本校同学")])
                if !classmates && !background.isEmpty {
                    Toggle(isOn:$include) {
                        VStack(alignment:.leading,spacing:4) {
                            Text("附上专业和入学年")
                            Text(background).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section { Text(message).lineSpacing(4) } footer: {
                    Text(classmates ? "问法不含专业和入学年。编辑器会优先恢复原稿，发布后可见校园身份和年级。" :
                         "请从官方渠道核实联系方式。复制后由你决定发给谁。")
                }
                if classmates {
                    Button("编辑提问") { composing=true }.disabled(message.isEmpty)
                }
                Button(copied==message ? "已复制问法" : "复制问法") {
                    copyGuideText(message)
                    copied=message
                }.disabled(message.isEmpty)
            }
            .tint(studyGreen).navigationTitle("想问谁？").navigationBarTitleDisplayMode(.inline)
            .toolbar { UniTopItem(placement:.cancellationAction){ UniBarButton(.close){dismiss()} } }
            .fullScreenCover(isPresented:$composing,onDismiss:{if posted {dismiss()}}) {
                let year=map.draftYear
                PathwayComposer(topic:topic,year:year,question:true,initial:sheet.proposedDraft(topic:topic.id,year:year,marks:checked)) { story in
                    NotificationCenter.default.post(name:.unipoPostPublished,object:story.post)
                    sent()
                    posted=true
                }
            }
        }

    }
    @State private var posted=false
}
