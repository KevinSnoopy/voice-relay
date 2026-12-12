import XCTest
@testable import VoiceRelayCore

final class WireTests: XCTestCase {
    func testFrameRoundTrip() throws {
        let frame = Frame(type: .audio, payload: Data([1, 2, 3]), seq: 42)
        var decoder = FrameDecoder()
        let frames = try decoder.append(frame.encoded())
        XCTAssertEqual(frames, [frame])
    }

    func testExtendedFramePayloadIsClampedToOneByteLess() throws {
        let frame = Frame(type: .pair, payload: Data(repeating: 7, count: Frame.maxPayload))
        var decoder = FrameDecoder()
        let frames = try decoder.append(frame.encoded())
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].type, .pair)
        XCTAssertEqual(frames[0].payload.count, Frame.maxPayload - 1)
    }

    func testExtendedFrameAtDecoderLimitRoundTrips() throws {
        let frame = Frame(type: .pairOK, payload: Data(repeating: 2, count: Frame.maxPayload - 1))
        var decoder = FrameDecoder()
        let frames = try decoder.append(frame.encoded())
        XCTAssertEqual(frames, [frame])
    }

    func testDecoderRejectsOversizedDeclaredLength() {
        var bytes = Data([(Frame.version << 4), 0, 0, 0])
        let length = Frame.maxPayload + 1
        bytes[2] = UInt8(length & 0xFF)
        bytes[3] = UInt8((length >> 8) & 0xFF)
        var decoder = FrameDecoder()
        XCTAssertThrowsError(try decoder.append(bytes)) { error in
            XCTAssertEqual(error as? WireError, .payloadTooLarge(length))
        }
    }
}
