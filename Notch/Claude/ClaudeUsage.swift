import Charts
import Foundation
import Observation
import SwiftUI

/// Consommation de Claude Code (tokens), calculée à partir des transcriptions
/// (`~/.claude/projects/**/*.jsonl`) : rien n'est demandé en ligne.
///
/// Les fichiers sont lus de façon incrémentale : seules les lignes ajoutées depuis la
/// dernière lecture sont analysées. Chaque réponse n'est comptée qu'une fois (une même
/// réponse est écrite sur plusieurs lignes).
@Observable
@MainActor
final class ClaudeUsage {
    struct Totals: Equatable, Sendable {
        var input = 0
        var output = 0
        var cacheWrite = 0
        var cacheRead = 0

        var total: Int { input + output + cacheWrite + cacheRead }

        static func + (lhs: Totals, rhs: Totals) -> Totals {
            Totals(
                input: lhs.input + rhs.input, output: lhs.output + rhs.output,
                cacheWrite: lhs.cacheWrite + rhs.cacheWrite, cacheRead: lhs.cacheRead + rhs.cacheRead)
        }
    }

    /// Consommation d'une journée, en tout, par projet et par modèle.
    struct Day: Sendable {
        var totals = Totals()
        var byProject: [String: Totals] = [:]
        var byModel: [String: Totals] = [:]

        mutating func add(_ usage: Totals, project: String, model: String?) {
            totals = totals + usage
            byProject[project] = (byProject[project] ?? Totals()) + usage
            if let model { byModel[model] = (byModel[model] ?? Totals()) + usage }
        }
    }

    private(set) var today = Totals()
    private(set) var week = Totals()
    /// Sur 7 jours, les plus gros consommateurs d'abord.
    private(set) var weekByProject: [(name: String, totals: Totals)] = []
    private(set) var weekByModel: [(name: String, totals: Totals)] = []
    /// Sur 30 jours : total, plus gros projets, et consommation de chaque jour (du plus ancien
    /// à aujourd'hui, jours vides compris).
    private(set) var month = Totals()
    private(set) var monthByProject: [(name: String, totals: Totals)] = []
    private(set) var history: [DayPoint] = []
    private(set) var isLoaded = false
    /// Tokens consommés par session, par chemin de sa transcription (sessions des 31 derniers jours).
    private(set) var sessionTotals: [String: Totals] = [:]

    /// Une journée de l'historique : tokens par projet.
    struct DayPoint: Identifiable, Equatable, Sendable {
        let date: Date
        let byProject: [String: Int]
        var id: Date { date }
        var total: Int { byProject.values.reduce(0, +) }
    }

    /// Jours de l'historique affiché.
    nonisolated static let historyDays = 30

    @ObservationIgnored private let scanner = Scanner()
    @ObservationIgnored private var isRefreshing = false

