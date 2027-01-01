import SwiftUI
import UniPOCore
import UniPOUI

/// Keep the timeline independent of the selected year's example and any local policy.
struct GuideTimingAnswer: View {
    let topic: PathwayTopic
    let question: GuideQuestion
    let profile: PathwayMap

    var body: some View {
        let step = question.timingAction(topic, profile: profile)
        VStack(alignment: .leading, spacing: 8) {
            if !topic.timing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("什么时候开始").font(.subheadline.weight(.semibold)).foregroundStyle(studyGreen)
                Text(topic.timing).fixedSize(horizontal: false, vertical: true)
            }
            if let step {
                Label(pathwayYear(step.year) + "可以先做什么", systemImage: "arrow.turn.down.right")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(studyGreen).padding(.top, 3)
                Text(step.text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct GuideSearchExamples: View {
    let use: (String) -> Void
    @State private var alternate = false

    var body: some View {
        Section {
            ForEach(CampusSearchRules.examples(alternate: alternate), id: \.self) { sample in
                Button { use(sample + "？") } label: {
                    HStack(spacing: 10) {
                        Text(sample + "？").foregroundStyle(.primary)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.frame(minHeight: 36)
                }
            }
        } header: {
            HStack {
                Label("问问成长指南", systemImage: "book").foregroundStyle(studyGreen)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 6)
                Button("换一组") { alternate.toggle() }
                    .buttonStyle(.plain).frame(minHeight: 40).foregroundStyle(.secondary)
                    .accessibilityLabel("换一组成长问题")
            }.textCase(nil)
        }
    }
}

/// Intended for a List. Guest and offline copies contain general advice only.
struct GuideSearchSection: View {
    let book:StudyBook
    let text:String
    var expanded=false
    var showEmpty=true
    @Environment(AuthStore.self) private var auth
    private var request:GuideQuestion { GuideQuestion(text) }
    var body: some View {
        let question=request
        if let map=book.profile, book.owner == auth.profile?.id {
            let warning=question.yearNotice(map)
            let mine=warning == nil && book.workspace != nil
            let hits=question.topics.compactMap { book.guide($0) }
            let matched=map.topics.filter { $0.matches(text,parsed:question) }
            let track=question.route.flatMap { slug in
                slug == "explore" && mine ? book.tracks().first :
                    book.library?.tracks.first(where:{ $0.id == slug })
            }
            let count = question.hasAnswer ? (question.compare ? 2 : 1) : 0
            let shown=Set(hits.prefix(count).map(\.id))
            let other=matched.filter { !shown.contains($0.id) }
            if let track { route(track, year:question.year, mine:mine) }
            if question.hasAnswer, let first=hits.first {
                Section {
                    GuideTime(rules:mine ? hits.compactMap(\.rule) : []) { now in
                        if question.compare && hits.count >= 2 {
                            comparison(hits[0],hits[1],question:question,profile:map,now:now)
                        } else {
                            single(first,question:question,profile:map,now:now)
                        }
                    }
                } header: {
                    if mine {
                        Text([map.school,map.major,map.studyYear.map(pathwayYear)].compactMap { $0 }.joined(separator:" · "))
                    } else if question.year > 0 {
                        Text(pathwayYear(question.year) + " · 通用参考")
                    } else {
                        Text("通用指南 · 未核实本校条件")
                    }
                }
            }
            if !other.isEmpty {
                Section("相关指南") {
                    ForEach(Array(other.prefix(expanded ? other.count : 2))) { item in
                        UniNavigationLink { StudyReader(book:book,topic:item) } label: {
                            VStack(alignment:.leading,spacing:5) {
                                Text(item.title).font(.headline)
                                GuideTime(rules: mine ? [item.rule].compactMap { $0 } : []) { now in
                                    Text(item.stageReason(preview: !mine || question.yearNotice(map,topic:item) != nil, now: now))
                                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                                }
                                if warning != nil, book.workspace != nil {
                                    Text("按我的资料查看").font(.footnote).foregroundStyle(studyGreen)
                                }
                            }.padding(.vertical,3)
                        }
                    }
                }
            } else if hits.isEmpty && track == nil && expanded && showEmpty {
                UniFeedback.search(text:text)
            }
            if let issue=book.issue {
                Button { Task { await book.load(auth,reload:true) } } label: {
                    Label(issue+" 重新载入",systemImage:"arrow.clockwise").font(.footnote)
                }
            }
        } else if let issue=book.issue {
            UniErrorState(issue) { Task { await book.load(auth,reload:true) } }
        } else { UniBusy("查找指南…") }
    }

    private func route(_ track:StudyTrack, year:Int, mine:Bool) -> some View {
        Section("成长路线") {
            VStack(alignment:.leading,spacing:9) {
                Text(track.name).font(.title3.bold())
                Text(track.brief).font(.subheadline)
                if year>0, let first=track.steps.first(where:{ $0.term == (year-1)*2 }) {
                    Text(pathwayYear(year)+"可以先试 · "+first.title)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(studyGreen)
                    Text(first.task).font(.subheadline).foregroundStyle(.secondary)
                }
            }.padding(.vertical,6)
            UniNavigationLink(mine || book.workspace == nil ? "看完整路线" : "按我的资料查看路线") {
                StudyRouteView(book:book,trackID:track.id)
            }
        }
    }

    private func single(_ topic:PathwayTopic, question:GuideQuestion, profile:PathwayMap, now:Date) -> some View {
        let result=question.answer(topic,profile:profile,now:now)
        let policy=question.asksPolicy(topic)
        let local=book.workspace == nil
        let otherYear=question.yearNotice(profile) != nil
        let source=local ? nil : question.source(topic,profile:profile,now:now)
        let offlineHint=local && policy && !otherYear
        let label = local ? "查看通用指南" : otherYear ? "按我的资料查看" :
            source != nil ? "查看依据与更新提醒" : "查看完整指南"
        return VStack(alignment:.leading,spacing:9) {
            Text(topic.guideName).font(.title3.bold())
            if question.intent == "timing" && !policy {
                GuideTimingAnswer(topic: topic, question: question, profile: profile)
            } else {
                Text(offlineHint ? "登录后核对本校条件" : result.0)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(studyGreen)
                Text(offlineHint ? policyHint(topic, question: question) : result.1)
                    .fixedSize(horizontal:false,vertical:true)
            }
            if let rule=source {
                Text(rule.sourceName+" · "+String(rule.reviewedAt.prefix(10))+" 复核").font(.footnote).foregroundStyle(.secondary)
            }
            UniNavigationLink { StudyReader(book:book,topic:topic) } label: {
                Text(label).font(.subheadline.weight(.semibold))
            }
        }.padding(.vertical,6)
    }

    private func policyHint(_ topic: PathwayTopic, question: GuideQuestion) -> String {
        if topic.id == "grad", question.asksToEnroll {
            return "核对本期研招公告、目标招生单位和报考点的时间安排。"
        }
        return question.intent == "timing" ? topic.timing : topic.audience
    }

    private func comparison(_ first:PathwayTopic,_ second:PathwayTopic,question:GuideQuestion,
                            profile:PathwayMap,now:Date) -> some View {
        let local = book.workspace == nil
        let warning = question.yearNotice(profile)
        let mine = warning == nil && !local
        return VStack(alignment:.leading,spacing:13) {
            ForEach([first,second]) { topic in
                let result = question.answer(topic,profile:profile,now:now)
                let policy = question.asksPolicy(topic)
                let offlineHint = local && policy && warning == nil
                VStack(alignment:.leading,spacing:4) {
                    Text(topic.guideName).font(.headline)
                    if policy {
                        Text(offlineHint ? "登录后核对本校条件" : result.0)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(studyGreen)
                    }
                    Text(offlineHint ? policyHint(topic,question:question) : result.1)
                        .font(.subheadline).foregroundStyle(.secondary)
                    if mine, let rule = question.source(topic,profile:profile,now:now) {
                        Text(rule.sourceName+" · "+String(rule.reviewedAt.prefix(10))+" 复核")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if !mine {
                        UniNavigationLink { StudyReader(book:book,topic:topic) } label: {
                            Text(local ? "查看通用指南" : "按我的资料查看")
                                .font(.subheadline.weight(.semibold))
                        }.buttonStyle(.plain).foregroundStyle(studyGreen)
                    }
                }
            }
            if mine {
                UniNavigationLink {
                    StudyCompareView(book:book,left:first.id,right:second.id)
                } label: {
                    Label("对比这两项",systemImage:"scalemass").font(.subheadline.bold()).foregroundStyle(studyGreen)
                }
            }
        }.padding(.vertical,6)
    }
}
