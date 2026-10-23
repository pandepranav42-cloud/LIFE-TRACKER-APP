import Foundation

// MARK: - Research papers
//
// New papers, in the app, with the field they came from and a one-tap
// download that files straight into a subject.
//
// The source is arXiv's public API. It was chosen for three reasons, in this
// order:
//
//  1. No key, no account, no quota to leak. Everything else in this app that
//     talks to the internet needs a credential; this needs none, so there is
//     nothing to set up and nothing to ship in the binary.
//  2. Every paper already carries its field as a category code (`cs.CV`,
//     `stat.ML`). The tag the Research page shows is not guessed — it is what
//     the author filed the paper under.
//  3. The PDF is a plain URL. Download is a GET, not a scrape.
//
// What it does not cover: journals outside arXiv — most of medicine, law and
// the humanities. If that matters later, OpenAlex or Crossref would slot in
// behind the same `ResearchPaper` type without the views changing.

struct ResearchPaper: Identifiable, Hashable {
    enum Source: String, Hashable {
        case arxiv, openAlex

        var label: String { self == .arxiv ? "arXiv" : "OpenAlex" }
    }

    /// Unique within a source: an arXiv id like `2401.12345v1`, or an
    /// OpenAlex work id like `W2741809807`.
    let id: String
    let source: Source
    let title: String
    let authors: [String]
    let summary: String
    let published: Date
    let updated: Date
    /// The field this is tagged with. An arXiv category code (`cs.CV`) or an
    /// OpenAlex topic name already in plain words.
    let primaryCategory: String
    /// Every field it is cross-listed in, primary first.
    let categories: [String]
    /// nil when there is no PDF this app may fetch — a paywalled IEEE or
    /// Elsevier paper, most often. The row shows a link out instead of a
    /// download button that could only fail.
    let pdfURL: URL?
    let pageURL: URL?
    let comment: String?
    /// Where it was published: "IEEE Transactions on Robotics", "NeurIPS".
    let journalRef: String?
    let doi: String?

    /// arXiv codes need translating; OpenAlex topics are already readable.
    var fieldTitle: String {
        source == .arxiv ? ArxivTaxonomy.title(for: primaryCategory) : primaryCategory
    }

    var canDownload: Bool { pdfURL != nil }

    /// True when this was published by the IEEE.
    ///
    /// Matched on the venue string rather than a publisher id, because that is
    /// what both sources actually give us: "IEEE Transactions on Robotics",
    /// "2024 IEEE/CVF Conference on…", "IEEE Access". The word boundary check
    /// keeps a journal with "ieee" buried inside another word from matching.
    var isIEEE: Bool {
        guard let venue = journalRef?.uppercased(), !venue.isEmpty else { return false }
        guard let range = venue.range(of: "IEEE") else { return false }
        let beforeOK = range.lowerBound == venue.startIndex
            || !venue[venue.index(before: range.lowerBound)].isLetter
        let afterOK = range.upperBound == venue.endIndex
            || !venue[range.upperBound].isLetter
        return beforeOK && afterOK
    }

    /// The tag's colour, whichever source the paper came from.
    ///
    /// arXiv codes map by archive. OpenAlex topics are plain words with no
    /// archive behind them, so known fields are mapped by hand and anything
    /// else takes a stable colour derived from its own name — stable so that
    /// "Robotics" is the same colour on every row and every refresh, which an
    /// index into a shuffled palette would not be.
    var tagColorHex: String {
        if source == .arxiv { return ArxivTaxonomy.colorHex(for: primaryCategory) }
        let name = primaryCategory.lowercased()
        if name.contains("comput") || name.contains("software") || name.contains("information system") {
            return "5AB2FF"
        }
        if name.contains("artificial intelligence") || name.contains("machine learning") { return "5AB2FF" }
        if name.contains("statistic") || name.contains("probabil") { return "B47CFF" }
        if name.contains("electric") || name.contains("electronic") || name.contains("signal") { return "3BE0A5" }
        if name.contains("math") || name.contains("algebra") || name.contains("geometry") { return "FFB224" }
        if name.contains("bio") || name.contains("medic") || name.contains("health")
            || name.contains("neuro") || name.contains("genet") { return "FF6FA5" }
        if name.contains("financ") || name.contains("account") { return "FFD83D" }
        if name.contains("econ") || name.contains("business") || name.contains("manage") { return "FF8A4C" }
        if name.contains("physic") || name.contains("astro") || name.contains("quantum")
            || name.contains("nuclear") || name.contains("optic") { return "2BD9D9" }
        if name.contains("engineer") || name.contains("material") || name.contains("mechanic") { return "9B8CFF" }
        if name.contains("chem") { return "FF9EDB" }
        if name.contains("social") || name.contains("psych") || name.contains("educat") { return "4ED6B8" }
        let palette = ["5AB2FF", "B47CFF", "3BE0A5", "FFB224", "FF6FA5",
                       "FFD83D", "FF8A4C", "2BD9D9", "9B8CFF", "4ED6B8"]
        var hash = 5381
        for byte in primaryCategory.utf8 { hash = (hash &* 33) &+ Int(byte) }
        return palette[abs(hash) % palette.count]
    }

