import SwiftUI
import UniPOCore
import UniPOUI

struct PassPaper: View {
    let pin:String?
    var reward=0
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var charged=false

    @Environment(\.colorSchemeContrast) private var contrast

    // Keep the medal itself in full colour. The card uses ink and a soft
    // reflected light; changing medals shifts the reflection without tinting it.
    private var light: UnitPoint {
        switch pin {
        case "BUD", "AURORA": return UnitPoint(x: 0.87, y: 0.26)
        case "WEEK", "DAWN", "ORBIT": return UnitPoint(x: 0.75, y: 0.12)
        case "LUNA": return UnitPoint(x: 0.88, y: 0.62)
        case "PEAK": return UnitPoint(x: 0.66, y: 0.40)
        default: return UnitPoint(x: 0.9, y: 0.45)
        }
    }

    var body: some View {
        LinearGradient(colors: [Color(hex: 0x1A1919), Color(hex: 0x2B2A29), Color(hex: 0x1F1E1E)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                if contrast != .increased {
                    RadialGradient(colors: [Color(hex: 0x46433F), .clear], center: light,
                                   startRadius: 6, endRadius: 168)
                        .animation(reduced ? nil : UniMotion.transition, value: pin)
                    if reward > 0 && !reduced {
                        GeometryReader { frame in
                            LinearGradient(colors: [.clear, .white.opacity(0.11), .clear],
                                           startPoint: .leading, endPoint: .trailing)
                                .frame(width: frame.size.width * 0.43, height: frame.size.height * 1.6)
                                .rotationEffect(.degrees(20))
                                .offset(x: frame.size.width * (charged ? 1.2 : -0.78), y: -frame.size.height * 0.3)
                                .onAppear { withAnimation(UniMotion.expand.delay(0.12)) { charged = true } }
                                .onDisappear { charged = false }
                        }
                    }
                }
            }
            .accessibilityHidden(true)
    }
}

struct PassportHeader: View {
    let book: SocialPassport
    var reward=0
    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo:.title) private var levelSize: CGFloat = 31

