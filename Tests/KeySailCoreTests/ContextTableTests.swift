import Foundation
import Testing
@testable import KeySailCore

struct ContextTableTests {
    @Test
    func malformedAndTruncatedTablesFailClosed() throws {
        #expect(ContextTable(Data()) == nil)
        #expect(ContextTable(Data("KSX1".utf8)) == nil)
        #expect(ContextTable(Data(repeating: 255, count: 100)) == nil)
        var bytes = Data("KSX1".utf8)
        bytes.append(contentsOf: [2,0,0,0, 0,0,0,0, 2,0,0,0, 4,0,0,0, 5,97, 8,98])
        let table = try #require(ContextTable(bytes))
        #expect(table.occurrences("a") == 5)
        #expect(table.occurrences("b") == 8)
        #expect(table.occurrences("ab") == 0)
        #expect(table.occurrences("c") == 0)
        #expect(ContextTable(bytes.dropLast()) == nil)
        bytes[12] = 255
        let corrupt = try #require(ContextTable(bytes))
        #expect(corrupt.occurrences("b") == 0)
        #expect(corrupt.continuations("a").isEmpty)
    }

    @Test
    func bundledContextAndFallback() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Data/LanguageModel/LanguageModel.json")
        let model = try FrequencyLanguageModel(contentsOf: url)
        #expect(model.writtenCount("раскладка") >= 2)
        #expect(model.writtenCount("hello") > 0)
        #expect(model.pairCount("we", "are") >= 15)
        #expect(model.pairCount("Я", "люблю") >= 2)
        #expect(model.pairCount("a", "friend") > model.pairCount("friend", "a"))
        #expect(model.extendedCount("клавиатура") >= 10)
        #expect(model.extendedCount("screenshot") >= 10)
        #expect(model.shortContinuations("сге").contains("сгенерировать"))
        #expect(model.supportsNoun(original: "hfcrkflrf", candidate: "раскладка"))
        let fallback = try FrequencyLanguageModel(data: Data(contentsOf: url), context: Data([1, 2, 3]))
        #expect(fallback.writtenCount("hello") == 0)
        #expect(fallback.pairCount("we", "are") == 0)
        #expect(fallback.frequency("hello", in: .english) == model.frequency("hello", in: .english))
    }
}
