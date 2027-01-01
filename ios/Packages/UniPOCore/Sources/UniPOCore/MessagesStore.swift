import Foundation
import Observation

protocol MessagesAPI {
    func conversationPage(cursor: String?, limit: Int) async throws -> ConversationPage
    func conversation(id: Int64) async throws -> ConversationView
    func confirmDirectRead(conversationId: Int64, ids: [Int64]) async throws -> Bool
    func messagePage(conversationId: Int64, cursor: String?, afterId: Int64?, limit: Int) async throws -> MessagePage
    func sendMessage(conversationId: Int64, content: String, clientMessageId: String, source: SourceIntent?, replyToId: Int64?) async throws -> MessageView
}

extension APIClient: MessagesAPI {}

fileprivate struct DirectPeer: Equatable {
    let id: Int64
    let uid: String
    init(_ thread: ConversationView) { id = thread.peer.id; uid = thread.peer.uid }
}

public struct MarketPriceReview: Identifiable, Equatable {
    public let id = UUID()
    public let previousCents: Int?
    public let currentCents: Int
    public var title: String { replacement.title }
    fileprivate let replacement: MessageSource
    fileprivate let pendingID: String
}

public struct PendingMessage: Identifiable, Equatable {
    public let id: String
    public let conversationID: Int64
    public let content: String
    public fileprivate(set) var source: MessageSource?
    public fileprivate(set) var isSending: Bool
    public fileprivate(set) var errorMessage: String?
    public fileprivate(set) var file: RoomFile?
    public fileprivate(set) var replyToId: Int64?
    public fileprivate(set) var needsPriceReview = false
    fileprivate let peer: DirectPeer
    fileprivate var attempt = UUID()
}

@Observable
@MainActor
public final class MessagesStore {
    public private(set) var conversations: [ConversationView] = []
    public private(set) var selected: ConversationView?
    public private(set) var messages: [MessageView] = []
    public var draft = "" { didSet { if oldValue != draft { changedDraft() } } }
    public var draftSource: MessageSource? {
        didSet {
            if oldValue?.intent != draftSource?.intent || oldValue?.offeredPrice != draftSource?.offeredPrice {
                changedDraft()
            }
        }
    }
    public private(set) var priceReview: MarketPriceReview?
    public private(set) var replyToId: Int64? {
        didSet { if oldValue != replyToId { changedDraft() } }
    }
    public private(set) var replyFocus = 0
    /// Messages stay ordered by id. A quote never queries another thread or an older cached page.
    public func parent(_ id: Int64) -> MessageView? {
        guard hasVerifiedIdentity, let selected, id > 0 else { return nil }
        var low = messages.startIndex, high = messages.endIndex
        while low < high {
            let mid = low + (high - low) / 2
            if messages[mid].id < id { low = mid + 1 } else { high = mid }
        }
        guard low < messages.endIndex, messages[low].id == id, messages[low].conversationId == selected.id else { return nil }
        return messages[low]
    }
    public func quote(_ line: MessageView?) {
        guard hasVerifiedIdentity, let selected, !isSending else { return }
        if let line {
            guard line.acceptsReply, line.conversationId == selected.id, !withdrawn.contains(line.id) ||
                  !line.content.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
            replyFocus += 1
        }
        replyToId = line?.id
    }
    public private(set) var draftFile: RoomFile?
    public private(set) var confirmRestoredText = false
    public var canSend: Bool {
        priceReview == nil && !confirmRestoredText && !isSending &&
            (draftFile != nil || !draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
    }
    public func attach(_ file: RoomFile?) {
        guard hasVerifiedIdentity, selected != nil, !isSending else { return }
        draftFile = file
        confirmRestoredText = false
        changedDraft()
    }
    public private(set) var draftIssue: String?
    public private(set) var drafts: [PrivateNotebook.Entry<DialogDraft>] = []
    public private(set) var isLoading = false
    public private(set) var isLoadingMoreConversations = false
    public private(set) var isLoadingMessages = false
    public private(set) var isLoadingHistory = false
    public private(set) var isSyncing = false
    public private(set) var hasMoreConversations = false
    public private(set) var hasOlderMessages = false
    public private(set) var conversationError: String?
    public private(set) var conversationPageError: String?
    public private(set) var messageError: String?
    public private(set) var historyError: String?
    public private(set) var syncError: String?
    public private(set) var scrollToBottomRevision = 0
    /// Changes only for the composer whose send was accepted. Scroll, history
    /// reconciliation and price checks are independent of this animation.
    public private(set) var composerReceipt = 0

    public var pendingMessages: [PendingMessage] {
        guard let selected else { return [] }
        return outgoing.filter { $0.conversationID == selected.id && $0.peer == DirectPeer(selected) }
    }
    public var isSending: Bool { pendingMessages.contains { $0.isSending } }
    public var errorMessage: String? {
        conversationError ?? conversationPageError ?? messageError ?? historyError ?? syncError
            ?? pendingMessages.last?.errorMessage
    }
    public var hasVerifiedIdentity: Bool {
        guard let identity else { return false }
        return isCurrent(identity)
    }

    private struct Identity: Equatable {
        let userID: Int64
        let revision: UInt64
        let school: Int64
    }
    private struct SuspendedDraft {
        let userID: Int64
        let conversationID: Int64?
        let peer: DirectPeer?
        let text: String
        let source: MessageSource?
        let outgoing: [PendingMessage]
        let file: RoomFile?
        let confirmText: Bool
        let replyToId: Int64?
        let local: PrivateNotebook.Entry<DialogDraft>?
        let intent: String
        let school: Int64
    }

    private let api: any MessagesAPI
    private weak var auth: AuthStore?
    private var identity: Identity?
    private var suspendedDraft: SuspendedDraft?
    private var pendingConversationID: Int64?
    private var pendingPeer: DirectPeer?
    private var outgoing: [PendingMessage] = []
    private var listRequest: UUID?
    private var navigationRevision = UUID()
    private var openingNavigation: UUID?
    private var threadGeneration = UUID()
    private var threadRequest: UUID?
    private var historyRequest: UUID?
    private var syncRequest: UUID?
    private var attachmentRequest: UUID?
    @ObservationIgnored private var marketRechecks: [Int64: UUID] = [:]
    @ObservationIgnored private var marketRevision: [Int64: UUID] = [:]
    private var receiptRequest: UUID?
    private var receiptsAgain = false
    private var withdrawn = Set<Int64>()
    private var conversationCursor: String?
    private var historyCursor: String?
    private var threadLoaded = false
    // Only contiguous HTTP synchronization advances this position; a send may jump over unseen messages.
    private var synchronizedMessageID: Int64 = 0
    private var syncAgain = false

    private let notes: PrivateNotebook?
    @ObservationIgnored private var pendingWrite: Task<Void, Never>?
    @ObservationIgnored private var restoring = false
    private var currentDraft: PrivateNotebook.Entry<DialogDraft>?
    private var intent = UUID().uuidString
    private var dirty = false
    public convenience init() { self.init(api: APIClient.shared, notebook: .shared) }
    init(api: any MessagesAPI, notebook: PrivateNotebook? = nil) { self.api = api; self.notes = notebook }

    private func changedDraft() {
        guard !restoring, selected != nil, let identity, isCurrent(identity) else { return }
        priceReview = nil
        // Once edited, this rejected draft has no outstanding write to retry.
        // Keep unacknowledged timeouts so their original keys remain usable.
        if let index = outgoing.firstIndex(where: { $0.id == intent && $0.needsPriceReview && !$0.isSending }) {
            outgoing.remove(at:index)
        }
        intent = UUID().uuidString
        guard notes != nil else { return }
        dirty = true
        pendingWrite?.cancel()
        pendingWrite = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard !Task.isCancelled else { return }
            self?.flushDraft()
        }
    }

