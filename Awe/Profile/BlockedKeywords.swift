// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 推荐流的屏蔽关键词：文案（含话题标签）或作者名里带了就不出现，只存本机
@MainActor
@Observable
final class BlockedKeywords {
    static let shared = BlockedKeywords()
    private(set) var all: [String] {
        didSet { UserDefaults.standard.set(all, forKey: "feed.blockedKeywords") }
    }
    /// 屏蔽 HDR 视频，默认开，设置里可关
    var blocksHDR: Bool {
        didSet { UserDefaults.standard.set(blocksHDR, forKey: "feed.blocksHDR") }
    }
    /// 屏蔽推荐里混进来的直播卡片，默认开，设置里可关
    var blocksLive: Bool {
        didSet { UserDefaults.standard.set(blocksLive, forKey: "feed.blocksLive") }
    }
    /// 低赞过滤：点赞数低于这个数就不出现在推荐流，0 表示关闭。默认 8000（沿用 DYYY 备份里的设置）
    var minLikes: Int {
        didSet { UserDefaults.standard.set(minLikes, forKey: "feed.minLikes") }
    }
    /// 屏蔽横屏视频（Web 推荐里横屏长视频多），默认开，设置里可关
    var blocksLandscape: Bool {
        didSet { UserDefaults.standard.set(blocksLandscape, forKey: "feed.blocksLandscape") }
    }
    /// 时长上限（秒）：超过就不出现在推荐流，0 表示关闭
    var maxDuration: Int {
        didSet { UserDefaults.standard.set(maxDuration, forKey: "feed.maxDuration") }
    }
    /// 有任何屏蔽在生效（决定推荐一批全被过滤时要不要多拉几批）
    var isFiltering: Bool { blocksHDR || blocksLive || blocksLandscape || minLikes > 0 || maxDuration > 0 || !all.isEmpty }

    private init() {
        all = UserDefaults.standard.stringArray(forKey: "feed.blockedKeywords") ?? []
        blocksHDR = UserDefaults.standard.object(forKey: "feed.blocksHDR") == nil
            ? true : UserDefaults.standard.bool(forKey: "feed.blocksHDR")
        blocksLive = UserDefaults.standard.object(forKey: "feed.blocksLive") == nil
            ? true : UserDefaults.standard.bool(forKey: "feed.blocksLive")
        minLikes = UserDefaults.standard.object(forKey: "feed.minLikes") == nil
            ? 8000 : UserDefaults.standard.integer(forKey: "feed.minLikes")
        blocksLandscape = UserDefaults.standard.object(forKey: "feed.blocksLandscape") == nil
            ? true : UserDefaults.standard.bool(forKey: "feed.blocksLandscape")
        maxDuration = UserDefaults.standard.integer(forKey: "feed.maxDuration")
    }

    /// 一次可以加多个，用逗号、顿号、分号或换行隔开。已经有的不重复加，返回新加了几个
    @discardableResult
    func add(_ raw: String) -> Int {
        let parts = raw.split(whereSeparator: { ",，、;；\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#")) }
            .filter { !$0.isEmpty && $0.count <= 50 }
        var known = Set(all.map { $0.lowercased() }), added = 0
        for word in parts where all.count < 200 && known.insert(word.lowercased()).inserted {
            all.append(word)
            added += 1
        }
        return added
    }

    func remove(at offsets: IndexSet) { all.remove(atOffsets: offsets) }

    func blocks(_ post: Post) -> Bool {
        if blocksHDR && post.isHDR { return true }
        if blocksLive && post.live != nil { return true }
        if minLikes > 0 && post.live == nil && post.likes < minLikes { return true }
        if blocksLandscape && post.live == nil && post.aspect > 1 { return true }
        if maxDuration > 0 && post.live == nil && post.duration > Double(maxDuration) { return true }
        guard !all.isEmpty else { return false }
        let text = post.caption + "\n" + post.author.name
        return all.contains { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

struct BlockedKeywordsScreen: View {
    @Environment(Router.self) private var router
    private var blocked: BlockedKeywords { BlockedKeywords.shared }
    @State private var draft = ""
    @State private var refresh: Task<Void, Never>?

    var body: some View {
        List {
            Group {
                Section {
                    HStack(spacing: 12) {
                        TextField("输入关键词", text: $draft)
                            .submitLabel(.done)
                            .autocorrectionDisabled()
                            .onSubmit(add)
                        Button("添加", action: add)
                            .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } footer: {
                    Text("只屏蔽推荐流，不影响关注、搜索和作者主页。视频文案（含话题标签）或作者名里带关键词就不出现，不区分大小写。一次加多个用逗号隔开。")
                }
                Section {
                    if blocked.all.isEmpty {
                        Text("还没有屏蔽关键词").foregroundStyle(.secondary)
                    } else {
                        ForEach(blocked.all, id: \.self) { Text($0) }
                            .onDelete { offsets in
                                blocked.remove(at: offsets)
                                scheduleRefresh()
                            }
                    }
                } header: {
                    if !blocked.all.isEmpty { Text("已屏蔽 \(blocked.all.count) 个") }
                }
            }
            .listRowBackground(Color.card)
        }
        .navigationTitle("屏蔽关键词")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !blocked.all.isEmpty { EditButton() } }
    }

    private func add() {
        guard blocked.add(draft) > 0 else { return }
        draft = ""
        scheduleRefresh()
    }

    /// 改完等一下再刷新推荐，连续加几个只刷一次。正在看的这条照常放，后面的换掉
    private func scheduleRefresh() {
        refresh?.cancel()
        refresh = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            Resume.clear()
            await router.recommended.renew()
        }
    }
}
