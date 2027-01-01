import SwiftUI
import UniPOCore
import UniPOUI

extension Notification.Name {
    /// object 为新的称号（AchievementBadgeView?）；「我的」页头部据此更新（F15）。
    static let unipoTitleChanged = Notification.Name("unipo.achievement.title")
}

/// 稀有度同时用环上的刻度区分，避免只靠文字颜色表示成就。
enum BadgeStyle {
    static func tint(_ rarity: BadgeRarity) -> Color {
        switch rarity {
        case .common: return UniColor.secondary
        case .rare, .epic: return UniColor.link
        case .legendary, .limited: return UniColor.inkSoft
        }
    }
}

struct BadgeMedal: View {
    let badge: AchievementBadgeView
    var size: CGFloat = 58
    @Environment(\.colorScheme) private var scheme

    private var rim: Color {
        guard badge.earned else { return UniColor.tertiary.opacity(0.30) }
        if badge.rarityLevel.rank >= BadgeRarity.epic.rank {
            return Color(hex:scheme == .dark ? 0xD0B58F : 0x977447)
        }
        return BadgeStyle.tint(badge.rarityLevel)
    }

    private var notches: some View {
        let count = badge.rarityLevel.rank + 1
        return ForEach(0..<count,id:\.self) { index in
            let offset = Double(index) - Double(count-1) / 2
            RoundedRectangle(cornerRadius:size * 0.012,style:.continuous)
                .fill(rim)
                .frame(width:size * 0.047,height:size * 0.047)
                .rotationEffect(.degrees(45))
                .offset(y:size * 0.414)
                .rotationEffect(.degrees(offset * 11))
        }
    }

    var body: some View {
        let tint = BadgeStyle.tint(badge.rarityLevel)
        ZStack {
            Circle().fill(UniColor.surface)
            Circle().fill((badge.earned ? tint : UniColor.secondary).opacity(badge.earned ? 0.052 : 0.025))
            Circle().strokeBorder(rim.opacity(0.46),lineWidth:max(size * 0.019,0.8))
            if badge.earned {
                Circle().trim(from:0.085,to:0.915)
                    .stroke(rim.opacity(0.37),style:StrokeStyle(lineWidth:size * 0.013,lineCap:.round))
                    .frame(width:size * 0.83,height:size * 0.83)
                    .rotationEffect(.degrees(90))
                notches
            }
            Image(systemName:badge.icon)
                .resizable().scaledToFit().fontWeight(.medium)
                .frame(width:size * 0.425,height:size * 0.425)
                .foregroundStyle(badge.earned ? tint : UniColor.tertiary.opacity(0.6))
        }
        .frame(width:size,height:size)
        .accessibilityHidden(true)
    }
}

/// 主页只展示当前仍然有效、已获得的称号。
struct BadgeTitleChip: View {
    let badge: AchievementBadgeView
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if badge.earned {
            HStack(spacing:5) {
                Image(systemName:badge.icon).foregroundStyle(BadgeStyle.tint(badge.rarityLevel))
                Text(badge.title).foregroundStyle(UniColor.secondary).lineLimit(size.isAccessibilitySize ? nil : 1)
            }
            .uniFont(12,weight:.medium)
            .padding(.horizontal,8).padding(.vertical,4)
            .background(UniColor.secondary.opacity(0.065),in:RoundedRectangle(cornerRadius:8,style:.continuous))
            .accessibilityElement(children:.combine)
            .accessibilityLabel("称号，\(badge.title)，\(badge.rarityLevel.label)")
        }
    }
}

/// F15：徽章详情。获得条件、稀有度、获得时间；自己已获得的可以设为主页称号。
struct BadgeDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let badge: AchievementBadgeView
    var isCurrentTitle = false
    /// 为空时只读（别人的主页）；传 nil 取消称号。
    var onTitleChange: ((String?) async throws -> Void)?

    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ScrollView {
                details
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
            }
            .background(UniColor.paper.ignoresSafeArea())
            .navigationTitle("徽章详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .cancellationAction) {
                    UniBarButton(.close) {
                        saveTask?.cancel()
                        dismiss()
                    }
                    .accessibilityIdentifier("badge.detail.close")
                }
            }
            .onDisappear { saveTask?.cancel() }
        }
    }

    private var details: some View {
        let rarity = badge.rarityLevel
        return VStack(spacing: 18) {
            BadgeMedal(badge: badge, size: 106)
                .padding(.top, 36)
            VStack(spacing: 6) {
                Text(badge.title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .foregroundStyle(UniColor.ink)
                Text(rarity.label)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(BadgeStyle.tint(rarity))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 24)
                    .background(BadgeStyle.tint(rarity).opacity(0.1), in: Capsule())
            }
            VStack(spacing: 8) {
                Text("获得条件")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(UniColor.secondary)
                Text(badge.description ?? "暂无说明")
                    .font(.body)
                    .foregroundStyle(UniColor.inkSoft)
                    .multilineTextAlignment(.center)
                Text(badge.earned
                     ? badge.earnedAt.map { "\(GrowthDate.fullDate($0)) 获得" } ?? "已获得"
                     : "尚未获得")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(UniColor.secondary)
                    .padding(.top, 6)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .background(UniColor.surface, in: RoundedRectangle(cornerRadius: UniRadius.card, style: .continuous))

            if let errorMessage {
                Text(errorMessage).font(.footnote.weight(.semibold)).foregroundStyle(UniColor.danger)
            }
            if badge.earned, let onTitleChange {
                Button {
                    guard !isSaving else { return }
                    isSaving = true
                    errorMessage = nil
                    saveTask = Task {
                        defer { isSaving = false }
                        do {
                            try await onTitleChange(isCurrentTitle ? nil : badge.code)
                            guard !Task.isCancelled else { return }
                            dismiss()
                        } catch {
                            guard !Task.isCancelled else { return }
                            errorMessage = (error as? LocalizedError)?.errorDescription ?? "设置失败，请重试"
                        }
                    }
                } label: {
                    if isSaving { UniBusy().tint(UniColor.actionInk).accessibilityLabel("正在保存称号") }
                    else { Text(isCurrentTitle ? "取消主页称号" : "设为主页称号") }
                }
                .buttonStyle(UniPrimaryButtonStyle())
                .disabled(isSaving)
                .accessibilityIdentifier("badge.detail.title")
                Text(isCurrentTitle ? "现在展示在你的主页上" : "选中后会展示在你的主页名字下面")
                    .font(.footnote)
                    .foregroundStyle(UniColor.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}
