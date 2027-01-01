import SwiftUI
import UniPOCore
import UniPOUI

enum CollectionFolder: Hashable {
    case market, discussion, file, guides, bulletins

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .market: CampusGate { MarketBrowser(mode:"favorites") }
        case .discussion: CampusGate { SavedCircles(start:.discussion) }
        case .file: CampusGate { SavedCircles(start:.file) }
        case .guides: PathwayHubView(planned:true)
        case .bulletins: SchoolBulletinsView(shelf:.following)
        }
    }
}

/// Keep the destination outside the lazy list. Each area remains a separate
/// control for VoiceOver and for touches anywhere on its own background.
struct CollectionFolders: View {
    @Environment(\.dynamicTypeSize) private var font
    @Binding var tools: Bool
    @Binding var selection: CollectionFolder?

    private var layout:[GridItem] {
        Array(repeating:GridItem(.flexible(),spacing:8),count:font.isAccessibilitySize ? (font >= .accessibility3 ? 1:2):3)
    }

    var body:some View {
        LazyVGrid(columns:layout,spacing:14) {
            Button { selection = .market } label: { folder("闲置", "service_market") }
                .accessibilityIdentifier("saved.market")
            Button { selection = .discussion } label: { folder("圈内讨论", "service_circle") }
                .accessibilityIdentifier("saved.discussions")
            Button { selection = .file } label: { folder("共享文件", "tool_pdf") }
                .accessibilityIdentifier("saved.resources")
            Button { selection = .guides } label: { folder("成长指南", "service_growth") }
            Button { selection = .bulletins } label: { folder("关注通知", "service_notices") }
            Button { tools=true } label: { folder("工具", "service_tools") }
        }
        .buttonStyle(TactileButton(scale:0.97))
        .padding(.vertical,15)
        .uniGroupedSurface()
    }

    private func folder(_ title:String,_ asset:String) -> some View {
        VStack(spacing:7) {
            Image(asset).renderingMode(.original).resizable().scaledToFit()
                .frame(width:43,height:43).accessibilityHidden(true)
            Text(title).uniFont(14,weight:.medium).foregroundStyle(UniColor.ink)
                .multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
        }
        .frame(maxWidth:.infinity,minHeight:69)
        .contentShape(Rectangle())
    }
}

