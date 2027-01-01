// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 看视频。画面上只有底下一条玻璃，其余都在它里面
struct WatchScreen: View {
    let model: FeedModel
    var isFront = true
    /// 四条主要的流：左右划着换
    var isMain = false

    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var hearts = Hearts()
    @State private var showsPanel = false
    @State private var sheetHeight: CGFloat = 0
    @State private var isClosing = false
    @State private var scrub: Double?
    /// 正在写弹幕
    @State private var writes = false
    /// 按住倍速时滑到了锁定的位置
    @State private var locksSpeed = false
    /// 长按中间冒出的轮盘：圆心、当前选中的那颗
    @State private var wheelCenter: CGPoint?
    @State private var wheelPostID: String?
    @State private var wheelMain: Int?
    /// 松手落在清晰度上之后，档位条出现在这个高度（nil = 不显示）
    @State private var qualityAt: CGFloat?
    /// 文案展开了，和它能点的范围
    @State private var readsAll = false
    @State private var captionHit = CGRect.zero
    /// 工具条点开了；它正放着，按住的时候也算
    @State private var showsTools = false
    @State private var isToolsUp = false
    @State private var channelMenuOpen = false
    @State private var press = ToolPress()
    /// 系统把工具栏放在侧边（Duo 外屏、内屏横着）。没有侧栏时按钮放右下角
    @State private var hasStrip = Self.windowHasStrip
    private static var windowHasStrip: Bool {
        let safe = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first?.safeAreaInsets }.first ?? .zero
        return isStrip(max(safe.left, safe.right))
    }
    /// 直板机横过来两边也空着一截，那是灵动岛，不是侧栏
    private static func isStrip(_ side: CGFloat) -> Bool { side > 40 && !Orientation.shared.isSlab }
    /// 清屏：双指一放大就进来，只剩画面。里面再放大就停住
    @State private var isClean = false
    @State private var isZoomed = false
    /// 正横着划，在换流
    @State private var isSwiping = false
    /// 这一页在 Orientation 里的名字
    @State private var page = UUID()
    /// 第一次进来给一次手势提示
    @AppStorage("guide.seen") private var guideSeen = false
    /// 开屏静音提示，只在进来时闪一次
    @State private var showsMuteHint = true
    @Namespace private var glass

    /// 横屏视频（宽大于高）才给横过来看
    private var isWideVideo: Bool { model.current.map { $0.live == nil && !$0.isGallery && $0.aspect > 1.05 } == true }

    private static let sideWidth: CGFloat = 372
    private static let panelFraction: CGFloat = 0.62
    /// 底下那一条离屏幕底边多远，让开系统的横杠。键盘出来时跟着上去
    private static func barBottom(_ safe: EdgeInsets) -> CGFloat { safe.bottom > 60 ? safe.bottom + 8 : max(safe.bottom - 12, 12) }

    var body: some View {
        stage
        .background(Color.black)
        .overlay {
            if isMain, isFront, !guideSeen, !model.posts.isEmpty, !isClean {
                GuideOverlay { guideSeen = true }.transition(.opacity)
            }
        }
        .immersive()
        // 直板机顶部没有工具栏按钮，导航栏留着只会在画面上方压一条灰色横条
        .toolbar(hasStrip ? .visible : .hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .onGeometryChange(for: Bool.self) { Self.isStrip(max($0.safeAreaInsets.leading, $0.safeAreaInsets.trailing)) } action: { hasStrip = $0; showsTools = false }
        .toolbar {
            // 侧边最多两颗：私信有未读，一直看得见；别的都在工具里
            if hasStrip, !isClean {
                if isMain {
                    ToolbarItem(placement: .topBarTrailing) { Button("消息", systemImage: "bubble") { router.open(.messages) }.badge(router.allUnread) }
                } else {
                    ToolbarItem(placement: .topBarLeading) { Button("返回", systemImage: "chevron.backward", action: router.back) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: press.tap) {
                        Label {
                            Text(isToolsUp ? "收起工具" : "工具")
                        } icon: {
                            if !isToolsUp, Updater.shared.hasNews { Image(uiImage: ToolIcon.withNews) } else { Image(systemName: isToolsUp ? "xmark" : "slider.horizontal.3") }
                        }
                    }
                }
            }
        }
        .task(id: "\(isFront)|\(ObjectIdentifier(model))|\(Locator.shared.city?.code ?? "")") {
            guard isFront else { return }
            if isMain, router.stream == .nearby { await Locator.shared.locateIfNeeded() }
            await model.loadIfNeeded()
        }
        .background { BarPress(press: press).ignoresSafeArea() }
        .onChange(of: ObjectIdentifier(model)) {
            // 换了一条流
            cancelWheel()
            showsPanel = false; showsTools = false; writes = false; readsAll = false; scrub = nil; isClean = false
        }
        .onChange(of: isFront) { _, front in if !front { showsPanel = false; showsTools = false; writes = false } }
        .onChange(of: model.current?.id) {
            writes = false; readsAll = false; showsTools = false; isZoomed = false
            // 倍速范围选了单个视频：换一条恢复正常速度
            if CapsuleSpeed.perVideo { model.pool.rate = 1 }
        }
        .onChange(of: showsPanel) { _, on in if on { showsTools = false } else { closePanel() } }
        // 横滑被面板/工具/清屏打断时滚动阶段可能停在减速，底栏会一直藏着；这些状态一变就复位
        .onChange(of: [showsPanel, writes, showsTools, isClean]) { _, _ in isSwiping = false }
        .onChange(of: router.stream) { _, _ in isSwiping = false }
    }


    private var stage: some View {
            GeometryReader { geo in
                let safe: EdgeInsets = geo.safeAreaInsets
                let full: CGFloat = geo.size.height + safe.top + safe.bottom
                let fold = geo.fold
                let width: CGFloat = geo.size.width + safe.leading + safe.trailing
                // 直板机横过来就是全屏看：只有画面和弹幕，手势和竖着时一样。直接由屏幕形状算出来，转屏中途不会先闪一下别的布局
                let theater: Bool = width > full && Orientation.shared.isSlab
                // 展开的 Duo 和 iPad 够宽，面板停在视频旁边；窄屏从底下长上来
                let isWide: Bool = !theater && (geo.size.width >= 744 || (geo.size.width >= 640 && geo.size.width > geo.size.height))
                // 全屏看的时候底下那一条只在暂停、倍速、拖进度时出来，接着放就收走
                let isPaused: Bool = model.pool.clock.isPaused
                let isLive: Bool = model.current?.live != nil
                let hidesBar: Bool = theater && !isClean && !isLive && !isPaused && scrub == nil && model.pool.boost == nil
                // 已经横着就一直放开，翻到竖屏视频也不会突然转回去
                let turns: Bool = isFront && !router.showsLogin && (theater || isWideVideo && !showsPanel && !writes)
                // 只有右边多出来的才是 Duo 的竖排系统栏，画面要让开；直板机横过来两边一样宽，画面照整块屏居中
                let rail: CGFloat = safe.trailing > safe.leading + 1 ? safe.trailing : 0
                // 半折时面板一直在：立着用在下半屏，当书拿在右半边
                let side: CGFloat = fold.map { $0.isTabletop ? 0 : width - $0.first.maxX } ?? 0
                // 宽屏：胶囊原地长成面板，停在左边
                let docks: Bool = fold == nil && isWide && showsPanel
                // 视频页顶部的频道栏：竖屏、没系统侧栏（Duo 外屏不显示，展开/直板机才有）、没折、主流、非沉浸状态
                let showsChannels: Bool = isMain && StreamOrder.shared.shown.count > 1 && fold == nil && rail == 0 && geo.size.height > geo.size.width && !isClean && !showsPanel && !writes
                let below: CGFloat = fold.map { $0.isTabletop ? full - $0.first.maxY : 0 } ?? (isWide ? 0 : sheetHeight)
                ZStack {
                  ZStack {
                    // 还没有作品时点空白处也能收起工具条，有了就由画面自己处理
                    Color.black.onTapGesture { showsTools = false }
                    pages(isLocked: theater) { m, isCurrent in
                        FeedPager(model: m, isFront: isCurrent && isFront, scene: scenePhase, isClean: isClean && isCurrent, canZoom: fold == nil && !showsPanel && !writes,
                                  // 键盘也算在 safe.bottom 里，画面不跟着它动
                                  safe: UIEdgeInsets(top: safe.top, left: safe.leading, bottom: min(safe.bottom, 40), right: fold == nil || side == 0 ? rail : side),
                                  // 面板直接盖在画面上，画面不动。只有半折时才分成两半，各占一边
                                  systemRight: fold == nil || side == 0 ? rail : 0, obstruction: fold == nil ? 0 : below,
                                  dock: docks ? safe.leading + 12 + Self.sideWidth + 12 : 0, closesOnTap: showsTools || fold == nil && showsPanel,
                                  isScrollEnabled: isWide || fold != nil || !showsPanel,
                                  onDoubleTap: like, onTap: tapped,
                                  onSpread: { withAnimation(Self.shrink) { isClean = true; showsTools = false; readsAll = false } },
                                  onZoom: { on in withAnimation(Self.shrink) { isZoomed = on } },
                                  onExitClean: { withAnimation(Self.shrink) { isClean = false; isZoomed = false } },
                                  topGap: showsChannels ? 50 : 0)
                    }
                    if !model.posts.isEmpty {
                        HeartLayer(hearts: hearts)
                    }
                    if showsMuteHint, isMain {
                        Text("已静音播放，音量键可开启声音")
                            .font(.subheadline.weight(.medium)).foregroundStyle(.white)
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .background(.black.opacity(0.55), in: .capsule)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .padding(.top, safe.top + 56)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                            .task { try? await Task.sleep(for: .seconds(3)); withAnimation(.smooth(duration: 0.4)) { showsMuteHint = false } }
                    }
                    if isMain, router.stream == .nearby, Locator.shared.city == nil { CityMissing() } else { FeedPlaceholder(model: model) }
                    bottomOverlay(width: width, full: full, rail: rail, safe: safe, isWide: isWide, docks: docks, theater: theater, isLive: isLive, hidesBar: hidesBar, fold: fold)
                    // 玻璃条被面板盖住，或者在半折的另一半时，图集的进度留在图下面
                    if fold != nil || below > 40 || docks, model.current?.isGallery == true {
                        PageBar(clock: model.pool.clock).frame(maxWidth: 240).padding(.horizontal, 24)
                            .padding(.leading, docks ? Self.sideWidth + 12 + safe.leading : 0)
                            .padding(.trailing, fold == nil ? safe.trailing : side)
                            // 当书拿时底下还有进度条，让到它上面
                            .padding(.bottom, below > 40 ? below + 12 : docks ? Self.barBottom(safe) : Self.barBottom(safe) + 56)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                    // 玻璃条被面板盖住的时候，倍速提示浮在画面上
                    if let b = model.pool.boost, below > 40 || docks {
                        SpeedLabel(speed: b, locks: locksSpeed).padding(.horizontal, 18).frame(height: 44).glassEffect(.regular, in: .capsule)
                            .padding(.top, safe.top + 12).padding(.trailing, safe.trailing)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .transition(.opacity)
                    }
                  }
                  .animation(.smooth(duration: 0.2), value: model.pool.boost == nil)
                  .sensoryFeedback(trigger: model.pool.boost != nil) { was, now in now && !was ? .impact(weight: .medium, intensity: 0.9) : nil }
                  .gesture(SpeedHold(pool: model.pool, locks: $locksSpeed, width: width,
                                     wheel: WheelHold(began: { wheelBegan($0, width: width, full: full) },
                                                      moved: { wheelMoved($0) }, ended: wheelEnded)) {
                      model.current.map { !$0.isGallery && $0.live == nil } == true && !writes
                  })
                  .overlay {
                      if let c = wheelCenter, let post = model.current {
                          RadialWheel(center: c, petals: wheelPetals(post), selected: wheelMain)
                      }
                  }
                  .overlay {
                      if let y = qualityAt, let post = model.current {
                          QualityPicker(width: width, y: y, levels: [.auto] + post.qualities,
                                        current: model.pool.clock.pendingQuality ?? model.pool.clock.quality,
                                        pick: { model.pool.setQuality($0); withAnimation(.smooth(duration: 0.2)) { qualityAt = nil } },
                                        dismiss: { withAnimation(.smooth(duration: 0.2)) { qualityAt = nil } })
                              .transition(.opacity)
                      }
                  }
                  .animation(.smooth(duration: 0.2), value: qualityAt)
                  .sensoryFeedback(.selection, trigger: wheelMain)
                  if let fold, let post = model.current {
                      deck(post, in: fold.second, trailing: fold.isTabletop ? 0 : safe.trailing, holdsControls: fold.isTabletop,
                           bottom: max(min(safe.bottom, 40) - 12, 12))
                          // 工具条开着时，点评论这边也是先收起它
                          .overlay { if showsTools { Color.clear.contentShape(.rect).onTapGesture { showsTools = false } } }
                      if !fold.isTabletop {
                          // 当书拿：进度和前后翻放左页底下，和右页的输入框在一条线上。作者和文案右页里有，这里不重复
                          controls(post).padding(.horizontal, 16)
                              .padding(.bottom, Self.barBottom(safe))
                              .frame(width: fold.first.width, height: fold.first.height, alignment: .bottom)
                              .position(x: fold.first.midX, y: fold.first.midY)
                              .transition(.opacity)
                      }
                  }
                  // 顶部：当前频道的胶囊（居左，划动在胶囊里反馈切换）；搜索在更多设置里，右上角不放按钮
                  if showsChannels {
                      HStack(alignment: .top, spacing: 10) {
                          ChannelBar(expanded: $channelMenuOpen, isSwiping: isSwiping)
                              .background { if channelMenuOpen { channelMenuObserver } }
                              .onDisappear { channelMenuOpen = false }
                          Spacer(minLength: 8)
                          if isWideVideo, Orientation.shared.isSlab { theaterEntry }
                      }
                      .padding(.horizontal, 14)
                      .padding(.top, safe.top + 2)
                      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                  } else if isMain, !theater {
                      StreamFlash(stream: router.stream, isSwiping: isSwiping)
                          .position(x: (width - safe.trailing + safe.leading) / 2, y: press.barY)
                  }
                  if !hasStrip, !isClean, !theater {
                      // 胶囊旁边放得下就和它齐平，放不下就在它上面；桌面那样立着时在上半屏的画面角上
                      let isBeside = (width - 460) / 2 > CornerButtons.size.width + 24
                      let bottom = fold.map { $0.first.maxY - 20 } ?? full - Self.barBottom(safe) - (isBeside ? 0 : 54 + 12)
                      CornerButtons(press: press, isOpen: isToolsUp, title: isMain ? "消息" : "返回", symbol: isMain ? "at" : "chevron.backward",
                                    badge: isMain ? router.allUnread : 0, commentCount: model.current.map { Reactions.of($0).comments } ?? 0,
                                    comment: { if let post = model.current { opened(post) } },
                                    rate: model.pool.rate, speed: { model.pool.rate = CapsuleSpeed.next(after: model.pool.rate) }, search: { router.open(.search) },
                                    isShown: sheetHeight <= 40 && !writes && scrub == nil) { isMain ? router.open(.messages) : router.back() }
                          .position(x: width - (isBeside ? 20 : 12) - CornerButtons.size.width / 2, y: bottom - CornerButtons.size.height / 2)
                  }
                  WatchTools(model: model, isMain: isMain, press: press, namesOnRight: press.center.x < width / 2,
                             room: hasStrip ? full - press.center.y - (isWide ? 0 : Self.barBottom(safe) + 54 - 10) : press.center.y, opensUp: !hasStrip, isOpen: $showsTools) { up in
                      isToolsUp = up
                      // 从底下长上来的面板会盖住工具条；停在旁边的不碍事
                      if up, !isWide { showsPanel = false }
                  }
                  .position(press.center)
                  // 单独进来看的横屏视频：右上角放全屏入口（主流那条在频道栏旁边）
                  if !isMain, isWideVideo, Orientation.shared.isSlab, !theater, !isClean, !showsPanel, !writes, sheetHeight <= 40 {
                      theaterEntry
                          .padding(.trailing, 14).padding(.top, safe.top + 2)
                          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                          .transition(.opacity)
                  }
                  // 全屏看时的退出，和底下那一条一起进出
                  if theater {
                      Button { Orientation.shared.turn(landscape: false) } label: {
                          Image(systemName: "chevron.down")
                              .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                              .frame(width: 44, height: 44).contentShape(.circle)
                              .glassEffect(.regular.tint(.black.opacity(0.12)), in: .circle)
                      }
                      .buttonStyle(.plain).accessibilityLabel("退出全屏")
                      .opacity(!isClean && (isPaused || isLive) ? 1 : 0)
                      .animation(.smooth(duration: 0.35), value: !isClean && (isPaused || isLive))
                      .position(x: safe.leading + 12 + 22, y: safe.top + 12 + 22)
                  }
                }
                // 转屏、折叠以后按钮换了地方
                .onChange(of: geo.frame(in: .global)) { showsTools = false }
                .onChange(of: turns) { _, on in Orientation.shared.allowLandscape(on, for: page) }
                .onChange(of: fold != nil) { _, on in if on { isClean = false } }
                .coordinateSpace(.named("watch"))
                .ignoresSafeArea()
                // 图文笔记：宽屏上一打开正文和评论就在旁边
                .onAppear { if model.opensDetail, isWide, fold == nil { showsPanel = true }; Orientation.shared.allowLandscape(turns, for: page) }
                .onDisappear { Orientation.shared.allowLandscape(false, for: page) }
                .sheet(isPresented: Binding(get: { showsPanel && !isWide && fold == nil }, set: { if !$0 { showsPanel = false } })) {
                    if let post = model.current {
                        PostPanel(post: post, model: model) { showsPanel = false }
                            .id(post.id)
                            // 面板上沿的位置：图集的进度条贴着它
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY - $0.safeAreaInsets.top } action: { top in
                                if showsPanel, !isClosing { sheetHeight = max(full - top, 0) }
                            }
                            // 不用 .large：到了那一档系统会在底下垫实色，就不透了
                            .presentationDetents([.fraction(Self.panelFraction), .fraction(0.98)])
                            .presentationDragIndicator(.visible)
                            .preferredColorScheme(.dark)
                            .quietSheet(dim: 0.28)
                            // 拉到全屏也不让系统在后面加黑，和半屏时一样透
                            .presentationBackgroundInteraction(.enabled)
                            .presentationContentInteraction(.scrolls)
                            .navigationTransition(.zoom(sourceID: "panel", in: glass))
                            .background { SheetClosing { closePanel() } }
                    }
                }
            }
    }

    @ViewBuilder
    private func bottomOverlay(width: CGFloat, full: CGFloat, rail: CGFloat, safe: EdgeInsets, isWide: Bool, docks: Bool, theater: Bool, isLive: Bool, hidesBar: Bool, fold: Fold?) -> some View {
                    if fold == nil, let post = model.current {
                        let box = CGSize(width: width, height: full)
                        let media = FeedCell.mediaSize(post, in: box, strip: rail).width
                        // 画面铺到系统栏底下时，玻璃条也跟着放宽；那一栏只占上半截
                        let strip = media > box.width - rail + 1 ? 0 : rail
                        VStack(spacing: 12) {
                            // 面板开着、正在拖进度时让画面干净
                            let hidesText = isClean || theater || docks || scrub != nil || writes || post.live != nil
                            if !hidesText, !post.isGallery {
                                VolumeHost()
                            }
                            if !hidesText, !post.words.isEmpty {
                                CaptionText(post: post, isOpen: readsAll, hit: $captionHit).id(post.id).padding(.horizontal, 6)
                                    .padding(.trailing, !hasStrip && (width - 460) / 2 <= CornerButtons.size.width + 24 ? CornerButtons.size.width + 4 : 0).transition(.opacity)
                            }
                            if post.isGallery, !docks, !isClean { PageBar(clock: model.pool.clock).padding(.horizontal, 16).allowsHitTesting(false) }
                            if writes {
                                DanmakuBar { try await model.pool.sendDanmaku($0) } close: { withAnimation(.smooth(duration: 0.3)) { writes = false } }
                                    .transition(.blurReplace)
                            } else if isWide {
                                dock(post, isOpen: docks, height: full - safe.top - 8 - Self.barBottom(safe))
                                    .matchedTransitionSource(id: "panel", in: glass)
                                    .transition(.blurReplace)
                            } else {
                                GlassBar(post: post, model: model, isCompact: theater && !isLive, clean: clean, locksSpeed: locksSpeed, scrub: $scrub, burst: { hearts.pop(at: $0, size: 40) }) {
                                    // 横着没有地方放评论
                                    guard !theater || isLive else { return }
                                    opened(post)
                                    // 面板还没长出来，玻璃条就先淡掉
                                    if post.live == nil { sheetHeight = full * Self.panelFraction }
                                }
                                .frame(width: clean?.width(post)).frame(maxWidth: .infinity)
                                .matchedTransitionSource(id: "panel", in: glass)
                                .transition(.blurReplace)
                            }
                        }
                        .animation(.smooth(duration: 0.25), value: post.id)
                        .animation(.smooth(duration: 0.2), value: scrub == nil)
                            // 竖屏视频两边空着的时候，玻璃条收在画面里面
                            .frame(maxWidth: isWide ? docks ? Self.sideWidth : 340 : barWidth(media, in: box.width - strip), alignment: .leading)
                            .padding(.horizontal, 12)
                            // 系统栏在左边时，面板要让开它；胶囊矮，碰不到
                            .padding(.leading, docks ? safe.leading : 0)
                            .padding(.trailing, isWide ? 0 : strip)
                            .padding(.bottom, Self.barBottom(safe))
                            // 宽屏放左下角，中间留给视频自带的字幕
                            // 下限写 0，尺寸就只跟屏幕走。不然展开的面板比安全区高，整层会被它撑住，画面铺不到屏幕底
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: isWide ? .bottomLeading : .bottom)
                            .opacity(sheetHeight > 40 || isSwiping ? 0 : 1)
                            .animation(.smooth(duration: 0.2), value: sheetHeight > 40 || isSwiping)
                            .opacity(hidesBar ? 0 : 1)
                            .animation(.smooth(duration: 0.35), value: hidesBar)
                    }
    }


    /// 菜单展开时才观察播放和互动变化。键盘、辅助功能也能触发这些操作。
    private var channelMenuObserver: some View {
        let r = model.current.map { Reactions.of($0) }
        let dismiss = { channelMenuOpen = false }
        return ChannelMenuTouchObserver(onDismiss: dismiss)
            .onChange(of: [showsTools, isSwiping, isZoomed, readsAll, router.showsLogin, model.pool.clock.isPaused], dismiss)
            .onChange(of: [r?.isLiked, r?.isCollected, r?.isFollowed], dismiss)
            .onChange(of: r?.pokes, dismiss)
            .onChange(of: [model.pool.rate, model.pool.boost], dismiss)
            .onChange(of: scrub, dismiss)
            .onChange(of: [model.index, router.path.count], dismiss)
            .onChange(of: router.stream, dismiss)
            .onChange(of: Locator.shared.city?.code, dismiss)
            .transition(.identity)
    }

    /// 主要的四条流横着排，一次划一条；别的地方点进来的就这一条
    @ViewBuilder private func pages(isLocked: Bool, @ViewBuilder _ page: @escaping (FeedModel, Bool) -> some View) -> some View {
        if isMain {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(StreamOrder.shared.shown, id: \.self) { s in
                        let m = router.model(s)
                        ZStack {
                            Color.black.onTapGesture { showsTools = false }
                            if !m.posts.isEmpty { page(m, s == router.stream) } else if s != router.stream { ProgressView().controlSize(.large) }
                        }
                        .containerRelativeFrame([.horizontal, .vertical])
                        // 露出来就先拉好。还不知道在哪个城市的不在这里问
                        .task { if s != .nearby || Locator.shared.city != nil { await m.loadIfNeeded() } }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: Binding(get: { router.stream }, set: { if let s = $0, isFront { router.stream = s } }))
            .scrollIndicators(.hidden)
            .scrollDisabled(showsPanel || writes || showsTools || isClean || isLocked)
            .onScrollPhaseChange { old, phase, at in
                isSwiping = phase == .interacting || phase == .decelerating
                // 已经在最前面了还往右拉：展开详细设置（不再回双列首页）
                if old == .interacting, phase != .interacting, at.geometry.contentOffset.x < -44 { showsTools = true }
                // 已经在最后面了还往左拉：进作者主页
                let maxX = at.geometry.contentSize.width - at.geometry.containerSize.width
                if old == .interacting, phase != .interacting, at.geometry.contentOffset.x > maxX + 44,
                   let post = model.current { router.open(.author(post.author)) }
            }
        } else if !model.posts.isEmpty {
            page(model, true)
        }
    }

    private static let shrink = Animation.spring(duration: 0.36, bounce: 0.14)
    private var clean: GlassBar.Clean? {
        guard isClean else { return nil }
        return .init(isZoomed: isZoomed) { withAnimation(Self.shrink) { isClean = false } } restore: { model.onUnzoom?() }
    }

    /// 宽屏上的胶囊和评论面板是同一块玻璃：点一下从原地往上长，收起来又缩回胶囊。
    /// 里面的东西贴着上沿走，头像和名字从胶囊里一路升到面板顶上
    private func dock(_ post: Post, isOpen: Bool, height: CGFloat) -> some View {
        let width: CGFloat = isOpen ? Self.sideWidth : clean?.width(post) ?? 340, shape = RoundedRectangle(cornerRadius: isOpen ? 32 : 27, style: .continuous)
        return ZStack(alignment: .topLeading) {
            if isOpen {
                // 一开始就按最终大小排好，长的过程里不重排
                PostPanel(post: post, model: model, isDocked: true) { withAnimation(.smooth(duration: 0.4)) { showsPanel = false } }
                    .id(post.id)
                    .frame(width: Self.sideWidth, height: height)
                    .transition(.opacity)
            } else {
                GlassBar(post: post, model: model, clean: clean, hasGlass: false, locksSpeed: locksSpeed, scrub: $scrub, burst: { hearts.pop(at: $0, size: 40) }) { opened(post) }
                    .frame(width: width)
                    .transition(.opacity)
            }
        }
        .frame(width: width, height: isOpen ? height : isClean ? 44 : 54, alignment: .topLeading)
        .clipShape(shape)
        .glassEffect(.regular.tint(.black.opacity(isOpen ? 0.28 : 0)), in: shape)
    }

    /// 半折时的另一半：上面一条进度和前后翻，下面是作品详情和评论。直接写在底色上，不再套卡片
    private func deck(_ post: Post, in area: CGRect, trailing: CGFloat, holdsControls: Bool, bottom: CGFloat) -> some View {
        VStack(spacing: 0) {
            if holdsControls { controls(post).padding(.horizontal, 16).padding(.top, 14) }
            PostPanel(post: post, model: model, isDocked: true, bottomGap: bottom) {}
                .id(post.id)
        }
        .padding(.trailing, trailing)
        .frame(width: area.width, height: area.height)
        .position(x: area.midX, y: area.midY)
        .transition(.opacity)
    }

    /// 半折时的进度和前后翻
    private func controls(_ post: Post) -> some View {
        HStack(spacing: 10) {
            if writes {
                DanmakuBar { try await model.pool.sendDanmaku($0) } close: { withAnimation(.smooth(duration: 0.3)) { writes = false } }
            } else {
                VolumeHost()
                GlassBar(post: post, model: model, isCompact: true, locksSpeed: locksSpeed, scrub: $scrub) {}
                step("上一条", "chevron.up", -1).disabled(model.index == 0)
                step("下一条", "chevron.down", 1)
            }
        }
    }

    private func step(_ name: String, _ symbol: String, _ by: Int) -> some View {
        Button(name, systemImage: symbol) { model.onStep?(by) }
            .labelStyle(.iconOnly).font(.system(size: 16, weight: .semibold)).buttonStyle(.plain)
            .frame(width: 44, height: 44).contentShape(.circle)
            .glassEffect(.regular, in: .circle)
    }

    /// 画面差不多和屏幕一样宽时，左右边跟画面对齐；画面窄就收在它里面
    private func barWidth(_ media: CGFloat, in stage: CGFloat) -> CGFloat {
        media > stage - 60 ? 460 : min(max(media - 24, 300), 460)
    }

    // MARK: 轮盘

    /// 长按轮盘倍速的档位，设置里可调（1.5 / 2 / 3），默认 1.5
    private var wheelSpeed: Float {
        let v = UserDefaults.standard.double(forKey: "play.wheelSpeed")
        return v > 0 ? Float(v) : 1.5
    }

    /// 轮盘上的四颗：清晰度（点一下切下一档）、倍速、保存、不感兴趣
    private func wheelPetals(_ post: Post) -> [WheelPetal] {
        let tools = PostTools(post: post, model: model, client: client, router: router)
        let q = model.pool.clock.pendingQuality ?? model.pool.clock.quality
        return [
            // 清晰度松手后单独弹档位（见 wheelEnded），这里不直接动作
            WheelPetal(icon: "sparkles.tv", title: "清晰度", value: q.title, run: {}),
            // 拉黑：松手真拉黑当前作者（抖音接口），并从流里移除这条
            WheelPetal(icon: "person.slash", title: "拉黑", run: tools.blockAuthor),
            WheelPetal(icon: "square.and.arrow.down", title: "保存", run: tools.save),
            WheelPetal(icon: "hand.thumbsdown", title: "不感兴趣", run: tools.dislike),
        ]
    }

    private func wheelBegan(_ p: CGPoint, width: CGFloat, full: CGFloat) {
        guard !isClean, !showsPanel, let post = model.current, !post.isGallery, post.live == nil else { return }
        // 圆心收一收，让四颗都落在屏幕里
        let edge = VideoWheel.radius + 70
        wheelPostID = post.id
        wheelCenter = CGPoint(x: min(max(p.x, edge), width - edge), y: min(max(p.y, edge), full - edge))
        wheelMain = nil
    }

    private func wheelMoved(_ p: CGPoint) {
        guard let c = wheelCenter else { return }
        wheelMain = VideoWheel.pick(center: c, finger: p)
    }

    private func cancelWheel() {
        wheelCenter = nil
        wheelMain = nil
        wheelPostID = nil
        qualityAt = nil
    }

    private func wheelEnded(_ committed: Bool) {
        let center = wheelCenter, m = wheelMain
        let postID = wheelPostID
        cancelWheel()
        guard committed, isFront, scenePhase == .active, let post = model.current, post.id == postID, let m else { return }
        // 清晰度：松手后弹档位条让你选；其余直接执行
        if m == 0, !post.qualities.isEmpty {
            withAnimation(.smooth(duration: 0.2)) { qualityAt = center?.y }
            return
        }
        let petals = wheelPetals(post)
        if petals.indices.contains(m) { petals[m].run() }
    }

    private func closePanel() {
        isClosing = true
        sheetHeight = 0
    }

    private func opened(_ post: Post) {
        isClosing = false
        if let room = post.live { router.open(.live(room, "panel", glass)) } else { withAnimation(.smooth(duration: 0.4)) { showsPanel = true } }
    }

    /// 面板收起来，玻璃条变成输入框
    private func write() {
        guard client.session == .signedIn else { router.showsLogin = true; return }
        DanmakuSettings.shared.isOn = true
        client.composeBegan()
        showsPanel = false
        withAnimation(.smooth(duration: 0.3)) { writes = true }
    }

    private func tapped(_ post: Post, at point: CGPoint) -> Bool {
        if showsTools { showsTools = false; return true }
        if isClean { return false }
        if writes { withAnimation(.smooth(duration: 0.3)) { writes = false }; return true }
        if showsPanel { withAnimation(.smooth(duration: 0.4)) { showsPanel = false }; return true }
        if let room = post.live { router.open(.live(room, "panel", glass)); return true }
        if captionHit.contains(point) { withAnimation(.smooth(duration: 0.3)) { readsAll.toggle() }; return true }
        return false
    }

    private func like(_ post: Post, at point: CGPoint) {
        guard post.live == nil else { return }
        guard client.session == .signedIn else { router.showsLogin = true; return }
        hearts.pop(at: point)
        Hearts.buzz()
        Reactions.of(post).setLike(true, post, client: client, router: router)
    }

    /// 「全屏观看」：频道栏旁边和单独看时共用
    private var theaterEntry: some View {
        Button { showsTools = false; Orientation.shared.turn(landscape: true) } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 40, height: 40).contentShape(.circle)
                .glassEffect(.regular.tint(.black.opacity(0.07)), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("全屏观看")
    }
}

/// 系统面板开始关的那一刻就通知，SwiftUI 的 isPresented 要等关完才变
private struct SheetClosing: UIViewControllerRepresentable {
    let action: () -> Void
    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ vc: Probe, context: Context) { vc.action = action }

    final class Probe: UIViewController {
        var action: (() -> Void)?
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let c = transitionCoordinator, c.isInteractive else { fire(); return }
            // 手指还按着时先不算，松手并且确定要关才通知
            c.notifyWhenInteractionChanges { [weak self] ctx in if !ctx.isCancelled { self?.fire() } }
        }
        /// 这个回调里系统关着动画，下一轮再动
        private func fire() { DispatchQueue.main.async { [action] in action?() } }
    }
}