    private func space(_ identity: Identity) -> PrivateNotebook.Space {
        .init(owner:identity.userID,school:identity.school)
    }
    public func flushDraft() {
        pendingWrite?.cancel()
        guard dirty, let notes, let conversation = selected, let identity, isCurrent(identity) else { return }
        let text = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        let scope = space(identity)
        do {
            if text.isEmpty {
                if let currentDraft { try notes.remove(currentDraft,space:scope,shelf:.messages) }
                if let id = currentDraft?.id { drafts.removeAll { $0.id == id } }
                currentDraft = nil
            } else {
                let item = DialogDraft(conversation:conversation.id,peerUID:conversation.peer.uid,
                                       peer:conversation.peer.nickname,text:draft,source:draftSource?.snapshot,modified:Date(),intent:intent,
                                       hadAttachment:draftFile != nil || confirmRestoredText ? true : nil, replyToId:replyToId)
                let saved = try notes.save(item,space:scope,shelf:.messages,previous:currentDraft)
                drafts.removeAll { $0.id == saved.id }
                drafts.insert(saved,at:0)
                currentDraft = saved
            }
            dirty = false
            draftIssue = nil
        } catch { draftIssue = "本机草稿写入失败，请先复制内容或清理旧草稿。" }
    }

    public func refreshDrafts() {
        guard let notes, let identity, isCurrent(identity) else { return }
        do { drafts = try DialogDraft.list(space(identity),in:notes) }
        catch { draftIssue = "无法读取本机草稿，请解锁后重试。" }
    }

    public func openDraft(source: MessageSource?, id: UUID? = nil) {
        guard let conversation = selected, let identity, isCurrent(identity) else { return }
        flushDraft()
        guard !dirty else { return }
        refreshDrafts()
        let found = drafts.first { row in
            guard row.value.belongs(to: conversation) else { return false }
            if let id { return row.id == id }
            return source == nil || row.value.visibleSource?.intent == source?.intent
        }
        var retainedFile = found?.id == currentDraft?.id && found?.value.intent == intent ? draftFile : nil
        if retainedFile == nil, let row = found?.value, row.hadAttachment == true {
            retainedFile = pendingMessages.first(where: {
                $0.needsPriceReview && $0.id == row.intent && $0.source?.intent == row.source?.intent &&
                $0.source?.offeredPrice == row.source?.offeredPrice && $0.replyToId == row.replyToId
            })?.file
        }
        priceReview = nil
        restoring = true
        currentDraft = found
        intent = found?.value.intent ?? UUID().uuidString
        draft = found?.value.text ?? ""
        if let saved = found?.value.source, saved.type == "MARKET" {
            // A fresh listing can refresh the cover, but not the price on an
            // unfinished message, even when opened from the same listing.
            draftSource = saved.updatedMarketVisuals(source)
        } else {
            draftSource = source ?? found?.value.source
        }
        replyToId = found?.value.replyToId.flatMap { $0 > 0 ? $0 : nil }
        draftFile = retainedFile
        confirmRestoredText = retainedFile == nil && found?.value.hadAttachment == true
        if id != nil && found == nil {
            draftIssue = "原草稿已移除或接收人已变更。"
            draftSource = nil
        } else { draftIssue = nil }
        restoring = false
    }
    private func acknowledge(_ item: PendingMessage, identity: Identity) {
        guard let notes, let row = drafts.first(where:{ $0.value.intent == item.id && $0.value.conversation == item.conversationID }) else { return }
        do {
            try notes.remove(row,space:space(identity),shelf:.messages)
            if currentDraft?.key == row.key { currentDraft = nil }
            drafts.removeAll { $0.key == row.key }
        } catch { draftIssue = "原草稿已变化，请到草稿箱核对。" }
    }