    @ViewBuilder private var student: some View {
        if let user=auth.profile {
            HStack(spacing:8) {
                UniAvatar(url:user.avatarUrl,name:user.nickname,size:34,shape:.circle)
                Text(user.nickname).font(.headline).lineLimit(2).fixedSize(horizontal:false,vertical:true)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    var body: some View {
        VStack(spacing:15) {
            if typeSize >= .xxLarge { student }
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:10) {
                    if typeSize < .xxLarge { student }
                    Text("Lv.\(book.level)").font(.system(size:min(43,levelSize),weight:.bold,design:.rounded))
                        .contentTransition(.numericText())
                }
                Spacer(minLength:0)
                Group {
                    if let pin=book.currentPin {
                        VStack(spacing:3) {
                            Image(pin.art).resizable().scaledToFit().frame(width:78,height:78)
                            Text(pin.title).font(.footnote.bold())
                        }.id(pin.code).transition(reduced ? .opacity : .scale.combined(with:.opacity))
                    } else {
                        Image(systemName:"rosette").font(.largeTitle).foregroundStyle(.white.opacity(0.7))
                            .frame(width:78,height:78).background(.white.opacity(0.09),in:Circle())
                    }
                }
                .background {
                    ForEach(0..<4,id:\.self) { i in
                        Circle().stroke(.white.opacity(0.14),lineWidth:0.65).frame(width:113+CGFloat(i*44))
                    }
                }
            }
            if let seal=book.card.seal() {
                Label(seal.organization,systemImage:"checkmark.seal.fill")
                    .font(.footnote.weight(.medium)).frame(maxWidth:.infinity,alignment:.leading)
            }
            UniMeter(value:book.ratio).tint(.white).accessibilityLabel("等级进度")
            ViewThatFits(in:.horizontal) {
                HStack(spacing:8) {
                    Text(book.nextLevelXp>0 ? "\(book.xp) / \(book.nextLevelXp) 经验" : "已满级").fixedSize()
                    Spacer(minLength:0)
                    if book.nextLevelXp>0 { Text("还差 \(book.remainingXp) 经验升级").fixedSize() }
                }
                VStack(alignment:.leading,spacing:4) {
                    Text(book.nextLevelXp>0 ? "\(book.xp) / \(book.nextLevelXp) 经验" : "已满级")
                    if book.nextLevelXp>0 { Text("还差 \(book.remainingXp) 经验升级") }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.font(.footnote.weight(.medium)).monospacedDigit().accessibilityElement(children:.combine)
        }
        .padding(19).foregroundStyle(.white)
        .background { PassPaper(pin:book.currentPin?.code,reward:reward).allowsHitTesting(false) }
        .animation(reduced ? nil:UniMotion.transition,value:book.currentPin?.code)
        .clipShape(RoundedRectangle(cornerRadius:24,style:.continuous))
    }
}

struct PinMedallion: View {
    let pin: CheckPin
    let book: SocialPassport
    let select: (String?)->Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var tilt=0.0
    @State private var appeared=false
    @Environment(\.dynamicTypeSize) private var type
    private var wearing: Bool { book.currentPin == pin }
    var body: some View {
        ScrollView {
            VStack(spacing:13) {
                Image(pin.art).resizable().scaledToFit().frame(width:151,height:151)
                    .rotation3DEffect(.degrees(tilt),axis:(x:0.2,y:1,z:0.15))
                    .scaleEffect(appeared || reduce ? 1 : 0.84)
                    .background {
                        Circle().fill(UniColor.blue.opacity(0.1)).blur(radius:20)
                    }
                    .onAppear {
                        guard !reduce else { return }
                        tilt = -48
                        withAnimation(UniMotion.transition) { tilt=0; appeared=true }
                    }
                    .gesture(DragGesture(minimumDistance:4).onChanged {
                        guard !reduce else { return }
                        tilt=min(48,max(-48,Double($0.translation.width)*0.55))
                    }.onEnded { _ in withAnimation(reduce ? nil : UniMotion.transition) { tilt=0 } })
                    .accessibilityLabel(pin.title+"徽章")
                Text(pin.title).font(.title.bold()).accessibilityIdentifier("passport.pin.name")
                Text(pin.earned ? pin.rule + (wearing ? " · 正在佩戴" : " · 已获得") : pin.rule+"，还差 \(pin.remaining(total:book.totalDays,streak:book.streak)) 天")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if !pin.earned && pin.required>0 {
                    let count=pin.required-pin.remaining(total:book.totalDays,streak:book.streak)
                    let label=(pin.metric=="STREAK" ? "本次连续" : "已累计")+" \(count) / \(pin.required) 天"
                    UniMeter(value:Double(count),total:Double(pin.required)).tint(UniColor.link)
                        .accessibilityHidden(true)
                    Text(label).font(.footnote).monospacedDigit().foregroundStyle(UniColor.secondary)
                }
                Button {
                    select(pin.earned ? (wearing ? "NONE" : pin.code) : nil)
                } label: {
                    Text(!pin.earned ? "知道了" : wearing ? "取下徽章" : "佩戴到名片").frame(maxWidth:.infinity)
                }
                .buttonStyle(UniAction(primary: pin.earned && !wearing))
                .padding(.top, 8)
                UniInsetRule().padding(.vertical, 8)
                attendance
                if pin.earned && !book.nearestPins.isEmpty {
                    upcoming
                }
            }.padding(22)
        }
        .navigationTitle("签到徽章")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopItem(placement:.cancellationAction) {
                UniBarButton(.close) { select(nil) }
                    .accessibilityIdentifier("passport.badge.close")
            }
        }
    }

    private var attendance: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                     : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            days("累计签到", book.totalDays)
            days("当前连续", book.streak)
            days("最长连续", book.bestStreak)
        }
        .accessibilityIdentifier("passport.badge.attendance")
    }

    private func days(_ title: String, _ count: Int) -> some View {
        let layout = type >= .xxLarge ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 5))
        return layout {
            Text(title).font(.subheadline).foregroundStyle(UniColor.secondary)
            if type >= .xxLarge { Spacer(minLength: 0) }
            Text("\(count) 天").font(.title3.weight(.semibold)).monospacedDigit()
                .foregroundStyle(UniColor.ink)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var upcoming: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("即将获得").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(book.nearestPins) { next in
                let current = next.metric == "STREAK" ? book.streak : book.totalDays
                HStack(spacing: 12) {
                    Image(next.art).resizable().scaledToFit().frame(width: 42, height: 42)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 8) {
                        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                     : AnyLayout(HStackLayout(spacing: 6))
                        layout {
                            Text(next.title).font(.subheadline.weight(.medium))
                            if type < .xxLarge { Spacer(minLength: 0) }
                            Text((next.metric == "STREAK" ? "连续" : "累计") + " \(current) / \(next.required) 天")
                                .font(.footnote).monospacedDigit().foregroundStyle(UniColor.secondary)
                        }
                        UniMeter(value: Double(current), total: Double(next.required)).tint(UniColor.link)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.top, 12)
    }
}

