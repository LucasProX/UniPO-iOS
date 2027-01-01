import SwiftUI
import UniPOCore
import UniPOUI

struct CourseArtworkSheet: View {
    let term: CampusTerm
    let week: Int
    let look: CourseLook
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var size
    @State private var includePlaces = false
    @State private var expanded = false
    @State private var proof: Proof?
    @State private var error: String?
    @StateObject private var work = ToolWork()

    private struct Proof {
        let plan: CourseArtwork
        let image: UIImage
        let withPlaces: Bool
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Group {
                    if let proof, proof.withPlaces == includePlaces {
                        preview(proof)
                    } else if let error {
                        UniErrorState(error) { render() }
                    } else {
                        UniBusy("正在生成课表…")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(UniColor.paper)
                Divider()
                ViewThatFits(in: .vertical) {
                    settings.fixedSize(horizontal: false, vertical: true)
                    ScrollView { settings }
                }
                .frame(maxHeight: size.isAccessibilitySize ? 255 : 165)
            }
            .navigationTitle("第 \(week) 周课表图").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .cancellationAction) { UniBarButton(.close) { dismiss() } }
                UniTopItem(placement: .confirmationAction) {
                    Button("导出") { prepareOutput() }
                        .disabled(proof?.withPlaces != includePlaces)
                        .accessibilityHint("保存到文件或分享这张图片")
                }
            }
            .task(id: includePlaces) { render() }
            .toolFlow(work)
        }
        .interactiveDismissDisabled(work.running)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("显示教室或地点", isOn: $includePlaces)
                .disabled(!term.courses.contains { $0.weeks.contains(week) && !$0.place.isEmpty })
                .accessibilityIdentifier("course.artwork.places")
            Label("只导出这一周，不含学期名、老师和备注。", systemImage: "lock")
                .font(.footnote).foregroundStyle(.secondary)
            if let proof, proof.withPlaces == includePlaces, proof.plan.containsLongText {
                Text("较长的课程或地点可能省略，请放大核对后再分享。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }

    private func preview(_ proof: Proof) -> some View {
        GeometryReader { frame in
            let width = max(1,frame.size.width - 24)
            ScrollView([.vertical, .horizontal]) {
                Image(uiImage: proof.image)
                    .resizable().scaledToFit()
                    .frame(width: expanded ? max(proof.image.size.width, width * 1.8) : width)
                    .accessibilityLabel("第 \(week) 周，共 \(proof.plan.term.courses.count) 次课，\(proof.plan.dateRange)")
                    .padding(12)
            }
            .overlay(alignment: .bottomTrailing) {
                Button {
                    withAnimation(still ? nil : UniMotion.transition) { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "minus.magnifyingglass" : "plus.magnifyingglass")
                        .font(.title3.weight(.medium)).frame(width: 48, height: 48)
                        .softActionSurface(radius: UniRadius.tile)
                }.padding(14)
                .accessibilityLabel(expanded ? "整图宽度" : "放大检查")
            }
        }
    }

    @MainActor private func render() {
        proof = nil
        error = nil
        do {
            let plan = try CourseArtwork(term: term, week: week, includePlaces: includePlaces)
            let artwork = CourseArtworkCanvas(plan: plan, look: look)
            let renderer = ImageRenderer(content: artwork)
            renderer.scale = 2
            renderer.isOpaque = true
            guard let result = renderer.uiImage else { throw ToolIssue("未能生成图片，请重试") }
            proof = Proof(plan: plan, image: result, withPlaces: includePlaces)
        } catch {
            self.error = error.localizedDescription
        }
    }

    @MainActor private func prepareOutput() {
        guard !work.running, let proof, proof.withPlaces == includePlaces else { return }
        let image = proof.image
        let number = proof.plan.week
        let description = proof.plan.hasPlaces ? "含教室或地点" : "未包含教室或地点"
        work.generate {
            let data = try ToolImaging.encode(image, format:.png, quality:1, kilobytes:0)
            return ToolOutput(name: "第\(number)周课表.png", data:data, caption:description)
        }
    }
}

/// Render only SwiftUI drawing primitives. No remote images, system controls,
/// private notes or account settings belong to the shareable image.
private struct CourseArtworkCanvas: View {
    let plan: CourseArtwork
    let look: CourseLook
    var body: some View {
        let width = CGFloat(CourseArtwork.width)
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text("第 \(plan.week) 周").uniFont(29, weight: .bold)
                Spacer()
                Text(plan.dateRange).uniFont(17, weight: .medium).monospacedDigit()
            }
            CourseWeekGrid(term: plan.term, week: plan.week, width: width, height: CGFloat(CourseArtwork.base),
                           showDetails: true, look: look, rowPlan: plan.rows)
        }
        .frame(width: width).padding(28)
        .background(Color.white)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
        .environment(\.timeZone, StudyClock.calendar.timeZone)
        .environment(\.layoutDirection, .leftToRight)
    }
}