    /// Discard rows and invalidate in-flight requests. Preserve the same-account writing session only.
    public func suspend() {
        guard let current = identity else { return }
        flushDraft()
        synchronize(userID:nil,revision:current.revision,recoveryPending:true,school:current.school)
    }

    /// A block can be confirmed in the peer's profile while this thread is behind that sheet.
    /// Discard the visible rows synchronously, including any list response started before the block.
    public func removeUnavailablePeer(_ uid: String) {
        guard hasVerifiedIdentity, !uid.isEmpty else { return }
        listRequest = nil
        openingNavigation = nil
        isLoading = false
        isLoadingMoreConversations = false
        var removed = Set(conversations.filter { $0.peer.uid == uid }.map(\.id))
        conversations.removeAll { $0.peer.uid == uid }
        if let selected, selected.peer.uid == uid {
            removed.insert(selected.id)
            flushDraft()
            clearThread()
            self.selected = nil
            currentDraft = nil
            dirty = false
            draft = ""
            draftSource = nil
            draftFile = nil
            replyToId = nil
            confirmRestoredText = false
            intent = UUID().uuidString
        }
        outgoing.removeAll { removed.contains($0.conversationID) }
        if let pendingConversationID, removed.contains(pendingConversationID) { self.pendingConversationID = nil }
    }

    private func closeIfDenied(_ error: Error) -> Bool {
        guard GroupTimeline.denied(error), let peer = selected?.peer.uid else { return false }
        removeUnavailablePeer(peer)
        conversationError = "这段会话现在无法查看。"
        return true
    }

    public func synchronize(with auth: AuthStore) {
        self.auth = auth
        synchronize(userID: auth.profile?.id, revision: auth.authenticationRevision,
                    recoveryPending: auth.isSessionRecoveryPending, school: auth.profile?.schoolId ?? 0)
    }

    func synchronize(userID: Int64?, revision: UInt64, recoveryPending: Bool, school: Int64 = 0) {
        let next = userID.map { Identity(userID: $0, revision: revision, school: school) }
        guard next != identity || (next == nil && !recoveryPending) else { return }
        pendingWrite?.cancel()
        restoring = true
        defer { restoring = false }
        if let previous = identity, (recoveryPending && next == nil) || next?.userID == previous.userID {
            let recoverable = outgoing.map { item in
                var item = item
                item.source = item.source?.snapshot
                item.isSending = false
                item.attempt = UUID()
                item.errorMessage = item.needsPriceReview ? "标价需要重新核对，消息未发送。" : "未确认发送，请重试"
                return item
            }
            suspendedDraft = SuspendedDraft(userID: previous.userID, conversationID: selected?.id ?? pendingConversationID,
                                            peer:selected.map(DirectPeer.init) ?? pendingPeer,
                                            text: draft, source: draftSource?.snapshot, outgoing: recoverable, file:draftFile, confirmText:confirmRestoredText,
                                            replyToId:replyToId,local:currentDraft,intent:intent,school:previous.school)
        }
        identity = next
        clearVisibleState()
        currentDraft = nil
        drafts = []
        dirty = false
        intent = UUID().uuidString
        draftIssue = nil
        if next != nil { refreshDrafts() }
        if let next, let saved = suspendedDraft, next.userID == saved.userID, next.school == saved.school {
            currentDraft = saved.local
            intent = saved.intent
            draft = saved.text
            draftSource = saved.source
            replyToId = saved.replyToId
            draftFile = saved.file
            confirmRestoredText = saved.confirmText
            outgoing = saved.outgoing
            pendingConversationID = saved.conversationID
            pendingPeer = saved.peer
        }
        if next != nil || !recoveryPending { suspendedDraft = nil }
    }

    public func select(_ conversation: ConversationView?) {
        guard identity != nil else { return }
        let changed = selected?.id != conversation?.id || selected.map(DirectPeer.init) != conversation.map(DirectPeer.init)
        let resumeSame = pendingConversationID != nil && pendingConversationID == conversation?.id &&
            pendingPeer == conversation.map(DirectPeer.init)
        if changed {
            flushDraft()
            guard !dirty else { return }
            clearThread()
        }
        // A group tap also calls select(nil) while the list can still be
        // restoring a direct chat. The list may refresh, but it must no
        // longer push the old thread — even after an immediate return.
        navigationRevision = UUID()
        selected = conversation
        pendingConversationID = nil
        pendingPeer = nil
        if changed && !resumeSame {
            restoring = true
            currentDraft = nil
            draft = ""
            draftSource = conversation?.draftSource
            replyToId = nil
            draftFile = nil
            confirmRestoredText = false
            intent = UUID().uuidString
            restoring = false
            if conversation != nil { openDraft(source: conversation?.draftSource) }
        }
    }