struct CheckRecord: View {
    let book: SocialPassport
    @ScaledMetric(relativeTo:.subheadline) private var dayWidth: CGFloat = 34
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var daySelection
    @State private var page: SocialPassport?
    @State private var offset=0
    @State private var selected=""
    @State private var failure: String?
    @State private var retry=false
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthStore.self) private var auth
    private var month: AttendanceMonth? { AttendanceMonth.month(book.month,adding:offset) }
    private func records(_ month: AttendanceMonth) -> [String: SocialPassport.Day] {
        let days = Set(month.days.prefix { $0 <= book.today })
        let entries = offset == 0 ? book.days : (page?.days ?? [])
        var result = [String: SocialPassport.Day]()
        for row in entries where days.contains(row.date) { result[row.date] = row }
        return result
    }
    private let weekdays=["一","二","三","四","五","六","日"]
    var body: some View {
        NavigationStack {
            GeometryReader { frame in
                ScrollView {
                    if let month {
                        monthControls(month)
                        if offset==0 || page?.month==month.key {
                            // Do not let a long detail line switch the whole calendar into list mode.
                            if frame.size.width >= max(44,dayWidth)*7 {
                                calendar(month)
                            } else {
                                dailyRows(month)
                            }
                        } else if let failure {
                            Button(failure+"，重试") { retry.toggle() }
                        } else { UniBusy("正在读取签到记录") }
                    } else {
                        UniFeedback("无法显示这个月的签到记录", systemImage:"calendar.badge.exclamationmark",
                                               description: Text("请关闭日历，刷新名片后再试。"))
                    }
                }.font(.subheadline)
            }.padding(.horizontal,14)
            .navigationTitle("签到日历").navigationBarTitleDisplayMode(.inline)
            .toolbar { UniTopItem(placement:.confirmationAction){ Button("完成") { dismiss() } } }
            .task(id:"\(book.card.uid):\(book.month):\(offset):\(retry)") {
                failure=nil; page=nil; selected=offset==0 ? book.today : ""
                guard offset != 0, let month else { return }
                do {
                    let value=try await APIClient.shared.socialPassport(month:month.key)
                    guard !Task.isCancelled else { return }
                    guard value.card.uid==auth.profile?.publicUid, value.card.uid==book.card.uid else {
                        failure="名片已变化，未能读取这个月的记录"
                        return
                    }
                    if value.month==month.key { page=value }
                    else { failure="未能读取这个月的记录" }
                } catch { if !Task.isCancelled { failure=error.localizedDescription } }
            }
        }
    }
    private func monthControls(_ month: AttendanceMonth) -> some View {
        VStack(spacing:0) {
            HStack(spacing:6) {
                Button { offset-=1 } label: { Image(systemName:"chevron.left").frame(width:44,height:44) }
                    .disabled(AttendanceMonth.month(month.key,adding:-1)==nil).accessibilityLabel("上个月")
                Text(month.title).font(.headline).multilineTextAlignment(.center)
                    .frame(maxWidth:.infinity).accessibilityAddTraits(.isHeader)
                Button { offset+=1 } label: { Image(systemName:"chevron.right").frame(width:44,height:44) }
                    .disabled(offset==0).accessibilityLabel("下个月")
            }
            if offset != 0 {
                Button("回到本月") { offset=0 }
                    .frame(maxWidth:.infinity,minHeight:44,alignment:.trailing)
            }
        }
    }

    private func dailyRows(_ month: AttendanceMonth) -> some View {
        let days = records(month)
        return VStack(alignment:.leading,spacing:9) {
            Text("本月已签到 \(days.count) 天").font(.headline).padding(.vertical,8)
            ForEach(month.days.indices,id:\.self) { index in
                let day=month.days[index]
                if day <= book.today {
                    dayRow(day,weekday:weekdays[(index+month.offset)%7],record:days[day])
                    Divider()
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func dayRow(_ day: String,weekday: String,record: SocialPassport.Day?) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text("\(Int(day.suffix(2)) ?? 0) 日  周\(weekday)" + (day==book.today ? " · 今天" : ""))
                .font(.body.weight(.medium)).monospacedDigit()
            if let row=record {
                Text("+\(row.xp) 经验 · 连续 \(row.streak) 天").foregroundStyle(UniColor.link)
            } else { Text("未签到").foregroundStyle(.secondary) }
        }.accessibilityElement(children:.combine)
    }
    private func calendar(_ month: AttendanceMonth) -> some View {
        let days = records(month)
        let elapsed = month.days.prefix { $0 <= book.today }.count
        return VStack(spacing:10) {
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:0),count:7),spacing:3) {
                ForEach(weekdays,id:\.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                ForEach(0..<month.offset,id:\.self) { _ in Color.clear.frame(height:32) }
                ForEach(Array(month.days.enumerated()),id:\.element) { index, day in
                    let weekday = (index + month.offset) % 7
                    let joinsLeft = weekday > 0 && index > 0 && days[month.days[index-1]] != nil
                    let joinsRight = weekday < 6 && index+1 < month.days.count && days[month.days[index+1]] != nil
                    stamp(day, signed: days[day] != nil, joinsLeft: joinsLeft, joinsRight: joinsRight)
                }
            }.padding(.vertical,10)
            HStack(spacing:13) {
                CampusProgressRing(done:days.count, total:elapsed, label:"本月至今签到率")
                    .accessibilityIdentifier("passport.month.progress")
                VStack(alignment:.leading, spacing:5) {
                    Text("本月已签到 \(days.count) 天")
                        .font(.headline).foregroundStyle(UniColor.ink)
                    if let day=days[selected] {
                        Text("\(day.date) · +\(day.xp) 经验 · 连续 \(day.streak) 天")
                    } else if month.days.contains(selected) {
                        Text(selected+(selected==book.today ? " · 今天还没有签到" : " · 未签到"))
                    } else { Text("选择日期查看当天记录") }
                }.foregroundStyle(UniColor.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }
            .monospacedDigit().padding(14).frame(maxWidth:.infinity,alignment:.leading)
            .uniInsetCard(.sun, radius:19)
        }
    }

    private func stamp(_ day: String, signed: Bool, joinsLeft: Bool, joinsRight: Bool) -> some View {
        let picked = day == selected
        let tint = UniInsetAccent.sun.bright.opacity(0.19)
        return Button {
            withAnimation(still ? nil : UniMotion.settle) { selected=day }
        } label: {
            VStack(spacing:2) {
                Text(String(Int(day.suffix(2)) ?? 0)).monospacedDigit()
                    .font(.subheadline.weight(signed || picked ? .semibold : .regular))
                    .frame(width:dayWidth,height:dayWidth)
                    .foregroundStyle(picked ? UniColor.actionInk : signed ? UniColor.ink : Color.primary)
                    .background {
                        if picked {
                            Circle().fill(UniColor.actionFill)
                                .matchedGeometryEffect(id:"day", in:daySelection)
                                .transition(.identity)
                        } else if day == book.today {
                            Circle().strokeBorder(UniColor.inkSoft,lineWidth:1.4)
                        }
                    }
                    .frame(maxWidth:.infinity)
                    .background {
                        if signed {
                            let leading: CGFloat = joinsLeft ? 0 : dayWidth / 2
                            let trailing: CGFloat = joinsRight ? 0 : dayWidth / 2
                            UnevenRoundedRectangle(topLeadingRadius:leading, bottomLeadingRadius:leading,
                                                   bottomTrailingRadius:trailing, topTrailingRadius:trailing)
                                .fill(tint)
                        }
                    }
                Circle().fill(signed ? UniColor.warmLabel : Color.clear).frame(width:4,height:4)
            }.frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(day > book.today)
        .accessibilityLabel(day + (day == book.today ? "，今天" : ""))
        .accessibilityValue(day > book.today ? "未到日期" : signed ? "已签到" : "未签到")
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier("passport.day.\(day)")
    }
}
