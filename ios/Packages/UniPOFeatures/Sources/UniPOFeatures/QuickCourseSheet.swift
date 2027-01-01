import SwiftUI
import UniPOCore
import UniPOUI

/// The campus tab supplies a navigation stack. Launch shortcuts and notification
/// links can open the same board independently and still need a way to close it.
struct QuickCourseSheet: View {
    @Environment(AuthStore.self) private var auth
    var pushed = false

    var body: some View {
        if pushed {
            board
        } else {
            SchoolSheet { board }
        }
    }

    private var board: some View {
        CourseForIdentity(owner:auth.profile?.id)
            .id("\(AppConfig.apiBaseURL.absoluteString):\(auth.profile?.id ?? 0)")
    }
}

private struct CourseForIdentity: View {
    @StateObject private var library: ToolLibrary
    init(owner:Int64?) {
        _library = StateObject(wrappedValue:ToolLibrary(owner:owner))
    }
    var body: some View {
        CourseBoard()
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { library.opened(.schedule) }
            .environmentObject(library)
            .uniAlert("课表记录",isPresented:Binding(get:{ library.error != nil },set:{ if !$0 { library.error = nil } })) {
                Button("知道了") { library.error = nil }
            } message: { Text(library.error ?? "") }
    }
}

/// The archive stores an index from 0 through 7. Only presentation depends
/// on the selected look. Keep live text white and room numbers on a quiet fill.
struct CourseTone {
    let name: String
    let ink: Color
    private let light: Color
    private let dark: Color
    private let lightEdge: Color

    private init(_ name: String, _ ink: UInt32, _ light: UInt32, _ dark: UInt32, _ lightEdge: UInt32) {
        self.name = name
        self.ink = Color(hex: ink)
        self.light = Color(hex: light)
        self.dark = Color(hex: dark)
        self.lightEdge = Color(hex: lightEdge)
    }

    func background(_ appearance: ColorScheme) -> Color { appearance == .dark ? dark : light }
    func edge(_ appearance: ColorScheme) -> Color { appearance == .dark ? lightEdge : ink }

    static let skyPalette: [CourseTone] = {
        let values = [0x242426, 0x04748C, 0xB63069, 0xAA4818, 0x006C69, 0x985018, 0x685049, 0xBD3849] as [UInt32]
        return [
            CourseTone("石墨", values[0], 0xEFEFF1, 0x303033, 0xE2E2E6),
            CourseTone("冰湖", values[1], 0xDFF7FD, 0x143341, 0x94E9FF),
            CourseTone("桃花", values[2], 0xFFEBF4, 0x432536, 0xFFB9D5),
            CourseTone("晚霞", values[3], 0xFFECDD, 0x452B21, 0xFFCA9E),
            CourseTone("薄荷", values[4], 0xE3FAF5, 0x143637, 0x95EED9),
            CourseTone("杏子", values[5], 0xFFF2D9, 0x422F22, 0xFFDB96),
            CourseTone("可可", values[6], 0xF5EEEA, 0x392D29, 0xEBD4C7),
            CourseTone("玫瑰", values[7], 0xFFE8E7, 0x40232C, 0xFFBCBF)
        ]
    }()

    static let lakePalette: [CourseTone] = {
        let values = [0x007183, 0x006762, 0xAC4919, 0x634238, 0xA43883, 0x99501B, 0x343437, 0xBD3745] as [UInt32]
        return [
            CourseTone("清泉", values[0], 0xE1F7FC, 0x123944, 0x78E6FE),
            CourseTone("浅滩", values[1], 0xE4FBF4, 0x153B36, 0xAAEFDF),
            CourseTone("柚子", values[2], 0xFFEEE3, 0x412A24, 0xFFD4BA),
            CourseTone("沙丘", values[3], 0xF5EEEA, 0x392921, 0xEDD2C2),
            CourseTone("木槿", values[4], 0xFDEAF7, 0x3F233B, 0xFFBFE8),
            CourseTone("星芒", values[5], 0xFFF2DE, 0x412E26, 0xFFDC9B),
            CourseTone("水晶", values[6], 0xECECEE, 0x303033, 0xE8E8EA),
            CourseTone("珊瑚", values[7], 0xFFE7EA, 0x482636, 0xFFBDC8)
        ]
    }()

