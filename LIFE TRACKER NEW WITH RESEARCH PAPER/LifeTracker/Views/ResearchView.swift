import SwiftUI
import SwiftData

// MARK: - Research
//
// New papers, searchable, each tagged with the field it was filed under, each
// one tap from a PDF that lands in a subject — and one tap from Life AI
// explaining it in plain words.
//
// The ✦ works before you download anything. That is deliberate: the question a
// feed of new papers actually raises is "is this worth reading", and the
// abstract answers it. Downloading first would make the cheap question
// expensive.

struct ResearchView: View {
    @Environment(\.layoutWidth) private var width
    @ObservedObject private var feed = ResearchFeed.shared

    @State private var reading: ResearchPaper?
    @State private var saving: PaperDownload?
    @State private var toast: String?
    @State private var downloadingID: String?
    /// Papers whose "PDF" turned out to be a web page. OpenAlex sometimes
    /// labels a landing page as a file, and only fetching it reveals that —
    /// so once we know, the row stops offering a download.
    @State private var notAFile: Set<String> = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                heading
                searchBar
                fieldChips
                if let error = feed.error, !feed.papers.isEmpty { notice(error) }
                freshness
                content
            }
            .padding(AppLayout.pagePadding(width))
            .padding(.bottom, 48)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.surface.ignoresSafeArea())
        .navigationTitle("Research")
        .blendedToolbar()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if feed.isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        Task { await feed.reload() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .help("Check both sources for papers published since you last looked")
                }
            }
        }
        .task { await feed.loadIfNeeded() }
        .sheet(item: $reading) { paper in
            PaperDetailSheet(paper: paper,
                             canDownload: paper.canDownload && !notAFile.contains(paper.id),
                             onDownload: { download(paper, thenSummarise: false) },
                             onDownloadAndSummarise: { download(paper, thenSummarise: true) })
        }
        .sheet(item: $saving) { job in
            SavePaperSheet(job: job) { message in
                toast = message
                Task {
                    try? await Task.sleep(nanoseconds: 3_200_000_000)
                    if toast == message { toast = nil }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.mono(12, .semibold))
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Palette.callout, in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: toast)
    }

    // MARK: Search

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Research Papers")
                .font(.mono(AppLayout.isCompact(width) ? 26 : 36, .bold))
            Text("arXiv and OpenAlex together — preprints plus the published record, IEEE, ACM, Springer and Elsevier included.")
                .font(.system(size: 13))
                .foregroundStyle(Palette.mutedText)
        }
        .padding(.bottom, 2)
    }

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Palette.mutedText)
                TextField("Search papers — a topic, a method, an author, a field",
                          text: $feed.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .onSubmit { Task { await feed.reload() } }
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                if !feed.query.isEmpty {
                    Button { feed.clearSearch() } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.mutedText)
                    }
                    .buttonStyle(.plain)
                    .help("Clear the search and go back to the newest papers")
                }
                Button("Search") { Task { await feed.reload() } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(feed.query.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(Palette.elevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 1))

            Text(caption)
                .font(.system(size: 11))
                .foregroundStyle(Palette.mutedText)
        }
    }

    private var caption: String {
        if feed.isSearching { return "Best matches for \u{201C}\(feed.query)\u{201D}" }
        let chosen = feed.fields.map { ArxivTaxonomy.title(for: $0) }
        if !chosen.isEmpty { return "Showing: " + chosen.joined(separator: ", ") }
        return "Newest first — tap a field below to narrow it to arXiv's own categories"
    }

    // MARK: Fields

    /// The chip row: the usual shortlist, except that anything you type which
    /// names a field floats that field to the front.
    ///
    /// This is how searching by field survives without a mode switch. Type
    /// "optics" and the Optics chip appears first, ready to tap, even though
    /// it is not one of the eighteen on the default row — while pressing
    /// Search still does a topic search on the same words. One box, both jobs,
    /// no setting to get wrong.
    private var matchingFields: [(code: String, title: String)] {
        let typed = feed.query.trimmingCharacters(in: .whitespaces)
        var rows = ArxivTaxonomy.popular
        if typed.count >= 2 {
            let hits = ArxivTaxonomy.fields(matching: typed)
            let rest = rows.filter { row in !hits.contains { $0.code == row.code } }
            rows = hits + rest
        }
        // A chosen field stays visible wherever the text goes, or clearing the
        // box would look like it cleared the filter.
        let chosen = feed.fields.filter { code in !rows.contains { $0.code == code } }
            .map { (code: $0, title: ArxivTaxonomy.title(for: $0)) }
        return chosen + rows
    }

    private var fieldChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "All fields", selected: feed.fields.isEmpty, hex: "A8B4C4") {
                    feed.fields = []
                    Task { await feed.reload() }
                }
                ForEach(matchingFields, id: \.code) { field in
                    chip(title: field.title,
                         selected: feed.fields.contains(field.code),
                         hex: ArxivTaxonomy.colorHex(for: field.code)) {
                        feed.toggle(field.code)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    /// An unselected chip wears a wash of its own field colour rather than
    /// grey, so the row reads as a palette you are choosing from; selecting it
    /// turns the wash solid.
    private func chip(title: String, selected: Bool, hex: String, action: @escaping () -> Void) -> some View {
        let tint = Color(hex: hex)
        return Button(action: action) {
            Text(title)
                .font(.mono(11, selected ? .bold : .medium))
                .foregroundStyle(selected ? Color(hex: "16181D") : Color.primary)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(selected ? tint : tint.opacity(0.16), in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? .clear : tint.opacity(0.55), lineWidth: 1))
                // Without this the gap between glyphs is not part of the
                // button, so half the taps on a chip land on the background.
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: The list

    @ViewBuilder
    private var content: some View {
        if feed.isLoading && feed.papers.isEmpty {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Fetching the newest papers…")
                    .font(.system(size: 13)).foregroundStyle(Palette.mutedText)
            }
            .padding(.vertical, 40)
        } else if feed.papers.isEmpty {
            EmptyState(icon: "doc.text.magnifyingglass",
                       title: feed.error ?? "No papers yet",
                       message: feed.isSearching
                            ? "Nothing matched that. Try fewer words, or clear the field filters above."
                            : "Pull the newest papers with the refresh button, or search for a topic.",
                       fillsSpace: false)
                .padding(.vertical, 30)
        } else {
            ForEach(feed.papers) { paper in
                PaperRow(paper: paper,
                         canDownload: paper.canDownload && !notAFile.contains(paper.id),
                         isNew: feed.isNew(paper),
                         isDownloading: downloadingID == paper.id,
                         onOpen: { reading = paper },
                         onDownload: { download(paper, thenSummarise: false) },
                         onSummarise: { LifeAIBridge.shared.summarisePaper(paper) },
                         onRelevance: { LifeAIBridge.shared.relevancePaper(paper) },
                         onDownloadAndSummarise: { download(paper, thenSummarise: true) })
            }
            if feed.canLoadMore {
                Button {
                    Task { await feed.loadMore() }
                } label: {
                    HStack(spacing: 8) {
                        if feed.isLoadingMore {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                        }
                        Text(feed.isLoadingMore ? "Loading…" : "Show more papers")
                            .font(.mono(12, .semibold))
                    }
                    .foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    // The paint and the hit area both have to be INSIDE the
                    // label. Applying `.background` after `.buttonStyle(.plain)`
                    // drew a wide bar whose only clickable part was the words —
                    // which is exactly how it behaved.
                    .background(Palette.subtleFill,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(feed.isLoadingMore)
                .padding(.top, 4)
            }
        }
    }

    /// What the last refresh found. A refresh button that leaves the page
    /// looking identical whether or not anything arrived is a button you stop
    /// trusting, so it says either way.
    @ViewBuilder
    private var freshness: some View {
        if !feed.isSearching, !feed.papers.isEmpty {
            if feed.newCount > 0 {
                Label("\(feed.newCount) new since you last looked",
                      systemImage: "sparkle")
                    .font(.mono(11, .semibold))
                    .foregroundStyle(Color(hex: "16181D"))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color(hex: "3BE0A5"), in: Capsule())
            } else if feed.checkedAndUnchanged {
                Text("No new papers since you last looked")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.mutedText)
            }
        }
    }

    private func notice(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 11))
            .foregroundStyle(Color(hex: "B07C2E"))
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: Downloading

    /// Fetch the PDF, then hand it to the save sheet. The sheet is where the
    /// subject is chosen, so a paper never lands somewhere you didn't pick.
    private func download(_ paper: ResearchPaper, thenSummarise: Bool) {
        guard let url = paper.pdfURL else {
            toast = "No free PDF for that one — open it on the publisher's site."
            return
        }
        guard downloadingID != paper.id else { return }
        downloadingID = paper.id
        reading = nil
        Task { @MainActor in
            defer { downloadingID = nil }
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 60
                request.setValue("LifeTracker/1.0 (student research reader)",
                                 forHTTPHeaderField: "User-Agent")
                let (data, response) = try await URLSession.shared.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(code) else {
                    toast = "\(paper.source.label) answered \(code) for that PDF. Try the ⋯ menu to open it."
                    return
                }
                guard data.count > 1000 else {
                    toast = "That download came back empty."
                    return
                }
                // An open-access link is not always a PDF. Plenty of them
                // point at the repository's landing page, which answers 200
                // with HTML — and saving that as a .pdf gives you a file that
                // opens to nothing. Every PDF begins "%PDF".
                guard data.starts(with: Array("%PDF".utf8)) else {
                    notAFile.insert(paper.id)
                    toast = "That one is a web page, not a PDF — use the open button."
                    return
                }
                saving = PaperDownload(paper: paper, data: data, summariseAfter: thenSummarise)
            } catch {
                toast = Self.downloadFailure(error)
            }
        }
    }

    /// Turn a URLSession failure into something that says what to do next.
    private static func downloadFailure(_ error: Error) -> String {
        guard let urlError = error as? URLError else {
            return "Couldn't download it — \(error.localizedDescription)"
        }
        switch urlError.code {
        case .appTransportSecurityRequiresSecureConnection, .unsupportedURL:
            // The repository only serves this file over plain http, which the
            // app refuses for its own traffic. Opening it is still fine.
            return "That file is only offered over an insecure link — use ⋯ to open it in the browser."
        case .notConnectedToInternet, .networkConnectionLost:
            return "No connection — the download didn't start."
        case .timedOut:
            return "That download timed out. The repository may be slow right now."
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return "Couldn't reach that repository. Use ⋯ to open the paper's page."
        default:
            return "Couldn't download it — \(urlError.localizedDescription)"
        }
    }
}