    /// A live event must neither consume a suspended selection nor supersede
    /// the list/exact lookup owned by the foreground conversation opener.
    public func refreshConversationList() async {
        guard pendingConversationID == nil, openingNavigation != navigationRevision else { return }
        await loadConversations()
    }

    public func loadConversations(initialConversationID: Int64? = nil) async {
        guard let identity, isCurrent(identity), !Task.isCancelled else { return }
        let request = UUID()
        let navigation = navigationRevision
        let destination = selected == nil ? (pendingConversationID ?? initialConversationID) : nil
        openingNavigation = destination == nil ? nil : navigation
        listRequest = request
        isLoading = true
        isLoadingMoreConversations = false
        conversationError = nil
        conversationPageError = nil
        defer {
            if listRequest == request {
                isLoading = false
                listRequest = nil
                openingNavigation = nil
            }
        }
        do {
            let page = try await api.conversationPage(cursor: nil, limit: 20)
            guard isCurrent(identity), listRequest == request, !Task.isCancelled else { return }
            try validateCursor(page.nextCursor, hasMore: page.hasMore, previous: nil)
            conversations = uniqueConversations(page.items)
            conversationCursor = page.nextCursor
            hasMoreConversations = page.hasMore
            if navigation == navigationRevision, selected == nil, let id = destination {
                if let match = conversations.first(where: { $0.id == id }) {
                    select(match)
                } else {
                    let match = try await api.conversation(id: id)
                    guard isCurrent(identity), listRequest == request, navigation == navigationRevision, !Task.isCancelled,
                          selected == nil else { return }
                    guard match.id == id else { throw URLError(.cannotParseResponse) }
                    select(match)
                }
            }
        } catch {
            guard isCurrent(identity), listRequest == request, navigation == navigationRevision, !Task.isCancelled else { return }
            conversationError = description(error, fallback: "会话加载失败，请重试")
        }
    }

    public func loadMoreConversations() async {
        guard let identity, isCurrent(identity), listRequest == nil,
              hasMoreConversations, let cursor = conversationCursor else { return }
        let request = UUID()
        listRequest = request
        isLoadingMoreConversations = true
        conversationPageError = nil
        defer { if listRequest == request { isLoadingMoreConversations = false; listRequest = nil } }
        do {
            let page = try await api.conversationPage(cursor: cursor, limit: 20)
            guard isCurrent(identity), listRequest == request else { return }
            try validateCursor(page.nextCursor, hasMore: page.hasMore, previous: cursor)
            conversations = uniqueConversations(conversations + page.items)
            conversationCursor = page.nextCursor
            hasMoreConversations = page.hasMore
        } catch {
            guard isCurrent(identity), listRequest == request else { return }
            conversationPageError = description(error, fallback: "更多会话加载失败，请重试")
        }
    }

    public func loadMessages(_ conversationID: Int64) async {
        guard let identity, isCurrent(identity), selected?.id == conversationID else { return }
        if threadLoaded { await synchronizeMessages(); return }
        guard threadRequest == nil else { syncAgain = true; return }
        let request = UUID(), generation = threadGeneration, visuals = marketRevision
        threadRequest = request
        isLoadingMessages = true
        messageError = nil
        defer { if threadRequest == request { isLoadingMessages = false; threadRequest = nil } }
        do {
            let page = try await api.messagePage(conversationId: conversationID, cursor: nil, afterId: nil, limit: 40)
            guard isCurrent(identity, generation: generation), threadRequest == request else { return }
            try validateCursor(page.nextCursor, hasMore: page.hasMore, previous: nil)
            mergeMessages(page.items, visuals:visuals)
            synchronizedMessageID = page.items.map(\.id).max() ?? 0
            historyCursor = page.nextCursor
            hasOlderMessages = page.hasMore
            threadLoaded = true
            scrollToBottomRevision += 1
            if syncAgain { await synchronizeMessages() }
        } catch {
            guard isCurrent(identity, generation: generation), threadRequest == request else { return }
            if closeIfDenied(error) { return }
            messageError = description(error, fallback: "消息加载失败，请重试")
        }
    }

    /// Only the selected foreground view supplies ids. Reject stale selections and outgoing rows here too.
    @discardableResult public func confirmVisible(conversationID: Int64, ids: Set<Int64>) async -> Bool {
        guard let identity, isCurrent(identity), let selected, selected.id == conversationID,
              threadLoaded, !Task.isCancelled else { return false }
        let targets = ids.filter { id in
            guard id > 0, let line = parent(id) else { return false }
            return line.receiverId == identity.userID && line.senderId == selected.peer.id && line.read != true
        }.sorted().prefix(50)
        if targets.isEmpty { return true }
        let generation = threadGeneration
        do {
            let accepted = try await api.confirmDirectRead(conversationId: conversationID, ids: Array(targets))
            guard accepted, isCurrent(identity, generation: generation), !Task.isCancelled else { return false }
            let confirmed = Set(targets)
            messages = messages.map { line in
                var row = line
                if confirmed.contains(row.id) { row.read = true }
                return row
            }
            return true
        } catch {
            if isCurrent(identity, generation: generation), !Task.isCancelled { _ = closeIfDenied(error) }
            return false
        }
    }

