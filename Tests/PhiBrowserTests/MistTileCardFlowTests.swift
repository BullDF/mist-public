import XCTest
@testable import Phi

final class MistTileCardFlowTests: XCTestCase {
    private let lineHeight: CGFloat = 16
    private let baseline: CGFloat = 12.2
    private let capHeight: CGFloat = 8.8
    private let lineSpacing: CGFloat = 5
    private let fullWidth: CGFloat = 320
    private let narrowWidth: CGFloat = 150
    private let trailing = CGRect(x: 160, y: 0, width: 160, height: 28)

    func testParagraphsFlowBesideAndThenUnderTrailingControl() {
        let tokens = [token(width: 100, paragraph: 0)]
            + Array(repeating: token(width: 25, paragraph: 1), count: 30)
        let result = MistTileCardFlow.layout(tokens, fullWidth: fullWidth, narrowWidth: narrowWidth,
                                             trailing: trailing, capHeight: capHeight, top: capHeight - baseline,
                                             lineSpacing: lineSpacing) { _, _ in
            XCTFail("Short tokens should keep their intrinsic size")
            return self.metrics(width: 0)
        }
        let beside = result.lines.prefix { $0.frame.minY + $0.firstBaseline - capHeight < trailing.maxY + lineSpacing }
        XCTAssertEqual(beside.count, 2)
        XCTAssertTrue(beside.allSatisfy { $0.frame.width <= narrowWidth })
        XCTAssertEqual(result.lines.dropFirst(beside.count).first?.frame.width, 300)
        let tops = result.lines.map(\.frame.minY)
        guard tops.count >= 3 else { return XCTFail("Expected at least three lines") }
        XCTAssertEqual(tops[1] - tops[0], lineHeight + lineSpacing, accuracy: 0.001)
        for index in 2..<tops.count {
            XCTAssertEqual(tops[index] - tops[index - 1], lineHeight, accuracy: 0.001)
        }
    }

    func testOverlongTokenUsesItsOwnLineAndMeasuredHeight() {
        let tokens = [token(width: 400, paragraph: 0), token(width: 20, paragraph: 0)]
        let top = trailing.maxY + lineSpacing
        let result = MistTileCardFlow.layout(tokens, fullWidth: fullWidth, narrowWidth: narrowWidth,
                                             trailing: trailing, capHeight: capHeight, top: top,
                                             lineSpacing: lineSpacing) { index, width in
            XCTAssertEqual(index, 0)
            XCTAssertEqual(width, self.fullWidth)
            return .init(size: CGSize(width: width, height: self.lineHeight * 2),
                         firstBaseline: self.baseline, lastBaseline: self.baseline + self.lineHeight)
        }
        XCTAssertEqual(result.lines.count, 2)
        XCTAssertEqual(result.placements.first?.proposedWidth, fullWidth)
        XCTAssertEqual(result.placements.last?.frame.origin, CGPoint(x: 0, y: top + lineHeight * 2))
    }

    func testLongWordFillsTheLineBetweenCharactersAndTheNextWordFollowsIt() {
        let longWord = (0..<40).map { token(width: 10, paragraph: 1, glued: $0 > 0) }
        let tokens = [token(width: 100, paragraph: 0), token(width: 40, paragraph: 1)] + longWord + [token(width: 30, paragraph: 1)]
        let result = layout(tokens)
        XCTAssertEqual(result.lines.map(\.frame.width), [100, 150, 320],
                       "The long word fills the line beside the control and the next word follows its last character")
        XCTAssertEqual(result.placements.count, tokens.count)
        XCTAssertEqual(result.placements.last?.frame.minX, 290)
        XCTAssertEqual(result.placements.last?.frame.minY ?? 0, result.lines.last?.frame.minY ?? -1, accuracy: 0.001)
    }

    func testLongWordBreaksAfterItsLastSeparatorThatFits() {
        let separators: Set = [4, 9, 19]
        let path = (0..<30).map { token(width: 10, paragraph: 1, glued: $0 > 0, breaksAfter: separators.contains($0)) }
        let tokens = [token(width: 100, paragraph: 0), token(width: 30, paragraph: 1)] + path
        XCTAssertEqual(layout(tokens).lines.map(\.frame.width), [100, 130, 200],
                       "Twelve characters fit beside the control; the line ends after the separator at the tenth")
    }

    func testLongWordStartsANewLineWhenNoCharacterFits() {
        let longWord = (0..<20).map { token(width: 10, paragraph: 1, glued: $0 > 0) }
        let tokens = [token(width: 100, paragraph: 0), token(width: 145, paragraph: 1)] + longWord
        XCTAssertEqual(layout(tokens).lines.map(\.frame.width), [100, 145, 200])
    }

    func testPreferredBreaksFollowSeparatorsInsideTheWord() {
        func breaks(_ word: String) -> [Int] {
            let characters = Array(word)
            return characters.indices.filter { LongWordBreaks.breaksAfter(characters, at: $0) }
        }
        XCTAssertEqual(breaks("~/Dev/web-next/.worktrees"), [1, 5, 9, 14])
        XCTAssertEqual(breaks("--long-flag=value"), [6, 11])
        XCTAssertEqual(breaks("https://x.com/a"), [7, 13])
        XCTAssertEqual(breaks("/usr/bin/"), [4])
    }

    private func layout(_ tokens: [MistTileCardFlow.Token]) -> MistTileCardFlow.Result {
        MistTileCardFlow.layout(tokens, fullWidth: fullWidth, narrowWidth: narrowWidth,
                                trailing: trailing, capHeight: capHeight, top: capHeight - baseline,
                                lineSpacing: lineSpacing) { _, _ in
            XCTFail("A long word's characters keep their intrinsic size")
            return self.metrics(width: 0)
        }
    }

    private func token(width: CGFloat, paragraph: Int, glued: Bool = false, breaksAfter: Bool = false) -> MistTileCardFlow.Token {
        .init(paragraph: paragraph, glued: glued, breaksAfter: breaksAfter, metrics: metrics(width: width))
    }

    private func metrics(width: CGFloat) -> MistTileCardFlow.Metrics {
        .init(size: CGSize(width: width, height: lineHeight), firstBaseline: baseline, lastBaseline: baseline)
    }
}