    static let inkPalette: [CourseTone] = {
        let values = [0x313134, 0x5B5D61, 0x855371, 0x202023, 0x865735, 0x615652, 0x415F62, 0x8C4855] as [UInt32]
        return [
            CourseTone("石墨", values[0], 0xEFEFF1, 0x303033, 0xD8D8DB),
            CourseTone("碎银", values[1], 0xEDEFF1, 0x343538, 0xCED3D6),
            CourseTone("藕荷", values[2], 0xF7EAF1, 0x382933, 0xF2BEDB),
            CourseTone("浓墨", values[3], 0xEBECEE, 0x262628, 0xECECEE),
            CourseTone("琥珀", values[4], 0xF8EEE4, 0x392F25, 0xEDD0AC),
            CourseTone("暖灰", values[5], 0xF4EFEC, 0x382F2F, 0xDAD1CB),
            CourseTone("林泉", values[6], 0xE5F1F2, 0x263539, 0xB8E3E6),
            CourseTone("烟霞", values[7], 0xF9ECF0, 0x3F2C32, 0xFBC9D6)
        ]
    }()
}

extension CourseLook {
    var tones: [CourseTone] {
        switch self {
        case .sky: return CourseTone.skyPalette
        case .lake: return CourseTone.lakePalette
        case .ink: return CourseTone.inkPalette
        }
    }
}

struct CourseAppearance: View {
    @Binding var look:CourseLook
    @Binding var fold:Bool
    @Binding var launch:Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 10))
                    layout {
                        ForEach(CourseLook.allCases, id: \.self) { skin in
                            choice(skin)
                        }
                    }
                }
                Section {
                    Toggle("周末无课时收起",isOn:$fold)
                } footer: {
                    Text("当周周末有课或今天是周末时，显示完整七天。")
                }
                Section {
                    Toggle("启动时打开课表",isOn:$launch)
                } footer: {
                    Text("当前身份下冷启动时直达课程表。也可长按桌面图标打开。")
                }
            }.navigationTitle("课表外观").navigationBarTitleDisplayMode(.inline)
                .toolbar { UniTopItem(placement:.confirmationAction) { Button("完成") { dismiss() } } }
                .sensoryFeedback(.selection,trigger:look)
        }
    }

    private func choice(_ skin: CourseLook) -> some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 8))
        let selected = look == skin
        return Button {
            withAnimation(still ? nil : UniMotion.transition) { look = skin }
        } label: {
            layout {
                miniature(skin)
                    .frame(maxWidth: large ? 92 : .infinity)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? UniColor.link : .clear, lineWidth: 2))
                Text(skin.rawValue).font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? UniColor.link : UniColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if large { Spacer(minLength: 0) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton())
        .accessibilityLabel(skin.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func miniature(_ skin: CourseLook) -> some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(0..<3, id: \.self) { column in
                VStack(spacing: 4) {
                    ForEach(0..<2, id: \.self) { row in
                        let tone = skin.tones[row * 3 + column]
                        RoundedRectangle(cornerRadius: 5).fill(tone.background(scheme))
                            .frame(height: 25)
                            .overlay(alignment: .leading) {
                                Capsule().fill(tone.edge(scheme)).frame(width: 2, height: 15)
                            }
                    }
                }.padding(.top, CGFloat([0, 14, 6][column]))
            }
        }
        .padding(10)
        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityHidden(true)
    }
}

struct NextCourseRow:View {
    let focus:CourseFocus
    let choose:()->Void
    var body: some View {
        Button(action:choose) {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:10) {
                    Image(systemName:focus.active ? "book" : "clock")
                    Text(focus.label).fontWeight(.medium)
                    Text(focus.clock).monospacedDigit()
                    Text(focus.lesson.course.name).foregroundStyle(.primary).fontWeight(.semibold)
                    Spacer(minLength:0)
                    Text(focus.lesson.course.place).foregroundStyle(.secondary)
                    Image(systemName:"chevron.right").font(.caption)
                }.lineLimit(1)
                HStack(spacing:14) {
                    VStack(alignment:.leading) {
                        Text(focus.label)
                        Text(focus.clock).monospacedDigit()
                    }.lineLimit(2).layoutPriority(1)
                    VStack(alignment:.leading) {
                        Text(focus.lesson.course.name).foregroundStyle(.primary).fontWeight(.semibold)
                            .lineLimit(2)
                        if !focus.lesson.course.place.isEmpty {
                            Text(focus.lesson.course.place).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength:0)
                }
            }
            .font(.subheadline).padding(.horizontal,13).padding(.vertical,9)
            .frame(maxWidth:.infinity,minHeight:44)
            .background(UniColor.link.opacity(0.08),in:RoundedRectangle(cornerRadius:15))
        }.buttonStyle(TactileButton(scale:0.98)).padding(.horizontal,12).padding(.vertical,6)
            .accessibilityLabel("\(focus.label)，\(focus.clock)，\(focus.lesson.course.name)，\(focus.lesson.course.place)")
            .accessibilityHint("查看课程详情")
    }
}
