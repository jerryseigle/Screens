import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

/// Graphics for slides: pictures made by an image service with the church's own key (OpenAI, Google Gemini, xAI
/// Grok or Meta's Muse Image), and title cards and moving backgrounds drawn on this Mac with no account at all.
/// Every result lands in the service's media, ready for a slide or the Media layer.
@MainActor
enum Graphics {
    enum Provider: String, CaseIterable {
        case openai, gemini, grok, meta
        var title: String {
            switch self {
            case .openai: "OpenAI"
            case .gemini: "Google Gemini"
            case .grok: "xAI Grok"
            case .meta: "Meta Muse Image"
            }
        }
        var defaultModel: String {
            switch self {
            case .openai: "gpt-image-1"
            case .gemini: "gemini-2.5-flash-image"
            case .grok: "grok-2-image"
            case .meta: "muse-image-1.0"
            }
        }
        var keyName: String { "image-key-" + rawValue }
        var modelKey: String { "studio.graphics.model." + rawValue }
        var model: String { UserDefaults.standard.string(forKey: modelKey).flatMap { $0.isEmpty ? nil : $0 } ?? defaultModel }
        /// A key typed here is used only for pictures. Without one, the key saved for Ask AI is used.
        var hasOwnKey: Bool { Keychain.has(keyName) }
        var key: String? { hasOwnKey ? Keychain.get(keyName) : AskAIService(rawValue: rawValue)?.key }
        var hasKey: Bool { key != nil }
        var signUp: String {
            switch self {
            case .openai: "platform.openai.com"
            case .gemini: "aistudio.google.com"
            case .grok: "console.x.ai"
            case .meta: "dev.meta.ai"
            }
        }
    }

