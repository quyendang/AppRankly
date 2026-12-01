import SwiftUI

struct KeywordsScreen: View {
    private enum Editor: String, Identifiable {
        case manual, suggestions
        var id: Self { self }
    }

    private struct History: Hashable {
        let keywordId: Int
        let term: String
        let country: String
    }

    private struct Scope: Equatable {
        let appId: String
        let settingsGeneration: Int
    }

    let session: OwnerSession
    @State private var appId: String
    @State private var apps: [StoreApp] = []
    @State private var pages: [String: KeywordRankings] = [:]
    @State private var jobs: [String: KeywordRankCheck] = [:]
    @State private var starting: Set<String> = []
    @State private var error: String?
    @State private var pollErrors: [String: String] = [:]
    @State private var deleting: RankedKeyword?
    @State private var history: History?
    @State private var editor: Editor?
    @State private var loadingApps = true
    @State private var request = UUID()

    init(session: OwnerSession, appId: String = "") {
        self.session = session
        _appId = State(initialValue: appId)
    }

    private var app: StoreApp? { apps.first { $0.id == appId } }
    private var page: KeywordRankings? { pages[appId] }
    private var market: KeywordMarket? { page?.markets.first }
    private var scope: Scope { Scope(appId: appId, settingsGeneration: session.rankSettingsGeneration) }