// MARK: - A downloaded paper on its way into a subject

struct PaperDownload: Identifiable {
    let id = UUID()
    let paper: ResearchPaper
    let data: Data
    /// Set when the user asked for the full-paper summary rather than the
    /// abstract one — Life AI is handed the file once it is saved.
    let summariseAfter: Bool
}

// MARK: - One row

private struct PaperRow: View {
    let paper: ResearchPaper
    /// Whether a download is actually possible — the paper's own answer,
    /// narrowed by anything the page has since learned about this link.
    let canDownload: Bool
    let isNew: Bool
    let isDownloading: Bool
    var onOpen: () -> Void
    var onDownload: () -> Void
    var onSummarise: () -> Void
    var onRelevance: () -> Void
    var onDownloadAndSummarise: () -> Void

    private var fieldColor: Color { Color(hex: paper.tagColorHex) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text.fill")
                .font(.system(size: 15))
                .foregroundStyle(fieldColor)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                Text(paper.title)
                    .font(.mono(12, .medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                meta
            }

            Spacer(minLength: 4)
            actions
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(Palette.elevated, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(isNew ? Color(hex: "3BE0A5") : Palette.hairline))
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .help("Open to read the abstract")
    }

    /// Field tag, date, authors — one quiet line, the way the Colab rail
    /// reads. The tag keeps its colour because it is the one thing on the row
    /// you scan for.
    private var meta: some View {
        HStack(spacing: 6) {
            Text(paper.fieldTitle)
                .font(.mono(9, .semibold))
                .foregroundStyle(Color(hex: "16181D"))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(fieldColor, in: Capsule())
            if isNew {
                Text("NEW")
                    .font(.mono(8, .bold))
                    .foregroundStyle(Color(hex: "16181D"))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color(hex: "3BE0A5"), in: Capsule())
            }
            if paper.isIEEE {
                Text("IEEE")
                    .font(.mono(9, .bold))
                    .foregroundStyle(Color(hex: "16181D"))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color(hex: "3BE0A5"), in: Capsule())
            }
            Text(paper.published.formatted(.dateTime.day().month(.abbreviated).year()))
                .font(.mono(10, .bold))
                .foregroundStyle(Color.primary.opacity(0.75))
            if let venue = paper.journalRef, !venue.isEmpty {
                Text(venue).lineLimit(1).truncationMode(.tail)
                Text("·")
            }
            Text(paper.authorLine)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.mono(9))
        .foregroundStyle(Palette.mutedText)
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if isDownloading {
                ProgressView().controlSize(.small).frame(width: 22)
            } else if canDownload {
                Button(action: onDownload) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Download the PDF and file it in one of your subjects")
            } else if let page = paper.pageURL {
                // This one is a link, not a file: either no open-access copy
                // exists, or the "PDF" turned out to be a web page. Either
                // way there is nothing to download, so the row offers the
                // honest action instead of a button that cannot work.
                Link(destination: page) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open this paper in your browser — no PDF to download")
            }

