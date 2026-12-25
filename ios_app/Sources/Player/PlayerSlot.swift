import SwiftUI

/// 详情页的「播放」按钮：正在这一页的窗口里放时变成暂停 / 继续
struct PlayButton: View {
    let player: PlayerModel
    let key: String
    let label: String
    let play: () -> Void

    var body: some View {
        let open = player.inSlot(key)
        Button { if open { player.toggle() } else { play() } } label: {
            Label(open ? (player.isPlaying ? "暂停" : "继续播放") : label, systemImage: open && player.isPlaying ? "pause.fill" : "play.fill")
                .font(.headline).frame(maxWidth: .infinity).frame(height: 30)
        }
        .buttonStyle(.glassProminent)
    }
}

extension EnvironmentValues {
    /// 这个详情页现在露在最上面（被别的页面盖住的那层不能抢画面）
    @Entry var playerPageVisible = true
}

/// 详情页封面位置上的播放窗口，和封面一样大，跟着页面一起滚。
/// 点全屏按钮、手机横过来时画面搬到 PlayerScreen，播放器还是同一个，不重新加载。
struct PlayerWindow: View {
    let player: PlayerModel
    var ratio: CGFloat = 16 / 9
    let radius: CGFloat
    @Environment(\.playerPageVisible) private var visible

    var body: some View {
        Color.black
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                // 全屏时画面不在这里；回来时重新建一个，画面跟着搬回来
                if visible, !player.fullscreen { InlinePlayer(model: player) }
            }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
    }
}

/// 能放视频的详情页：离开时关掉窗口里的播放器，在下面点了播放就滚回最上面
struct PlayerSlot<Content: View>: View {
    let model: NativeModel
    /// 这一页的名字；换了电脑地址、界面重建后还是同一个
    let key: String
    @ViewBuilder let content: Content
    @State private var visible = false
    @State private var position = ScrollPosition(edge: .top)
    /// 封面位置大半滚出去了
    @State private var away = false

    var body: some View {
        let player = model.player
        ScrollView { content }
            .scrollPosition($position)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 120 } action: { _, far in away = far }
            .environment(\.playerPageVisible, visible)
            // 在下面的列表里点了一集
            .onChange(of: player.starts) {
                guard visible, away, player.inSlot(key) else { return }
                withAnimation(.smooth(duration: 0.35)) { position.scrollTo(edge: .top) }
            }
            .onAppear {
                guard !visible else { return }
                visible = true
                player.pageShown(key)
            }
            .onDisappear {
                // 全屏看预览图时这一页还在
                guard visible, model.gallery == nil else { return }
                visible = false
                player.pageHidden(key)
            }
    }
}