    static func register(in store: StudioStore) {
        let result = CommandField.structure([CommandField("media_id", "string", "The new picture or video in the service media."),
                                             CommandField("name", "string", "Its name in the media bin."),
                                             CommandField("slide_id", "string", "Slide it was put on, if any.", required: false)])
        let placement = [
            CommandField("name", "string", "Name in the media bin.", required: false),
            CommandField("use_as", "string", "media only adds it to the media bin; background puts it behind slide_id; new_slide adds a slide showing it to item_id.", required: false, choices: ["media", "background", "new_slide"]),
            CommandField("slide_id", "string", "Slide for use_as background.", required: false),
            CommandField("item_id", "string", "Presentation for use_as new_slide.", required: false)
        ]
        store.registerNativeTool(name: "list_image_providers", description: "List the image services Screens can make pictures with, whether each has a key, whether that key was typed for pictures (own_key) or is the one saved for Ask AI, and the model each uses. The on-Mac designer needs no key.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("providers", "array", "Services.", items: ["type": "object"]),
                                                                                                         CommandField("default_provider", "string", "Used when none is named.", required: false)]),
                                 readOnly: true) { _ in
            var result: JSONRecord = ["providers": Provider.allCases.map { ["id": $0.rawValue, "name": $0.title, "has_key": $0.hasKey, "own_key": $0.hasOwnKey, "model": $0.model, "get_a_key_at": $0.signUp] }]
            result["default_provider"] = defaultProvider?.rawValue
            return result
        }
        store.registerNativeTool(name: "set_image_provider", description: "Save a key for an image service in the keychain, choose its model, or make it the default. The key is used only for pictures. Without one, or after an empty key removes it, pictures use the key saved for Ask AI (set_ai_key).",
                                 inputs: CommandField.structure([CommandField("provider", "string", "Service.", choices: Provider.allCases.map(\.rawValue)),
                                                                 CommandField("key", "string", "API key, or empty to remove it.", required: false),
                                                                 CommandField("model", "string", "Model name. Empty uses the standard one.", required: false),
                                                                 CommandField("make_default", "boolean", "Use this service when none is named.", required: false)]),
                                 outputSchema: PresentationCommands.ack) { args in
            guard let provider = Provider(rawValue: args["provider"] as? String ?? "") else { throw StudioError("Choose an image service.") }
            if let key = args["key"] as? String { Keychain.set(provider.keyName, key.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if let model = args["model"] as? String { UserDefaults.standard.set(model, forKey: provider.modelKey) }
            if args["make_default"] as? Bool == true { UserDefaults.standard.set(provider.rawValue, forKey: "studio.graphics.default") }
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "generate_image", description: "Make a picture with an image service using the church's own key, such as a sermon series title, a song background or an announcement. It is made wide for slides and added to the service media.",
                                      inputs: CommandField.structure([CommandField("prompt", "string", "What the picture shows."),
                                                                      CommandField("provider", "string", "Service. Defaults to the default one with a key.", required: false, choices: Provider.allCases.map(\.rawValue))] + placement),
                                      outputSchema: result) { [weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let provider = (args["provider"] as? String).flatMap(Provider.init(rawValue:)) ?? defaultProvider
            guard let provider, provider.hasKey else { throw StudioError("Save a key for an image service first with set_image_provider. The on-Mac designer (design_graphic) needs no key.") }
            let prompt = (args["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty else { throw StudioError("Describe the picture.") }
            let data = try await generate(prompt, provider: provider)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 3840] as CFDictionary),
                  let jpeg = ImportCommands.encode(image, png: false) else { throw StudioError("\(provider.title) sent a picture Screens could not read.") }
            ShowAutomation.shared.log("graphics", "Made a picture with \(provider.title)", ok: true)
            return try place(jpeg, mime: "image/jpeg", name: args["name"] as? String ?? String(prompt.prefix(40)), args: args, store: store)
        }
        store.registerNativeTool(name: "design_graphic", description: "Draw a finished 1920 × 1080 graphic on this Mac, with no account: a title card, announcement, scripture card, welcome screen or countdown backdrop, in a chosen palette and style.",
                                 inputs: CommandField.structure([
                                    CommandField("kind", "string", "What it is for.", choices: GraphicDesign.Kind.allCases.map(\.rawValue)),
                                    CommandField("title", "string", "Main words."),
                                    CommandField("subtitle", "string", "Smaller words, such as a date, a reference or a speaker.", required: false),
                                    CommandField("palette", "string", "Color set.", required: false, choices: GraphicDesign.Palette.allCases.map(\.rawValue)),
                                    CommandField("style", "string", "Look.", required: false, choices: GraphicDesign.Style.allCases.map(\.rawValue))
                                 ] + placement), outputSchema: result) { [weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let design = GraphicDesign(kind: GraphicDesign.Kind(rawValue: args["kind"] as? String ?? "") ?? .title, title: args["title"] as? String ?? "",
                                       subtitle: args["subtitle"] as? String ?? "", palette: GraphicDesign.Palette(rawValue: args["palette"] as? String ?? "") ?? .midnight,
                                       style: GraphicDesign.Style(rawValue: args["style"] as? String ?? "") ?? .glow)
            let renderer = ImageRenderer(content: design.frame(width: 1920, height: 1080))
            renderer.proposedSize = ProposedViewSize(width: 1920, height: 1080)
            renderer.scale = 1
            guard let image = renderer.cgImage, let png = ImportCommands.encode(image, png: false) else { throw StudioError("The graphic could not be drawn.") }
            return try place(png, mime: "image/jpeg", name: args["name"] as? String ?? design.title, args: args, store: store)
        }
        store.registerNativeAsyncTool(name: "make_motion_background", description: "Draw a seamless moving background on this Mac, with no account: soft aurora light, drifting bokeh, light rays or rising particles in a chosen palette. It loops without a jump and plays on the Media layer.",
                                      inputs: CommandField.structure([
                                        CommandField("style", "string", "Motion.", choices: MotionLoop.Style.allCases.map(\.rawValue)),
                                        CommandField("palette", "string", "Color set.", required: false, choices: GraphicDesign.Palette.allCases.map(\.rawValue)),
                                        CommandField("seconds", "number", "Loop length. Defaults to 12.", required: false, min: 4, max: 30)
                                      ] + placement), outputSchema: result) { [weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let style = MotionLoop.Style(rawValue: args["style"] as? String ?? "") ?? .aurora
            let palette = GraphicDesign.Palette(rawValue: args["palette"] as? String ?? "") ?? .midnight
            let data = try await MotionLoop.render(style: style, palette: palette, seconds: (args["seconds"] as? NSNumber)?.doubleValue ?? 12)
            return try place(data, mime: "video/mp4", name: args["name"] as? String ?? "\(palette.rawValue.capitalized) \(style.rawValue)", args: args, store: store)
        }
    }

    static var defaultProvider: Provider? {
        if let saved = UserDefaults.standard.string(forKey: "studio.graphics.default").flatMap(Provider.init(rawValue:)), saved.hasKey { return saved }
        return Provider.allCases.first(where: \.hasKey)
    }

    /// Adds the picture to the service media, and to a slide when asked.
    private static func place(_ data: Data, mime: String, name: String, args: JSONRecord, store: StudioStore) throws -> JSONRecord {
        let media = try store.perform("import_media", ["name": name, "mime_type": mime, "data": data.base64EncodedString()])
        guard let id = media["media_id"] as? String else { throw StudioError("The graphic could not be added to the media.") }
        var result: JSONRecord = ["media_id": id, "name": name]
        switch args["use_as"] as? String {
        case "background":
            guard let slide = args["slide_id"] as? String else { throw StudioError("Choose the slide for the background.") }
            try store.perform("set_slide_media", ["slide_id": slide, "media_id": id])
            result["slide_id"] = slide
        case "new_slide":
            guard let item = args["item_id"] as? String ?? store.selectedItem?.id else { throw StudioError("Choose the presentation for the new slide.") }
            let added = try store.perform("add_slide", ["item_id": item, "label": name])
            if let slide = added["slide_id"] as? String {
                try store.perform("set_slide_media", ["slide_id": slide, "media_id": id])
                result["slide_id"] = slide
            }
        default: break
        }
        return result
    }

    /// Asks the service for one wide picture and returns its bytes.
    static func generate(_ prompt: String, provider: Provider) async throws -> Data {
        guard let key = provider.key else { throw StudioError("Save a key for \(provider.title) first.") }
        let wide = prompt + ". Wide 16:9 composition for a church presentation screen, no text unless asked."
        var request: URLRequest
        switch provider {
        case .gemini:
            request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(provider.model):generateContent")!, timeoutInterval: 120)
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "contents": [["parts": [["text": wide]]]],
                "generationConfig": ["responseModalities": ["IMAGE"], "imageConfig": ["aspectRatio": "16:9"]]
            ])
        default:
            let base = ["openai": "https://api.openai.com/v1", "grok": "https://api.x.ai/v1", "meta": "https://api.meta.ai/v1"][provider.rawValue]!
            request = URLRequest(url: URL(string: base + "/images/generations")!, timeoutInterval: 120)
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            var body: JSONRecord = ["model": provider.model, "prompt": wide, "n": 1]
            switch provider {
            case .openai: body["size"] = "1536x1024"
            case .meta: body["size"] = "1792x1024"; body["response_format"] = "b64_json"; body["output_format"] = "png"
            case .grok: body["response_format"] = "b64_json"
            default: break
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = try? JSONSerialization.jsonObject(with: data) as? JSONRecord
        guard (200..<300).contains(status), let json else {
            let message = ((json?["error"] as? JSONRecord)?["message"] as? String) ?? "it answered \(status)"
            throw StudioError("\(provider.title) could not make the picture: \(message).")
        }
        if provider == .gemini {
            let parts = ((json["candidates"] as? [JSONRecord])?.first?["content"] as? JSONRecord)?["parts"] as? [JSONRecord] ?? []
            for part in parts { if let inline = part["inlineData"] as? JSONRecord ?? part["inline_data"] as? JSONRecord, let text = inline["data"] as? String, let bytes = Data(base64Encoded: text) { return bytes } }
            throw StudioError("Gemini did not return a picture. Try describing it differently.")
        }
        guard let first = (json["data"] as? [JSONRecord])?.first else { throw StudioError("\(provider.title) did not return a picture.") }
        if let text = first["b64_json"] as? String, let bytes = Data(base64Encoded: text) { return bytes }
        if let link = first["url"] as? String, let url = URL(string: link) { return try await URLSession.shared.data(from: url).0 }
        throw StudioError("\(provider.title) did not return a picture.")
    }
}

/// A finished graphic drawn with SwiftUI: a gradient or glow backdrop, an accent, and the words set large.
struct GraphicDesign: View {
    enum Kind: String, CaseIterable { case title, announcement, scripture, welcome, countdown }
    enum Style: String, CaseIterable { case glow, gradient, minimal, bold }
    enum Palette: String, CaseIterable {
        case midnight, sunrise, ocean, forest, ember, violet, slate, gold
        var colors: (top: Color, bottom: Color, accent: Color, light: Color) {
            switch self {
            case .midnight: (Color(red: 0.03, green: 0.05, blue: 0.12), Color(red: 0.08, green: 0.12, blue: 0.28), Color(red: 0.36, green: 0.6, blue: 1), Color(red: 0.55, green: 0.75, blue: 1))
            case .sunrise: (Color(red: 0.98, green: 0.55, blue: 0.3), Color(red: 0.55, green: 0.18, blue: 0.42), Color(red: 1, green: 0.85, blue: 0.5), Color(red: 1, green: 0.92, blue: 0.75))
            case .ocean: (Color(red: 0.0, green: 0.18, blue: 0.3), Color(red: 0.0, green: 0.45, blue: 0.55), Color(red: 0.3, green: 0.9, blue: 0.9), Color(red: 0.7, green: 1, blue: 0.95))
            case .forest: (Color(red: 0.04, green: 0.12, blue: 0.08), Color(red: 0.12, green: 0.32, blue: 0.18), Color(red: 0.6, green: 0.85, blue: 0.45), Color(red: 0.85, green: 0.95, blue: 0.7))
            case .ember: (Color(red: 0.12, green: 0.02, blue: 0.02), Color(red: 0.45, green: 0.08, blue: 0.04), Color(red: 1, green: 0.5, blue: 0.2), Color(red: 1, green: 0.78, blue: 0.5))
            case .violet: (Color(red: 0.1, green: 0.04, blue: 0.2), Color(red: 0.32, green: 0.12, blue: 0.5), Color(red: 0.8, green: 0.55, blue: 1), Color(red: 0.92, green: 0.82, blue: 1))
            case .slate: (Color(red: 0.1, green: 0.11, blue: 0.13), Color(red: 0.22, green: 0.24, blue: 0.28), Color(red: 0.75, green: 0.78, blue: 0.82), Color.white)
            case .gold: (Color(red: 0.08, green: 0.06, blue: 0.02), Color(red: 0.3, green: 0.22, blue: 0.08), Color(red: 0.95, green: 0.78, blue: 0.4), Color(red: 1, green: 0.93, blue: 0.75))
            }
        }
    }

    let kind: Kind
    let title: String
    let subtitle: String
    let palette: Palette
    let style: Style

    var body: some View {
        let c = palette.colors
        ZStack {
            LinearGradient(colors: [c.top, c.bottom], startPoint: .top, endPoint: .bottom)
            if style == .glow || style == .gradient {
                RadialGradient(colors: [c.accent.opacity(style == .glow ? 0.55 : 0.3), .clear], center: UnitPoint(x: 0.72, y: 0.32), startRadius: 10, endRadius: 900)
                RadialGradient(colors: [c.light.opacity(0.25), .clear], center: UnitPoint(x: 0.18, y: 0.85), startRadius: 10, endRadius: 700)
            }
            if style == .bold {
                Rectangle().fill(c.accent).frame(width: 1920, height: 18).frame(maxHeight: .infinity, alignment: .bottom)
                Circle().stroke(c.accent.opacity(0.35), lineWidth: 40).frame(width: 1100).offset(x: 620, y: -260)
            }
            VStack(alignment: kind == .scripture ? .leading : .center, spacing: 28) {
                Text(eyebrow).font(.system(size: 30, weight: .bold)).tracking(8).foregroundStyle(c.accent)
                Text(title).font(.system(size: kind == .scripture ? 74 : 132, weight: style == .minimal ? .light : .heavy, design: kind == .scripture ? .serif : .default))
                    .foregroundStyle(c.light).multilineTextAlignment(kind == .scripture ? .leading : .center).lineLimit(5).minimumScaleFactor(0.4)
                if !subtitle.isEmpty {
                    Rectangle().fill(c.accent).frame(width: 120, height: 5)
                    Text(subtitle).font(.system(size: 44, weight: .medium)).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 180)
        }
    }

    private var eyebrow: String {
        switch kind {
        case .title: "SERMON SERIES"
        case .announcement: "ANNOUNCEMENT"
        case .scripture: "SCRIPTURE"
        case .welcome: "WELCOME"
        case .countdown: "SERVICE BEGINS SOON"
        }
    }
}

/// Seamless moving backgrounds drawn frame by frame: every motion is periodic over the loop's length, so the
/// last frame leads straight back into the first.
enum MotionLoop {
    enum Style: String, CaseIterable { case aurora, bokeh, rays, particles }

    static func render(style: Style, palette: GraphicDesign.Palette, seconds: Double) async throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("screens-loop-\(UUID().uuidString).mp4")
        let width = 1920, height = 1080, fps = 30
        let frames = Int(seconds * Double(fps))
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000, AVVideoMaxKeyFrameIntervalKey: fps]
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? StudioError("The loop could not be made.") }
        writer.startSession(atSourceTime: .zero)
        let colors = palette.colors
        let rgb: [(Double, Double, Double)] = [colors.top, colors.bottom, colors.accent, colors.light].map { color in
            let resolved = color.resolve(in: EnvironmentValues())
            return (Double(resolved.red), Double(resolved.green), Double(resolved.blue))
        }
        try await Task.detached(priority: .userInitiated) {
            for frame in 0..<frames {
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
                guard let pool = adaptor.pixelBufferPool else { throw StudioError("The loop could not be made.") }
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                guard let buffer else { continue }
                CVPixelBufferLockBaseAddress(buffer, [])
                if let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                           bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                           bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) {
                    draw(style, in: context, width: Double(width), height: Double(height), phase: Double(frame) / Double(frames), colors: rgb)
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
            }
        }.value
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? StudioError("The loop could not be finished.") }
        defer { try? FileManager.default.removeItem(at: url) }
        return try Data(contentsOf: url)
    }

    /// One frame at `phase` (0 to 1 around the loop). Positions use whole cycles of the phase, so frame 0 follows the last.
    nonisolated static func draw(_ style: Style, in context: CGContext, width: Double, height: Double, phase: Double, colors: [(Double, Double, Double)]) {
        let tau = Double.pi * 2
        func color(_ index: Int, _ alpha: Double) -> CGColor { CGColor(red: colors[index].0, green: colors[index].1, blue: colors[index].2, alpha: alpha) }
        let background = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [color(0, 1), color(1, 1)] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(background, start: CGPoint(x: 0, y: height), end: CGPoint(x: 0, y: 0), options: [])
        func glow(_ x: Double, _ y: Double, _ radius: Double, _ tint: Int, _ alpha: Double) {
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [color(tint, alpha), color(tint, 0)] as CFArray, locations: [0, 1])!
            context.drawRadialGradient(gradient, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: radius, options: [])
        }
        switch style {
        case .aurora:
            for band in 0..<5 {
                let offset = Double(band) * 0.21
                let x = width * (0.5 + 0.4 * sin(tau * (phase + offset)))
                let y = height * (0.45 + 0.25 * sin(tau * (2 * phase + offset * 1.7)))
                glow(x, y, width * (0.35 + 0.08 * cos(tau * (phase + offset))), band % 2 == 0 ? 2 : 3, 0.32)
            }
        case .bokeh:
            for dot in 0..<36 {
                let seed = Double(dot) * 12.9898
                let baseX = (sin(seed) * 43758.5453).truncatingRemainder(dividingBy: 1).magnitude
                let baseY = (sin(seed * 1.7) * 24634.6345).truncatingRemainder(dividingBy: 1).magnitude
                let x = width * baseX + 60 * sin(tau * (phase + baseY))
                let y = height * baseY + 40 * cos(tau * (phase + baseX))
                let pulse = 0.12 + 0.1 * (1 + sin(tau * (phase * Double(1 + dot % 3) + baseX))) / 2
                glow(x, y, 40 + 90 * baseY, dot % 3 == 0 ? 3 : 2, pulse)
            }
        case .rays:
            let center = CGPoint(x: width * 0.5, y: height * 1.15)
            for ray in 0..<14 {
                let angle = Double.pi * (0.15 + 0.7 * Double(ray) / 13) + 0.06 * sin(tau * (phase + Double(ray) * 0.13))
                let spread = 0.035
                context.beginPath()
                context.move(to: center)
                context.addLine(to: CGPoint(x: center.x + cos(angle - spread) * width * 1.5, y: center.y - sin(angle - spread) * width * 1.5))
                context.addLine(to: CGPoint(x: center.x + cos(angle + spread) * width * 1.5, y: center.y - sin(angle + spread) * width * 1.5))
                context.closePath()
                context.setFillColor(color(3, 0.05 + 0.04 * (1 + sin(tau * (phase + Double(ray) * 0.37))) / 2))
                context.fillPath()
            }
            glow(width * 0.5, -height * 0.1, height * 0.9, 2, 0.45)
        case .particles:
            for particle in 0..<120 {
                let seed = Double(particle) * 7.2311
                let x = width * (sin(seed) * 15731.743).truncatingRemainder(dividingBy: 1).magnitude
                let start = (sin(seed * 2.3) * 7893.13).truncatingRemainder(dividingBy: 1).magnitude
                let rise = (start + phase * Double(1 + particle % 2)).truncatingRemainder(dividingBy: 1)
                let y = height * rise
                let size = 2 + 5 * (sin(seed * 3.1) * 912.1).truncatingRemainder(dividingBy: 1).magnitude
                context.setFillColor(color(3, 0.25 + 0.35 * sin(Double.pi * rise)))
                context.fillEllipse(in: CGRect(x: x + 20 * sin(tau * (phase + start)), y: y, width: size, height: size))
            }
            glow(width * 0.5, height * 0.1, height * 0.8, 2, 0.25)
        }
    }
}