            if let page = paper.pageURL {
                Button { ShareTools.share([page]) } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Share this paper — WhatsApp, AirDrop, Mail…")
            }

            // Asking what a paper is about is the thing you do most here, and
            // it works from the abstract — so it is a button, not a menu item.
            Button(action: onSummarise) {
                Image(systemName: "sparkles")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Life AI explains this paper in simple words")

            Menu {
                Button(action: onOpen) {
                    Label("Read the abstract", systemImage: "text.alignleft")
                }
                Button(action: onRelevance) {
                    Label("Is this relevant to me?", systemImage: "questionmark.bubble")
                }
                Button(action: onDownloadAndSummarise) {
                    Label("Download, then summarise the full paper",
                          systemImage: "doc.text.magnifyingglass")
                }
                if let page = paper.pageURL {
                    Link(destination: page) {
                        Label("Open on arXiv", systemImage: "safari")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.mutedText)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }
}

// MARK: - The abstract, in full

private struct PaperDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let paper: ResearchPaper
    let canDownload: Bool
    var onDownload: () -> Void
    var onDownloadAndSummarise: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(paper.title)
                        .font(.system(size: 18, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Text(paper.fieldTitle)
                            .font(.mono(10, .semibold))
                            .foregroundStyle(Color(hex: "16181D"))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Color(hex: paper.tagColorHex),
                                        in: Capsule())
                        if paper.isIEEE {
                            Text("IEEE")
                                .font(.mono(10, .bold))
                                .foregroundStyle(Color(hex: "16181D"))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color(hex: "3BE0A5"), in: Capsule())
                        }
                        Text(paper.published.formatted(date: .abbreviated, time: .omitted))
                            .font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 0)
                    }

                    Text(paper.authors.joined(separator: ", "))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.mutedText)
                        .fixedSize(horizontal: false, vertical: true)

                    Divider().overlay(Palette.hairline)

                    Text(paper.summary)
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)

                    if let note = paper.comment {
                        Text(note)
                            .font(.system(size: 11)).foregroundStyle(Palette.mutedText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let journal = paper.journalRef {
                        Text("Published in: \(journal)")
                            .font(.system(size: 11)).foregroundStyle(Palette.mutedText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !canDownload {
                        Label("No open-access PDF. The publisher's page may let you in through your university.",
                              systemImage: "lock")
                            .font(.system(size: 11))
                            .foregroundStyle(Color(hex: "B07C2E"))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if paper.categories.count > 1 {
                        Text("Also filed under: " + paper.categories.dropFirst()
                                .map { paper.source == .arxiv ? ArxivTaxonomy.title(for: $0) : $0 }
                                .joined(separator: ", "))
                            .font(.system(size: 11)).foregroundStyle(Palette.mutedText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
            }

            Divider().overlay(Palette.hairline)

            HStack(spacing: 10) {
                Button {
                    LifeAIBridge.shared.summarisePaper(paper)
                    dismiss()
                } label: {
                    Label("Summarise", systemImage: "sparkles")
                }
                .help("Life AI explains it in plain words, from the abstract — no download needed")

                if canDownload {
                    Button {
                        onDownloadAndSummarise()
                    } label: {
                        Label("Download & summarise", systemImage: "doc.text.magnifyingglass")
                    }
                }

                Spacer()
                Button("Close") { dismiss() }
                if canDownload {
                    Button { onDownload() } label: { Text("Download PDF") }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else if let page = paper.pageURL {
                    Link(destination: page) { Text("Open publisher") }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
        }
        .sheetFrame(width: 620, height: 560)
    }
}

// MARK: - Filing it into a subject

/// Same destination as a portal download: a `StudyMaterial` on a subject, so
/// the paper is shareable, pushable to a repo, backed up to Drive, and — the
/// point of filing it rather than dumping it in Downloads — indexed for Life
/// AI, which can then answer questions out of it.
private struct SavePaperSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \StudySubject.sortIndex) private var subjects: [StudySubject]

    let job: PaperDownload
    var onSaved: (String) -> Void

    @State private var name = ""
    @State private var subjectID: UUID?
    @State private var newSubjectName = "Research Papers"

    private static let lastSubjectKey = "research.lastSubject"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save this paper")
                .font(.mono(15, .bold))
            Text("\(ByteCountFormatter.string(fromByteCount: Int64(job.data.count), countStyle: .file)) · PDF · \(job.paper.fieldTitle)")
                .font(.caption).foregroundStyle(Palette.mutedText)

            FormTextField("File name", text: $name)

            Group {
                if subjects.isEmpty {
                    FormTextField("New subject", text: $newSubjectName)
                    Text("You have no subjects yet — this one will be created for you.")
                        .font(.caption).foregroundStyle(Palette.mutedText)
                } else {
                    Picker("Subject", selection: $subjectID) {
                        ForEach(subjects) { s in
                            Text("\(s.emoji)  \(s.name)").tag(s.id as UUID?)
                        }
                    }
                }
            }

            Text(job.summariseAfter
                 ? "Life AI will read the saved PDF and summarise it."
                 : "Saved papers are searchable by Life AI and can be pushed to a repo.")
                .font(.caption).foregroundStyle(Palette.mutedText)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button {
                    ShareTools.share([tempFile()])
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .help("Send the PDF straight to WhatsApp, AirDrop, Mail…")
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .sheetFrame(width: 470, height: 330)
        .onAppear {
            name = job.paper.suggestedFileName
            // Papers tend to go to the same place every time, so remember it.
            let remembered = UserDefaults.standard.string(forKey: Self.lastSubjectKey)
                .flatMap(UUID.init(uuidString:))
            subjectID = subjects.first(where: { $0.id == remembered })?.id ?? subjects.first?.id
        }
    }

    private func tempFile() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name.isEmpty ? job.paper.id : name).pdf")
        try? job.data.write(to: url)
        return url
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let subject: StudySubject
        if let id = subjectID, let found = subjects.first(where: { $0.id == id }) {
            subject = found
        } else {
            subject = StudySubject(name: newSubjectName.isEmpty ? "Research Papers" : newSubjectName,
                                   emoji: "📄", colorHex: StudyPalette.swatches[6],
                                   sortIndex: (subjects.map(\.sortIndex).max() ?? -1) + 1)
            context.insert(subject)
        }
        UserDefaults.standard.set(subject.id.uuidString, forKey: Self.lastSubjectKey)

        let material = StudyMaterial(fileName: trimmed, fileExtension: "pdf",
                                     data: job.data, subject: subject)
        context.insert(material)
        try? context.save()

        let shouldSummarise = job.summariseAfter
        Task {
            await DriveSync.shared.backup(material)
            try? context.save()
            // Index it so Life AI can find it later, not just now.
            await AIIndex.shared.refresh(context: context)
        }
        if shouldSummarise {
            Task { @MainActor in await LifeAIBridge.shared.summarise(material) }
        }
        onSaved("Saved “\(trimmed).pdf” to \(subject.name)")
        dismiss()
    }
}
