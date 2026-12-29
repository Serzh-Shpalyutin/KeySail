import SwiftUI

struct CaptureCanvas: View {
    let image: CGImage
    let marks: [CaptureMark]
    var blurred: CGImage? = nil
    var body: some View {
        Canvas { context, size in
            context.draw(Image(decorative: image, scale: 1), in: CGRect(origin: .zero, size: size))
            var comment = 0
            // Redactions are burned in at export and always cover earlier and later ink.
            for mark in marks where mark.tool != .redact && mark.tool != .blur {
                if mark.tool == .comment { comment += 1 }
                draw(mark, comment: comment, in: context, size: size)
            }
            for mark in marks where mark.tool == .blur {
                draw(mark, comment: 0, in: context, size: size)
            }
            for mark in marks where mark.tool == .redact {
                draw(mark, comment: 0, in: context, size: size)
            }
        }
        .clipped()
        .accessibilityLabel("Область скриншота")
    }

    private func draw(_ mark: CaptureMark, comment: Int, in context: GraphicsContext, size: CGSize) {
        let points = mark.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        guard let start = points.first, let end = points.last else { return }
        let unit = min(size.width, size.height)
        let line = max(1, unit * mark.thickness)
        let ink = mark.ink.color
        var path = Path()
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                          width: abs(end.x-start.x), height: abs(end.y-start.y))
        switch mark.tool {
        case .select: return
        case .emoji:
            context.draw(Text(mark.label).font(.system(size: max(10, unit * (0.075 + mark.thickness * 3)))), at: start)
            return
        case .blur:
            if let blurred {
                var clip = context
                clip.clip(to: Path(rect.integral))
                clip.draw(Image(decorative: blurred, scale: 1), in: CGRect(origin: .zero, size: size))
            } else {
                context.fill(Path(rect.integral), with: .color(.black))
            }
            return
        case .pencil, .marker:
            if points.count == 1 {
                let w = mark.tool == .marker ? line * 5 : line
                context.fill(Path(ellipseIn: CGRect(x: start.x-w/2, y: start.y-w/2, width: w, height: w)),
                             with: .color(mark.tool == .marker ? ink.opacity(0.35) : ink))
                return
            }
            path.addLines(points)
            context.stroke(path, with: .color(mark.tool == .marker ? ink.opacity(0.35) : ink),
                           style: StrokeStyle(lineWidth: mark.tool == .marker ? line * 5 : line, lineCap: .round, lineJoin: .round))
            return
        case .arrow:
            path.move(to: start)
            path.addLine(to: end)
            let angle = atan2(end.y-start.y, end.x-start.x)
            let head = min(hypot(end.x-start.x, end.y-start.y) * 0.5, max(line * 4, unit * 0.025))
            for offset in [-CGFloat.pi/6, CGFloat.pi/6] {
                path.move(to: end)
                path.addLine(to: CGPoint(x: end.x - head*cos(angle+offset), y: end.y - head*sin(angle+offset)))
            }
        case .rectangle: path.addRect(rect)
        case .ellipse: path.addEllipse(in: rect)
        case .text:
            context.draw(Text(mark.label).font(.system(size: max(8, unit * (0.03 + mark.thickness * 4)), weight: .semibold))
                .foregroundStyle(ink), at: start, anchor: .topLeading)
            return
        case .comment:
            let radius = max(5, unit * 0.025)
            let circle = Path(ellipseIn: CGRect(x: start.x-radius, y: start.y-radius, width: radius*2, height: radius*2))
            context.fill(circle, with: .color(ink == .white ? .black : ink))
            context.draw(Text("\(comment)").font(.system(size: radius, weight: .bold)).foregroundStyle(.white), at: start)
            return
        case .redact:
            // No blur can reliably hide information; use an opaque, flattened cover.
            context.fill(Path(rect.integral), with: .color(.black))
            return
        }
        context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
    }
}
