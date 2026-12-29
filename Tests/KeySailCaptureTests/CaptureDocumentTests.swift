import Foundation
import CoreGraphics
import ImageIO
import Testing
@testable import KeySailCapture

@MainActor
struct CaptureDocumentTests {
    private func fixture() throws -> CGImage {
        let c = try #require(CGContext(data: nil, width: 120, height: 100, bitsPerComponent: 8,
                           bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 120, height: 100))
        return try #require(c.makeImage())
    }

    @Test func historyAndInvalidMarks() throws {
        let doc = CaptureDocument(image: try fixture())
        doc.add(CaptureMark(tool: .redact, points: [.zero, .zero]))
        #expect(doc.marks.isEmpty)
        let arrow = CaptureMark(tool: .arrow, points: [.zero, CGPoint(x: 1, y: 1)])
        doc.add(arrow)
        let comment = CaptureMark(tool: .comment, points: [.zero], label: "Проверка")
        doc.add(comment)
        #expect(doc.comments == [comment])
        doc.undo()
        #expect(doc.marks == [arrow])
        doc.redo()
        #expect(doc.comments == [comment])
        doc.remove(comment.id)
        #expect(doc.comments.isEmpty)
        doc.undo()
        #expect(doc.comments == [comment])
    }

    @Test func pngAtNativeResolutionAndOpaqueRedaction() throws {
        let doc = CaptureDocument(image: try fixture())
        doc.add(CaptureMark(tool: .redact, points: [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.8, y: 0.8)]))
        let data = try #require(doc.pngData())
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(decoded.width == 120 && decoded.height == 100)
        let c = try #require(CGContext(data: nil, width: 120, height: 100, bitsPerComponent: 8,
                           bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.draw(decoded, in: CGRect(x: 0, y: 0, width: 120, height: 100))
        let pixels = try #require(c.data).assumingMemoryBound(to: UInt8.self)
        let offset = 50*480 + 60*4
        #expect(pixels[offset] == 0 && pixels[offset+1] == 0 && pixels[offset+2] == 0 && pixels[offset+3] == 255)
        #expect(pixels[0] == 255)
    }

    @Test func numberedCommentExportsAdditionalColumn() throws {
        let doc = CaptureDocument(image: try fixture())
        doc.add(CaptureMark(tool: .comment, points: [CGPoint(x: 0.5, y: 0.5)], label: "Нумерованный комментарий"))
        let exported = try #require(doc.renderedImage())
        #expect(exported.width > doc.image.width)
        #expect(doc.renderedImage(includeComments: false)?.width == doc.image.width)
    }
}
