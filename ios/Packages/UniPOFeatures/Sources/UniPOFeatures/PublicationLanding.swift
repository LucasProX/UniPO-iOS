import SwiftUI
import UIKit
import UniPOCore
import UniPOUI

/// A receipt is scoped to the writer and the exact login revision. The destination
/// replaces the editor. Back never reveals a completed form or replays its intent.
struct SentPublication {
    let writer: TeamViewer
    let link: CampusLink
    let post: PostView?

    @MainActor init(_ link: CampusLink, in auth: AuthStore) {
        writer = TeamViewer(auth)
        self.link = link
        post = nil
    }

    @MainActor init(post: PostView, in auth: AuthStore) {
        writer = TeamViewer(auth)
        link = .post(post.id)
        self.post = post
    }
}

struct PublicationLanding: View {
    enum Host { case independent, standalone, pushed }
    let receipt: SentPublication
    var host: Host = .independent
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var announced = false
    @State private var readerHandlesBack = false
    @State private var visible = false

    var body: some View {
        Group {
            if receipt.writer == TeamViewer(auth), auth.isAuthenticated {
                if let post = receipt.post {
                    PostDetailView(post: post, returningFromPublication: true)
                } else if host == .independent {
                    NavigationStack { content }
                } else {
                    content
                }
            } else {
                UniColor.surface.ignoresSafeArea().task { dismiss() }
            }
        }
        .overlay(alignment: .top) {
            if visible, receipt.writer == TeamViewer(auth) {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(UniColor.actionInk).accessibilityHidden(true)
                    Text("发送成功").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(UniColor.actionInk)
                .padding(.horizontal, 17).padding(.vertical, 10)
                .background(UniColor.actionFill, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                .padding(.top, 7)
                .transition(reduced ? .opacity : .move(edge: .top).combined(with: .opacity))
                .accessibilityIdentifier("publication.success")
                .allowsHitTesting(false)
            }
        }
        .task {
            guard !announced, receipt.writer == TeamViewer(auth) else { return }
            announced = true
            withAnimation(reduced ? nil : UniMotion.settle) { visible = true }
            UIAccessibility.post(notification: .announcement, argument: "发送成功")
            do { try await Task.sleep(for: .milliseconds(1750)) } catch { visible = false; return }
            withAnimation(reduced ? nil : UniMotion.feedback) { visible = false }
        }
        .task {
            // XP is granted transactionally by the service. Read the new total, never
            // add a second local reward after a retry or replace a newer profile edit.
            guard receipt.post != nil, receipt.writer == TeamViewer(auth), let before = auth.profile,
                  let latest = try? await APIClient.shared.me(), !Task.isCancelled,
                  receipt.writer == TeamViewer(auth), latest.id == before.id,
                  latest.schoolId == before.schoolId, auth.profile == before else { return }
            auth.applyProfile(latest)
        }
    }

    private var content: some View {
        CampusDestination.link(receipt.link).page
            // A reader with an unsent correction owns the single protected
            // return action until the correction is submitted or discarded.
            .onPreferenceChange(SchoolEditorCloseKey.self) { readerHandlesBack = $0 }
            .managesSchoolClose(host != .pushed)
            .toolbar {
                if host != .pushed && !readerHandlesBack {
                    UniTopItem(placement: .topBarLeading) {
                        UniBarButton(.back) { dismiss() }
                            .accessibilityIdentifier("publication.back")
                    }
                }
            }
    }
}
