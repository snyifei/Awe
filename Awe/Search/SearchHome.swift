// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 没输入时的搜索页：历史记录、猜你想搜（热榜已去掉）。宽屏横着时下面接着是一堵图文笔记
struct SearchHome: View {
    @Binding var guesses: [Guess]
    let search: (String) -> Void
    /// 点了热榜的一条
    let open: (HotTopic) -> Void
    @State private var width: CGFloat = 0
    @Environment(Router.self) private var router

    var body: some View {
        page {
            words
            if width >= 800 {
                NotesHeader(list: router.notes)
                PostGrid(list: router.notes, style: .notes, name: "猜你想看").id(router.notes.items.first?.id).transition(.opacity)
                    .task { await router.stockNotes() }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func page(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0, content: content)
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
        }
    }

    @ViewBuilder private var words: some View {
        HistoryWords(search: search)
        GuessWords(all: $guesses, count: width > 600 ? 8 : 6, search: search)
    }
}

/// 「猜你想看」和右边的刷新。点了转起来，新的来了才停
private struct NotesHeader: View {
    let list: Paged<Post>
    @State private var isSpinning = false
    var body: some View {
        HStack {
            Text("猜你想看").font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Button {
                guard !isSpinning else { return }
                isSpinning = true
                Task {
                    async let least: Void? = try? Task.sleep(for: .seconds(0.6))
                    async let done: Void = refresh()
                    _ = await (least, done)
                    isSpinning = false
                }
            } label: {
                Image(systemName: "arrow.clockwise").font(.subheadline).foregroundStyle(.secondary)
                    .symbolEffect(.rotate.byLayer, options: .repeat(.continuous).speed(2), isActive: isSpinning)
                    .frame(width: 44, height: 40, alignment: .trailing).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.impact(weight: .light), trigger: isSpinning) { _, on in on }
            .accessibilityLabel("刷新猜你想看")
        }
    }
    private func refresh() async { await list.refresh() }
}

/// 两列词。历史记录和猜你想搜共用
private struct WordGrid<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    @ViewBuilder let cell: (Item) -> Cell
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .leading), count: 2), alignment: .leading, spacing: 0) {
            ForEach(items) { cell($0) }
        }
        .padding(.bottom, 10)
    }
}

private struct WordButton: View {
    let word: String
    var isHot = false
    let search: (String) -> Void
    var body: some View {
        Button { search(word) } label: {
            Text(word).font(.callout).lineLimit(1).foregroundStyle(isHot ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct HistoryWords: View {
    let search: (String) -> Void
    @State private var asks = false
    @State private var showsAll = false
    private struct Word: Identifiable { let id: String }

    var body: some View {
        let words = SearchHistory.shared.words
        if !words.isEmpty {
            HStack {
                Text("历史记录").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("清空历史记录", systemImage: "trash") { asks = true }
                    .labelStyle(.iconOnly).font(.subheadline).foregroundStyle(.secondary).buttonStyle(.plain)
                    .frame(width: 44, height: 40, alignment: .trailing).contentShape(.rect)
                    .confirmationDialog("清空历史记录？", isPresented: $asks, titleVisibility: .visible) {
                        Button("清空", role: .destructive) { withAnimation(.smooth(duration: 0.3)) { SearchHistory.shared.clear() } }
                    }
            }
            WordGrid(items: words.prefix(showsAll ? 20 : 4).map(Word.init)) { w in
                WordButton(word: w.id, search: search)
                    .contextMenu {
                        Button("删除", systemImage: "trash", role: .destructive) { withAnimation(.smooth(duration: 0.3)) { SearchHistory.shared.remove(w.id) } }
                    }
            }
            if words.count > 4 {
                Button(showsAll ? "收起" : "展开更多") { withAnimation(.smooth(duration: 0.3)) { showsAll.toggle() } }
                    .font(.footnote).foregroundStyle(.secondary).buttonStyle(.plain)
                    .frame(maxWidth: .infinity, minHeight: 32).contentShape(.rect).padding(.bottom, 6)
            }
            Divider().padding(.bottom, 10)
        }
    }
}

private struct GuessWords: View {
    @Binding var all: [Guess]
    let count: Int
    let search: (String) -> Void
    @Environment(AweClient.self) private var client
    @State private var start = 0
    @State private var isLoading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !all.isEmpty {
                HStack {
                    Text("猜你想搜").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Button { Task { await next() } } label: {
                        Label { Text("换一换") } icon: { Image(systemName: "arrow.clockwise").symbolEffect(.rotate, value: start) }
                            .labelIconToTitleSpacing(4)
                            .font(.subheadline).foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 40).contentShape(.rect)
                    }
                    .buttonStyle(.plain).disabled(isLoading)
                }
                WordGrid(items: Array(all.dropFirst(start).prefix(count))) { WordButton(word: $0.word, isHot: $0.isHot, search: search) }
                    .id(start).transition(.opacity)
                Divider().padding(.bottom, 6)
            }
        }
        .task { if all.isEmpty { let g = await client.guesses(); withAnimation(.smooth(duration: 0.3)) { all = g } } }
    }

    /// 手上的词够一屏就往后翻，不够再要一批
    private func next() async {
        if start + count * 2 <= all.count { withAnimation(.smooth(duration: 0.25)) { start += count }; return }
        isLoading = true
        defer { isLoading = false }
        let more = await client.guesses()
        guard !more.isEmpty else { return }
        withAnimation(.smooth(duration: 0.25)) { all = more; start = 0 }
    }
}
