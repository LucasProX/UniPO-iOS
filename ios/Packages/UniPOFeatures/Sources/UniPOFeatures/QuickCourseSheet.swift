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
            .alert("课表记录",isPresented:Binding(get:{ library.error != nil },set:{ if !$0 { library.error = nil } })) {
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
        let values = [0x2A5595, 0x16626D, 0x65538E, 0x31426D, 0x326359, 0x4E5C6C, 0x185F84, 0x6B506F] as [UInt32]
        return [
            CourseTone("靛蓝", values[0], 0xE5EFFF, 0x20365A, 0x9BC1FF),
            CourseTone("湖青", values[1], 0xDFF4F7, 0x163D46, 0x77D4E1),
            CourseTone("雾紫", values[2], 0xF0ECFF, 0x38304E, 0xC6B6F3),
            CourseTone("藏青", values[3], 0xDFE6F7, 0x252E48, 0xA0B2E2),
            CourseTone("松石", values[4], 0xE2F3EF, 0x203E39, 0x87CDBB),
            CourseTone("岩灰", values[5], 0xEEF1F5, 0x323944, 0xB7C5D5),
            CourseTone("晴蓝", values[6], 0xDFF2FF, 0x18394F, 0x83CBF2),
            CourseTone("藤灰", values[7], 0xF5EDF7, 0x403045, 0xDAB6DF)
        ]
    }()

    static let lakePalette: [CourseTone] = {
        let values = [0x24557D, 0x186354, 0x3F5B6C, 0x24465F, 0x465E4E, 0x4A5671, 0x0F606F, 0x31544F] as [UInt32]
        return [
            CourseTone("水蓝", values[0], 0xE0EFFA, 0x18364A, 0x88C5F5),
            CourseTone("碧青", values[1], 0xDCF3EC, 0x153E33, 0x77D7BA),
            CourseTone("青灰", values[2], 0xEAF2F6, 0x293B44, 0xADCCDA),
            CourseTone("深海", values[3], 0xDCE9F2, 0x1A3041, 0x8EB6D4),
            CourseTone("竹青", values[4], 0xECF3EB, 0x303C32, 0xA9CCAE),
            CourseTone("雾蓝", values[5], 0xE7EBF6, 0x30384A, 0xB4C0DB),
            CourseTone("湖蓝", values[6], 0xDBF2F6, 0x123F47, 0x77CEDD),
            CourseTone("松青", values[7], 0xE4EEEC, 0x233632, 0x92BAAE)
        ]
    }()

    static let inkPalette: [CourseTone] = {
        let values = [0x374C69, 0x35565B, 0x54536C, 0x303C54, 0x444D56, 0x565E6A, 0x35586D, 0x544957] as [UInt32]
        return [
            CourseTone("墨蓝", values[0], 0xE4ECF7, 0x263349, 0xA5B9DA),
            CourseTone("墨青", values[1], 0xE4F1F1, 0x273C3E, 0x9BC3C9),
            CourseTone("紫灰", values[2], 0xEFEDF6, 0x343445, 0xBCB8D8),
            CourseTone("玄青", values[3], 0xE1E6F0, 0x242B3D, 0x9CACCA),
            CourseTone("铅灰", values[4], 0xE8ECEF, 0x2B3339, 0xB7C2CB),
            CourseTone("银灰", values[5], 0xF0F2F5, 0x373E47, 0xC7CFDD),
            CourseTone("蓝灰", values[6], 0xE3F0F8, 0x253B48, 0x9DC2D7),
            CourseTone("墨紫", values[7], 0xF3EEF2, 0x392F3A, 0xCDB8CE)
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
