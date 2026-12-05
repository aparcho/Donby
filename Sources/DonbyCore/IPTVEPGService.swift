import Foundation

public struct IPTVEPGProgram: Identifiable, Hashable, Sendable {
    public let id: String
    public let channelId: String
    public let title: String
    public let start: Date
    public let stop: Date

    public init(channelId: String, title: String, start: Date, stop: Date) {
        self.id = "\(channelId)|\(Int(start.timeIntervalSince1970))|\(title)"
        self.channelId = channelId
        self.title = title
        self.start = start
        self.stop = stop
    }

    public func isLive(at date: Date = Date()) -> Bool {
        date >= start && date < stop
    }

    public func progress(at date: Date = Date()) -> Double {
        let total = stop.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(1.0, max(0.0, date.timeIntervalSince(start) / total))
    }

    public var timeRangeText: String {
        "\(Self.hhmm(start)) - \(Self.hhmm(stop))"
    }

    private static func hhmm(_ date: Date) -> String {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        let h = comps.hour ?? 0
        let m = comps.minute ?? 0
        return String(format: "%02d:%02d", h, m)
    }
}

public enum IPTVEPGParser {
    /// Fast parser for XMLTV timestamp format: `yyyyMMddHHmmss [+/-HHmm]` (e.g. `20261205190000 +0800`).
    public static func parseXMLTVDate(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let bytes = Array(s.utf8)
        guard bytes.count >= 14 else { return nil }

        func digit(_ idx: Int) -> Int? {
            let b = bytes[idx]
            guard b >= 48 && b <= 57 else { return nil }
            return Int(b - 48)
        }
        func int4(_ i: Int) -> Int? {
            guard let a = digit(i), let b = digit(i + 1), let c = digit(i + 2), let d = digit(i + 3) else { return nil }
            return a * 1000 + b * 100 + c * 10 + d
        }
        func int2(_ i: Int) -> Int? {
            guard let a = digit(i), let b = digit(i + 1) else { return nil }
            return a * 10 + b
        }

        guard let year = int4(0),
              let month = int2(4),
              let day = int2(6),
              let hour = int2(8),
              let minute = int2(10),
              let second = int2(12) else {
            return nil
        }

        var tzOffsetSeconds = TimeZone.current.secondsFromGMT()
        var idx = 14
        while idx < bytes.count && bytes[idx] == 32 { idx += 1 }
        if idx + 4 < bytes.count && (bytes[idx] == 43 || bytes[idx] == 45) {
            let sign = bytes[idx] == 43 ? 1 : -1
            if let tzH = int2(idx + 1), let tzM = int2(idx + 3) {
                tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
            }
        }

        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone(secondsFromGMT: tzOffsetSeconds)
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return comps.date
    }

    public static func normalizeKey(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
    }

    /// Parses XMLTV data into a dictionary keyed by normalized channel id / display-name.
    /// When `referenceDate` is non-nil, prunes programmes outside `[referenceDate - 12h, referenceDate + 48h]`.
    public static func parse(data: Data, referenceDate: Date? = Date()) -> [String: [IPTVEPGProgram]] {
        let minDate = referenceDate?.addingTimeInterval(-12 * 3600)
        let maxDate = referenceDate?.addingTimeInterval(48 * 3600)
        let delegate = XMLTVParserDelegate(minDate: minDate, maxDate: maxDate)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()

        var result: [String: [IPTVEPGProgram]] = [:]
        for (rawId, list) in delegate.programsByChannelId {
            let sorted = list.sorted { $0.start < $1.start }
            let primaryKey = normalizeKey(rawId)
            if !primaryKey.isEmpty {
                result[primaryKey] = sorted
            }
            if let aliases = delegate.channelAliases[rawId] {
                for alias in aliases {
                    let aliasKey = normalizeKey(alias)
                    if !aliasKey.isEmpty && result[aliasKey] == nil {
                        result[aliasKey] = sorted
                    }
                }
            }
        }
        return result
    }
}

private final class XMLTVParserDelegate: NSObject, XMLParserDelegate {
    let minDate: Date?
    let maxDate: Date?

    var programsByChannelId: [String: [IPTVEPGProgram]] = [:]
    var channelAliases: [String: [String]] = [:]

    private var currentChannelId: String? = nil
    private var inDisplayName = false
    private var currentDisplayName = ""

    private var activeProgChannel: String? = nil
    private var activeProgStart: Date? = nil
    private var activeProgStop: Date? = nil
    private var inTitle = false
    private var currentTitle = ""

