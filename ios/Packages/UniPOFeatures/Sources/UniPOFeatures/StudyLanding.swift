import SwiftUI
import UniPOCore
import UniPOUI

struct StudyLanding: View {
    let book: StudyBook
    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            overview
            let columns = size >= .accessibility3 ? 1 : size >= .xxLarge ? 2 : 4
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:columns),spacing:12) {
                door("选路线", .route, .tracks(nil))
                door("做比较", .compare, .compare("cet4"))
                door("查指南", .book, .library)
                door("练习记录", .poll, .journal(nil))
            }
            .padding(.vertical,8)
            .background(UniColor.paper,in:RoundedRectangle(cornerRadius:16,style:.continuous))
            if let issue = book.issue {
                Button { Task { await book.load(auth,reload:true) } } label: {
                    Label(issue + " 重试",systemImage:"arrow.clockwise")
                        .font(.footnote).frame(minHeight:44)
                }.buttonStyle(TactileButton())
            }
            if !auth.isAuthenticated, book.owner == nil, let map = book.profile {
                GuestStudyGuide(book:book,map:map)
            }
            if auth.isAuthenticated, let work = book.workspace, let first = book.tracks().first {
                plan(work,first)
            }
        }
        .task(id:auth.authenticationRevision) { await book.load(auth) }
    }

    private var overview: some View {
        let compact = size < .xxLarge
        let layout = compact ? AnyLayout(HStackLayout(spacing:12))
                             : AnyLayout(VStackLayout(alignment:.leading,spacing:6))
        return UniNavigationLink {
            if book.workspace == nil { StudyLibraryView(book:book) }
            else { PathwayHubView() }
        } label: {
            layout {
                VStack(alignment:.leading,spacing:6) {
                    Text(auth.isAuthenticated ? (book.workspace?.term.map(studyTerm) ?? "成长地图") : "大学四年怎么过？")
                        .font(.title2.weight(.semibold)).foregroundStyle(UniColor.ink)
                        .fixedSize(horizontal:false,vertical:true)
                    Text(auth.isAuthenticated ? (book.profile?.major ?? "看看大学可以做什么") : "选课、考证、实习，从哪开始？")
                        .font(.subheadline).foregroundStyle(UniColor.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                }
                if compact { Spacer(minLength:0) }
                HStack(spacing:4) {
                    Text("四年指南")
                    Image(systemName:"chevron.right").font(.caption2).accessibilityHidden(true)
                }
                .font(.footnote.weight(.semibold)).foregroundStyle(UniColor.link)
                .frame(minHeight:44).layoutPriority(1)
            }
            .frame(maxWidth:.infinity,alignment:.leading).padding(.top,10)
            .contentShape(Rectangle()).multilineTextAlignment(.leading)
        }
        .buttonStyle(TactileButton(scale:0.985))
        .accessibilityIdentifier("study.guides")
    }

    private func plan(_ work:StudyWorkspace,_ first:StudyTrack) -> some View {
        VStack(alignment:.leading,spacing:13) {
            UniNavigationLink { StudyRouteView(book:book,trackID:first.id) } label: {
                HStack(spacing:12) {
                    VStack(alignment:.leading,spacing:6) {
                        Text(work.preferences.focus == first.id ? "我的路线" : "可以试试")
                            .font(.footnote.weight(.medium)).foregroundStyle(UniColor.secondary)
                        Text(first.name).font(.headline).foregroundStyle(UniColor.ink)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer(minLength:0)
                    Image(systemName:"chevron.right").font(.footnote).foregroundStyle(UniColor.tertiary)
                        .accessibilityHidden(true)
                }.frame(minHeight:44).contentShape(Rectangle())
            }.accessibilityIdentifier("study.currentRoute")
            if let next = work.next(in:first) { practice(work,next) } else { Divider() }
            UniNavigationLink { StudyJournalView(book:book,step:nil) } label: {
                StudyWeekView(work:work).contentShape(Rectangle())
            }.accessibilityIdentifier("study.weekRecord")
        }
        .buttonStyle(TactileButton(scale:0.985))
        .multilineTextAlignment(.leading).padding(.vertical,5)
    }

    private func practice(_ work:StudyWorkspace,_ next:StudyStep) -> some View {
        let scheduled = work.status(next.id)?.scheduled
        let tone: UniInsetAccent = scheduled == nil ? .graphite : .aqua
        let compact = size < .xxLarge
        let layout = compact ? AnyLayout(HStackLayout(spacing:11))
                             : AnyLayout(VStackLayout(alignment:.leading,spacing:9))
        return UniNavigationLink { StudyPracticeView(book:book,key:next.id) } label: {
            layout {
                if compact {
                    if scheduled == nil { practiceBook }
                    else { UniInsetIcon("calendar.badge.clock",accent:tone,size:39) }
                }
                VStack(alignment:.leading,spacing:5) {
                    Text(next.title).font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
                        .fixedSize(horizontal:false,vertical:true)
                    Group {
                        if let scheduled {
                            Text(scheduled,format:.dateTime.month().day().hour().minute())
                        } else {
                            Text("从 \(next.minutes) 分钟开始")
                        }
                    }
                    .font(.footnote).monospacedDigit().foregroundStyle(UniColor.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                }
                .frame(maxWidth:.infinity,alignment:.leading)
                HStack(spacing:4) {
                    Text(scheduled == nil ? "找空档" : "查看")
                    Image(systemName:"chevron.right").font(.caption2).accessibilityHidden(true)
                }
                .font(.footnote.weight(.semibold)).foregroundStyle(tone.ink)
                .layoutPriority(1)
            }
            .frame(maxWidth:.infinity,minHeight:44,alignment:.leading).padding(14)
            .uniInsetCard(tone,radius:19)
            .contentShape(Rectangle())
        }.accessibilityIdentifier("study.nextPractice")
    }

    private var practiceBook: some View {
        let tone = UniInsetAccent.graphite
        let cover = RoundedRectangle(cornerRadius:7,style:.continuous)
        return ZStack {
            cover.fill(tone.highlight.opacity(0.58)).rotationEffect(.degrees(12)).offset(x:4,y:-1)
            ZStack(alignment:.leading) {
                cover.fill(tone.illustration)
                cover.strokeBorder(.white.opacity(0.46),lineWidth:1)
                Capsule().fill(.white.opacity(0.46)).frame(width:1.5).padding(.leading,6)
                VStack(alignment:.leading,spacing:3) {
                    Capsule().fill(.white).frame(width:14,height:2)
                    Capsule().fill(.white).frame(width:9,height:2)
                }
                .padding(.leading,11).offset(y:-7)
                Capsule().fill(.white.opacity(0.9)).frame(height:3)
                    .padding(.horizontal,3).offset(y:14)
            }
            .shadow(color:tone.bright.opacity(0.19),radius:3,y:2)
            .rotationEffect(.degrees(-7)).offset(x:-2,y:1)
        }
        .frame(width:30,height:36)
        .frame(width:41,height:42)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func door(_ title: String, _ icon: ServiceMark, _ page: StudyPageTarget) -> some View {
        UniNavigationLink {
            Group {
                if book.library == nil || book.profile == nil {
                    StudyHome(page:page)
                } else {
                    switch page {
                    case .tracks(let filter): StudyTracksView(book:book, guide:filter)
                    case .compare(let start): StudyCompareView(book:book, left:start)
                    case .library: StudyLibraryView(book:book)
                    case .journal(let key): StudyJournalView(book:book, step:key)
                    default: StudyHome(page:page)
                    }
                }
            }
            .tint(UniColor.link)
        } label: {
            VStack(spacing:7) {
                ServiceGlyph(icon, size: 23)
                Text(title).font(.footnote.weight(.medium)).foregroundStyle(UniColor.ink)
                    .fixedSize(horizontal:false,vertical:true)
            }.frame(maxWidth:.infinity,minHeight:55).contentShape(Rectangle())
        }.buttonStyle(TactileButton(scale:0.96))
    }
}

/// 年级只用于浏览本机通用资料，不推断访客的入学年份或报名资格。
private struct GuestStudyGuide: View {
    let book: StudyBook
    let map: PathwayMap
    @State private var year = 1
    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            yearPicker
            if let stage = map.stageGuide(year: year) {
                VStack(alignment: .leading, spacing: 0) {
                    CampusIllustratedHeading(artwork: "guide_year\(stage.year)", width: 96, landscape: true) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("离线指南").font(.caption.weight(.semibold)).foregroundStyle(UniColor.link)
                            Text(stage.heading)
                                .font(.title3.bold())
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                    .padding(.vertical, 8)
                    ForEach(stage.picks) { topic in
                        Divider()
                        guideRow(topic)
                    }
                }
                .padding(.vertical, 4)
                .id(stage.year)
                .transition(.opacity)
                Text("报名时间和资格以本校当期通知为准。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            Button { auth.requireLogin() } label: {
                Label("登录后同步学习计划和练习记录", systemImage: "person.crop.circle")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(UniColor.link)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .animation(reduceMotion ? nil : UniMotion.change, value: year)
    }

    private var yearPicker: some View {
        UniChoiceBar("浏览年级", selection:$year, values:Array(1...4)) { pathwayYear($0) }
    }

    private func guideRow(_ topic: PathwayTopic) -> some View {
        UniNavigationLink {
            StudyReader(book: book, topic: topic)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(topic.guideName).font(.headline)
                    Text(book.choice(topic.id)?.question ?? topic.value)
                        .font(.subheadline).foregroundStyle(UniColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .multilineTextAlignment(.leading)
        .accessibilityIdentifier("study.preview." + topic.id)
    }
}

struct StudyWeekView: View {
    let work: StudyWorkspace
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let days = work.thisWeek
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:12))
                                      : AnyLayout(HStackLayout(spacing:10))
        layout {
            VStack(alignment:.leading,spacing:6) {
                Text("本周投入").font(.footnote).foregroundStyle(UniColor.secondary)
                Text("\(days.reduce(0,+)) / \(work.preferences.weeklyMinutes) 分钟")
                    .font(.headline.monospacedDigit()).foregroundStyle(UniColor.ink)
                    .fixedSize(horizontal:false,vertical:true)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if !size.isAccessibilitySize {
                HStack(spacing:8) {
                    bars(days)
                    Image(systemName:"chevron.right").font(.caption).foregroundStyle(UniColor.tertiary)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func bars(_ days:[Int]) -> some View {
        ForEach(0..<min(days.count,7),id:\.self) { index in
            VStack(spacing:4) {
                Capsule().fill(UniColor.mist).frame(width:8,height:30)
                    .overlay(alignment:.bottom) {
                        if days[index] > 0 {
                            let fraction = CGFloat(days[index]) / CGFloat(max(days.max() ?? 0,30))
                            Capsule().fill(UniColor.link).frame(height:max(fraction * 30,4))
                        }
                    }
                Text(["一","二","三","四","五","六","日"][index])
                    .font(.caption2).foregroundStyle(UniColor.secondary)
            }
            .accessibilityElement(children:.ignore)
            .accessibilityLabel("星期\(index + 1)，\(days[index]) 分钟")
        }
    }
}