    /// "IEEE Transactions on Robotics" if known, else where it came from.
    var venueLabel: String { journalRef ?? source.label }

    /// Two records of the same paper — an arXiv preprint and the publisher's
    /// version — have different ids but the same title. Comparing on a
    /// squashed title is what lets the merged feed drop the duplicate.
    var dedupeKey: String {
        if let doi, !doi.isEmpty { return "doi:" + doi.lowercased() }
        return "title:" + title.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined()
    }

    /// "Doe, Roe and 3 others" — a full author list is often 40 names long and
    /// tells you nothing a row has room for.
    var authorLine: String {
        switch authors.count {
        case 0: return "Unknown author"
        case 1: return authors[0]
        case 2: return "\(authors[0]) and \(authors[1])"
        default: return "\(authors[0]) and \(authors.count - 1) others"
        }
    }

    /// A file name that survives a file system: no slashes, no colons, not
    /// 300 characters long.
    var suggestedFileName: String {
        let cleaned = title
            .components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t"))
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        let short = cleaned.count > 80 ? String(cleaned.prefix(80)).trimmingCharacters(in: .whitespaces) : cleaned
        return short.isEmpty ? "\(source.label) \(id)" : short
    }
}

// MARK: - What the codes mean

/// arXiv files papers under codes like `cs.CV`. Nobody reads `cs.CV`.
enum ArxivTaxonomy {
    /// The fields offered as filter chips. Deliberately short: a filter list
    /// longer than the results is a filter list nobody uses. Anything not here
    /// still appears in the feed and still gets a readable tag.
    static let popular: [(code: String, title: String)] = [
        ("cs.AI", "Artificial Intelligence"),
        ("cs.LG", "Machine Learning"),
        ("cs.CV", "Computer Vision"),
        ("cs.CL", "Language & NLP"),
        ("cs.CR", "Security & Cryptography"),
        ("cs.RO", "Robotics"),
        ("cs.SE", "Software Engineering"),
        ("cs.DB", "Databases"),
        ("cs.HC", "Human–Computer Interaction"),
        ("cs.NI", "Networking"),
        ("cs.DC", "Distributed Computing"),
        ("stat.ML", "Statistics & ML"),
        ("eess.IV", "Image & Video Processing"),
        ("eess.SP", "Signal Processing"),
        ("math.OC", "Optimization"),
        ("q-bio.NC", "Neuroscience"),
        ("q-fin.CP", "Computational Finance"),
        ("econ.EM", "Econometrics"),
    ]

    private static let names: [String: String] = [
        "cs.AI": "Artificial Intelligence", "cs.AR": "Hardware Architecture",
        "cs.CC": "Computational Complexity", "cs.CE": "Computational Science",
        "cs.CG": "Computational Geometry", "cs.CL": "Language & NLP",
        "cs.CR": "Security & Cryptography", "cs.CV": "Computer Vision",
        "cs.CY": "Computers & Society", "cs.DB": "Databases",
        "cs.DC": "Distributed Computing", "cs.DL": "Digital Libraries",
        "cs.DM": "Discrete Mathematics", "cs.DS": "Data Structures",
        "cs.ET": "Emerging Technologies", "cs.FL": "Formal Languages",
        "cs.GL": "General Computing", "cs.GR": "Graphics",
        "cs.GT": "Game Theory", "cs.HC": "Human–Computer Interaction",
        "cs.IR": "Information Retrieval", "cs.IT": "Information Theory",
        "cs.LG": "Machine Learning", "cs.LO": "Logic in Computer Science",
        "cs.MA": "Multiagent Systems", "cs.MM": "Multimedia",
        "cs.MS": "Mathematical Software", "cs.NA": "Numerical Analysis",
        "cs.NE": "Neural & Evolutionary Computing", "cs.NI": "Networking",
        "cs.OH": "Other Computer Science", "cs.OS": "Operating Systems",
        "cs.PF": "Performance", "cs.PL": "Programming Languages",
        "cs.RO": "Robotics", "cs.SC": "Symbolic Computation",
        "cs.SD": "Sound", "cs.SE": "Software Engineering",
        "cs.SI": "Social Networks", "cs.SY": "Systems & Control",
        "stat.AP": "Applied Statistics", "stat.CO": "Computational Statistics",
        "stat.ME": "Statistical Methodology", "stat.ML": "Statistics & ML",
        "stat.TH": "Statistics Theory",
        "eess.AS": "Audio & Speech", "eess.IV": "Image & Video Processing",
        "eess.SP": "Signal Processing", "eess.SY": "Systems & Control",
        "math.OC": "Optimization", "math.PR": "Probability",
        "math.ST": "Statistics Theory", "math.NA": "Numerical Analysis",
        "math.CO": "Combinatorics", "math.LO": "Mathematical Logic",
        "math.DS": "Dynamical Systems", "math.IT": "Information Theory",
        "q-bio.BM": "Biomolecules", "q-bio.GN": "Genomics",
        "q-bio.NC": "Neuroscience", "q-bio.PE": "Populations & Evolution",
        "q-bio.QM": "Quantitative Methods",
        "q-fin.CP": "Computational Finance", "q-fin.PM": "Portfolio Management",
        "q-fin.RM": "Risk Management", "q-fin.ST": "Statistical Finance",
        "q-fin.TR": "Trading & Microstructure",
        "econ.EM": "Econometrics", "econ.GN": "General Economics",
        "econ.TH": "Economic Theory",
        "physics.comp-ph": "Computational Physics",
        "physics.data-an": "Data Analysis & Statistics",
        "physics.med-ph": "Medical Physics",
        "physics.optics": "Optics", "physics.soc-ph": "Physics & Society",
        "quant-ph": "Quantum Physics", "astro-ph": "Astrophysics",
        "cond-mat": "Condensed Matter", "gr-qc": "Relativity & Cosmology",
        "hep-th": "High Energy Physics — Theory",
        "hep-ex": "High Energy Physics — Experiment",
        "nlin.AO": "Adaptation & Self-Organizing Systems",
    ]

