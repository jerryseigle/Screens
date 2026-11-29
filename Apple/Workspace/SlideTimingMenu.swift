import SwiftUI

enum SlideTimingTarget {
    case slide(String)
    case presentation(String)

    func set(seconds: Double, run: DeskRun) {
        switch self {
        case .slide(let id):
            run("set_slide_auto_advance", ["slide_id": id, "seconds": seconds])
        case .presentation(let id):
            run("set_presentation_auto_advance", ["item_id": id, "seconds": seconds])
        }
    }
}

struct SlideTimingOptions: View {
    let target: SlideTimingTarget
    // Zero means manual. A missing selection means the slides have different timings.
    let seconds: Double?
    let run: DeskRun
    let enterCustom: (SlideTimingTarget, Double?) -> Void

    private let presets: [Double] = [5, 10, 15, 20]

    var body: some View {
        if seconds == nil { Text("Mixed timings") }
        choice("Off", duration: 0)
        ForEach(presets, id: \.self) { duration in
            choice("\(duration.formatted()) seconds", duration: duration)
        }
        Button { enterCustom(target, seconds) } label: {
            if let seconds, seconds > 0, !presets.contains(seconds) {
                Label("Custom (\(seconds.formatted()) s)…", systemImage: "checkmark")
            } else {
                Text("Custom…")
            }
        }
    }

    private func choice(_ title: String, duration: Double) -> some View {
        Button { target.set(seconds: duration, run: run) } label: {
            if seconds == duration { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }
}

struct SlideTimingMenu: View {
    let item: ServiceItem
    let slide: StudioSlide?
    let run: DeskRun
    let enterCustom: (SlideTimingTarget, Double?) -> Void

    private var commonSeconds: Double? {
        let value = item.slides.first?.autoAdvanceSeconds ?? 0
        return item.slides.allSatisfy { ($0.autoAdvanceSeconds ?? 0) == value } ? value : nil
    }

    var body: some View {
        Menu {
            if let slide {
                Menu("Selected slide") {
                    SlideTimingOptions(target: .slide(slide.id), seconds: slide.autoAdvanceSeconds ?? 0,
                                      run: run, enterCustom: enterCustom)
                }
            }
            Menu("All slides in presentation") {
                SlideTimingOptions(target: .presentation(item.id), seconds: commonSeconds,
                                  run: run, enterCustom: enterCustom)
            }.disabled(item.slides.isEmpty)
            Divider()
            Toggle("Loop after last slide", isOn: Binding(get: { item.loopsSlides }, set: { loops in
                run("set_presentation_auto_advance", ["item_id": item.id, "loop": loops])
            }))
        } label: {
            Label("Slide timing", systemImage: "timer")
                .labelStyle(.iconOnly)
                .frame(width: 24, height: 27)
                .accessibilityIdentifier("slide-timing-menu")
        }
        .menuStyle(.borderlessButton).fixedSize().help("Slide timing")
    }
}

struct SlideTimingLabel: View {
    let slide: StudioSlide

    var body: some View {
        if let seconds = slide.autoAdvanceSeconds, seconds > 0 {
            Label("\(seconds.formatted()) s", systemImage: "timer")
                .font(Desk.font(size: 10, weight: .medium)).monospacedDigit()
                .foregroundStyle(Desk.secondary)
                .accessibilityLabel("Advances after \(seconds.formatted()) seconds")
        }
    }
}
