import SwiftUI
import AppKit
import DonbyCore
import DonbyKernelC

/// Viewport-driven, rate-limited latency prober & live frame snapshot extractor for IPTV channels.
/// Keeps concurrency strictly bounded (4 pings, 2 FFmpeg frame grabs) so NAS/server relays are never overloaded.
@MainActor
public final class IPTVChannelPreviewEngine: ObservableObject {
    public static let shared = IPTVChannelPreviewEngine()

    @Published public private(set) var latenciesMs: [String: Int] = [:]
    @Published public private(set) var snapshots: [String: NSImage] = [:]
    @AppStorage("donby.iptv.livePreviewEnabled") public var livePreviewEnabled: Bool = true

    private var probeTimestamps: [String: Date] = [:]
    private var snapshotOrder: [String] = []
    private var visibleURLs: Set<String> = []

    private var pingQueue: [String] = []
    private var activePings: Set<String> = []
    private let maxConcurrentPings = 4

    private var snapshotQueue: [String] = []
    private var activeSnapshots: Set<String> = []
    private let maxConcurrentSnapshots = 2
    private let maxCachedSnapshots = 120
    private let cacheTTL: TimeInterval = 300

    private static let browserUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private let probeSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3.5
        cfg.timeoutIntervalForResource = 4.0
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    private init() {}

    public func onChannelAppear(_ urlString: String) {
        visibleURLs.insert(urlString)
        let now = Date()
        if let last = probeTimestamps[urlString], now.timeIntervalSince(last) < cacheTTL {
            if livePreviewEnabled,
               let ms = latenciesMs[urlString], ms >= 0,
               snapshots[urlString] == nil {
                enqueueSnapshot(urlString)
            }
            return
        }
        enqueuePing(urlString)
    }

    public func onChannelDisappear(_ urlString: String) {
        visibleURLs.remove(urlString)
        pingQueue.removeAll { $0 == urlString }
        snapshotQueue.removeAll { $0 == urlString }
    }

    public func refreshAllVisible() {
        latenciesMs.removeAll()
        snapshots.removeAll()
        probeTimestamps.removeAll()
        snapshotOrder.removeAll()
        pingQueue.removeAll()
        snapshotQueue.removeAll()
        for url in visibleURLs {
            enqueuePing(url)
        }
    }

    public func toggleLivePreview(_ enabled: Bool) {
        livePreviewEnabled = enabled
        if enabled {
            for url in visibleURLs {
                if let ms = latenciesMs[url], ms >= 0, snapshots[url] == nil {
                    enqueueSnapshot(url)
                }
            }
        } else {
            snapshotQueue.removeAll()
        }
    }

    private func enqueuePing(_ urlString: String) {
        guard !activePings.contains(urlString), !pingQueue.contains(urlString) else { return }
        pingQueue.append(urlString)
        drainPingQueue()
    }

    private func drainPingQueue() {
        while activePings.count < maxConcurrentPings, !pingQueue.isEmpty {
            let next = pingQueue.removeFirst()
            guard visibleURLs.contains(next) else { continue }
            activePings.insert(next)
            Task { [weak self] in
                await self?.runPing(urlString: next)
            }
        }
    }

    private func runPing(urlString: String) async {
        defer {
            activePings.remove(urlString)
            drainPingQueue()
        }
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            latenciesMs[urlString] = -1
            probeTimestamps[urlString] = Date()
            return
        }

        let start = CFAbsoluteTimeGetCurrent()
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 3.5
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("bytes=0-1023", forHTTPHeaderField: "Range")

        do {
            let (bytes, response) = try await probeSession.bytes(for: req)
            let elapsedMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
            bytes.task.cancel()
            if let http = response as? HTTPURLResponse, (200...399).contains(http.statusCode) {
                latenciesMs[urlString] = elapsedMs
                probeTimestamps[urlString] = Date()
                if livePreviewEnabled && visibleURLs.contains(urlString) && snapshots[urlString] == nil {
                    enqueueSnapshot(urlString)
                }
            } else {
                latenciesMs[urlString] = -1
                probeTimestamps[urlString] = Date()
            }
        } catch {
            latenciesMs[urlString] = -1
            probeTimestamps[urlString] = Date()
        }
    }

    private func enqueueSnapshot(_ urlString: String) {
        guard livePreviewEnabled,
              snapshots[urlString] == nil,
              !activeSnapshots.contains(urlString),
              !snapshotQueue.contains(urlString) else { return }
        snapshotQueue.append(urlString)
        drainSnapshotQueue()
    }

    private func drainSnapshotQueue() {
        while activeSnapshots.count < maxConcurrentSnapshots, !snapshotQueue.isEmpty {
            let next = snapshotQueue.removeFirst()
            guard livePreviewEnabled && visibleURLs.contains(next) && snapshots[next] == nil else { continue }
            activeSnapshots.insert(next)
            Task { [weak self] in
                await self?.runSnapshot(urlString: next)
            }
        }
    }

    private func runSnapshot(urlString: String) async {
        defer {
            activeSnapshots.remove(urlString)
            drainSnapshotQueue()
        }
        let cgImage: CGImage? = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let unmanaged = dk_extract_video_thumbnail(urlString, 0.0)
                cont.resume(returning: unmanaged?.takeRetainedValue())
            }
        }
        guard let cgImage else { return }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        snapshots[urlString] = image
        snapshotOrder.removeAll { $0 == urlString }
        snapshotOrder.append(urlString)
        while snapshotOrder.count > maxCachedSnapshots {
            let oldest = snapshotOrder.removeFirst()
            snapshots.removeValue(forKey: oldest)
        }
    }
}