    /// Every field with a readable name, for searching by field rather than by
    /// topic. `popular` is the shortlist shown as chips; this is the whole
    /// list, so typing "optics" or "neuroscience" finds a field that was never
    /// on screen.
    static let allFields: [(code: String, title: String)] =
        names.map { (code: $0.key, title: $0.value) }
             .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

    /// Fields whose name or code contains `text`.
    static func fields(matching text: String) -> [(code: String, title: String)] {
        let needle = text.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return popular }
        return allFields.filter {
            $0.title.localizedCaseInsensitiveContains(needle)
                || $0.code.localizedCaseInsensitiveContains(needle)
        }
    }

    static func title(for code: String) -> String {
        if let exact = names[code] { return exact }
        // `astro-ph.GA` and the like: fall back to the group's name.
        if let dot = code.firstIndex(of: "."), let group = names[String(code[..<dot])] { return group }
        if let group = groupTitles[groupKey(code)] { return group }
        return code
    }

    /// The top-level archive a code belongs to — used for the tag colour, so
    /// everything from computer science reads as one family.
    static func groupKey(_ code: String) -> String {
        if let dot = code.firstIndex(of: ".") { return String(code[..<dot]) }
        return code
    }

    private static let groupTitles: [String: String] = [
        "cs": "Computer Science", "stat": "Statistics", "eess": "Electrical Engineering",
        "math": "Mathematics", "q-bio": "Quantitative Biology", "q-fin": "Quantitative Finance",
        "econ": "Economics", "physics": "Physics", "astro-ph": "Astrophysics",
        "cond-mat": "Condensed Matter", "quant-ph": "Quantum Physics",
        "hep-th": "High Energy Physics", "hep-ex": "High Energy Physics",
        "gr-qc": "Relativity", "nlin": "Nonlinear Sciences",
        // These five are queried by `allArchives` but had no entry, so their
        // papers showed a bare "hep-ph" where a field name belongs.
        "hep-ph": "High Energy Physics", "hep-lat": "High Energy Physics",
        "math-ph": "Mathematical Physics",
        "nucl-ex": "Nuclear Physics", "nucl-th": "Nuclear Physics",
    ]

    /// One vivid colour per archive.
    ///
    /// These are deliberately louder than the rest of the app. The subject
    /// covers use muted swatches because they fill a whole card; a field tag
    /// is sixty pixels wide and has to be picked out of a fast scroll, so it
    /// needs the saturation. Each one is light enough that near-black text on
    /// it clears the 4.5:1 contrast line.
    static func colorHex(for code: String) -> String {
        switch groupKey(code) {
        case "cs":        return "5AB2FF"   // electric blue
        case "stat":      return "B47CFF"   // violet
        case "eess":      return "3BE0A5"   // mint
        case "math":      return "FFB224"   // amber
        case "q-bio":     return "FF6FA5"   // hot pink
        case "q-fin":     return "FFD83D"   // yellow
        case "econ":      return "FF8A4C"   // orange
        case "physics", "astro-ph", "cond-mat", "quant-ph",
             "hep-th", "hep-ex", "hep-ph", "hep-lat", "math-ph",
             "nucl-ex", "nucl-th", "gr-qc":
                          return "2BD9D9"   // cyan
        default:          return "A8B4C4"   // slate
        }
    }
}

// MARK: - Talking to arXiv

enum ArxivError: LocalizedError {
    case badQuery
    case http(Int)
    case service(String)
    case empty

    var errorDescription: String? {
        switch self {
        case .badQuery:          return "That search couldn't be turned into a query."
        case .http(let code):    return "arXiv answered \(code). It may be busy — try again in a moment."
        case .service(let text): return text
        case .empty:             return "No papers came back for that."
        }
    }
}

