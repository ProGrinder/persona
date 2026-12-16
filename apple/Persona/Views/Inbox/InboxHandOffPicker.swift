#if os(iOS)
import SwiftUI

/// The bar and the instructions sheet keep their own drafts and share this destination control.
struct InboxTargetButton: View {
    let handOff: InboxHandOffModel
    let bar: Bool
    let resignKeyboard: () -> Void
    let newAgent: () -> Void
    @State private var showing = false
    @State private var startAgent = false

    private var title: String {
        guard handOff.selectionReady else { return String(localized: "Hand To") }
        return handOff.name(handOff.target)
    }

    var body: some View {
        Button {
            resignKeyboard()
            showing = true
        } label: {
            HStack(spacing: Theme.Space.xs) {
                ThemedIcon(handOff.target.symbol).font(Theme.Font.label)
                Text(title).lineLimit(1)
                if handOff.lastTime {
                    Chip(text: String(localized: "Last time [Inbox Hand-Off]"), look: .tint(Theme.accent), compact: true)
                        .fixedSize()
                }
                ThemedIcon(Theme.Icon.choices).font(Theme.Font.label).foregroundStyle(.secondary)
            }
            .font(Theme.Font.secondaryStrong)
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, Theme.Space.s)
            .padding(.vertical, Theme.Space.sm)
            .background(Theme.accent.opacity(0.12), in: .capsule)
            .frame(maxWidth: bar ? (handOff.lastTime ? Theme.Size.box200 : Theme.Size.box120) : .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain)
        .disabled(handOff.sending || handOff.preparing || handOff.queued != nil)
        .accessibilityLabel(String(localized: "Hand To"))
        .accessibilityValue(handOff.lastTime ? String(localized: "\(title), last time") : title)
        .accessibilityIdentifier("handoff-target")
        .task { await handOff.restore(bar: bar) }
        .sheet(isPresented: $showing, onDismiss: {
            if startAgent {
                startAgent = false
                newAgent()
            }
        }) {
            if let route = handOff.route {
                InboxHandOffPicker(route: route, selection: handOff.selectionReady ? handOff.target : nil) { target, title in
                    if let target { handOff.choose(target, title: title, bar: bar) }
                    else { startAgent = true }
                    showing = false
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
    }
}

extension InboxHandOffModel {
    func name(_ target: Target) -> String {
        switch target {
        case .main: String(localized: "Main Chat")
        case .newChat: String(localized: "New Chat [Inbox Hand-Off]")
        case .agent: selectionTitle ?? String(localized: "Agent")
        case .conversation: selectionTitle ?? String(localized: "Chats")
        }
    }
}

extension InboxHandOffModel.Target {
    @MainActor var symbol: String {
        switch self {
        case .main: Theme.Icon.persona
        case .newChat: Theme.Icon.newConversation
        case .agent: Theme.Icon.agents
        case .conversation: Theme.Icon.conversation
        }
    }
}

private struct InboxHandOffPicker: View {
    typealias Target = InboxHandOffModel.Target
    typealias Group = AssistantFullSearch.Scope
    let route: InboxHandOffRoute
    let selection: Target?
    let choose: (Target?, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var group: Group
    @State private var rows: [InboxDestination] = []
    @State private var first: [InboxDestination] = []
    @State private var loading = true
    @State private var failed = false
    @State private var retry = 0
    @State private var loaded: Group?
    @State private var more = false
    @State private var picked: InboxDestination?

    init(route: InboxHandOffRoute, selection: Target?, choose: @escaping (Target?, String?) -> Void) {
        self.route = route
        self.selection = selection
        self.choose = choose
        if case .agent? = selection { _group = State(initialValue: .agents) }
        else { _group = State(initialValue: .chats) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Space.s) {
                SegmentedChoice(String(localized: "Hand To"), [
                    (Group.chats, String(localized: "Chats")), (.agents, String(localized: "Agent"))
                ], selection: $group)
                .padding(.horizontal, Theme.Space.page)
                List {
                    if group == .chats {
                        fixed(.main, String(localized: "Main Chat"))
                        fixed(.newChat, String(localized: "New Chat [Inbox Hand-Off]"))
                    } else {
                        Button { choose(nil, nil) } label: {
                            Label("New Agent…", systemImage: Theme.Icon.add).lineLimit(1)
                        }
                        .accessibilityIdentifier("handoff-new-agent")
                    }
                    if loading || loaded != group {
                        ProgressView()
                    } else if failed {
                        Button("Retry") { retry += 1 }
                    } else {
                        ForEach(first) { row in destination(row) { select(row) } }
                    }
                }
                .listStyle(.plain)
                .safeAreaInset(edge: .bottom) {
                    Button { more = true } label: {
                        Label("More…", systemImage: Theme.Icon.search).lineLimit(1)
                            .frame(maxWidth: .infinity).padding(.vertical, Theme.Space.sm)
                    }
                    .background(.bar)
                    .disabled(loading || loaded != group || failed)
                    .accessibilityIdentifier("handoff-more")
                }
            }
            .navigationTitle("Hand To")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetClose { dismiss() } }
            .task(id: group) { await load() }
            .id(retry)
            .fullScreenCover(isPresented: $more, onDismiss: {
                if let picked { select(picked) }
            }) {
                InboxHandOffSearch(route: route, group: group, rows: rows) { row in
                    destination(row) {
                        picked = row
                        more = false
                    }
                }
            }
        }
    }

    private func fixed(_ target: Target, _ name: String) -> some View {
        Button { choose(target, nil) } label: {
            HStack {
                Label(name, systemImage: target.symbol).lineLimit(1)
                Spacer()
                if selection == target { ThemedIcon(Theme.Icon.done) }
            }
        }
        .accessibilityAddTraits(selection == target ? .isSelected : [])
    }

    private func select(_ row: InboxDestination) {
        choose(row.agent == nil ? .conversation(row.id) : .agent(row.id), row.title.isEmpty ? nil : row.title)
    }

    private func destination(_ row: InboxDestination, action: @escaping () -> Void) -> some View {
        let target: Target = row.agent == nil ? .conversation(row.id) : .agent(row.id)
        return Button(action: action) {
            HStack(spacing: Theme.Space.s) {
                ThemedIcon(row.pinned ? Theme.Icon.pinned : target.symbol)
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(row.title.isEmpty ? String(localized: "Chats") : row.title).lineLimit(1)
                    if let hit = row.hit { SearchSaidLine(hit: hit) }
                    if let machine = row.machine { Text(machine).font(Theme.Font.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                if let reason = row.explanation {
                    Text(reason).font(Theme.Font.caption).lineLimit(1)
                } else if selection == target {
                    ThemedIcon(Theme.Icon.done)
                }
            }
        }
        .disabled(row.reason != nil)
        .accessibilityAddTraits(selection == target ? .isSelected : [])
    }

    private func load() async {
        loading = true
        failed = false
        do {
            let page = try await route.page()
            let all: [InboxDestination]
            if group == .chats {
                let pins = try await route.chatPins()
                all = route.chats(page, pins: pins)
            } else {
                all = try await route.agents(page)
            }
            _ = try route.client()
            rows = all
            first = InboxDestination.listed(all, more: false)
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loaded = group
        loading = false
    }
}

private struct InboxHandOffSearch<Row: View>: View {
    let route: InboxHandOffRoute
    let group: AssistantFullSearch.Scope
    let rows: [InboxDestination]
    let row: (InboxDestination) -> Row
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var matches: [InboxDestination] = []
    @State private var partial = false
    @State private var searching = false

    var body: some View {
        NavigationStack {
            List {
                if searching { ProgressView() }
                if partial { Text("Some messages may be missing from search.").font(Theme.Font.caption).foregroundStyle(.secondary) }
                if matches.isEmpty && !searching { Text("No results").foregroundStyle(.secondary) }
                ForEach(matches, content: row)
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(group == .chats ? String(localized: "Chats") : String(localized: "Agent"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Label("Back", systemImage: Theme.Icon.back) }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("handoff-back")
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .searchPresentationToolbarBehavior(.avoidHidingContent)
            .accessibilityAction(.escape) { dismiss() }
            .task(id: query) { await search(AssistantChatSearch.trimmed(query)) }
        }
    }

    private func search(_ q: String) async {
        partial = false
        matches = InboxDestination.listed(rows, more: true, query: q)
        searching = !q.isEmpty
        guard searching else { return }
        do {
            try await Task.sleep(for: AssistantChatSearch.settle)
            let api = try route.client()
            if group == .chats {
                guard route.model.hubFeatures.contains(AssistantChatSearch.feature) else { throw URLError(.unsupportedURL) }
                let answer: AssistantSearchAnswer = try await api.getDecodedOffMain("/api/v1/assistant/search", query: ["q": q, "limit": "50"])
                _ = try route.client()
                matches = InboxDestination.listed(rows, more: true, query: q, chats: answer)
                partial = answer.partial || answer.results.count == 50
            } else {
                guard let hits = try await api.searchAgentSessions(q, limit: 50) else { throw URLError(.unsupportedURL) }
                _ = try route.client()
                partial = hits.count == 50
                let keys = hits.filter { route.model.itemManager($0.manager) == route.manager }.map(\.key)
                matches = InboxDestination.listed(rows, more: true, query: q, agents: Set(keys))
            }
        } catch {
            guard !Task.isCancelled else { return }
            partial = true
        }
        searching = false
    }
}
#endif