    /// Relit les transcriptions (les nouvelles lignes seulement).
    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            let (days, files) = await scanner.scan()
            sessionTotals = files
            let calendar = Calendar.current
            let startOfToday = calendar.startOfDay(for: Date())
            let weekStart = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
            let lastWeek = days.filter { $0.key >= weekStart }.values
            today = days[startOfToday]?.totals ?? Totals()
            week = lastWeek.map(\.totals).reduce(Totals(), +)
            weekByProject = Self.ranked(lastWeek.map(\.byProject))
            weekByModel = Self.ranked(lastWeek.map(\.byModel))
            let monthStart = calendar.date(byAdding: .day, value: -(Self.historyDays - 1), to: startOfToday) ?? startOfToday
            let lastMonth = days.filter { $0.key >= monthStart }.values
            month = lastMonth.map(\.totals).reduce(Totals(), +)
            monthByProject = Self.ranked(lastMonth.map(\.byProject))
            history = Self.history(days, endingOn: startOfToday, calendar: calendar)
            isLoaded = true
            isRefreshing = false
        }
    }

    /// « 12,3 M », « 845 k ».
    nonisolated static func format(_ tokens: Int) -> String {
        switch tokens {
        // Virgule ou point décimal selon la langue du Mac.
        case 1_000_000...: return String(format: "%.1f M", locale: .current, Double(tokens) / 1_000_000)
        case 1_000...: return "\(tokens / 1_000) k"
        default: return "\(tokens)"
        }
    }

    /// Additionne les répartitions de plusieurs jours, la plus grosse part d'abord.
    nonisolated static func ranked(_ parts: [[String: Totals]]) -> [(name: String, totals: Totals)] {
        let merged = parts.reduce(into: [String: Totals]()) { result, part in
            result.merge(part, uniquingKeysWith: +)
        }
        return merged.map { (name: $0.key, totals: $0.value) }.sorted { $0.totals.total > $1.totals.total }
    }

    /// Les `historyDays` derniers jours jusqu'à `today`, jours sans activité compris.
    nonisolated static func history(_ days: [Date: Day], endingOn today: Date, calendar: Calendar) -> [DayPoint] {
        (0..<historyDays).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let projects = days[date]?.byProject.mapValues(\.total) ?? [:]
            return DayPoint(date: date, byProject: projects)
        }
    }

    /// « claude-opus-4-5-20251101 » → « Opus 4.5 » ; `nil` pour les réponses sans modèle réel.
    nonisolated static func modelName(_ id: String?) -> String? {
        guard var id, !id.isEmpty, !id.hasPrefix("<") else { return nil }
        if id.hasPrefix("claude-") { id.removeFirst("claude-".count) }
        // Date de version en fin d'identifiant.
        var parts = id.split(separator: "-").map(String.init)
        if let last = parts.last, last.count == 8, Int(last) != nil { parts.removeLast() }
        // « opus-4-5 » comme « 3-5-sonnet » (anciens identifiants) : la famille, puis la version.
        guard let family = parts.first(where: { Int($0) == nil }) else { return nil }
        let version = parts.filter { Int($0) != nil }.joined(separator: ".")
        return family.prefix(1).uppercased() + family.dropFirst() + (version.isEmpty ? "" : " \(version)")
    }

    // MARK: - Lecture

    /// Donne à `body` les lignes complètes du fichier à partir de `offset`, par morceaux (une
    /// transcription peut peser des centaines de mégaoctets) ; renvoie le nombre d'octets lus.
    nonisolated static func readLines(
        of url: URL, from offset: UInt64 = 0, chunkSize: Int = 8 << 20, _ body: (Data) -> Void
    ) -> UInt64 {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? handle.close() }
        try? handle.seek(toOffset: offset)
        var consumed: UInt64 = 0
        var pending = Data()
        var hasMore = true
        while hasMore {
            autoreleasepool {
                guard let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty else {
                    hasMore = false
                    return
                }
                pending.append(chunk)
                guard let lastNewline = chunk.lastIndex(of: UInt8(ascii: "\n")) else { return }
                let rest = chunk.distance(from: lastNewline, to: chunk.endIndex) - 1
                let complete = pending.dropLast(rest)
                body(complete)
                consumed += UInt64(complete.count)
                pending = Data(pending.suffix(rest))
            }
        }
        return consumed
    }

    /// Lecture des fichiers hors du fil principal, en gardant où on s'est arrêté dans chacun.
    private actor Scanner {
        private var offsets: [String: UInt64] = [:]
        /// Réponses déjà comptées, avec leur jour (oubliées avec les jours trop anciens).
        private var seenMessages: [String: Date] = [:]
        private var days: [Date: Day] = [:]
        /// Consommation par transcription (une par session).
        private var files: [String: Totals] = [:]
        private let isoFormatter: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()

        func scan() -> (days: [Date: Day], files: [String: Totals]) {
            let fm = FileManager.default
            let root = fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
            let since = Date().addingTimeInterval(-Double(ClaudeUsage.historyDays + 1) * 86_400)
            let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
            guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: keys) else { return (days, files) }

            var seenPaths: Set<String> = []
            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                    (values.contentModificationDate ?? .distantPast) >= since
                else { continue }
                seenPaths.insert(url.path)
                let size = UInt64(values.fileSize ?? 0)
                let offset = offsets[url.path] ?? 0
                guard size > offset else { continue }
                offsets[url.path] = offset + read(url, from: offset)
            }
            // On ne garde que le dernier mois.
            let oldest = Calendar.current.startOfDay(for: since)
            days = days.filter { $0.key >= oldest }
            seenMessages = seenMessages.filter { $0.value >= oldest }
            offsets = offsets.filter { seenPaths.contains($0.key) }
            files = files.filter { seenPaths.contains($0.key) }
            return (days, files)
        }

        /// Analyse les lignes complètes à partir de `offset` ; renvoie le nombre d'octets lus.
        /// Une dernière ligne en cours d'écriture est laissée pour la prochaine lecture.
        private func read(_ url: URL, from offset: UInt64) -> UInt64 {
            ClaudeUsage.readLines(of: url, from: offset) { count($0, from: url) }
        }

        /// Ajoute la consommation de lignes complètes.
        private func count(_ complete: Data, from url: URL) {
            let marker = Data("\"usage\"".utf8)
            for line in complete.split(separator: UInt8(ascii: "\n")) where line.range(of: marker) != nil {
                guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                    let message = entry["message"] as? [String: Any],
                    let usage = message["usage"] as? [String: Any],
                    let stamp = entry["timestamp"] as? String,
                    let date = isoFormatter.date(from: stamp)
                else { continue }
                // Une réponse est écrite sur plusieurs lignes : on ne la compte qu'une fois.
                let id = (message["id"] as? String ?? "") + (entry["requestId"] as? String ?? "")
                let day = Calendar.current.startOfDay(for: date)
                guard !id.isEmpty, seenMessages.updateValue(day, forKey: id) == nil else { continue }

                let totals = Totals(
                    input: usage["input_tokens"] as? Int ?? 0,
                    output: usage["output_tokens"] as? Int ?? 0,
                    cacheWrite: usage["cache_creation_input_tokens"] as? Int ?? 0,
                    cacheRead: usage["cache_read_input_tokens"] as? Int ?? 0)
                // Projet : le dossier de travail, sinon le dossier de la transcription.
                let project =
                    (entry["cwd"] as? String).map(ClaudeCodeSession.projectName(for:))
                    ?? url.deletingLastPathComponent().lastPathComponent
                days[day, default: Day()].add(totals, project: project, model: ClaudeUsage.modelName(message["model"] as? String))
                files[url.path] = (files[url.path] ?? Totals()) + totals
            }
        }
    }
}

