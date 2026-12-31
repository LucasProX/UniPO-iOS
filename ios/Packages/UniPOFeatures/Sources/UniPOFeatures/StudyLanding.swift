import SwiftUI
import UniPOCore
import UniPOUI

struct StudyLanding: View {
    let book: StudyBook
    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            NavigationLink {
                if book.workspace == nil { StudyLibraryView(book: book) }
                else { PathwayHubView() }
            } label: {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(auth.isAuthenticated ? (book.workspace?.term.map(studyTerm) ?? "成长地图") : "大学四年怎么过？")
                            .font(.title2.weight(.semibold)).foregroundStyle(UniColor.ink)
                        Text(auth.isAuthenticated ? (book.profile?.major ?? "看看大学可以做什么") : "选课、考证、实习，从哪开始？")
                            .font(.subheadline).foregroundStyle(UniColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 4) {
                            Text("四年指南")
                            Image(systemName: "arrow.up.right").font(.caption)
                        }
                        .font(.footnote.weight(.semibold)).foregroundStyle(UniColor.link)
                        .padding(.top, 4)
                    }
                    Spacer(minLength: 0)
                    if size < .xxLarge { ServiceGlyph(.growth, size: 32) }
                }
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("study.guides")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: size.isAccessibilitySize ? 2 : 4), spacing: 13) {
                door("选路线", .route, .tracks(nil))
                door("做比较", .compare, .compare("cet4"))
                door("查指南", .book, .library)
                door("练习记录", .poll, .journal(nil))
            }
            if let issue = book.issue {
                Button { Task { await book.load(auth, reload:true) } } label: {
                    Label(issue + " 重试", systemImage:"arrow.clockwise").font(.footnote)
                }
            }
            if !auth.isAuthenticated, book.owner == nil, let map = book.profile {
                GuestStudyGuide(book: book, map: map)
            }
            if auth.isAuthenticated, let work = book.workspace, let first = book.tracks().first {
                VStack(alignment: .leading, spacing: 13) {
                    NavigationLink {
                        StudyRouteView(book: book, trackID: first.id)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(work.preferences.focus == first.id ? "我的路线" : "可以试试")
                                    .font(.caption.bold()).foregroundStyle(UniColor.link)
                                Text(first.name).font(.headline)
                            }
                            Spacer()
                            Image(systemName:"chevron.right").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if let next = work.next(in:first) {
                        NavigationLink {
                            StudyPracticeView(book:book, key:next.id)
                        } label: {
                            HStack(spacing: 11) {
                                ServiceGlyph(.target, size: 23)
                                VStack(alignment:.leading, spacing:4) {
                                    Text(next.title).font(.subheadline.bold())
                                    if let date = work.status(next.id)?.scheduled {
                                        Text(date, format:.dateTime.month().day().hour().minute()).font(.footnote).foregroundStyle(.secondary)
                                    } else {
                                        Text("从 \(next.minutes) 分钟开始").font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                Text(work.status(next.id)?.scheduled == nil ? "找空档" : "查看")
                                    .font(.footnote.weight(.semibold)).foregroundStyle(UniColor.link)
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                    Divider()
                    NavigationLink {
                        StudyJournalView(book:book, step:nil)
                    } label: {
                        StudyWeekView(work:work)
                    }
                }
                .buttonStyle(.plain)
                .multilineTextAlignment(.leading)
                .padding(.vertical, 14)
            }
        }
        .task(id:auth.authenticationRevision) { await book.load(auth) }
    }

    private func door(_ title: String, _ icon: ServiceMark, _ page: StudyPageTarget) -> some View {
        NavigationLink {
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
            VStack(spacing: 6) {
                ServiceGlyph(icon, size: 23)
                Text(title).font(.footnote.weight(.medium))
            }.frame(maxWidth:.infinity,minHeight:55).contentShape(Rectangle())
        }.buttonStyle(.plain)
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
        NavigationLink {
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
        HStack {
            VStack(alignment:.leading,spacing:5) {
                Text("本周投入").font(.footnote).foregroundStyle(.secondary)
                Text("\(days.reduce(0,+)) / \(work.preferences.weeklyMinutes) 分钟")
                    .font(.headline.monospacedDigit())
            }
            Spacer()
            if !size.isAccessibilitySize {
                ForEach(0..<7, id:\.self) { index in
                    VStack(spacing: 4) {
                        Capsule().fill(.quaternary).frame(width:8,height:30)
                            .overlay(alignment:.bottom) {
                                if days[index] > 0 {
                                    let fraction = CGFloat(days[index]) / CGFloat(max(days.max() ?? 0, 30))
                                    Capsule().fill(UniColor.link).frame(height:max(fraction * 30, 4))
                                }
                            }
                        Text(["一","二","三","四","五","六","日"][index])
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children:.ignore)
                    .accessibilityLabel("星期\(index + 1)，\(days[index]) 分钟")
                }
            }
            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
        }
    }
}
