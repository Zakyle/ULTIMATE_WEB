import SwiftUI

// ---------- 随机流：本地库 + 已缓存的预览库，随机一页页往下翻

struct FeedItem: Identifiable {
    let id: String
    let contentId: String
    let detailId: String
    let route: String
    let image: URL?
    let title: String
    let author: String
    let page: Int
    let preview: Bool

    init(_ item: JSON, index: Int, api: Api) {
        id = "\(index)-" + item.str("content_id")
        contentId = item.str("content_id")
        detailId = item.str("detail_id")
        route = item.str("detail_route_name")
        image = api.url(item.str("image_url"))
        title = item.str("title")
        author = item.str("author")
        page = item.int("page_num")
        preview = item.str("source") == "preview"
    }
}

@MainActor
@Observable
final class FeedState {
    let api: Api
    let content: ContentKind
    private(set) var items: [FeedItem] = []
    private(set) var loading = false
    private(set) var error = ""
    @ObservationIgnored private var session = ""

    init(api: Api, content: ContentKind) {
        self.api = api
        self.content = content
    }

    func start(fresh: Bool) async {
        loading = true
        error = ""
        do {
            let body: JSON = fresh && !session.isEmpty ? ["session_id": session] : ["mode": content.rawValue]
            let data = try await api.call(fresh && !session.isEmpty ? "/v1/feed/session/refresh" : "/v1/feed/session", method: "POST", body: body) as? JSON ?? [:]
            session = data.str("session_id")
            items = []
            loading = false
            await more()
        } catch {
            self.error = error.localizedDescription
            loading = false
        }
    }

    func more() async {
        guard !loading else { return }
        if session.isEmpty {
            await start(fresh: false)
            return
        }
        loading = true
        do {
            let data = try await api.object("/v1/feed/items", [("session_id", session), ("limit", "16")])
            let base = items.count
            items += data.list("items").enumerated().map { FeedItem($0.element, index: base + $0.offset, api: api) }
            if items.isEmpty { error = "本地库里还没有可以随机看的\(content.noun)" }
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

struct RandomFeedView: View {
    @Bindable var model: NativeModel
    @Namespace private var zoom

    var body: some View {
        NavigationStack(path: $model.randomPath) {
            FeedHome(model: model)
                .navigationDestination(for: NativeRoute.self) { RouteView(model: model, route: $0, zoom: zoom) }
        }
        .nativeSheets(model, active: model.overlayRoot == nil && model.shownPage == .random)
        .onChange(of: model.randomPath.isEmpty) { _, empty in
            if empty { model.release() }
        }
    }
}

private struct FeedHome: View {
    let model: NativeModel
    @State private var comic: FeedState?
    @State private var video: FeedState?
    @State private var current: String?
    @State private var overlay = true

    private var content: ContentKind { model.mode == "video" ? .video : .comic }
    private var state: FeedState? { content == .video ? video : comic }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                if let state {
                    if state.items.isEmpty {
                        if state.loading {
                            ProgressView("正在准备随机序列…").tint(.white).foregroundStyle(.white)
                        } else {
                            ContentUnavailableView {
                                Label("随机流是空的", systemImage: "shuffle")
                            } description: {
                                Text(state.error.isEmpty ? "本地库和已缓存的预览库里还没有\(content.noun)" : state.error)
                            } actions: {
                                Button("重试") { Task { await state.start(fresh: false) } }.buttonStyle(.glass)
                            }
                            .foregroundStyle(.white)
                        }
                    } else {
                        pages(state, size: geo.size)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .top) { if overlay { topBar } }
        .task(id: content) {
            if content == .video, video == nil { video = FeedState(api: model.api, content: .video) }
            if content == .comic, comic == nil { comic = FeedState(api: model.api, content: .comic) }
            if let state, state.items.isEmpty { await state.start(fresh: false) }
        }
    }

    private func pages(_ state: FeedState, size: CGSize) -> some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(state.items) { item in
                    FeedPage(item: item, overlay: overlay, open: { open(item) })
                        .frame(width: size.width, height: size.height)
                        .contentShape(.rect)
                        .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { overlay.toggle() } }
                        .onAppear {
                            if let index = state.items.firstIndex(where: { $0.id == item.id }), index >= state.items.count - 4 {
                                Task { await state.more() }
                            }
                            // 预取后面几张
                            if let index = state.items.firstIndex(where: { $0.id == item.id }) {
                                for next in state.items.dropFirst(index + 1).prefix(3) { ImageStore.shared.prefetch(next.image, size: 1800) }
                            }
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $current)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(content == .video ? "视频随机流" : "漫画随机流").font(.headline)
                Text("本地库 + 已缓存预览库 · 点图片显示或隐藏信息").font(.caption2).foregroundStyle(.white.opacity(0.7))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.6), radius: 4)
            Spacer()
            Button {
                Task {
                    current = nil
                    await state?.start(fresh: true)
                }
            } label: {
                Image(systemName: "shuffle").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
            }
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("换一组随机序列")
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .transition(.opacity)
    }

    private func open(_ item: FeedItem) {
        switch item.route {
        case "ComicDetail": model.push(.comic(item.detailId))
        case "VideoDetail": model.push(.video(item.detailId))
        case "RecommendationDetail": model.push(.preview(item.detailId, .comic))
        case "VideoRecommendationDetail": model.push(.preview(item.detailId, .video))
        default: model.toast.show("这一项暂时打不开详情")
        }
    }
}

/// 一页：整张图，双指放大，底下是标题和「查看详情」
private struct FeedPage: View {
    let item: FeedItem
    let overlay: Bool
    let open: () -> Void
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        ZStack(alignment: .bottom) {
            RemoteImage(item.image, size: 1800, mode: .fit)
                .scaleEffect(scale * pinch)
                .gesture(
                    MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { value in
                            withAnimation(.spring(duration: 0.3)) { scale = max(1, min(4, scale * value.magnification)) }
                        }
                )
                .onTapGesture(count: 2) { withAnimation(.spring(duration: 0.3)) { scale = scale > 1 ? 1 : 2 } }
            if overlay {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        CoverTag(text: item.preview ? "预览缓存" : "本地库", tint: item.preview ? .orange.opacity(0.85) : .black.opacity(0.62))
                        if item.page > 0 { CoverTag(text: "第 \(item.page) 页") }
                    }
                    Text(item.title.isEmpty ? item.contentId : item.title).font(.headline).lineLimit(2)
                    if !item.author.isEmpty { Text(item.author).font(.subheadline).foregroundStyle(.white.opacity(0.8)) }
                    Button(action: open) {
                        Text("查看详情").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 28)
                    }
                    .buttonStyle(.glassProminent)
                }
                .foregroundStyle(.white)
                .padding(16)
                .padding(.bottom, 90)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                .transition(.opacity)
            }
        }
        .clipped()
    }
}
