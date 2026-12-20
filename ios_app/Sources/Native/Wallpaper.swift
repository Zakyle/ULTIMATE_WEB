import CoreImage
import Observation
import PhotosUI
import SwiftUI
import UIKit

// ---------- 自己选的壁纸：铺在原生页面最底下，上面盖一层底色让字看得清。图片缩小后只存在这台设备上。

@MainActor
@Observable
final class Wallpaper {
    static let shared = Wallpaper()
    static let maxBlur = 40.0

    /// 已经按模糊程度处理好的图；没设壁纸是 nil
    private(set) var shown: UIImage?
    /// 盖的那层底色有多浓，0～1
    var veil: Double {
        didSet { UserDefaults.standard.set(veil, forKey: "wallpaper.veil") }
    }
    var blur: Double {
        didSet {
            guard blur != oldValue else { return }
            UserDefaults.standard.set(blur, forKey: "wallpaper.blur")
            render(wait: true)
        }
    }

    @ObservationIgnored private var original: UIImage?
    @ObservationIgnored private var task: Task<Void, Never>?

    nonisolated private static var file: URL { URL.applicationSupportDirectory.appending(path: "wallpaper.jpg") }

    private init() {
        veil = UserDefaults.standard.object(forKey: "wallpaper.veil") as? Double ?? 0.6
        blur = UserDefaults.standard.double(forKey: "wallpaper.blur")
        task = Task { [weak self] in
            let image = await Task.detached { (try? Data(contentsOf: Self.file)).flatMap { UIImage(data: $0) } }.value
            guard let self, !Task.isCancelled, let image else { return }
            self.original = image
            self.render(wait: false)
        }
    }

    /// 选了一张图；打不开时返回假
    func set(_ data: Data) async -> Bool {
        let bounds = UIScreen.main.bounds
        let pixels = min(3000, Int(max(bounds.width, bounds.height) * UIScreen.main.scale))
        let image = await Task.detached { () -> UIImage? in
            // 先缩小再存，手机拍的原图太大
            guard let image = ImageStore.decode(data, pixels), let jpeg = image.jpegData(compressionQuality: 0.92) else { return nil }
            try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
            do { try jpeg.write(to: Self.file, options: .atomic) } catch { return nil }
            return image
        }.value
        guard let image else { return false }
        original = image
        render(wait: false)
        return true
    }

    func remove() {
        task?.cancel()
        original = nil
        shown = nil
        try? FileManager.default.removeItem(at: Self.file)
    }

    /// wait：拖着滑块时等停一下再算
    private func render(wait: Bool) {
        task?.cancel()
        guard let original else { return }
        let amount = blur
        guard amount > 0 else {
            shown = original
            return
        }
        task = Task { [weak self] in
            if wait { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled else { return }
            let image = await Task.detached { Self.blurred(original, amount) }.value
            guard !Task.isCancelled else { return }
            self?.shown = image
        }
    }

    nonisolated private static func blurred(_ image: UIImage, _ amount: Double) -> UIImage {
        guard let source = CIImage(image: image) else { return image }
        // 换算成和图片大小相称的半径
        let sigma = amount * Double(max(source.extent.width, source.extent.height)) / 900
        let output = source.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: source.extent)
        guard let result = CIContext().createCGImage(output, from: source.extent) else { return image }
        return UIImage(cgImage: result)
    }
}

/// 页面的底：有壁纸用壁纸，没有就是系统底色
struct PageBackdrop: View {
    var grouped = false

    var body: some View {
        let paper = Wallpaper.shared
        ZStack {
            Color(grouped ? .systemGroupedBackground : .systemBackground)
            if let image = paper.shown {
                Color.clear
                    .overlay { Image(uiImage: image).resizable().scaledToFill() }
                    .clipped()
                Color(.systemBackground).opacity(paper.veil)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// 滚动的原生页面用的底
    func pageBackground(grouped: Bool = false) -> some View {
        background { PageBackdrop(grouped: grouped) }
    }

    /// List / Form 页面：有壁纸时换掉系统的灰底。backdrop 为假时底由外面一层画
    func pageList(backdrop: Bool = true) -> some View {
        modifier(PageList(backdrop: backdrop))
    }
}

private struct PageList: ViewModifier {
    let backdrop: Bool

    func body(content: Content) -> some View {
        let on = Wallpaper.shared.shown != nil
        content
            .scrollContentBackground(on ? .hidden : .automatic)
            .background { if on, backdrop { PageBackdrop(grouped: true) } }
    }
}

/// 系统设置里的壁纸一节
struct WallpaperSettings: View {
    let model: NativeModel
    @State private var item: PhotosPickerItem?
    @State private var loading = false

    var body: some View {
        @Bindable var paper = Wallpaper.shared
        Section {
            PhotosPicker(selection: $item, matching: .images) {
                HStack {
                    Text(paper.shown == nil ? "选择图片" : "换一张")
                    if loading { Spacer(); ProgressView() }
                }
            }
            .disabled(loading)
            if paper.shown != nil {
                slider("淡化", value: $paper.veil, in: 0...0.95, text: "\(Int((paper.veil * 100).rounded()))%")
                slider("模糊", value: $paper.blur, in: 0...Wallpaper.maxBlur, text: "\(Int(paper.blur.rounded()))")
                Button("去掉壁纸", role: .destructive) { paper.remove() }
            }
        } header: {
            Text("壁纸")
        } footer: {
            Text("铺在首页、本地库、订阅、管理这些页面底下，只存在这台设备上。看不清字就把「淡化」调高。")
        }
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            loading = true
            Task {
                let data = try? await picked.loadTransferable(type: Data.self)
                var done = false
                if let data { done = await paper.set(data) }
                if !done { model.toast.show("这张图片打不开，换一张试试") }
                item = nil
                loading = false
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(text).foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: value, in: range)
        }
    }
}