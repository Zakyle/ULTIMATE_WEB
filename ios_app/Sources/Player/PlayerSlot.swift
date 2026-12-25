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

/// 详情页里的窗口播放：画面钉在顶栏下面，下面的内容照常滚。
/// 点全屏按钮、手机横过来时画面搬到 PlayerScreen，播放器还是同一个，不重新加载。
struct PlayerSlot<Content: View>: View {
    let model: NativeModel
    /// 这一页的名字；换了电脑地址、界面重建后还是同一个
    let key: String
    @ViewBuilder let content: Content
    @State private var visible = false
    @State private var size = CGSize.zero

    var body: some View {
        let player = model.player
        let playing = visible && player.inSlot(key)
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    content
                } header: {
                    if playing {
                        ZStack {
                            Color.black
                            // 全屏时画面不在这里；回来时重新建一个，画面跟着搬回来
                            if !player.fullscreen { InlinePlayer(model: player) }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: min(size.width * 9 / 16, size.height * 0.45))
                    }
                }
            }
        }
        .scrollEdgeEffectStyle(playing ? ScrollEdgeEffectStyle.hard : ScrollEdgeEffectStyle.automatic, for: .top)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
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