/// Consommation de Claude Code en haut à droite de l'onglet Claude.
struct ClaudeUsageLabel: View {
    @Environment(ClaudeUsage.self) private var usage

    var body: some View {
        // Se raccourcit quand la place manque : jour et semaine, puis le jour seul, puis l'icône.
        ViewThatFits(in: .horizontal) {
            label(
                usage.isLoaded
                    ? String(localized: "\(ClaudeUsage.format(usage.today.total)) auj. · \(ClaudeUsage.format(usage.week.total)) 7 j")
                    : "…")
            label(usage.isLoaded ? String(localized: "\(ClaudeUsage.format(usage.today.total)) auj.") : "…")
            label(nil)
        }
        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
        .foregroundStyle(.primary.opacity(0.55))
        .padding(.horizontal, 6)
        .help(details)
        .onAppear { usage.refresh() }
        .task {
            // Mise à jour tant que l'onglet est affiché.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                usage.refresh()
            }
        }
    }

    private func label(_ text: String?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "chart.bar.fill")
                .font(.system(size: 9))
            if let text { Text(text).lineLimit(1) }
        }
        .fixedSize()
    }

    private var details: String {
        func line(_ title: String, _ totals: ClaudeUsage.Totals) -> String {
            let total = ClaudeUsage.format(totals.total)
            let written = ClaudeUsage.format(totals.output)
            let read = ClaudeUsage.format(totals.input + totals.cacheWrite)
            let cached = ClaudeUsage.format(totals.cacheRead)
            return String(localized: "\(title) : \(total) tokens — \(written) écrits, \(read) lus, \(cached) relus en cache")
        }
        func top(_ title: String, _ list: [(name: String, totals: ClaudeUsage.Totals)]) -> String? {
            let shown = list.prefix(5).filter { $0.totals.total > 0 }
            guard !shown.isEmpty, usage.week.total > 0 else { return nil }
            let lines = shown.map { item in
                let share = Int((Double(item.totals.total) / Double(usage.week.total) * 100).rounded())
                return "  \(item.name) : \(ClaudeUsage.format(item.totals.total)) (\(share) %)"
            }
            return ([title] + lines).joined(separator: "\n")
        }
        return [
            line(String(localized: "Aujourd'hui"), usage.today), line(String(localized: "7 derniers jours"), usage.week),
            top("\n" + String(localized: "Par projet (7 j)"), usage.weekByProject),
            top("\n" + String(localized: "Par modèle (7 j)"), usage.weekByModel),
        ].compactMap { $0 }.joined(separator: "\n")
    }
}