    var body: some View {
        List {
            if !apps.isEmpty {
                Section { AppPicker(apps: apps, selection: $appId) }
            }
            if let app {
                rankActions
                keywordRows
                Section("ASO") {
                    NavigationLink {
                        ASOListingScreen(session: session, app: app)
                    } label: {
                        Label("Trang store", systemImage: "storefront")
                    }
                    if let market {
                        NavigationLink {
                            CompetitorScreen(session: session, app: app, market: market)
                        } label: {
                            Label("Đối thủ", systemImage: "person.2")
                        }
                    }
                    NavigationLink {
                        CampaignScreen(session: session, app: app)
                    } label: {
                        Label("Chiến dịch", systemImage: "link")
                    }
                }
            }
            if loadingApps || (app != nil && page == nil && error == nil) {
                ProgressView("Đang tải từ khóa…")
            }
            if let error {
                Text(error).foregroundStyle(.secondary)
                Button("Thử lại") { Task { await refresh() } }
            } else if !loadingApps, apps.isEmpty {
                ContentUnavailableView("Chưa có ứng dụng", systemImage: "square.grid.2x2")
            }
        }
        .appNavigationTitle("Từ khóa")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Thêm từ khóa", systemImage: "plus") {
                    Button("Nhập từ khóa", systemImage: "plus") { editor = .manual }
                    Button("Gợi ý bằng AI", systemImage: "sparkles") { editor = .suggestions }
                }
                .disabled(app == nil || market == nil)
                .accessibilityIdentifier("keyword-add-menu")
            }
        }
        .task(id: session.catalogGeneration) { await loadApps() }
        .task(id: scope) { await load(scope.appId) }
        .task(id: jobs[appId]?.state == "running" ? jobs[appId]?.id : nil) {
            if let job = jobs[appId], job.state == "running" {
                await watch(job.id, for: appId)
            }
        }
        .refreshable { await refresh() }
        .navigationDestination(item: $history) { target in
            if let app {
                KeywordHistoryScreen(session: session, app: app, keywordId: target.keywordId,
                    term: target.term, country: target.country)
            }
        }
        .sheet(item: $editor) { editor in
            if let app {
                switch editor {
                case .manual:
                    AddKeywordSheet(session: session, app: app) { await load(app.id) }
                case .suggestions:
                    if let market {
                        KeywordSuggestionSheet(session: session, app: app, market: market) { await load(app.id) }
                    }
                }
            }
        }
        .confirmationDialog("Bỏ theo dõi từ khóa?", isPresented: Binding(get: { deleting != nil },
            set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            if let deleting {
                Button("Bỏ theo dõi", role: .destructive) {
                    let target = appId
                    Task { await delete(deleting, in: target) }
                }
            }
        } message: {
            Text("Thao tác này cũng xóa lịch sử hạng của từ khóa.")
        }
    }

    private var keywordRows: some View {
        Section("Đang theo dõi") {
            if let page {
                if page.keywords.isEmpty {
                    Text("Chưa theo dõi từ khóa nào.").foregroundStyle(.secondary)
                } else {
                    KeywordRankTable(page: page, open: { keyword, country in
                        history = History(keywordId: keyword.id, term: keyword.term, country: country)
                    }, remove: { deleting = $0 })
                    .listRowInsets(EdgeInsets())
                }
            }
        }
    }

    private var rankActions: some View {
        Section {
            Button("Kiểm tra thứ hạng", systemImage: "arrow.clockwise") {
                let target = appId
                Task { await checkRanks(target) }
            }
            .disabled(starting.contains(appId) || jobs[appId]?.state == "running" || page?.keywords.isEmpty != false)
            if let job = jobs[appId] {
                switch job.state {
                case "running":
                    ProgressView(value: Double(job.processed), total: Double(max(1, job.total))) {
                        Text("Đã xử lý \(job.processed)/\(job.total) cặp từ khóa và thị trường")
                    }
                case "completed":
                    Text("Hoàn tất. \(job.checked) cặp có kết quả, \(job.failed) cặp gặp lỗi.").foregroundStyle(.secondary)
                default:
                    Text("Lượt kiểm tra bị gián đoạn. \(job.checked) cặp đã có kết quả.").foregroundStyle(.secondary)
                }
            }
            if let pollError = pollErrors[appId] { Text(pollError).foregroundStyle(.secondary) }
        } footer: {
            Text("Mỗi lượt kiểm tra tối đa 20 từ khóa ở mọi thị trường đã chọn trong Cài đặt.")
        }
    }

    private func refresh() async {
        if apps.isEmpty { await loadApps() }
        await load(appId)
    }

    private func loadApps() async {
        loadingApps = true
        defer { loadingApps = false }
        do {
            let catalog = try await session.get(AppCatalog.self, at: ["apps"])
            guard !Task.isCancelled else { return }
            apps = catalog.apps
            if !apps.contains(where: { $0.id == appId }) { appId = apps.first?.id ?? "" }
            if apps.isEmpty { error = nil }
        } catch {
            if !Task.isCancelled { self.error = ASOMessage.text(error) }
        }
    }

    private func path(for target: String) -> [String] { ["apps", target, "keyword-rankings"] }

    private func load(_ target: String) async {
        guard !target.isEmpty, target == appId else { return }
        let id = UUID()
        request = id
        error = nil
        do {
            let next = try await session.get(KeywordRankings.self, at: path(for: target))
            guard request == id, !Task.isCancelled, appId == target else { return }
            pages[target] = next
            if let active = next.activeJob, jobs[target]?.id != active.id {
                jobs[target] = active
            }
        } catch {
            if request == id, !Task.isCancelled, appId == target { self.error = ASOMessage.text(error) }
        }
    }

    private func delete(_ keyword: RankedKeyword, in target: String) async {
        do {
            _ = try await session.write(ReviewMutation.self, at: ["apps", target, "keywords", String(keyword.id)],
                method: "DELETE", body: ASOEmptyBody())
            await load(target)
        } catch {
            if appId == target { self.error = ASOMessage.text(error) }
        }
    }

    private func checkRanks(_ target: String) async {
        guard starting.insert(target).inserted else { return }
        defer { starting.remove(target) }
        do {
            jobs[target] = try await session.write(KeywordRankCheck.self, at: path(for: target) + ["checks"],
                body: ASOEmptyBody())
        } catch {
            if !Task.isCancelled, appId == target { self.error = ASOMessage.text(error) }
        }
    }

    private func watch(_ jobId: String, for target: String) async {
        pollErrors[target] = nil
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(pollErrors[target] == nil ? 3 : 6))
                let job = try await session.get(KeywordRankCheck.self, at: path(for: target) + ["checks", jobId])
                guard !Task.isCancelled, appId == target else { return }
                pollErrors[target] = nil
                if job.state != "running" {
                    await load(target)
                    if jobs[target]?.id == jobId { jobs[target] = job }
                    return
                }
                jobs[target] = job
            } catch {
                guard !Task.isCancelled, appId == target else { return }
                if (error as? APIClient.Failure)?.code == "RANK_CHECK_NOT_FOUND" {
                    await load(target)
                    if jobs[target]?.id == jobId { jobs[target] = nil }
                    return
                }
                pollErrors[target] = ASOMessage.text(error)
            }
        }
    }
}

