import SwiftUI

/// The desk, audience screens and encoder use the same premultiplied composition.
struct TransitionBlend<Outgoing: View, Incoming: View>: View {
    let kind: CueTransition
    let progress: Double
    var direction: TransitionDirection? = nil
    @ViewBuilder let outgoing: () -> Outgoing
    @ViewBuilder let incoming: () -> Incoming

    var body: some View {
        GeometryReader { bounds in
            if kind == .cut || progress >= 1 {
                incoming()
            } else if progress <= 0 {
                outgoing()
            } else {
                ZStack { composite(in: bounds.size) }
                    .frame(width: bounds.size.width, height: bounds.size.height)
                    .compositingGroup().clipped()
            }
        }
    }

    private var origin: TransitionDirection { direction ?? kind.defaultDirection }

    @ViewBuilder private func composite(in size: CGSize) -> some View {
        switch kind {
        case .cut:
            incoming()
        case .dissolve:
            outgoing().opacity(1 - progress)
            incoming().opacity(progress).blendMode(.plusLighter)
        case .fade, .fadeBlack, .fadeGray, .fadeWhite:
            outgoing().opacity(max(0, 1 - 2 * progress))
            if kind != .fade {
                let matte: Color = kind == .fadeWhite ? .white : kind == .fadeGray ? Color(white: 0.5) : .black
                matte.opacity(1 - abs(2 * progress - 1)).blendMode(.plusLighter)
            }
            incoming().opacity(max(0, 2 * progress - 1)).blendMode(.plusLighter)
        case .push, .reveal, .moveIn:
            slidePanels(in: size)
        case .flip:
            if progress < 0.5 {
                outgoing().scaleEffect(x: cos(.pi * progress), y: 1)
            } else if progress > 0.5 {
                incoming().scaleEffect(x: -cos(.pi * progress), y: 1)
            }
        case .door:
            outgoing().mask(alignment: .leading) { Rectangle().frame(width: size.width / 2) }
                .offset(x: -size.width * progress / 2)
            outgoing().mask(alignment: .trailing) { Rectangle().frame(width: size.width / 2) }
                .offset(x: size.width * progress / 2)
            incoming().mask { Rectangle().frame(width: size.width * progress) }
        case .flyIn, .zoomIn:
            let travel = origin.offset(in: size)
            outgoing().opacity(1 - progress)
            incoming().scaleEffect(0.28 + 0.72 * progress)
                .offset(x: kind == .flyIn ? travel.width * 0.55 * (1 - progress) : 0,
                        y: kind == .flyIn ? travel.height * 0.55 * (1 - progress) : 0)
                .opacity(progress).blendMode(.plusLighter)
        case .wipe, .iris, .doorWipe, .squareWipe, .randomSquares, .randomPixels, .waveDissolve, .kaleidoscopeWipe:
            outgoing().mask { TransitionMask(kind: kind, progress: progress, inverse: true, direction: origin).fill(style: FillStyle(eoFill: true)) }
            incoming().mask { TransitionMask(kind: kind, progress: progress, inverse: false, direction: origin).fill(style: FillStyle(eoFill: true)) }
                .blendMode(.plusLighter)
        }
    }
    @ViewBuilder private func slidePanels(in size: CGSize) -> some View {
        let bounds = CGRect(origin: .zero, size: size)
        if origin == .center {
            let scale = kind == .reveal ? 1 - progress : progress
            let box = bounds.insetBy(dx: size.width * (1 - scale) / 2, dy: size.height * (1 - scale) / 2)
            if kind == .reveal {
                incoming().mask { outside([box]) }
                outgoing().scaleEffect(scale)
            } else {
                outgoing().scaleEffect(kind == .push ? 1 + progress : 1).mask { outside([box]) }
                incoming().scaleEffect(scale)
            }
        } else {
            let distance = origin.offset(in: size)
            let arriving = bounds.offsetBy(dx: distance.width * (1 - progress), dy: distance.height * (1 - progress))
            let leaving = bounds.offsetBy(dx: -distance.width * progress, dy: -distance.height * progress)
            switch kind {
            case .push:
                if distance.width != 0 && distance.height != 0 {
                    outgoing().mask { outside([leaving, arriving]) }
                }
                outgoing().offset(x: leaving.minX, y: leaving.minY)
                incoming().offset(x: arriving.minX, y: arriving.minY)
            case .reveal:
                incoming().mask { outside([leaving]) }
                outgoing().offset(x: leaving.minX, y: leaving.minY)
            default:
                outgoing().mask { outside([arriving]) }
                incoming().offset(x: arriving.minX, y: arriving.minY)
            }
        }
    }

    private func outside(_ panels: [CGRect]) -> some View {
        PanelComplement(panels: panels).fill(style: FillStyle(eoFill: true))
    }

}
