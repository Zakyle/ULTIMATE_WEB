import SwiftUI
import UIKit

/// 原生漫画阅读器：左右翻页（可从右往左）或上下滚动，双指 / 双击放大，前后几页提前解码好。
/// 打不开的（加密压缩包等）交给网页的阅读器。
struct ReaderSettings: Equatable {
    enum Mode: String, CaseIterable, Identifiable {
        case paged, scroll
        var id: String { rawValue }
        var label: String { self == .paged ? "左右翻页" : "上下滚动" }
    }

    enum Background: String, CaseIterable, Identifiable {
        case black, gray, white, sepia
        var id: String { rawValue }
        var label: String {
            switch self {
            case .black: "黑"
            case .gray: "灰"
            case .white: "白"
            case .sepia: "护眼"
            }
        }
        var color: Color {
            switch self {
            case .black: .black
            case .gray: Color(white: 0.2)
            case .white: .white
            case .sepia: Color(red: 0.96, green: 0.92, blue: 0.82)
            }
        }
    }

    var mode = Mode.paged
    var rightToLeft = false
    var background = Background.black
    var keepAwake = true

    static func load() -> ReaderSettings {
        let d = UserDefaults.standard
        var value = ReaderSettings()
        value.mode = Mode(rawValue: d.string(forKey: "reader.mode") ?? "") ?? .paged
        value.rightToLeft = d.bool(forKey: "reader.rtl")
        value.background = Background(rawValue: d.string(forKey: "reader.background") ?? "") ?? .black
        value.keepAwake = d.object(forKey: "reader.keepAwake") as? Bool ?? true
        return value
    }

    func save() {
        let d = UserDefaults.standard
        d.set(mode.rawValue, forKey: "reader.mode")
        d.set(rightToLeft, forKey: "reader.rtl")
        d.set(background.rawValue, forKey: "reader.background")
        d.set(keepAwake, forKey: "reader.keepAwake")
    }
}

@MainActor
@Observable
final class ReaderModel {
    struct Chapter: Identifiable, Hashable {
        let title: String
        let start: Int
        var id: Int { start }
    }

    let api: Api
    let id: String
    let startPage: Int
    private(set) var title = ""
    private(set) var pages: [URL] = []
    /// 每页的高 / 宽，0 表示不知道
    private(set) var ratios: [CGFloat] = []
    private(set) var chapters: [Chapter] = []
    private(set) var loading = true
    /// 当前页，从 1 开始
    private(set) var page = 1
    /// 滚动位置（ScrollView 用），改它就会跳页
    var position: Int?
    var menu = false
    var settings = ReaderSettings.load() {
        didSet {
            settings.save()
            UIApplication.shared.isIdleTimerDisabled = settings.keepAwake
        }
    }

    private let onClose: (Int) -> Void
    private let fallback: () -> Void
    private let openedAt = Date()
    /// 解码到多大：屏幕长边的像素，放大时也够清楚
    let pixels: Int
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var savedPage = 0
    @ObservationIgnored private var closed = false
    /// 菜单里点了「网页版阅读器」，参数是当前页
    @ObservationIgnored var onWebOpen: ((Int) -> Void)?

    init(api: Api, id: String, startPage: Int, onClose: @escaping (Int) -> Void, fallback: @escaping () -> Void) {
        self.api = api
        self.id = id
        self.startPage = startPage
        self.onClose = onClose
        self.fallback = fallback
        let bounds = UIScreen.main.bounds
        pixels = min(3200, Int(max(bounds.width, bounds.height) * UIScreen.main.scale))
    }

    var count: Int { pages.count }

    func load() async {
        let images = (try? await api.call("/v1/comic/images", [("comic_id", id)])) as? [String] ?? []
        guard !images.isEmpty else { return fallback() }
        let detail = (try? await api.object("/v1/comic/detail", [("comic_id", id)])) ?? [:]
        let dims = (try? await api.object("/v1/comic/page_dims", [("comic_id", id)]))?["dims"] as? [Any] ?? []
        title = detail.str("title")
        chapters = detail.list("chapters")
            .map { Chapter(title: $0.str("title"), start: $0.int("start_page")) }
            .filter { $0.start > 0 }
        pages = images.compactMap { api.url($0) }
        ratios = pages.indices.map { index in
            guard index < dims.count, let pair = dims[index] as? [NSNumber], pair.count == 2, pair[0].doubleValue > 0 else { return 0 }
            return CGFloat(pair[1].doubleValue / pair[0].doubleValue)
        }
        let first = min(max(1, startPage > 0 ? startPage : detail.int("current_page")), max(1, pages.count))
        savedPage = first
        page = first
        position = first
        loading = false
        preload()
    }