private struct KeywordRankTable: View {
    let page: KeywordRankings
    let open: (RankedKeyword, String) -> Void
    let remove: (RankedKeyword) -> Void
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 78
    @ScaledMetric(relativeTo: .body) private var headerHeight: CGFloat = 52
    @ScaledMetric(relativeTo: .body) private var columnWidth: CGFloat = 130

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                header(Text("Từ khóa"))
                ForEach(page.keywords) { keyword in
                    cell(Text(keyword.term).font(.subheadline.weight(.medium)))
                        .contextMenu {
                            Button("Bỏ theo dõi", systemImage: "trash", role: .destructive) { remove(keyword) }
                        }
                        .accessibilityAction(named: Text("Bỏ theo dõi")) { remove(keyword) }
                }
            }
            .accessibilitySortPriority(1)
            Divider()
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(page.markets) { market in header(Text(market.name(in: locale))) }
                        header(Text("Ngày"))
                    }
                    ForEach(page.keywords) { keyword in
                        HStack(spacing: 0) {
                            ForEach(page.markets) { market in
                                let rank = keyword.ranks[market.country]
                                let position = rank?.position ?? AppLanguage.text("Chưa kiểm tra")
                                let detail = rank?.detail(in: locale)
                                Button {
                                    open(keyword, market.country)
                                } label: {
                                    cell(VStack(alignment: .leading, spacing: 3) {
                                        Text(position)
                                            .font(.subheadline.weight(.medium))
                                        if let detail {
                                            Text(detail).font(.caption).foregroundStyle(.secondary)
                                        }
                                    })
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(keyword.term), \(market.name(in: locale))")
                                .accessibilityValue([position, detail].compactMap { $0 }.joined(separator: ", "))
                                .accessibilityHint("Mở lịch sử thứ hạng")
                            }
                            let date = keyword.checkedAt.map { KeywordRank.day($0, locale: locale) } ?? "—"
                            cell(Text(date).font(.subheadline))
                                .accessibilityLabel(Text(verbatim: "\(AppLanguage.text("Ngày")), \(keyword.term)"))
                                .accessibilityValue(date)
                        }
                    }
                }
            }
            .defaultScrollAnchor(.leading)
        }
        .monospacedDigit()
    }

    private func header(_ title: Text) -> some View {
        title.font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(width: columnWidth, height: headerHeight, alignment: .leading)
            .background(.quaternary.opacity(0.35))
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityAddTraits(.isHeader)
    }

    private func cell<Content: View>(_ content: Content) -> some View {
        content
            .lineLimit(2)
            .padding(.horizontal, 10)
            .frame(width: columnWidth, height: rowHeight, alignment: .leading)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) { Divider() }
    }
}

struct AddKeywordSheet: View {
    let session: OwnerSession
    let app: StoreApp
    let onAdded: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var term = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("Ứng dụng", value: app.name)
                TextField("Từ khóa", text: $term).textInputAutocapitalization(.never)
                if let error { Text(error).foregroundStyle(.secondary) }
                Button("Theo dõi") { Task { await add() } }
                    .disabled(busy || term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || term.utf16.count > 80)
            }
            .appNavigationTitle("Thêm từ khóa")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Hủy") { dismiss() }.disabled(busy) } }
        }
        .interactiveDismissDisabled(busy)
    }

    private func add() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            _ = try await session.write(KeywordChange.self, at: ["apps", app.id, "keywords"], body: NewKeyword(term: term))
            await onAdded()
            dismiss()
        } catch {
            self.error = ASOMessage.text(error)
        }
    }
}