/// Consommation des 30 derniers jours, une barre par jour, empilée par projet (les trois plus
/// gros, puis le reste). Au survol, le détail du jour remplace le total du mois.
struct UsageHistoryChart: View {
    @Environment(ClaudeUsage.self) private var usage
    @State private var hovered: Date?

    private static let others = String(localized: "Autres")
    private static let palette: [Color] = [.claude, .blue, .teal, .gray.opacity(0.6)]

    private var projects: [String] {
        usage.monthByProject.prefix(3).filter { $0.totals.total > 0 }.map(\.name)
    }

    private struct Segment: Identifiable {
        let date: Date
        let project: String
        let tokens: Int
        var id: String { "\(date.timeIntervalSinceReferenceDate)-\(project)" }
    }

    private var segments: [Segment] {
        let top = projects
        return usage.history.flatMap { day -> [Segment] in
            var list = top.compactMap { name in day.byProject[name].map { Segment(date: day.date, project: name, tokens: $0) } }
            let rest = day.byProject.filter { !top.contains($0.key) }.values.reduce(0, +)
            if rest > 0 { list.append(Segment(date: day.date, project: Self.others, tokens: rest)) }
            return list
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(caption)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .contentTransition(.numericText())
            Chart(segments) { segment in
                BarMark(
                    x: .value("Jour", segment.date, unit: .day),
                    y: .value("Tokens", segment.tokens)
                )
                .foregroundStyle(by: .value("Projet", segment.project))
                .opacity(hovered == nil || Calendar.current.isDate(segment.date, inSameDayAs: hovered!) ? 1 : 0.35)
            }
            .chartForegroundStyleScale(domain: projects + [Self.others], range: Array(Self.palette.prefix(projects.count + 1)))
            .chartLegend(.hidden)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                guard let frame = proxy.plotFrame else { return }
                                let x = location.x - geometry[frame].origin.x
                                hovered = (proxy.value(atX: x) as Date?).map { Calendar.current.startOfDay(for: $0) }
                            case .ended:
                                hovered = nil
                            }
                        }
                }
            }
            .frame(height: 44)
            legend
        }
    }

    private var legend: some View {
        HStack(spacing: 8) {
            ForEach(Array((projects + [Self.others]).enumerated()), id: \.offset) { index, name in
                HStack(spacing: 3) {
                    Circle().fill(Self.palette[min(index, Self.palette.count - 1)]).frame(width: 5, height: 5)
                    Text(name).lineLimit(1).truncationMode(.tail)
                }
            }
        }
        .font(.system(size: 9))
        .foregroundStyle(.secondary)
    }

    private var caption: String {
        if let hovered, let day = usage.history.first(where: { Calendar.current.isDate($0.date, inSameDayAs: hovered) }) {
            let top = day.byProject.max { $0.value < $1.value }
            return hovered.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " · "
                + ClaudeUsage.format(day.total) + (top.map { " · \($0.key)" } ?? "")
        }
        let active = usage.history.filter { $0.total > 0 }
        let average = active.isEmpty ? 0 : usage.month.total / active.count
        return String(localized: "30 j : \(ClaudeUsage.format(usage.month.total)) · \(ClaudeUsage.format(average))/jour actif")
    }
}
