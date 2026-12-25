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

/// 详情页滚动区域在屏幕上的位置：上沿就是导航栏下沿
struct PlayerPage: Equatable {
    var top: CGFloat = 0
    var height: CGFloat = 0
}

extension EnvironmentValues {
    /// 这个详情页现在露在最上面（被别的页面盖住的那层不能抢画面）
    @Entry var playerPageVisible = true
    @Entry var playerPage = PlayerPage()
}

/// 窗口现在该在哪里、多大。往下滚时上沿停在导航栏下面，下沿继续跟着页面走，画面随之缩小，缩到最小就固定住
private struct PlayerPin {
    /// 固定住时离导航栏、离下面内容的空隙
    static let gap: CGFloat = 8
    let top: CGFloat
    let least: CGFloat
    let height: CGFloat

    init(page: PlayerPage, height: CGFloat) {
        top = page.top + Self.gap
        self.height = max(1, height)
        // 手机缩到七成；iPad 的窗口高，再小一点，下面留出大半屏
        least = self.height * min(0.7, max(0.55, page.height * 0.36 / self.height))
    }

    /// y：封面位置的上沿现在在屏幕上哪里
    func scale(_ y: CGFloat) -> CGFloat { y >= top ? 1 : max(least, height - (top - y)) / height }
    func offset(_ y: CGFloat) -> CGFloat { max(0, top - y) }
    /// 窗口下沿比封面原来的下沿低多少（缩完以后才有）
    func below(_ y: CGFloat) -> CGFloat { max(0, top + least - (y + height)) }
    /// 内容滚到底板后面之前，底板已经完全盖住
    func shade(_ y: CGFloat) -> Double { min(1, max(0, (top - y) / max(1, (height - least) * 0.5))) }
}

/// 详情页封面位置上的播放窗口，和封面一样大，往下滚时缩小并停在导航栏下面。
/// 点全屏按钮、手机横过来时画面搬到 PlayerScreen，播放器还是同一个，不重新加载。
/// 用的时候要加 .zIndex(1)，下面的内容才会从它后面滚过去。
struct PlayerWindow: View {
    let player: PlayerModel
    var ratio: CGFloat = 16 / 9
    let radius: CGFloat
    @Environment(\.playerPageVisible) private var visible
    @Environment(\.playerPage) private var page
    @State private var height: CGFloat = 0

    /// 底板往上多伸一截，把导航栏后面也垫上
    private static let above: CGFloat = 300

    var body: some View {
        let pin = PlayerPin(page: page, height: height)
        let above = Self.above
        Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .overlay(alignment: .top) {
                // 不透明的底板：缩小后两边和上面不能透出页面内容。下沿一直比画面下沿低一点
                Color(.systemBackground)
                    .frame(height: above + pin.height + PlayerPin.gap)
                    .padding(.horizontal, -40)
                    .contentShape(.rect)
                    .visualEffect { view, proxy in
                        let y = proxy.frame(in: .global).minY
                        return view.offset(y: pin.below(y) - above).opacity(pin.shade(y))
                    }
            }
            .overlay {
                ZStack {
                    Color.black
                    // 全屏时画面不在这里；回来时重新建一个，画面跟着搬回来
                    if visible, !player.fullscreen { InlinePlayer(model: player) }
                }
                .clipShape(.rect(cornerRadius: radius, style: .continuous))
                .visualEffect { view, proxy in
                    let y = proxy.frame(in: .global).minY
                    return view.scaleEffect(pin.scale(y), anchor: .top).offset(y: pin.offset(y))
                }
            }
    }
}

/// 能放视频的详情页：离开时关掉窗口里的播放器
struct PlayerSlot<Content: View>: View {
    let model: NativeModel
    /// 这一页的名字；换了电脑地址、界面重建后还是同一个
    let key: String
    @ViewBuilder let content: Content
    @State private var visible = false
    @State private var page = PlayerPage()

    var body: some View {
        let player = model.player
        ScrollView { content }
            // 固定住的窗口紧挨着导航栏，系统在导航栏下面加的模糊会糊到它；底板已经挡住内容，用不着
            .scrollEdgeEffectHidden(visible && player.inSlot(key), for: .top)
            .onGeometryChange(for: PlayerPage.self) {
                let frame = $0.frame(in: .global)
                return PlayerPage(top: frame.minY, height: frame.height)
            } action: { page = $0 }
            .environment(\.playerPageVisible, visible)
            .environment(\.playerPage, page)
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