    func ratio(_ number: Int) -> CGFloat {
        let value = number - 1 < ratios.count && number >= 1 ? ratios[number - 1] : 0
        return value > 0 ? value : 1.42
    }

    func image(_ number: Int) async -> UIImage? {
        guard number >= 1, number <= pages.count else { return nil }
        return await ImageStore.shared.image(pages[number - 1], size: pixels)
    }

    /// 滚动停在了哪一页
    func scrolled(to number: Int?) {
        guard let number, number != page, number >= 1, number <= count else { return }
        page = number
        preload()
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    func jump(_ number: Int, animated: Bool = false) {
        let target = min(max(1, number), count)
        if animated {
            withAnimation(.snappy(duration: 0.28)) { position = target }
        } else {
            position = target
        }
        scrolled(to: target)
    }

    /// 点了屏幕：x 是左右位置（0～1）。两边翻页，中间呼出菜单。
    func tap(_ x: CGFloat) {
        if menu {
            menu = false
            return
        }
        let forward = settings.rightToLeft ? x < 0.3 : x > 0.7
        let backward = settings.rightToLeft ? x > 0.7 : x < 0.3
        if forward, page < count {
            jump(page + 1, animated: true)
        } else if backward, page > 1 {
            jump(page - 1, animated: true)
        } else if !forward, !backward {
            menu = true
        }
    }

    private func preload() {
        for number in (page - 2)...(page + 4) where number >= 1 && number <= count && number != page {
            ImageStore.shared.prefetch(pages[number - 1], size: pixels)
        }
    }

    private func save() {
        guard page != savedPage, count > 0 else { return }
        savedPage = page
        api.send("/v1/comic/progress", method: "PUT", body: ["comic_id": id, "current_page": page])
    }

    func close() {
        guard !closed else { return }
        closed = true
        saveTask?.cancel()
        save()
        let seconds = Int(Date.now.timeIntervalSince(openedAt))
        if seconds >= 3 { api.send("/v1/comic/activity", body: ["comic_id": id, "read_seconds": seconds]) }
        UIApplication.shared.isIdleTimerDisabled = false
        onClose(page)
    }

    /// 网页版阅读器设置更多
    func openWeb() {
        guard !closed else { return }
        closed = true
        saveTask?.cancel()
        save()
        UIApplication.shared.isIdleTimerDisabled = false
        onWebOpen?(page)
    }
}

struct ReaderScreen: View {
    @Bindable var model: ReaderModel
    @State private var sliderValue = 1.0
    @State private var sliding = false

    var body: some View {
        ZStack {
            model.settings.background.color.ignoresSafeArea()
            if model.loading {
                ProgressView().tint(.gray)
            } else if model.settings.mode == .paged {
                PagedReader(model: model)
            } else {
                ScrollReader(model: model)
            }
            if model.menu, !model.loading {
                chrome.transition(.opacity)
            } else if !model.loading, model.count > 0 {
                VStack {
                    Spacer()
                    Text("\(model.page) / \(model.count)")
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.45), in: .capsule)
                        .padding(.bottom, 6)
                }
                .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.menu)
        .statusBarHidden(!model.menu)
        .persistentSystemOverlays(model.menu ? .automatic : .hidden)
        .task { await model.load() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = model.settings.keepAwake }
        .onChange(of: model.position) { _, value in model.scrolled(to: value) }
    }