enum ArxivClient {
    private static let endpoint = "https://export.arxiv.org/api/query"

    /// Every top-level archive arXiv publishes under.
    ///
    /// There is no "give me everything" operator — a query needs at least one
    /// term — so "All fields" is spelled out as every archive OR'd together.
    /// Listing them is what makes the chip honest: physics, biology, finance
    /// and economics are all in the feed, not just computer science.
    static let allArchives = [
        "cs", "math", "physics", "stat", "eess", "q-bio", "q-fin", "econ",
        "astro-ph", "cond-mat", "quant-ph", "gr-qc", "hep-ex", "hep-lat",
        "hep-ph", "hep-th", "math-ph", "nlin", "nucl-ex", "nucl-th",
    ]

    /// The newest papers in the chosen fields, newest first. No fields chosen
    /// means every archive.
    static func latest(fields: [String], limit: Int = 40, start: Int = 0) async throws -> [ResearchPaper] {
        let codes = fields.isEmpty ? allArchives : fields
        let query = codes.map { "cat:\($0)*" }.joined(separator: "+OR+")
        return try await run(searchQuery: query, sortBy: "submittedDate", limit: limit, start: start)
    }

    /// Free-text search across title, abstract and authors, best match first.
    static func search(_ text: String, fields: [String], limit: Int = 40, start: Int = 0) async throws -> [ResearchPaper] {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { throw ArxivError.badQuery }
        // Quote the phrase so "graph neural network" doesn't become three
        // unrelated OR terms, which is what arXiv does with bare words.
        // Percent-encode the phrase, and only the phrase: the `+OR+`, `cat:`
        // and `all:` around it are operators this code wrote, and encoding
        // those would turn the query into a literal string. Encoding only
        // spaces was not enough — a '#' in "C# compilers" starts a URL
        // fragment, so arXiv saw `all:"C` and never received sortBy at all.
        let cleaned = words.replacingOccurrences(of: "\"", with: "")
        let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_~"))
        guard let phrase = "\"\(cleaned)\"".addingPercentEncoding(withAllowedCharacters: unreserved)
        else { throw ArxivError.badQuery }
        var query = "all:\(phrase)"
        if !fields.isEmpty {
            let cats = fields.map { "cat:\($0)*" }.joined(separator: "+OR+")
            query = "(\(query))+AND+(\(cats))"
        }
        return try await run(searchQuery: query, sortBy: "relevance", limit: limit, start: start)
    }

    private static func run(searchQuery: String, sortBy: String,
                            limit: Int, start: Int) async throws -> [ResearchPaper] {
        // The query is assembled with `+` and `:` already meaning what arXiv
        // wants, so only the spaces inside quoted phrases need escaping —
        // percent-encoding the whole string would break the operators.
        // Field codes and operators only; the free-text phrase arrived encoded.
        let escaped = searchQuery.replacingOccurrences(of: " ", with: "%20")
        let string = "\(endpoint)?search_query=\(escaped)"
            + "&start=\(start)&max_results=\(limit)"
            + "&sortBy=\(sortBy)&sortOrder=descending"
        guard let url = URL(string: string) else { throw ArxivError.badQuery }

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        // arXiv asks callers to identify themselves; an anonymous flood is how
        // a public API without keys ends up needing one.
        request.setValue("LifeTracker/1.0 (student research reader)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw ArxivError.http(code) }

        let parsed = ArxivParser().parse(data)
        if let failure = parsed.serviceError { throw ArxivError.service(failure) }
        return parsed.papers
    }
}

// MARK: - OpenAlex
//
// arXiv is open access and fast, but it is preprints: no IEEE, no ACM, no
// Springer, and nothing from medicine, law or the humanities. OpenAlex indexes
// the published record instead — a couple of hundred million works, including
// every IEEE journal and conference — and it is free with no key, like arXiv.
//
// What it cannot do is hand over a paywalled PDF. For an IEEE paper OpenAlex
// gives the title, authors, venue, abstract and a link; the PDF arrives only
// when some version of the paper is open access, which `pdfURL` reflects. A
// row with no PDF says so rather than offering a button that would fail.

enum OpenAlexClient {
    private static let endpoint = "https://api.openalex.org/works"