struct IPTVChannelCardView: View {
    let channel: IPTVChannelItem
    let indexNumber: Int
    let isLightMode: Bool
    let accentColor: Color
    let onPlay: () -> Void
    let onShowEPG: () -> Void
    let onCopyURL: () -> Void
    let onDelete: () -> Void

    @ObservedObject private var previewEngine = IPTVChannelPreviewEngine.shared
    @ObservedObject private var epgStore = IPTVEPGStore.shared
    @State private var isHovered = false

    private var latencyMs: Int? { previewEngine.latenciesMs[channel.urlString] }
    private var snapshot: NSImage? { previewEngine.livePreviewEnabled ? previewEngine.snapshots[channel.urlString] : nil }
    private var currentProg: IPTVEPGProgram? { epgStore.currentProgram(for: channel) }
    private var hasEPG: Bool { !epgStore.programs(for: channel).isEmpty }

    private var latencyColor: Color {
        guard let ms = latencyMs else { return .secondary }
        if ms < 0 { return Color(red: 0.95, green: 0.38, blue: 0.36) }
        if ms < 300 { return Color(red: 0.25, green: 0.85, blue: 0.44) }
        if ms < 800 { return Color(red: 0.98, green: 0.68, blue: 0.22) }
        return Color(red: 0.95, green: 0.38, blue: 0.36)
    }

    private var latencyText: String? {
        guard let ms = latencyMs else { return nil }
        return ms < 0 ? "超时" : "\(ms) ms"
    }

    var body: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 7) {
                // 16:9 APTV-style dark screen preview
                ZStack {
                    Color(white: 0.145)

                    if let img = snapshot {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                            .transition(.opacity)
                    } else {
                        channelLogoCenterView
                    }

                    // Subtle bottom scrim for legibility over live video frames
                    LinearGradient(
                        colors: [Color.black.opacity(0.0), Color.black.opacity(0.45)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    // Corner badges: top-right latency, bottom-left 001 index, bottom-right group
                    VStack(spacing: 0) {
                        HStack {
                            Spacer()
                            if let text = latencyText {
                                Text(text)
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(latencyColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.58))
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }
                        Spacer()
                        HStack(alignment: .bottom) {
                            Text(String(format: "%03d", indexNumber))
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.48))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            Spacer()
                            Text(channel.group)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.52))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }
                    .padding(7)
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isHovered ? accentColor.opacity(0.85) : Color.black.opacity(isLightMode ? 0.16 : 0.45),
                            lineWidth: isHovered ? 1.6 : 0.8
                        )
                )

                // Footer: channel title + small logo thumbnail + EPG button
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(channel.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(DonbyGlassPalette.primaryText(isLight: isLightMode))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if hasEPG {
                            Button(action: onShowEPG) {
                                Image(systemName: "list.bullet.rectangle")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: isLightMode))
                            }
                            .buttonStyle(.plain)
                            .help("查看节目单 (EPG)")
                        }
                        if let logo = channel.logoURL, let logoURL = URL(string: logo) {
                            AsyncImage(url: logoURL) { phase in
                                if case .success(let image) = phase {
                                    image
                                        .resizable()
                                        .scaledToFit()
                                        .frame(maxWidth: 32, maxHeight: 16)
                                }
                            }
                        }
                    }

                    if let prog = currentProg {
                        HStack(spacing: 4) {
                            Text(prog.title)
                                .font(.system(size: 10.5))
                                .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: isLightMode))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text(prog.timeRangeText)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: isLightMode).opacity(0.75))
                                .lineLimit(1)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(DonbyGlassPalette.separator(isLight: isLightMode).opacity(0.5))
                                Capsule().fill(accentColor)
                                    .frame(width: max(3, geo.size.width * prog.progress(at: epgStore.nowTick)))
                            }
                        }
                        .frame(height: 2)
                    }
                }
                .padding(.horizontal, 2)
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .onAppear { previewEngine.onChannelAppear(channel.urlString) }
        .onDisappear { previewEngine.onChannelDisappear(channel.urlString) }
        .help(currentProg.map { "\($0.title) (\($0.timeRangeText))" } ?? channel.name)
        .contextMenu {
            Button(action: onPlay) { Label("立即播放", systemImage: "play.fill") }
            if hasEPG {
                Button(action: onShowEPG) { Label("查看节目单 (EPG)", systemImage: "list.bullet.rectangle") }
            }
            Button(action: onCopyURL) { Label("复制频道链接", systemImage: "doc.on.doc") }
            Divider()
            Button(role: .destructive, action: onDelete) { Label("删除频道", systemImage: "trash") }
        }
    }

    @ViewBuilder
    private var channelLogoCenterView: some View {
        if let logo = channel.logoURL, let logoURL = URL(string: logo) {
            AsyncImage(url: logoURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 104, maxHeight: 50)
                default:
                    Image(systemName: "tv")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.28))
                }
            }
        } else {
            Image(systemName: "tv")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Color.white.opacity(0.28))
        }
    }
}