    private var chrome: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { model.close() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44)
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("返回")
                Text(model.title)
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .shadow(color: .black.opacity(0.5), radius: 4)
                Menu { settingsMenu } label: {
                    Image(systemName: "textformat.size").font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44)
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("阅读设置")
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            Spacer()
            VStack(spacing: 10) {
                HStack {
                    Text("\(sliding ? Int(sliderValue) : model.page) / \(model.count)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Spacer()
                    if model.chapters.count > 1 {
                        Menu {
                            ForEach(model.chapters) { chapter in
                                Button(chapter.title) { model.jump(chapter.start) }
                            }
                        } label: {
                            Label("目录", systemImage: "list.bullet").font(.subheadline)
                        }
                    }
                }
                if model.count > 1 {
                    Slider(value: $sliderValue, in: 1...Double(model.count), step: 1) { editing in
                        sliding = editing
                        if !editing { model.jump(Int(sliderValue)) }
                    }
                    .environment(\.layoutDirection, model.settings.mode == .paged && model.settings.rightToLeft ? .rightToLeft : .leftToRight)
                }
            }
            .padding(16)
            .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .onAppear { sliderValue = Double(model.page) }
        .onChange(of: model.page) { _, value in if !sliding { sliderValue = Double(value) } }
    }

    @ViewBuilder private var settingsMenu: some View {
        Picker("翻页方式", selection: $model.settings.mode) {
            ForEach(ReaderSettings.Mode.allCases) { Text($0.label).tag($0) }
        }
        if model.settings.mode == .paged {
            Toggle("从右往左翻（日漫）", isOn: $model.settings.rightToLeft)
        }
        Picker("背景", selection: $model.settings.background) {
            ForEach(ReaderSettings.Background.allCases) { Text($0.label).tag($0) }
        }
        Toggle("保持屏幕常亮", isOn: $model.settings.keepAwake)
        Divider()
        Button("网页版阅读器（更多设置）", systemImage: "safari") { model.openWeb() }
    }
}

// ---------- 左右翻页

private struct PagedReader: View {
    @Bindable var model: ReaderModel

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(1...max(1, model.count), id: \.self) { number in
                    ZoomPage(model: model, number: number)
                        .environment(\.layoutDirection, .leftToRight)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(number)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $model.position)
        .scrollIndicators(.hidden)
        .ignoresSafeArea()
        .environment(\.layoutDirection, model.settings.rightToLeft ? .rightToLeft : .leftToRight)
    }
}

private struct ZoomPage: View {
    let model: ReaderModel
    let number: Int
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                ZoomView(image: image) { x in model.tap(x) }
            } else {
                ProgressView()
                    .tint(.gray)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                    .onTapGesture { model.menu.toggle() }
            }
        }
        .task(id: number) { image = await model.image(number) }
    }
}

/// 一页图：双指放大、双击放大 / 还原，单击告诉外面点在哪
private struct ZoomView: UIViewRepresentable {
    let image: UIImage
    let onTap: (CGFloat) -> Void

    func makeUIView(context: Context) -> ZoomScrollView {
        let view = ZoomScrollView()
        view.onTap = onTap
        view.show(image)
        return view
    }

    func updateUIView(_ view: ZoomScrollView, context: Context) {
        view.onTap = onTap
        if view.image !== image { view.show(image) }
    }
}

final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    var onTap: ((CGFloat) -> Void)?
    var image: UIImage? { imageView.image }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 4
        bouncesZoom = true
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        backgroundColor = .clear
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        single.require(toFail: double)
        addGestureRecognizer(double)
        addGestureRecognizer(single)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ image: UIImage) {
        imageView.image = image
        zoomScale = 1
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale <= minimumZoomScale, imageView.frame.size != bounds.size {
            imageView.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        onTap?((point.x - bounds.minX) / max(1, bounds.width))
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        let point = gesture.location(in: imageView)
        let scale: CGFloat = 2.5
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}

// ---------- 上下滚动

private struct ScrollReader: View {
    @Bindable var model: ReaderModel

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(1...max(1, model.count), id: \.self) { number in
                    StripPage(model: model, number: number).id(number)
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: $model.position, anchor: .top)
        .scrollIndicators(.hidden)
        .ignoresSafeArea()
        .onTapGesture { model.menu.toggle() }
    }
}

private struct StripPage: View {
    let model: ReaderModel
    let number: Int
    @State private var image: UIImage?

    var body: some View {
        let ratio = image.map { $0.size.height / max(1, $0.size.width) } ?? model.ratio(number)
        Group {
            if let image {
                Image(uiImage: image).resizable()
            } else {
                Color.gray.opacity(0.08).overlay {
                    Text("\(number)").font(.title3.monospacedDigit()).foregroundStyle(.gray)
                }
            }
        }
        .aspectRatio(1 / ratio, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .task(id: number) { image = await model.image(number) }
    }
}
