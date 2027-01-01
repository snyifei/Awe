// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 禁止误触点赞：开着时点爱心图标不点赞，详细设置里可开关，默认开
enum LikeGuard {
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "play.noLike") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "play.noLike") }
    }
}

/// 看视频时角上那颗按钮里的工具：搜索，和这条作品的播放设置
struct WatchTools: View {
    let model: FeedModel
    /// 四条主要的流：没有返回键，回首页和「我」放在这里
    let isMain: Bool
    let press: ToolPress
    let namesOnRight: Bool
    let room: CGFloat
    let opensUp: Bool
    @Binding var isOpen: Bool
    let onShow: (Bool) -> Void
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router

    var body: some View { ToolStrip(items: items, press: press, namesOnRight: namesOnRight, room: room, opensUp: opensUp, isOpen: $isOpen, onShow: onShow) }

    private var items: [ToolItem] {
        let search = ToolItem(title: "搜索", symbol: "magnifyingglass", action: .run { router.open(.search) })
        let settings = ToolItem(title: "设置", symbol: "gearshape", action: .run { router.open(.settings) })
        let me = ToolItem(title: "我", symbol: "person", action: .run { router.open(.me) })
        // 数据流没有下拉刷新，换一批放这里
        let refresh = ToolItem(title: "刷新", symbol: "arrow.clockwise", action: .run { Task { await model.reload() } })
        let head = isMain ? [refresh, me, search] : [search]
        guard let post = model.current, post.live == nil else { return head + [settings] }

        let tools = PostTools(post: post, model: model, client: client, router: router)
        if post.isGallery {
            return head + [
                    ToolItem(title: "保存", symbol: "square.and.arrow.down", action: .run(tools.save)),
                    ToolItem(title: "不感兴趣", symbol: "hand.thumbsdown", action: .run(tools.dislike)), settings]
        }
        // 视频的那些（听抖音、倍速、清晰度、保存、不感兴趣）挪到长按画面的轮盘里了，工具只留导航和弹幕开关
        let danmaku = ToolItem(title: DanmakuSettings.shared.isOn ? "弹幕开" : "弹幕关", symbol: "captions.bubble", text: "弹", slashed: !DanmakuSettings.shared.isOn, action: .run { DanmakuSettings.shared.isOn.toggle() })
        let noLike = ToolItem(title: LikeGuard.isOn ? "禁止点赞开" : "禁止点赞关", symbol: LikeGuard.isOn ? "heart.slash" : "heart", action: .run { LikeGuard.isOn.toggle() })
        return head + [danmaku, noLike, settings]
    }
}

/// 对一条作品能做的事，工具条和面板里的「更多」共用
@MainActor
struct PostTools {
    let post: Post
    let model: FeedModel
    let client: AweClient
    let router: Router

    /// 长按锁定的速度不一定在这几档里，也要列出来
    var rates: [Float] { Set([0.5, 0.75, 1, 1.25, 1.5, 2, 3, model.pool.rate]).sorted() }

    func save() {
        router.say("正在保存")
        Task {
            do { try await PhotoSaver.save(post); router.say("已保存到相册") } catch { router.handle(error) }
        }
    }

    func blockAuthor() {
        guard client.session == .signedIn else { router.showsLogin = true; return }
        let author = post.author
        model.remove(post)
        Task { do { try await client.block(author); router.say("已拉黑 \(author.name)") } catch { router.handle(error) } }
    }

    func dislike() {
        guard client.session == .signedIn else { router.showsLogin = true; return }
        model.remove(post)
        Task { do { try await client.notInterested(post); router.say("将减少推荐此类内容") } catch { router.handle(error) } }
    }
}
