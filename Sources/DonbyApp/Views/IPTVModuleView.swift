import SwiftUI
import UniformTypeIdentifiers
import DonbyCore

public struct IPTVModuleView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var epgStore = IPTVEPGStore.shared
    @State private var selectedGroup: String = "全部"
    @State private var searchText: String = ""
    @State private var filteredChannels: [IPTVChannelItem] = []
    @State private var showAddChannelSheet: Bool = false
    @State private var showImportM3USheet: Bool = false
    @State private var epgSheetChannel: IPTVChannelItem? = nil

    @State private var newChannelName: String = ""
    @State private var newChannelGroup: String = "4K UHD"
    @State private var newChannelURL: String = ""
    @State private var m3uTextInput: String = ""
    @State private var replaceExistingOnImport: Bool = true
    @State private var isRefreshingSubscription: Bool = false
    @AppStorage("donby.iptv.subscriptionURL") private var savedSubscriptionURL: String = ""
    @AppStorage("donby.iptv.epgURL") private var savedEPGURL: String = ""
    @State private var groupOptions: [String] = ["全部"]
    @State private var importTask: Task<Void, Never>?

    public init() {}

    private var channelListToken: Int {
        var hasher = Hasher()
        hasher.combine(appState.iptvChannels)
        return hasher.finalize()
    }

    private func recomputeFilteredChannels(refreshGroups: Bool = false) {
        if refreshGroups {
            var seen = Set<String>(["全部"])
            var groups: [String] = ["全部"]
            for channel in appState.iptvChannels {
                let grp = channel.group.trimmingCharacters(in: .whitespacesAndNewlines)
                if !grp.isEmpty && seen.insert(grp).inserted {
                    groups.append(grp)
                }
            }
            groupOptions = groups
            if !seen.contains(selectedGroup) {
                selectedGroup = "全部"
            }
        }
        var list = appState.iptvChannels
        if selectedGroup != "全部" {
            list = list.filter { $0.group == selectedGroup }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter { $0.name.lowercased().contains(q) || $0.group.lowercased().contains(q) || $0.urlString.lowercased().contains(q) }
        }
        filteredChannels = list
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top Bar
            HStack(spacing: 14) {
                if appState.isSidebarCollapsed {
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            appState.isSidebarCollapsed = false
                        }
                    } label: {
                        DonbyToolbarCircleView(systemName: "sidebar.left")
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .padding(.leading, appState.isWindowFullScreen ? 0 : 54)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("IPTV 电视直播")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(DonbyGlassPalette.primaryText(isLight: appState.isLightMode))
                    Text(epgStore.isLoading ? "正在同步 EPG 节目单..." : (epgStore.loadedChannelCount > 0 ? "HLS 直播源与 M3U 频道管理 · EPG 已载入 \(epgStore.loadedChannelCount) 频道" : "HLS 直播源与 M3U 频道管理"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: appState.isLightMode))
                }

                Spacer()

                DonbySearchPillField(placeholder: "搜索频道名称或地址", text: $searchText, width: 220)

                Button {
                    newChannelName = ""
                    newChannelGroup = "4K UHD"
                    newChannelURL = ""
                    showAddChannelSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 12.5))
                        Text("添加频道")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(appState.accentTextColor)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(appState.accentColor)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                if !savedSubscriptionURL.isEmpty {
                    Button {
                        importM3UAsync(fromFileURL: nil, rawText: savedSubscriptionURL, replaceExisting: true)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12.5))
                            Text(isRefreshingSubscription ? "同步中..." : "刷新订阅")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(DonbyGlassPalette.primaryText(isLight: appState.isLightMode))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(DonbyGlassPalette.cardBackground(isLight: appState.isLightMode))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().strokeBorder(DonbyGlassPalette.separator(isLight: appState.isLightMode), lineWidth: 0.6)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isRefreshingSubscription)
                    .help("重新拉取并同步 \(savedSubscriptionURL)")
                }

                Button {
                    m3uTextInput = savedSubscriptionURL
                    replaceExistingOnImport = true
                    showImportM3USheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "tray.and.arrow.down.fill")
                            .font(.system(size: 12.5))
                        Text("导入 M3U 订阅")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(DonbyGlassPalette.primaryText(isLight: appState.isLightMode))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(DonbyGlassPalette.cardBackground(isLight: appState.isLightMode))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().strokeBorder(DonbyGlassPalette.separator(isLight: appState.isLightMode), lineWidth: 0.6)
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)
            .padding(.bottom, 16)

            // Groups Tab Bar
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(groupOptions, id: \.self) { grp in
                        let isSel = (selectedGroup == grp)
                        Button {
                            selectedGroup = grp
                        } label: {
                            Text(grp)
                                .font(.system(size: 12, weight: isSel ? .bold : .medium))
                                .foregroundStyle(isSel ? appState.accentTextColor : DonbyGlassPalette.secondaryText(isLight: appState.isLightMode))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(isSel ? appState.accentColor : (appState.isLightMode ? Color.black.opacity(0.05) : Color.white.opacity(0.06)))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 14)

            Divider().opacity(appState.isLightMode ? 0.35 : 0.12)

            // Channels Grid
            ScrollView {
                if filteredChannels.isEmpty {
                    emptyChannelPlaceholder
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16)], spacing: 16) {
                        ForEach(filteredChannels) { channel in
                            iptvChannelCard(channel)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                }
            }
        }
        .background(DonbyGlassPalette.canvas(isLight: appState.isLightMode))
        .onAppear {
            recomputeFilteredChannels(refreshGroups: true)
            if !savedEPGURL.isEmpty {
                epgStore.loadIfNeeded(urlString: savedEPGURL)
            }
        }
        .onDisappear {
            importTask?.cancel()
        }
        .donbyOnChange(of: selectedGroup) { _ in
            recomputeFilteredChannels()
        }
        .donbyOnChange(of: searchText) { _ in
            recomputeFilteredChannels()
        }
        .donbyOnChange(of: channelListToken) { _ in
            recomputeFilteredChannels(refreshGroups: true)
        }
        .sheet(isPresented: $showAddChannelSheet) {
            addChannelSheetContent
        }
        .sheet(isPresented: $showImportM3USheet) {
            importM3USheetContent
        }
        .sheet(item: $epgSheetChannel) { channel in
            epgScheduleSheet(for: channel)
        }
    }

    private func iptvChannelCard(_ channel: IPTVChannelItem) -> some View {
        let currentProg = epgStore.currentProgram(for: channel)
        let hasEPG = !epgStore.programs(for: channel).isEmpty
        return Button {
            if let url = URL(string: channel.urlString) {
                appState.playDirectURL(url: url, title: channel.name, isLiveStream: true)
            }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [appState.accentColor.opacity(0.30), Color.purple.opacity(0.16)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(height: 104)

                    Group {
                        if let logo = channel.logoURL, let logoURL = URL(string: logo) {
                            AsyncImage(url: logoURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image
                                        .resizable()
                                        .scaledToFit()
                                        .frame(maxWidth: 112, maxHeight: 54)
                                default:
                                    Image(systemName: "tv")
                                        .font(.system(size: 30, weight: .light))
                                        .foregroundStyle(Color.white.opacity(0.35))
                                }
                            }
                        } else {
                            Image(systemName: "tv")
                                .font(.system(size: 30, weight: .light))
                                .foregroundStyle(Color.white.opacity(0.35))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: 104, alignment: .center)

                    HStack(spacing: 6) {
                        if hasEPG {
                            Button {
                                epgSheetChannel = channel
                            } label: {
                                Text("节目单")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.55))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        HStack(spacing: 4) {
                            Circle().fill(Color.red).frame(width: 6, height: 6)
                            Text("LIVE")
                                .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.65))
                        .clipShape(Capsule())
                    }
                    .padding(8)
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(channel.name)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(DonbyGlassPalette.primaryText(isLight: appState.isLightMode))
                            .lineLimit(1)
                        Spacer()
                        Text(channel.group)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(appState.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(appState.accentColor.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }

                    if let prog = currentProg {
                        HStack(spacing: 6) {
                            Text(prog.title)
                                .font(.system(size: 11.5))
                                .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: appState.isLightMode))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(prog.timeRangeText)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: appState.isLightMode).opacity(0.8))
                                .lineLimit(1)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(DonbyGlassPalette.separator(isLight: appState.isLightMode).opacity(0.6))
                                Capsule().fill(appState.accentColor)
                                    .frame(width: max(4, geo.size.width * prog.progress(at: epgStore.nowTick)))
                            }
                        }
                        .frame(height: 2.5)
                    }
                }
            }
            .padding(12)
            .background(DonbyGlassPalette.cardBackground(isLight: appState.isLightMode))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(DonbyGlassPalette.separator(isLight: appState.isLightMode), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .help(currentProg.map { "\($0.title) (\($0.timeRangeText))" } ?? channel.urlString)
        .contextMenu {
            Button {
                if let url = URL(string: channel.urlString) {
                    appState.playDirectURL(url: url, title: channel.name, isLiveStream: true)
                }
            } label: { Label("立即播放", systemImage: "play.fill") }

            if hasEPG {
                Button {
                    epgSheetChannel = channel
                } label: { Label("查看节目单 (EPG)", systemImage: "list.bullet.rectangle") }
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(channel.urlString, forType: .string)
                appState.showToast("已复制频道链接", icon: "doc.on.doc.fill")
            } label: { Label("复制频道链接", systemImage: "doc.on.doc") }

            Divider()

            Button(role: .destructive) {
                appState.deleteIPTVChannel(id: channel.id)
            } label: { Label("删除频道", systemImage: "trash") }
        }
    }

    private func epgScheduleSheet(for channel: IPTVChannelItem) -> some View {
        let progs = epgStore.programs(for: channel)
        let now = epgStore.nowTick
        let primary = DonbyGlassPalette.primaryText(isLight: appState.isLightMode)
        let secondary = DonbyGlassPalette.secondaryText(isLight: appState.isLightMode)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.name).font(.system(size: 16, weight: .bold)).foregroundStyle(primary)
                    Text("\(channel.group) · 共 \(progs.count) 条近期节目单").font(.system(size: 11.5)).foregroundStyle(secondary)
                }
                Spacer()
                Button {
                    epgSheetChannel = nil
                    if let url = URL(string: channel.urlString) {
                        appState.playDirectURL(url: url, title: channel.name, isLiveStream: true)
                    }
                } label: {
                    Label("立即播放", systemImage: "play.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(appState.accentTextColor)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(appState.accentColor).clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Divider()
            if progs.isEmpty {
                Text("暂无该频道的 EPG 节目单数据").font(.system(size: 13)).foregroundStyle(secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(progs) { prog in
                            let live = prog.isLive(at: now)
                            HStack(spacing: 10) {
                                Text(prog.timeRangeText)
                                    .font(.system(size: 11.5, weight: live ? .bold : .regular, design: .monospaced))
                                    .foregroundStyle(live ? appState.accentColor : secondary)
                                    .frame(width: 92, alignment: .leading)
                                Text(prog.title).font(.system(size: 12.5, weight: live ? .semibold : .regular))
                                    .foregroundStyle(primary).lineLimit(2)
                                Spacer()
                                if live {
                                    Text("播出中").font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(appState.accentTextColor)
                                        .padding(.horizontal, 7).padding(.vertical, 2)
                                        .background(appState.accentColor).clipShape(Capsule())
                                }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(live ? appState.accentColor.opacity(0.10) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }
            HStack { Spacer(); Button("关闭") { epgSheetChannel = nil }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(width: 520, height: 480)
        .background(DonbyGlassPalette.canvas(isLight: appState.isLightMode))
    }

    private var emptyChannelPlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles.tv")
                .font(.system(size: 40))
                .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: appState.isLightMode).opacity(0.6))
            Text("当前分组下暂无直播频道")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: appState.isLightMode))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private var addChannelSheetContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("添加 IPTV 频道")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(DonbyGlassPalette.primaryText(isLight: appState.isLightMode))

            VStack(alignment: .leading, spacing: 6) {
                Text("频道名称")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: appState.isLightMode))
                TextField("如：CCTV 4K 超高清", text: $newChannelName)
                    .font(.system(size: 13))
                    .donbyFlatTextField(isLight: appState.isLightMode)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("频道分组")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: appState.isLightMode))
                DonbySegmentedControl(
                    options: ["4K UHD", "影视频道", "新闻资讯", "自定义"],
                    selection: $newChannelGroup,
                    isLightMode: appState.isLightMode,
                    accentColor: appState.accentColor,
                    accentTextColor: appState.accentTextColor,
                    fontSize: 12,
                    horizontalPadding: 10,
                    verticalPadding: 5,
                    expandsEqually: true,
                    title: { $0 }
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("流媒体 m3u8 / 直播地址")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: appState.isLightMode))
                TextField("https://example.com/live/master.m3u8", text: $newChannelURL)
                    .font(.system(size: 13, design: .monospaced))
                    .donbyFlatTextField(isLight: appState.isLightMode)
            }

            HStack(spacing: 10) {
                Spacer()
                Button {
                    showAddChannelSheet = false
                } label: {
                    Text("取消")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DonbyGlassPalette.primaryText(isLight: appState.isLightMode))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .donbyLiquidGlassCapsule()
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)

                Button {
                    let name = newChannelName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let url = newChannelURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty && !url.isEmpty else {
                        appState.showToast("请填写完整的频道名称和地址", icon: "exclamationmark.triangle", isError: true)
                        return
                    }
                    appState.addIPTVChannel(name: name, group: newChannelGroup, urlString: url)
                    showAddChannelSheet = false
                } label: {
                    Text("保存频道")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(appState.accentTextColor)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 7)
                        .background(appState.accentColor)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(width: 460)
        .background(DonbyGlassPalette.canvas(isLight: appState.isLightMode))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(DonbyGlassPalette.separator(isLight: appState.isLightMode), lineWidth: 0.8)
        )
    }

    private var importM3USheetContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("导入 M3U 播放列表 / 订阅")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(DonbyGlassPalette.primaryText(isLight: appState.isLightMode))

            Button {
                let panel = NSOpenPanel()
                panel.title = "选择 M3U 文件"
                panel.allowedContentTypes = [
                    UTType(filenameExtension: "m3u") ?? .text,
                    UTType(filenameExtension: "m3u8") ?? .text,
                    .text
                ]
                panel.allowsMultipleSelection = false
                if panel.runModal() == .OK, let url = panel.url {
                    importM3UAsync(fromFileURL: url, rawText: nil, replaceExisting: replaceExistingOnImport)
                    showImportM3USheet = false
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 14))
                    Text("从本地 .m3u / .m3u8 文件导入...")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(DonbyGlassPalette.primaryText(isLight: appState.isLightMode))
                .padding(12)
                .background(DonbyGlassPalette.cardBackground(isLight: appState.isLightMode))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(DonbyGlassPalette.separator(isLight: appState.isLightMode), lineWidth: 0.6)
                )
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                Text("或输入在线 M3U 订阅链接（http/https） / 直接粘贴 M3U 文本内容")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: appState.isLightMode))

                TextEditor(text: $m3uTextInput)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(height: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                Toggle("覆盖现有列表（与服务端隐藏/排序保持同步）", isOn: $replaceExistingOnImport)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                    .foregroundStyle(DonbyGlassPalette.secondaryText(isLight: appState.isLightMode))
                    .padding(.top, 2)
            }

            HStack(spacing: 10) {
                Spacer()
                Button {
                    showImportM3USheet = false
                } label: {
                    Text("取消")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DonbyGlassPalette.primaryText(isLight: appState.isLightMode))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .donbyLiquidGlassCapsule()
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)

                Button {
                    let content = m3uTextInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !content.isEmpty else {
                        appState.showToast("请输入 M3U 文本", icon: "exclamationmark.triangle", isError: true)
                        return
                    }
                    importM3UAsync(fromFileURL: nil, rawText: content, replaceExisting: replaceExistingOnImport)
                    showImportM3USheet = false
                } label: {
                    Text("解析并导入")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(appState.accentTextColor)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 7)
                        .background(appState.accentColor)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 480)
        .background(DonbyGlassPalette.canvas(isLight: appState.isLightMode))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(DonbyGlassPalette.separator(isLight: appState.isLightMode), lineWidth: 0.8)
        )
    }

    private func importM3UAsync(fromFileURL fileURL: URL?, rawText: String?, replaceExisting: Bool = false) {
        importTask?.cancel()
        let existingURLs: Set<String> = replaceExisting ? [] : Set(appState.iptvChannels.map(\.urlString))
        isRefreshingSubscription = true
        importTask = Task {
            defer { isRefreshingSubscription = false }
            let trimmedRaw = rawText?.trimmingCharacters(in: .whitespacesAndNewlines)
            var fetchedRemoteText: String? = nil
            var remoteURLStringToSave: String? = nil
            if fileURL == nil,
               let singleLine = trimmedRaw,
               !singleLine.contains("\n"),
               !singleLine.contains("\r"),
               let remoteURL = URL(string: singleLine),
               let scheme = remoteURL.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                do {
                    var req = URLRequest(url: remoteURL)
                    req.timeoutInterval = 20
                    req.cachePolicy = .reloadIgnoringLocalCacheData
                    let (data, response) = try await URLSession.shared.data(for: req)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        appState.showToast("订阅链接返回 HTTP \(http.statusCode)", icon: "exclamationmark.triangle", isError: true)
                        return
                    }
                    fetchedRemoteText = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
                    remoteURLStringToSave = singleLine
                } catch {
                    appState.showToast("拉取在线 M3U 失败：\(error.localizedDescription)", icon: "exclamationmark.triangle", isError: true)
                    return
                }
            }

            let parsedPayload: (channels: [IPTVChannelItem], epgURL: String?)? = await Task.detached(priority: .userInitiated) {
                let resolvedText: String?
                if let fileURL {
                    resolvedText = (try? String(contentsOf: fileURL, encoding: .utf8))
                        ?? (try? String(contentsOf: fileURL))
                } else {
                    resolvedText = fetchedRemoteText ?? rawText
                }
                guard let content = resolvedText, !content.isEmpty else {
                    return nil
                }
                return Self.parseM3UPayload(from: content, existingURLs: existingURLs)
            }.value

            guard !Task.isCancelled else { return }
            guard let parsedPayload else {
                appState.showToast("无法读取 M3U 文件内容", icon: "exclamationmark.triangle", isError: true)
                return
            }
            let parsedChannels = parsedPayload.channels

            if let urlToSave = remoteURLStringToSave {
                savedSubscriptionURL = urlToSave
            }
            if let epg = parsedPayload.epgURL, !epg.isEmpty {
                savedEPGURL = epg
                epgStore.loadIfNeeded(urlString: epg, force: true)
            } else if !savedEPGURL.isEmpty {
                epgStore.loadIfNeeded(urlString: savedEPGURL, force: true)
            }

            if replaceExisting {
                if !parsedChannels.isEmpty {
                    appState.iptvChannels = parsedChannels
                    appState.showToast("已同步 \(parsedChannels.count) 个 IPTV 频道", icon: "sparkles.tv")
                } else {
                    appState.showToast("未检测到有效 M3U 频道，未覆盖现有列表", icon: "exclamationmark.triangle", isError: true)
                }
            } else {
                let currentURLs = Set(appState.iptvChannels.map(\.urlString))
                let uniqueNewChannels = parsedChannels.filter { !currentURLs.contains($0.urlString) }
                if !uniqueNewChannels.isEmpty {
                    appState.iptvChannels.append(contentsOf: uniqueNewChannels)
                    appState.showToast("成功导入 \(uniqueNewChannels.count) 个 IPTV 频道", icon: "sparkles.tv")
                } else {
                    appState.showToast("未检测到新增频道", icon: "exclamationmark.triangle", isError: true)
                }
            }
        }
    }

    nonisolated private static func extractM3UAttribute(_ attr: String, in line: String) -> String? {
        guard let range = line.range(of: "\(attr)=\"") else { return nil }
        let sub = line[range.upperBound...]
        guard let endQuote = sub.firstIndex(of: "\"") else { return nil }
        let val = String(sub[..<endQuote]).trimmingCharacters(in: .whitespacesAndNewlines)
        return val.isEmpty ? nil : val
    }

    nonisolated private static func parseM3UPayload(
        from content: String,
        existingURLs: Set<String>
    ) -> (channels: [IPTVChannelItem], epgURL: String?) {
        let lines = content.components(separatedBy: .newlines)
        var seenURLs = existingURLs
        var newChannels: [IPTVChannelItem] = []
        var epgURL: String? = nil
        var currentName: String? = nil
        var currentGroup = "导入频道"
        var currentTvgId: String? = nil
        var currentLogo: String? = nil

        for rawLine in lines {
            if Task.isCancelled { return ([], nil) }
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#EXTM3U") {
                if epgURL == nil {
                    epgURL = extractM3UAttribute("x-tvg-url", in: line)
                        ?? extractM3UAttribute("url-tvg", in: line)
                }
            } else if line.hasPrefix("#EXTINF:") {
                if let parsedGroup = extractM3UAttribute("group-title", in: line) {
                    currentGroup = parsedGroup
                }
                currentTvgId = extractM3UAttribute("tvg-id", in: line)
                    ?? extractM3UAttribute("tvg-name", in: line)
                currentLogo = extractM3UAttribute("tvg-logo", in: line)
                if let commaIdx = line.lastIndex(of: ",") {
                    let nameSub = line[line.index(after: commaIdx)...].trimmingCharacters(in: .whitespaces)
                    if !nameSub.isEmpty { currentName = nameSub }
                }
            } else if !line.hasPrefix("#") {
                let name = currentName ?? "未知频道 \(newChannels.count + 1)"
                if seenURLs.insert(line).inserted {
                    newChannels.append(IPTVChannelItem(
                        name: name,
                        group: currentGroup,
                        urlString: line,
                        tvgId: currentTvgId,
                        logoURL: currentLogo
                    ))
                }
                currentName = nil
                currentTvgId = nil
                currentLogo = nil
            }
        }
        return (newChannels, epgURL)
    }
}