struct SavedCircles: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var font
    @State private var kind:CircleSave.Kind
    @State private var shelf=CommunityList<CircleSave>()
    @State private var presented:CampusDestination?
    @State private var loaded=""
    @State private var pending:UUID?
    @State private var failure:String?
    @State private var visible=false

    init(start:CircleSave.Kind) { _kind=State(initialValue:start) }

    private var active:Bool {
        visible && phase == .active && presented==nil && auth.isAuthenticated && !auth.resolvingCircleAccess
    }
    private var key:String {
        "\(auth.circleAccessScope):\(kind.rawValue):\(active)"
    }
    private var current:Bool { active && loaded==key }

    var body:some View {
        VStack(spacing:4) {
            UniChoiceBar("收藏类型",selection:$kind, [(.discussion,"讨论"),(.file,"共享文件")]).padding(.horizontal,16).padding(.vertical,6)
            if current {
                bookmarks
            } else { Spacer(); UniBusy(); Spacer() }
        }
        .navigationTitle("圈内收藏").navigationBarTitleDisplayMode(.inline)
        .onAppear { visible=true }
        .onDisappear { visible=false; hide(keep:true) }
        .onChange(of:phase) { _,now in if now != .active { hide(keep:true) } }
        .onChange(of:auth.circleAccessScope) { _,_ in presented=nil; hide(keep:false) }
        .task(id:key) { await load() }
        .onReceive(NotificationCenter.default.publisher(for:.channelsChanged)) { _ in refreshScope() }
        .onReceive(NotificationCenter.default.publisher(for:.unipoRelationshipsChanged)) { _ in refreshScope() }
        .campusPage($presented)
        .channelAlert($failure)
    }

    private var bookmarks:some View {
        List {
            ForEach(shelf.rows) { row in
                Button {
                    guard current, row.belongs(to:kind), let target=row.link else { return }
                    presented = .link(target)
                } label: { summary(row) }
                .buttonStyle(TactileButton(scale:0.985))
                .swipeActions(edge:.trailing,allowsFullSwipe:false) {
                    Button("取消收藏") { Task { await remove(row) } }.tint(UniColor.gold)
                }
                .uniContextMenu {
                    Button { Task { await remove(row) } } label: { Label("取消收藏",systemImage:"bookmark.slash") }
                }
                .accessibilityAction(named:"取消收藏") { Task { await remove(row) } }
            }
            if let error=shelf.error {
                UniErrorState(error) { Task { await load(more:shelf.cursor != nil) } }
            } else if shelf.loading || !shelf.fetched {
                UniBusy().frame(maxWidth:.infinity).listRowSeparator(.hidden)
            } else if let cursor=shelf.cursor {
                Button("加载更多") { Task { await load(more:true) } }
                    .task(id:cursor) { await load(more:true) }
            } else if shelf.rows.isEmpty {
                UniFeedback(kind == .discussion ? "还没有收藏讨论":"还没有收藏文件",
                    systemImage:"bookmark",description:Text("在已加入的兴趣圈里点收藏，之后可以从这里找回。"))
                    .listRowSeparator(.hidden)
            } else {
                Text("仅展示当前仍可访问的圈内内容。").font(.footnote).foregroundStyle(.secondary)
                    .padding(.vertical,10).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain).id(kind)
        .refreshable { await load() }
    }

    private func summary(_ item:CircleSave) -> some View {
        HStack(alignment:.center,spacing:13) {
            if !font.isAccessibilitySize {
                Group {
                    if let path=item.thumbnail, MediaURL.localID(path) != nil {
                        CampusPrivateThumbnail(path:path) { UniColor.mist }
                    } else {
                        let tint=item.kind == .file ? UniColor.blue:ExchangeColor.purple
                        ZStack {
                            tint.opacity(0.09)
                            Image(systemName:item.kind == .file ? "doc.text.fill":"bubble.left.and.bubble.right.fill")
                                .font(.title2).foregroundStyle(tint.gradient)
                        }
                    }
                }
                .frame(width:56,height:56).clipShape(RoundedRectangle(cornerRadius:13,style:.continuous))
            }
            VStack(alignment:.leading,spacing:5) {
                Text(item.title).font(.headline).lineLimit(font.isAccessibilitySize ? 4:2)
                if item.kind == .file, let name=item.fileName {
                    Text(name+"  ·  "+RoomDocumentCard.size(Int(item.sizeBytes)))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                } else if !item.summary.isEmpty {
                    Text(item.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(item.circleName).font(.caption.weight(.medium)).foregroundStyle(ExchangeColor.purple).lineLimit(2)
            }.frame(maxWidth:.infinity,alignment:.leading)
            Image(systemName:"chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical,5).multilineTextAlignment(.leading).contentShape(Rectangle())
    }

    private func hide(keep:Bool) {
        pending=nil; loaded=""; failure=nil
        shelf.clear(preservingWindow:keep)
    }

    private func refreshScope() {
        guard active else { return }
        hide(keep:true)
        Task { await load() }
    }

    @MainActor private func load(more:Bool=false) async {
        guard !Task.isCancelled else { return }
        guard active else { hide(keep:true); return }
        let identity=key
        let lane=kind
        if loaded != identity { shelf.clear(preservingWindow:loaded.isEmpty); loaded=identity }
        await shelf.reload(more:more,preservingWindow:!more) { cursor in
            let result=try await APIClient.shared.circleSaves(lane,cursor:cursor)
            guard key==identity, active else { throw CancellationError() }
            return result
        }
    }

    @MainActor private func remove(_ row:CircleSave) async {
        guard current, pending==nil, row.belongs(to:kind), shelf.rows.contains(row) else { return }
        let token=UUID()
        let identity=key
        pending=token
        defer { if pending==token { pending=nil } }
        do {
            try await APIClient.shared.removeCircleSave(row)
            guard current, key==identity, pending==token else { return }
            shelf.remove(row.id)
            NotificationCenter.default.post(name:.channelsChanged,object:row.circleId)
        } catch {
            guard current, key==identity, pending==token else { return }
            failure=error.localizedDescription
            await load()
        }
    }
}