    /// Repository links in OpenAlex are often plain `http`.
    ///
    /// App Transport Security blocks those for the app's own traffic, and it
    /// should: the one ATS exception this app carries is scoped to web views,
    /// for university portals that are still http-only. Relaxing it for
    /// URLSession to make a PDF download work would weaken every request the
    /// app makes, which is far too high a price.
    ///
    /// Practically every repository that answers on http also answers on
    /// https, so the link is upgraded instead. If a host genuinely does not,
    /// the download fails and the row offers its page — which the web view
    /// may open, because that exception does apply there.
    private static func secure(_ raw: String?) -> URL? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return nil }
        if text.hasPrefix("http://") {
            text = "https://" + text.dropFirst("http://".count)
        }
        return URL(string: text)
    }

    /// Newest first, within a window that ends today.
    ///
    /// The window is the whole point. OpenAlex holds records whose
    /// `publication_date` is years in the future — a publisher registering a
    /// DOI with a placeholder, a typo'd year — and they are rare enough to be
    /// invisible until you sort the corpus by date descending, at which point
    /// they are the entire first page. A feed of papers "published" in 2050
    /// was exactly that.
    ///
    /// `has_abstract` and `is_paratext:false` strip the editorials, errata and
    /// tables-of-contents that otherwise crowd a date sort.
    static func latest(limit: Int = 25, page: Int = 1) async throws -> [ResearchPaper] {
        let today = dayFormatter.string(from: .now)
        let from = dayFormatter.string(from: Date().addingTimeInterval(-60 * 86_400))
        return try await run(["filter": "has_abstract:true,is_paratext:false,type:article,"
                                        + "from_publication_date:\(from),to_publication_date:\(today)",
                              "sort": "publication_date:desc"], limit: limit, page: page)
    }

    static func search(_ text: String, limit: Int = 25, page: Int = 1) async throws -> [ResearchPaper] {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { throw ArxivError.badQuery }
        let today = dayFormatter.string(from: .now)
        return try await run(["search": words,
                              "filter": "has_abstract:true,is_paratext:false,"
                                        + "to_publication_date:\(today)"],
                             limit: limit, page: page)
    }

    private static func run(_ parameters: [String: String],
                            limit: Int, page: Int) async throws -> [ResearchPaper] {
        var components = URLComponents(string: endpoint)
        var items = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
        items.append(URLQueryItem(name: "per-page", value: String(limit)))
        items.append(URLQueryItem(name: "page", value: String(page)))
        // `URLComponents` percent-encodes the values for us, which matters
        // here: a search for "C# compilers" would otherwise truncate at the #.
        components?.queryItems = items
        guard let url = components?.url else { throw ArxivError.badQuery }

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        // OpenAlex asks callers to identify themselves. It offers a faster
        // "polite pool" in exchange for an email address — not taken, because
        // that would mean sending the user's address to a service they never
        // signed up to.
        request.setValue("LifeTracker/1.0 (student research reader)",
                         forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw ArxivError.http(code) }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ArxivError.service("OpenAlex sent something this app couldn't read.")
        }
        if let message = root["error"] as? String { throw ArxivError.service(message) }
        let results = root["results"] as? [[String: Any]] ?? []
        return results.compactMap(paper(from:))
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .iso8601)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func paper(from row: [String: Any]) -> ResearchPaper? {
        guard let rawID = row["id"] as? String,
              let title = (row["display_name"] as? String) ?? (row["title"] as? String),
              !title.isEmpty else { return nil }
        // "https://openalex.org/W2741809807" → "W2741809807"
        let id = rawID.components(separatedBy: "/").last ?? rawID

        let authors = (row["authorships"] as? [[String: Any]] ?? []).compactMap {
            ($0["author"] as? [String: Any])?["display_name"] as? String
        }

        let primary = row["primary_location"] as? [String: Any]
        let venue = (primary?["source"] as? [String: Any])?["display_name"] as? String

        // A PDF only if some version of it is genuinely open access.
        let access = row["open_access"] as? [String: Any]
        let best = row["best_oa_location"] as? [String: Any]
        // Only a field that actually promises a PDF. `oa_url` sits one level
        // up and is usually the repository's landing page — an HTML page that
        // answers 200, which is why a download button fed by it fetched a web
        // page and saved it as .pdf. A landing page is a link, not a file.
        let pdfString = (best?["pdf_url"] as? String)
            ?? (primary?["pdf_url"] as? String)

        let doi = (row["doi"] as? String)?
            .replacingOccurrences(of: "https://doi.org/", with: "")

        // Landing page: the publisher's, else the DOI, else OpenAlex itself.
        let landing = (primary?["landing_page_url"] as? String)
            ?? (best?["landing_page_url"] as? String)
            ?? (access?["oa_url"] as? String)
            ?? (row["doi"] as? String)
            ?? rawID

        let topic = row["primary_topic"] as? [String: Any]
        let field = (topic?["field"] as? [String: Any])?["display_name"] as? String
        let subfield = (topic?["subfield"] as? [String: Any])?["display_name"] as? String
        let tag = subfield ?? field ?? (topic?["display_name"] as? String) ?? "Research"
        var categories = [tag]
        if let field, field != tag { categories.append(field) }

        let date = (row["publication_date"] as? String).flatMap(dayFormatter.date(from:))
            ?? (row["publication_year"] as? Int).flatMap {
                dayFormatter.date(from: "\($0)-01-01")
            }
            ?? Date.distantPast
        // One day of slack for timezone edges and "online first" records;
        // anything beyond that is bad data, not a paper from the future.
        guard date < Date().addingTimeInterval(86_400) else { return nil }

        return ResearchPaper(
            id: id,
            source: .openAlex,
            title: title,
            authors: authors,
            summary: abstract(from: row["abstract_inverted_index"]),
            published: date,
            updated: date,
            primaryCategory: tag,
            categories: categories,
            pdfURL: secure(pdfString),
            pageURL: secure(landing),
            comment: nil,
            journalRef: venue,
            doi: doi)
    }

    /// Rebuild the abstract from OpenAlex's inverted index.
    ///
    /// They do not ship abstracts as text. They ship
    /// `{"Robotic": [0], "harvesting": [1], "the": [4, 17, 29], …}` — every
    /// word with the positions it occupies — because a word-position map is
    /// not a reproduction of the abstract and sidesteps the publishers'
    /// copyright in it. Inverting it back is on us, and a word can appear at
    /// many positions, so this walks every position of every word rather than
    /// sorting the keys.
    private static func abstract(from raw: Any?) -> String {
        guard let index = raw as? [String: [Int]], !index.isEmpty else { return "" }
        var highest = 0
        for positions in index.values {
            for position in positions where position > highest { highest = position }
        }
        // Defensive: a corrupt index could claim position 2 billion.
        guard highest < 20_000 else { return "" }
        var words = [String](repeating: "", count: highest + 1)
        for (word, positions) in index {
            for position in positions where position >= 0 && position <= highest {
                words[position] = word
            }
        }
        return words.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

// MARK: - Atom, by hand

/// arXiv answers in Atom XML. `XMLParser` is in Foundation, so this needs no
/// package — which keeps the "nothing from outside Apple" promise intact.
private final class ArxivParser: NSObject, XMLParserDelegate {
    private var papers: [ResearchPaper] = []
    private var serviceError: String?

    private var inEntry = false
    private var inAuthor = false
    private var text = ""

    private var id = ""
    private var title = ""
    private var summary = ""
    private var published = Date.distantPast
    private var updated = Date.distantPast
    private var authors: [String] = []
    private var primary = ""
    private var categories: [String] = []
    private var pdf: URL?
    private var page: URL?
    private var comment: String?
    private var journalRef: String?
    private var doi: String?

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    func parse(_ data: Data) -> (papers: [ResearchPaper], serviceError: String?) {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return (papers, serviceError)
    }

    func parser(_ parser: XMLParser, didStartElement element: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes attrs: [String: String] = [:]) {
        text = ""
        switch element {
        case "entry":
            inEntry = true
            id = ""; title = ""; summary = ""; authors = []; primary = ""
            categories = []; pdf = nil; page = nil
            comment = nil; journalRef = nil; doi = nil
            published = .distantPast; updated = .distantPast
        case "author":
            inAuthor = true
        case "link" where inEntry:
            guard let href = attrs["href"], let url = URL(string: href) else { break }
            if attrs["title"] == "pdf" || attrs["type"] == "application/pdf" { pdf = url }
            else if attrs["rel"] == "alternate" { page = url }
        case "arxiv:primary_category" where inEntry:
            primary = attrs["term"] ?? ""
        case "category" where inEntry:
            if let term = attrs["term"], !categories.contains(term) { categories.append(term) }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement element: String,
                namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch element {
        case "name" where inAuthor:
            if !value.isEmpty { authors.append(value) }
        case "author":
            inAuthor = false
        case "id" where inEntry:
            // "http://arxiv.org/abs/2401.12345v1" → "2401.12345v1"
            id = value.components(separatedBy: "/abs/").last ?? value
        case "title" where inEntry:
            title = Self.flatten(value)
        case "summary":
            summary = Self.flatten(value)
        case "published":
            published = Self.iso.date(from: value) ?? .distantPast
        case "updated" where inEntry:
            updated = Self.iso.date(from: value) ?? .distantPast
        case "arxiv:comment":
            comment = value.isEmpty ? nil : value
        case "arxiv:journal_ref":
            journalRef = value.isEmpty ? nil : value
        case "arxiv:doi":
            doi = value.isEmpty ? nil : value
        case "entry":
            inEntry = false
            // arXiv reports a bad query as a single entry titled "Error"
            // rather than as an HTTP status, so this is the only place a
            // malformed search surfaces.
            // arXiv's error entry carries an id of
            // `http://arxiv.org/api/errors#…`, which has no `/abs/`, so `id`
            // is still a full URL. Testing the title alone would let a real
            // paper called "Error" discard the entire page of results.
            if title == "Error", id.hasPrefix("http") {
                serviceError = summary.isEmpty ? "arXiv rejected that search." : summary
            } else if !id.isEmpty, !title.isEmpty {
                let cats = primary.isEmpty ? categories
                    : [primary] + categories.filter { $0 != primary }
                papers.append(ResearchPaper(
                    id: id, source: .arxiv, title: title, authors: authors, summary: summary,
                    published: published, updated: updated,
                    primaryCategory: primary.isEmpty ? (categories.first ?? "") : primary,
                    categories: cats,
                    pdfURL: pdf ?? URL(string: "https://arxiv.org/pdf/\(id)"),
                    pageURL: page ?? URL(string: "https://arxiv.org/abs/\(id)"),
                    comment: comment, journalRef: journalRef, doi: doi))
            }
        default:
            break
        }
        text = ""
    }

    /// Atom wraps titles and abstracts at whatever column it likes, so a title
    /// arrives with newlines and runs of spaces inside it.
    private static func flatten(_ string: String) -> String {
        string.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

// MARK: - What the page is showing

/// Isolation note: the methods are `@MainActor`, not the class. Every other
/// singleton here (LifeAI, AIIndex, VoiceSettings) is built that way, and a
/// view holding `@ObservedObject private var feed = ResearchFeed.shared`
/// reads that static from a non-isolated context — which a main-actor class
/// would complain about.
final class ResearchFeed: ObservableObject {
    static let shared = ResearchFeed()

    @Published private(set) var papers: [ResearchPaper] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingMore = false
    @Published var error: String?
    /// Empty = the default feed. Chips write into this.
    @Published var fields: [String] = []
    @Published var query: String = ""

    /// False once a page comes back short, so the list stops asking.
    @Published private(set) var canLoadMore = true

    /// How many papers in the current feed were published after the newest one
    /// the last visit saw, and the cutoff used to decide. Refresh is only
    /// worth pressing if it can tell you whether anything changed.
    @Published private(set) var newCount = 0
    /// What the NEW badges compare against: the high-water mark as it stood
    /// *before* the current load. Kept separate from the stored mark so the
    /// papers a refresh just found stay badged while you read them, instead of
    /// un-badging the instant they arrive.
    @Published private(set) var badgeCutoff: Date = .distantPast
    /// The newest publication date this app has seen, persisted.
    private var seenMark: Date = .distantPast
    /// Set after a refresh that found nothing new, so the page can say so
    /// instead of looking identical and leaving you wondering.
    @Published private(set) var checkedAndUnchanged = false

    private var loaded = false
    private var openAlexPage = 1
    private let pageSize = 40
    private static let seenKey = "research.newestSeen"

    private init() {
        papers = Self.cached()
        // `double(forKey:)` answers 0 for a key that was never written, and
        // 1970 is comfortably after `.distantPast` — which would mark every
        // paper NEW on the very first visit, before you had looked at all.
        let stored = (UserDefaults.standard.object(forKey: Self.seenKey) as? Double)
            .map(Date.init(timeIntervalSince1970:)) ?? .distantPast
        // Self-heal. A single bad record dated 2050 used to be written here as
        // the high-water mark, after which nothing could ever be newer — so
        // the page said "no new papers" forever and the refresh button looked
        // broken. A mark in the future is not a mark; start over.
        seenMark = stored > Date() ? .distantPast : stored
        badgeCutoff = seenMark
    }

    func isNew(_ paper: ResearchPaper) -> Bool {
        badgeCutoff > .distantPast && paper.published > badgeCutoff
    }

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Called when the page appears; does nothing on later visits so coming
    /// back from a paper doesn't refetch.
    @MainActor
    func loadIfNeeded() async {
        guard !loaded else { return }
        await reload()
    }

    @MainActor
    func reload() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        openAlexPage = 1
        defer { isLoading = false }
        do {
            let found = try await fetch(offset: 0, openAlexPage: 1)
            // Count what is new before replacing the list, then move the
            // high-water mark. The badge on each row keeps using the OLD mark
            // for the rest of the session, so the papers stay flagged while
            // you read them rather than un-flagging the moment they load.
            if !isSearching {
                // Never remember a date later than now, however the feed got
                // one — that is what made this stick.
                let newest = found.map(\.published).filter { $0 <= Date() }.max() ?? .distantPast
                newCount = found.filter { $0.published > seenMark }.count
                checkedAndUnchanged = loaded && newCount == 0
                // Badge against where we were before this load…
                badgeCutoff = seenMark
                // …then actually move the mark. Writing only to UserDefaults
                // and leaving the in-memory value behind is what made the
                // banner report the same "40 new" on every refresh forever.
                if newest > seenMark {
                    seenMark = newest
                    UserDefaults.standard.set(newest.timeIntervalSince1970, forKey: Self.seenKey)
                }
            } else {
                newCount = 0
                checkedAndUnchanged = false
            }
            papers = found
            canLoadMore = found.count >= pageSize
            loaded = true
            if !isSearching, fields.isEmpty { Self.cache(found) }
            if found.isEmpty { error = ArxivError.empty.errorDescription }
        } catch {
            // Navigating away cancels the `.task`, and a cancellation is not a
            // failure to report — the feed is a singleton, so the message would
            // outlive the view and greet you on the next visit.
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            // Otherwise keep whatever is on screen. A feed that empties itself
            // because the wifi dropped is worse than a stale one with a line of
            // explanation above it.
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    @MainActor
    func loadMore() async {
        guard !isLoading, !isLoadingMore, canLoadMore, !papers.isEmpty else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let arxivSoFar = papers.filter { $0.source == .arxiv }.count
            let next = try await fetch(offset: arxivSoFar, openAlexPage: openAlexPage + 1)
            openAlexPage += 1
            let known = Set(papers.map(\.dedupeKey))
            papers += next.filter { !known.contains($0.dedupeKey) }
            canLoadMore = !next.isEmpty
        } catch {
            canLoadMore = false
        }
    }

    /// Ask both sources at once and fold the answers together.
    ///
    /// arXiv and OpenAlex overlap heavily — most arXiv preprints eventually
    /// appear in OpenAlex with a publisher attached — so the same paper would
    /// otherwise show twice. `dedupeKey` collapses them, and arXiv wins the
    /// tie because it is the copy with a PDF you can actually download.
    ///
    /// They are fetched concurrently and neither is allowed to sink the page:
    /// if OpenAlex is down you still get arXiv, and the other way round. Only
    /// both failing is an error.
    @MainActor
    private func fetch(offset: Int, openAlexPage: Int) async throws -> [ResearchPaper] {
        let searching = isSearching
        let text = query
        let chosen = fields
        let half = max(pageSize / 2, 10)

        async let arxiv: [ResearchPaper] = searching
            ? ArxivClient.search(text, fields: chosen, limit: half, start: offset)
            : ArxivClient.latest(fields: chosen, limit: half, start: offset)
        // A field filter is arXiv's own taxonomy, so narrowing by one means
        // the question is "what's new in this arXiv category" — OpenAlex has
        // nothing to add to that and its date sort would swamp the answer.
        async let openAlex: [ResearchPaper] = (chosen.isEmpty
            ? (searching ? OpenAlexClient.search(text, limit: half, page: openAlexPage)
                         : OpenAlexClient.latest(limit: half, page: openAlexPage))
            : [])

        var failures: [Error] = []
        var fromArxiv: [ResearchPaper] = []
        var fromOpenAlex: [ResearchPaper] = []
        do { fromArxiv = try await arxiv } catch { failures.append(error) }
        do { fromOpenAlex = try await openAlex } catch { failures.append(error) }

        if fromArxiv.isEmpty, fromOpenAlex.isEmpty, let first = failures.first { throw first }

        var seen = Set<String>()
        var merged: [ResearchPaper] = []
        for paper in fromArxiv + fromOpenAlex where seen.insert(paper.dedupeKey).inserted {
            merged.append(paper)
        }
        // Newest first when browsing; when searching, each source already
        // ranked its own results, so interleaving them keeps both opinions
        // rather than letting a date sort scramble the relevance.
        return searching ? merged : merged.sorted { $0.published > $1.published }
    }

    @MainActor
    func toggle(_ code: String) {
        if let index = fields.firstIndex(of: code) { fields.remove(at: index) } else { fields.append(code) }
        Task { await reload() }
    }

    @MainActor
    func clearSearch() {
        query = ""
        Task { await reload() }
    }

    // MARK: A copy on disk
    //
    // So the page opens with something in it rather than a spinner, and still
    // shows the last feed on a train with no signal.

    private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("research-feed.json")
    }

    private static func cache(_ papers: [ResearchPaper]) {
        let rows = papers.prefix(40).map { paper -> [String: Any] in
            ["id": paper.id, "source": paper.source.rawValue,
             "title": paper.title, "authors": paper.authors,
             "summary": paper.summary,
             "published": paper.published.timeIntervalSince1970,
             "updated": paper.updated.timeIntervalSince1970,
             "primary": paper.primaryCategory, "categories": paper.categories,
             "pdf": paper.pdfURL?.absoluteString ?? "",
             "page": paper.pageURL?.absoluteString ?? "",
             "venue": paper.journalRef ?? "", "doi": paper.doi ?? ""]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rows) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }

    private static func cached() -> [ResearchPaper] {
        guard let data = try? Data(contentsOf: cacheURL),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        else { return [] }
        return rows.compactMap { row in
            guard let id = row["id"] as? String, let title = row["title"] as? String else { return nil }
            return ResearchPaper(
                id: id,
                source: ResearchPaper.Source(rawValue: row["source"] as? String ?? "") ?? .arxiv,
                title: title,
                authors: row["authors"] as? [String] ?? [],
                summary: row["summary"] as? String ?? "",
                published: Date(timeIntervalSince1970: row["published"] as? Double ?? 0),
                updated: Date(timeIntervalSince1970: row["updated"] as? Double ?? 0),
                primaryCategory: row["primary"] as? String ?? "",
                categories: row["categories"] as? [String] ?? [],
                pdfURL: URL(string: row["pdf"] as? String ?? ""),
                pageURL: URL(string: row["page"] as? String ?? ""),
                comment: nil,
                journalRef: (row["venue"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                doi: (row["doi"] as? String).flatMap { $0.isEmpty ? nil : $0 })
        }
    }
}
