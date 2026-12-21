import ImageIO
#if os(iOS)
import UIKit
#endif
import SwiftUI

/// Small pictures beside menu choices, as ProPresenter shows them: each shape drawn as it will appear,
/// a thumbnail of each photo or video, and a swatch of each built-in design.
/// Each picture is drawn once and kept, so opening a menu stays quick.
@MainActor
enum MenuPicture {
    private static var drawn: [String: Image] = [:]

    /// The shape filled in the menu's text color.
    static func shape(_ choice: ShapeChoice) -> Image {
        cached("shape-\(choice)", template: true) {
            var object = SlideObject(text: "")
            object.kind = choice.kind
            let box: CGSize = switch choice {
            case .rectangle, .roundedRectangle: CGSize(width: 15, height: 11)
            case .ellipse: CGSize(width: 15, height: 12)
            case .arrow, .doubleArrow: CGSize(width: 16, height: 10)
            case .line: CGSize(width: 15, height: 2)
            default: CGSize(width: 14, height: 13)
            }
            let shape = SlideShapes.shape(for: object, radius: choice == .roundedRectangle ? 3.5 : 0)
            return ZStack {
                if choice == .line {
                    Capsule().frame(width: box.width, height: box.height)
                } else {
                    shape.frame(width: box.width, height: box.height)
                }
            }
            .frame(width: 18, height: 16)
        }
    }

    /// A thumbnail of a photo, or a video's first frame.
    static func media(_ asset: MediaAsset) -> Image {
        // Media still downloading is kept under its own name, so its gray tile isn't used once the file is here.
        cached("media-\(asset.id)\(asset.isHere ? "" : "-waiting")", template: false) {
            thumbnailFrame {
                if let image = asset.isMovie ? MovieFrames.shared.frame(asset: asset, moving: false) : still(asset) {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    Color.gray
                }
            }
        }
    }

    /// A swatch of a built-in background design.
    static func design(_ theme: SlideTheme) -> Image {
        cached("design-\(theme.rawValue)", template: false) {
            thumbnailFrame {
                SlideCanvas(slide: StudioSlide(label: "", theme: theme, objects: []), backgroundOnly: true)
            }
        }
    }

    /// A dot of a section's or label's color.
    static func swatch(_ hex: String) -> Image {
        cached("swatch-\(hex)", template: false) {
            Circle().fill(Color(slideHex: hex)).frame(width: 11, height: 11).frame(width: 16, height: 16)
        }
    }

    /// A symbol in its own color, such as a Mac that is on or off.
    static func symbol(_ name: String, color: Color) -> Image {
        cached("symbol-\(name)-\(color.resolve(in: EnvironmentValues()))", template: false) {
            Image(systemName: name).font(.system(size: 13, weight: .medium)).foregroundStyle(color).frame(width: 20, height: 16)
        }
    }

    private static func thumbnailFrame(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(width: 28, height: 16)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(.black.opacity(0.25), lineWidth: 0.5) }
    }

    private static func still(_ asset: MediaAsset) -> CGImage? {
        let downloaded = asset.data.isEmpty ? asset.cloudCopy : nil
        guard let source = downloaded.map({ CGImageSourceCreateWithURL($0 as CFURL, nil) }) ?? CGImageSourceCreateWithData(asset.data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 96
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func cached(_ key: String, template: Bool, _ content: () -> some View) -> Image {
        if let image = drawn[key] { return image }
        let renderer = ImageRenderer(content: content().environment(\.colorScheme, .light))
        renderer.scale = 2
        guard let cgImage = renderer.cgImage else { return Image(systemName: "square.dashed") }
        #if os(macOS)
        let picture = NSImage(cgImage: cgImage, size: NSSize(width: CGFloat(cgImage.width) / 2, height: CGFloat(cgImage.height) / 2))
        picture.isTemplate = template
        let image = Image(nsImage: picture)
        #else
        let picture = UIImage(cgImage: cgImage, scale: 2, orientation: .up).withRenderingMode(template ? .alwaysTemplate : .alwaysOriginal)
        let image = Image(uiImage: picture)
        #endif
        drawn[key] = image
        return image
    }
}

/// A menu choice with a picture. Mac menus show a SwiftUI label's icon only with the title-and-icon style.
struct MenuPictureLabel: View {
    let title: String
    let picture: Image

    init(_ title: String, picture: Image) {
        self.title = title
        self.picture = picture
    }

    init(_ title: String, systemImage: String) {
        self.init(title, picture: Image(systemName: systemImage))
    }

    var body: some View {
        Label { Text(title) } icon: { picture }.labelStyle(.titleAndIcon)
    }
}

/// A menu choice that shows a check when it is the current one. A checkmark drawn as a label icon
/// disappears from Mac menus, so the check comes from a toggle.
struct MenuCheckChoice: View {
    let title: String
    var picture: Image?
    let checked: Bool
    let action: () -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { checked }, set: { _ in action() })) {
            if let picture { MenuPictureLabel(title, picture: picture) } else { Text(title) }
        }
    }
}

/// The add bar's Live video menu: the default camera and each connected camera or capture device.
struct LiveVideoMenu: View {
    let insert: (String) -> Void
    @ObservedObject private var inputs = VideoInputs.shared

    var body: some View {
        Menu {
            Button { insert("") } label: { MenuPictureLabel("Default camera", systemImage: "web.camera") }
            if !inputs.devices.isEmpty { Divider() }
            ForEach(inputs.devices) { device in
                Button { insert(device.id) } label: { MenuPictureLabel(device.name, systemImage: device.symbol) }
            }
        } label: { Label("Live video", systemImage: "video") }
            .accessibilityIdentifier("editor-add-live-video")
            .onAppear { inputs.refresh() }
    }
}