    /// A receipt event carries no private data. Recheck the latest rows without changing
    /// pagination, replacing drafts, scrolling, or skipping any gap in forward recovery.
    public func refreshReceipts() async {
        guard let identity, isCurrent(identity), let id = selected?.id, threadLoaded else { return }
        guard receiptRequest == nil else { receiptsAgain = true; return }
        let request = UUID(), generation = threadGeneration
        receiptRequest = request
        defer { if receiptRequest == request { receiptRequest = nil } }
        repeat {
            receiptsAgain = false
            let page: MessagePage
            do {
                page = try await api.messagePage(conversationId: id, cursor: nil, afterId: nil, limit: 40)
            } catch {
                if isCurrent(identity, generation: generation), receiptRequest == request, !Task.isCancelled {
                    _ = closeIfDenied(error)
                }
                return
            }
            guard isCurrent(identity, generation: generation), receiptRequest == request, !Task.isCancelled else { return }
            let read = Set(page.items.filter { $0.conversationId == id && $0.read == true }.map(\.id))
            if !read.isEmpty {
                messages = messages.map { line in
                    var row = line
                    if read.contains(row.id) { row.read = true }
                    return row
                }
            }
        } while receiptsAgain
    }

    /// Extend the visible history using its own authorized cursors. Loading
    /// history never acknowledges the intervening messages as read.
    public func locate(message: Int64, in conversation: Int64) async -> ChatLookupResult {
        guard message > 0, let identity, let thread = selected, thread.id == conversation else { return .unavailable }
        let generation = threadGeneration
        var visited = Set<String>()
        while !Task.isCancelled && isCurrent(identity, generation: generation) && selected?.id == conversation {
            if let row = parent(message) {
                return row.belongs(to: thread, viewer: identity.userID) && row.acceptsReply ? .found : .unavailable
            }
            if isLoadingMessages || isLoadingHistory {
                do { try await Task.sleep(for: .milliseconds(60)) } catch { return .interrupted }
                continue
            }
            guard threadLoaded, hasOlderMessages, let next = historyCursor,
                  messages.first.map({ $0.id > message }) ?? true else { return .unavailable }
            guard visited.insert(next).inserted else { return .failed }
            await loadOlderMessages()
            if historyError != nil && generation == threadGeneration { return .failed }
        }
        return .interrupted
    }

    public func loadOlderMessages() async {
        guard let identity, isCurrent(identity), let conversationID = selected?.id,
              threadLoaded, historyRequest == nil, hasOlderMessages, let cursor = historyCursor else { return }
        let request = UUID(), generation = threadGeneration, visuals = marketRevision
        historyRequest = request
        isLoadingHistory = true
        historyError = nil
        defer { if historyRequest == request { isLoadingHistory = false; historyRequest = nil } }
        do {
            let page = try await api.messagePage(conversationId: conversationID, cursor: cursor, afterId: nil, limit: 40)
            guard !Task.isCancelled, isCurrent(identity, generation: generation), historyRequest == request else { return }
            try validateCursor(page.nextCursor, hasMore: page.hasMore, previous: cursor)
            mergeMessages(page.items, visuals:visuals)
            historyCursor = page.nextCursor
            hasOlderMessages = page.hasMore
        } catch {
            guard !Task.isCancelled, isCurrent(identity, generation: generation), historyRequest == request else { return }
            if closeIfDenied(error) { return }
            historyError = description(error, fallback: "历史消息加载失败，请重试")
        }
    }

    public func synchronizeMessages() async {
        guard let identity, isCurrent(identity), let conversationID = selected?.id else { return }
        guard threadLoaded else { await loadMessages(conversationID); return }
        guard syncRequest == nil else { syncAgain = true; return }
        let request = UUID(), generation = threadGeneration
        syncRequest = request
        isSyncing = true
        syncError = nil
        defer { if syncRequest == request { isSyncing = false; syncRequest = nil } }
        do {
            repeat {
                syncAgain = false
                let afterID = synchronizedMessageID
                var cursor: String?
                repeat {
                    let visuals = marketRevision
                    let page = try await api.messagePage(conversationId: conversationID, cursor: cursor,
                                                          afterId: cursor == nil ? afterID : nil, limit: 40)
                    guard isCurrent(identity, generation: generation), syncRequest == request, !Task.isCancelled else { return }
                    try validateCursor(page.nextCursor, hasMore: page.hasMore, previous: cursor)
                    mergeMessages(page.items, visuals:visuals)
                    synchronizedMessageID = max(synchronizedMessageID, page.items.map(\.id).max() ?? 0)
                    cursor = page.hasMore ? page.nextCursor : nil
                } while cursor != nil
            } while syncAgain
        } catch {
            guard isCurrent(identity, generation: generation), syncRequest == request else { return }
            if closeIfDenied(error) { return }
            syncError = description(error, fallback: "新消息同步失败，请重试")
        }
    }