    init(minDate: Date?, maxDate: Date?) {
        self.minDate = minDate
        self.maxDate = maxDate
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch elementName {
        case "channel":
            currentChannelId = attributeDict["id"]
        case "display-name":
            if currentChannelId != nil {
                inDisplayName = true
                currentDisplayName = ""
            }
        case "programme":
            guard let ch = attributeDict["channel"],
                  let startRaw = attributeDict["start"],
                  let stopRaw = attributeDict["stop"],
                  let start = IPTVEPGParser.parseXMLTVDate(startRaw),
                  let stop = IPTVEPGParser.parseXMLTVDate(stopRaw),
                  stop > start else {
                activeProgChannel = nil
                return
            }
            if let minDate, stop < minDate {
                activeProgChannel = nil
                return
            }
            if let maxDate, start > maxDate {
                activeProgChannel = nil
                return
            }
            activeProgChannel = ch
            activeProgStart = start
            activeProgStop = stop
            currentTitle = ""
        case "title":
            if activeProgChannel != nil {
                inTitle = true
                currentTitle = ""
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inTitle {
            currentTitle += string
        } else if inDisplayName {
            currentDisplayName += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        switch elementName {
        case "display-name":
            if inDisplayName, let cid = currentChannelId {
                let alias = currentDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !alias.isEmpty {
                    channelAliases[cid, default: []].append(alias)
                }
            }
            inDisplayName = false
        case "channel":
            currentChannelId = nil
        case "title":
            inTitle = false
        case "programme":
            if let ch = activeProgChannel, let start = activeProgStart, let stop = activeProgStop {
                let title = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    programsByChannelId[ch, default: []].append(
                        IPTVEPGProgram(channelId: ch, title: title, start: start, stop: stop)
                    )
                }
            }
            activeProgChannel = nil
            activeProgStart = nil
            activeProgStop = nil
            inTitle = false
        default:
            break
        }
    }
}

@MainActor
public final class IPTVEPGStore: ObservableObject {
    public static let shared = IPTVEPGStore()

    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var loadedChannelCount: Int = 0
    @Published public private(set) var lastUpdatedAt: Date? = nil
    @Published public private(set) var nowTick: Date = Date()

    private var programsByNormalizedKey: [String: [IPTVEPGProgram]] = [:]
    private var loadedSourceURL: String = ""
    private var fetchTask: Task<Void, Never>? = nil
    private var tickTimer: Timer? = nil

    private init() {
        tickTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.nowTick = Date()
            }
        }
    }

    public func loadIfNeeded(urlString: String, force: Bool = false) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return
        }
        if !force,
           loadedSourceURL == trimmed,
           let last = lastUpdatedAt,
           Date().timeIntervalSince(last) < 1800,
           !programsByNormalizedKey.isEmpty {
            return
        }

        fetchTask?.cancel()
        isLoading = true
        fetchTask = Task {
            defer { isLoading = false }
            do {
                var req = URLRequest(url: url)
                req.timeoutInterval = 25
                req.cachePolicy = .reloadIgnoringLocalCacheData
                let (data, response) = try await URLSession.shared.data(for: req)
                guard !Task.isCancelled else { return }
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    return
                }
                let parsed = await Task.detached(priority: .utility) {
                    IPTVEPGParser.parse(data: data, referenceDate: Date())
                }.value
                guard !Task.isCancelled else { return }
                self.programsByNormalizedKey = parsed
                self.loadedSourceURL = trimmed
                self.loadedChannelCount = parsed.count
                self.lastUpdatedAt = Date()
                self.nowTick = Date()
            } catch {
                // Silent fallback: EPG is best-effort enhancement and never blocks playback
            }
        }
    }

    public func programs(for channel: IPTVChannelItem) -> [IPTVEPGProgram] {
        if let tvgId = channel.tvgId, !tvgId.isEmpty {
            let key = IPTVEPGParser.normalizeKey(tvgId)
            if let hit = programsByNormalizedKey[key], !hit.isEmpty {
                return hit
            }
        }
        let nameKey = IPTVEPGParser.normalizeKey(channel.name)
        if let hit = programsByNormalizedKey[nameKey], !hit.isEmpty {
            return hit
        }
        return []
    }

    public func currentProgram(for channel: IPTVChannelItem, at date: Date? = nil) -> IPTVEPGProgram? {
        let now = date ?? nowTick
        let list = programs(for: channel)
        guard !list.isEmpty else { return nil }
        return list.first { $0.isLive(at: now) }
    }

    public func nextProgram(for channel: IPTVChannelItem, at date: Date? = nil) -> IPTVEPGProgram? {
        let now = date ?? nowTick
        let list = programs(for: channel)
        guard !list.isEmpty else { return nil }
        return list.first { $0.start >= now }
    }
}