    public func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let identity, isCurrent(identity), let conversation = selected, canSend else { return }
        if let existing = pendingMessages.last(where: { matchesDraft($0) && !$0.isSending }) {
            await retryMessage(existing.id)
            return
        }
        if draftFile != nil && outgoing.filter({ $0.file != nil }).count >= 4 {
            draftIssue = "还有未确认的文件，请先重试或移除。"
            return
        }
        guard text.utf16.count <= 1000 else { draftIssue = "消息不能超过 1000 字，请分开发送。"; return }
        flushDraft()
        let item = PendingMessage(id:intent, conversationID:conversation.id, content:text, source:draftSource,
                                  isSending:true, errorMessage:nil, file:draftFile, replyToId:replyToId, peer:DirectPeer(conversation))
        outgoing.append(item)
        scrollToBottomRevision += 1
        await performSend(item, identity: identity)
    }

    public func retryMessage(_ id: String) async {
        guard let identity, isCurrent(identity), !isSending, priceReview == nil, let selected,
              let index = outgoing.firstIndex(where: { $0.id == id && $0.conversationID == selected.id &&
                  $0.peer == DirectPeer(selected) && !$0.isSending }) else { return }
        let pending = outgoing[index]
        if pending.needsPriceReview, !matchesDraft(pending) {
            // File-only messages have no row on disk. Recover that specific
            // bubble on demand, never over a different draft or source.
            guard currentDraft == nil, draft.isEmpty, draftFile == nil, replyToId == nil,
                  draftSource == nil || draftSource?.intent == pending.source?.intent else {
                outgoing[index].errorMessage = "请先回到这条消息的原稿核对标价。"
                return
            }
            restoring = true
            draft = pending.content
            draftFile = pending.file
            draftSource = pending.source?.snapshot
            intent = pending.id
            confirmRestoredText = false
            restoring = false
        }
        outgoing[index].attempt = UUID()
        outgoing[index].isSending = true
        outgoing[index].errorMessage = nil
        await performSend(outgoing[index], identity: identity)
    }

    public func discardRetry(_ id: String) {
        if priceReview?.pendingID == id { priceReview = nil }
        outgoing.removeAll { $0.id == id && !$0.isSending }
    }

    private func matchesDraft(_ item:PendingMessage) -> Bool {
        guard let selected else { return false }
        return selected.id == item.conversationID && DirectPeer(selected) == item.peer && item.id == intent &&
            draftSource?.intent == item.source?.intent && draftSource?.offeredPrice == item.source?.offeredPrice &&
            draftFile == item.file && replyToId == item.replyToId &&
            draft.trimmingCharacters(in:.whitespacesAndNewlines) == item.content
    }

    private func activeAttempt(_ item:PendingMessage, _ identity:Identity) -> Int? {
        guard isCurrent(identity) else { return nil }
        return outgoing.firstIndex { $0.id == item.id && $0.attempt == item.attempt && $0.isSending }
    }

    /// The rejected write is known to have failed. A retry for it only reads
    /// the latest card. Neither receiving a new price nor accepting it sends.
    private func checkPrice(_ item:PendingMessage, identity:Identity, generation:UUID) async {
        guard let index = activeAttempt(item, identity) else { return }
        outgoing[index].needsPriceReview = true
        outgoing[index].errorMessage = "标价暂时无法核对，消息未发送。"
        defer {
            if let index = activeAttempt(item,identity) { outgoing[index].isSending = false }
        }
        guard !Task.isCancelled, isCurrent(identity,generation:generation), matchesDraft(item),
              item.replyToId == nil, let old = item.source, old.type == "MARKET", old.id > 0,
              item.peer.id > 0, item.peer.id != identity.userID, !item.peer.uid.isEmpty,
              let checker = api as? any MarketDraftChecking else { return }
        do {
            let thread = try await checker.marketDraft(peerUID:item.peer.uid,item:old.id,revision:identity.revision)
            guard !Task.isCancelled, isCurrent(identity,generation:generation), matchesDraft(item),
                  let index = activeAttempt(item,identity), thread.id == item.conversationID, DirectPeer(thread) == item.peer,
                  let source = thread.draftSource, source.intent == old.intent, let cents = source.offeredPrice,
                  !source.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
            if old.offeredPrice == cents {
                outgoing[index].needsPriceReview = false
                outgoing[index].errorMessage = "标价已恢复，确认后可重新发送。"
                return
            }
            outgoing[index].errorMessage = "请核对商品标价，消息未发送。"
            priceReview = MarketPriceReview(previousCents:old.offeredPrice,currentCents:cents,
                                            replacement:source.snapshot,pendingID:item.id)
        } catch {
            // A missing or closed listing does not mean the whole chat was revoked.
            // Keep the original draft, including any in-memory attachment.
        }
    }

    public func resolvePriceReview(_ review:MarketPriceReview, update:Bool) {
        guard hasVerifiedIdentity, priceReview?.id == review.id else { return }
        priceReview = nil
        guard update, let pending = pendingMessages.first(where: { $0.id == review.pendingID }),
              pending.needsPriceReview, !pending.isSending, matchesDraft(pending),
              review.replacement.intent == pending.source?.intent else { return }
        outgoing.removeAll { $0.id == pending.id }
        draftSource = review.replacement
        flushDraft()
    }

    private func performSend(_ item: PendingMessage, identity: Identity) async {
        let visuals = marketRevision
        let generation = threadGeneration
        let explicitSource = item.replyToId == nil ? item.source?.sendingIntent(revision:identity.revision) : nil
        if explicitSource?.type == "MARKET" && (item.needsPriceReview || explicitSource?.expectedSourcePriceCents == nil) {
            await checkPrice(item,identity:identity,generation:generation)
            return
        }
        do {
            let message: MessageView
            if let file = item.file {
                guard let transfer = api as? any DirectFileSending else { throw URLError(.unsupportedURL) }
                message = try await transfer.sendDirectFile(conversationID:item.conversationID,caption:item.content,
                                                            key:item.id,source:explicitSource,file:file,replyToId:item.replyToId)
            } else {
                message = try await api.sendMessage(conversationId:item.conversationID,content:item.content,
                                                    clientMessageId:item.id,source:explicitSource,replyToId:item.replyToId)
            }
            guard message.replyToId == item.replyToId, message.conversationId == item.conversationID,
                  item.replyToId == nil || (message.senderId == identity.userID && message.clientMessageId == item.id)
            else { throw URLError(.cannotParseResponse) }
            if explicitSource?.type == "MARKET" {
                guard message.senderId == identity.userID, message.receiverId == item.peer.id,
                      message.clientMessageId == nil || message.clientMessageId == item.id,
                      message.source == nil || message.source?.intent == explicitSource
                else { throw URLError(.cannotParseResponse) }
            }
            guard activeAttempt(item,identity) != nil else { return }
            outgoing.removeAll { $0.id == item.id }
            acknowledge(item, identity:identity)
            if selected?.id == item.conversationID, selected.map(DirectPeer.init) == item.peer {
                if isCurrent(identity, generation: generation), matchesDraft(item),
                   message.id > 0, message.senderId == identity.userID, message.receiverId == item.peer.id,
                   message.clientMessageId == nil || message.clientMessageId == item.id {
                    composerReceipt &+= 1
                }
                mergeMessages([message], visuals:visuals)
                clearAcknowledgedDraft(item)
                scrollToBottomRevision += 1
            }
            await refreshConversationList()
        } catch {
            guard let index = activeAttempt(item,identity) else { return }
            if explicitSource?.type == "MARKET", case APIError.server("SOURCE_PRICE_CHANGED",_,409) = error {
                await checkPrice(item,identity:identity,generation:generation)
                return
            }
            outgoing[index].isSending = false
            outgoing[index].errorMessage = description(error, fallback: "未确认发送，请重试")
        }
    }

    private func clearAcknowledgedDraft(_ item: PendingMessage) {
        guard matchesDraft(item) else { return }
        priceReview = nil
        pendingWrite?.cancel()
        restoring = true
        draft = ""
        draftFile = nil
        confirmRestoredText = false
        draftSource = nil
        replyToId = nil
        currentDraft = nil
        intent = UUID().uuidString
        dirty = false
        restoring = false
    }

    /// An afterId cursor cannot report a withdrawal of an older attachment.
    /// Only reconcile messages we already hold, without disturbing the scroll position or receipts.
    public func refreshAttachments() async {
        guard let identity, isCurrent(identity), let conversation = selected?.id,
              let transfer = api as? any DirectFileSending else { return }
        let ids = messages.reversed().compactMap { $0.attachment?.available == true ? $0.id : nil }
        guard !ids.isEmpty else { return }
        let generation = threadGeneration, ticket = UUID()
        attachmentRequest = ticket
        defer { if attachmentRequest == ticket { attachmentRequest = nil } }
        do {
            for start in stride(from:0,to:ids.count,by:200) {
                let batch = Array(ids[start..<min(start+200,ids.count)])
                let revoked = try await transfer.withdrawnFiles(conversation:conversation,messages:batch)
                guard isCurrent(identity,generation:generation), !Task.isCancelled, ticket == attachmentRequest else { return }
                let valid = Set(batch).intersection(revoked)
                if !valid.isEmpty {
                    withdrawn.formUnion(valid)
                    messages = messages.map { valid.contains($0.id) ? $0.recalled : $0 }
                }
            }
        } catch {
            guard isCurrent(identity,generation:generation), !Task.isCancelled, ticket == attachmentRequest else { return }
            if !closeIfDenied(error) { syncError = "附件状态尚未同步，下拉可重试。" }
        }
    }

    /// Only remove a file descriptor for the current conversation. Never merge arbitrary socket payloads.
    public func recordWithdrawal(conversation: Int64, message: Int64) {
        guard hasVerifiedIdentity, selected?.id == conversation, message > 0 else { return }
        withdrawn.insert(message)
        if let index = messages.firstIndex(where: { $0.id == message && $0.conversationId == conversation }) {
            messages[index] = messages[index].recalled
        }
    }

    /// A product can be edited, sold or made unavailable while its sheet is
    /// open. Hide live media before requesting the original message's context.
    /// This read must not advance receipts, pagination or the scroll position.
    public func refreshMarketSource(_ item: Int64, conversation: Int64,
                                    read: (Int64, Int64) async throws -> [MessageView] = {
                                        try await APIClient.shared.chatContext($0, around:$1)
                                    }) async {
        guard item > 0, let identity, isCurrent(identity), selected?.id == conversation else { return }
        let target = SourceIntent.market(item)
        let anchor = messages.last(where: { $0.source?.intent == target })
        guard anchor != nil || draftSource?.intent == target || pendingMessages.contains(where: { $0.source?.intent == target }) else { return }
        let request = UUID(), generation = threadGeneration
        marketRechecks[item] = request
        marketRevision[item] = request
        defer {
            if marketRechecks[item] == request {
                marketRechecks.removeValue(forKey:item)
                // A history request can also have started while the context was being read.
                marketRevision[item] = UUID()
            }
        }
        func update(_ source: MessageSource?) {
            messages = messages.map { message in
                guard message.source?.intent == target else { return message }
                var copy = message
                copy.source = message.source?.updatedMarketVisuals(source)
                return copy
            }
            if draftSource?.intent == target { draftSource = draftSource?.updatedMarketVisuals(source) }
            for index in outgoing.indices where outgoing[index].conversationID == conversation && outgoing[index].source?.intent == target {
                let value = outgoing[index].source?.updatedMarketVisuals(source)
                outgoing[index].source = value
            }
        }
        update(nil)
        guard let anchor, !Task.isCancelled else { return }
        func current() -> Bool {
            !Task.isCancelled && isCurrent(identity,generation:generation) && marketRechecks[item] == request
        }
        do {
            let context = try await read(conversation, anchor.id)
            guard current(), let row = context.first(where:{ $0.id == anchor.id }),
                  row.conversationId == conversation, row.senderId == anchor.senderId,
                  row.receiverId == anchor.receiverId, row.source?.intent == target else { return }
            update(row.source)
        } catch {
            guard current() else { return }
            if case APIError.server(_,_,404) = error { return }
            _ = closeIfDenied(error)
        }
    }

    private func mergeMessages(_ incoming: [MessageView], visuals: [Int64: UUID]) {
        var byID = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        for message in incoming where message.conversationId == selected?.id {
            if message.attachment?.removed == true { withdrawn.insert(message.id) }
            var refreshed = withdrawn.contains(message.id) ? message.recalled : message
            if let source = refreshed.source, source.type == "MARKET",
               visuals[source.id] != marketRevision[source.id] || marketRechecks[source.id] != nil {
                refreshed.source = source.updatedMarketVisuals(byID[message.id]?.source)
            }
            if byID[message.id]?.read == true { refreshed.read = true }
            byID[message.id] = refreshed
            if let selected, message.receiverId == selected.peer.id, message.senderId == identity?.userID, let key = message.clientMessageId,
               let pending = outgoing.first(where: { $0.id == key && $0.conversationID == selected.id &&
                   $0.peer == DirectPeer(selected) && $0.replyToId == message.replyToId }) {
                outgoing.removeAll { $0.id == key }
                if let identity { acknowledge(pending,identity:identity) }
                clearAcknowledgedDraft(pending)
            } else if let identity, let selected, message.receiverId == selected.peer.id, message.senderId == identity.userID, let key = message.clientMessageId,
                      let row = drafts.first(where:{ $0.value.intent == key && $0.value.belongs(to:selected) && $0.value.replyToId == message.replyToId }) {
                let item = PendingMessage(id:key,conversationID:message.conversationId,content:message.content,
                                          source:row.value.source,isSending:false,errorMessage:nil,replyToId:message.replyToId,peer:DirectPeer(selected))
                acknowledge(item,identity:identity)
                if intent == key { clearAcknowledgedDraft(item) }
            }
        }
        messages = byID.values.sorted { $0.id < $1.id }
    }

    private func uniqueConversations(_ input: [ConversationView]) -> [ConversationView] {
        var seen = Set<Int64>()
        return input.filter { seen.insert($0.id).inserted }
    }

    private func validateCursor(_ next: String?, hasMore: Bool, previous: String?) throws {
        if hasMore && (next == nil || next?.isEmpty == true || next == previous) {
            throw URLError(.cannotParseResponse)
        }
    }

    private func description(_ error: Error, fallback: String) -> String {
        (error as? LocalizedError)?.errorDescription ?? fallback
    }

    private func isCurrent(_ requestIdentity: Identity, generation: UUID? = nil) -> Bool {
        guard identity == requestIdentity, generation == nil || generation == threadGeneration else { return false }
        if let auth {
            return auth.profile?.id == requestIdentity.userID && auth.authenticationRevision == requestIdentity.revision && (auth.profile?.schoolId ?? 0) == requestIdentity.school
        }
        return true
    }

    private func clearThread() {
        threadGeneration = UUID()
        priceReview = nil
        marketRechecks.removeAll()
        marketRevision.removeAll()
        threadRequest = nil
        historyRequest = nil
        syncRequest = nil
        attachmentRequest = nil
        receiptRequest = nil
        receiptsAgain = false
        withdrawn.removeAll()
        messages = []
        isLoadingMessages = false
        isLoadingHistory = false
        isSyncing = false
        threadLoaded = false
        historyCursor = nil
        hasOlderMessages = false
        synchronizedMessageID = 0
        syncAgain = false
        messageError = nil
        historyError = nil
        syncError = nil
    }

    private func clearVisibleState() {
        clearThread()
        conversations = []
        selected = nil
        outgoing = []
        draft = ""
        draftFile = nil
        confirmRestoredText = false
        draftSource = nil
        replyToId = nil
        pendingConversationID = nil
        pendingPeer = nil
        listRequest = nil
        openingNavigation = nil
        conversationCursor = nil
        hasMoreConversations = false
        isLoading = false
        isLoadingMoreConversations = false
        conversationError = nil
        conversationPageError = nil
    }
}
