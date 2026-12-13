import Foundation

public struct HelloMessage: Codable, Equatable {
    public var v: Int
    public var client: String
    public var mid: String
    public var name: String
    public var caps: [String]

    public init(v: Int = 1, client: String, mid: String, name: String, caps: [String] = ["pcm16", "opus", "cmd"]) {
        self.v = v
        self.client = client
        self.mid = mid
        self.name = name
        self.caps = caps
    }
}

public struct HelloAckMessage: Codable, Equatable {
    public var v: Int
    public var name: String
    public var mid: String
    public var backend: String
    public var perms: [String: Bool]
    public var challenge: String
    public var model: String
    /// "sig" when the Mac accepts v2 device-signature AUTH.
    public var auth: String? = nil
    /// True when RESULT/CMD_ACK echo requestId/counter for concurrent waits.
    public var requestIds: Bool? = nil
    /// Dedicated screen-control channel, independent of TLS/legacy port.
    public var screenPort: Int? = nil
}

public struct PairMessage: Codable, Equatable {
    public var devicePub: String
    public var name: String
    public var proof: String

    enum CodingKeys: String, CodingKey {
        case devicePub = "device_pub"
        case name
        case proof
    }

    public init(devicePub: String, name: String, proof: String) {
        self.devicePub = devicePub
        self.name = name
        self.proof = proof
    }
}

public struct PairOKMessage: Codable, Equatable {
    public var deviceID: String

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
    }

    public init(deviceID: String) {
        self.deviceID = deviceID
    }
}

public struct AuthV2Message: Codable, Equatable {
    public var deviceID: String
    public var sig: String

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case sig
    }

    public init(deviceID: String, sig: String) {
        self.deviceID = deviceID
        self.sig = sig
    }
}

public struct AuthOKMessage: Codable, Equatable {
    public var session: String
}

public struct StreamStartMessage: Codable, Equatable {
    public var sr: Int
    public var ch: Int
    /// "pcm16" or "opus"
    public var codec: String
    /// Ask the Mac for live partial transcripts while the stream is open.
    public var partial: Bool?

    public init(sr: Int = 16000, ch: Int = 1, codec: String = "pcm16", partial: Bool? = nil) {
        self.sr = sr
        self.ch = ch
        self.codec = codec
        self.partial = partial
    }
}

public struct StreamStopMessage: Codable, Equatable {
    public var n: Int
    /// Text processing mode: raw / punctuation / polish / work / programmer / translate.
    public var mode: String?
    /// Translation target language (translate mode only).
    public var lang: String?
    /// false = do not inject; send the text back so the phone can confirm/edit first.
    public var inject: Bool?
    /// Client-generated recognition id echoed in RESULT. Optional for legacy peers.
    public var requestId: Int?

    public init(n: Int, mode: String? = nil, lang: String? = nil, inject: Bool? = nil, requestId: Int? = nil) {
        self.n = n
        self.mode = mode
        self.lang = lang
        self.inject = inject
        self.requestId = requestId
    }
}

public struct ResultMessage: Codable, Equatable {
    public var ok: Bool
    public var text: String
    public var ms: Int
    public var len: Int
    public var reason: String?
    public var path: String?
    public var asrMs: Int?
    public var injectMs: Int?
    /// Original ASR text before processing; set when a text mode was applied.
    public var raw: String?
    /// Applied text mode.
    public var mode: String?
    /// Matches STREAM_STOP.requestId when the client supplied one.
    public var requestId: Int?
}

public struct LevelMessage: Codable, Equatable {
    public var level: Int
    /// Live partial transcript (only when the client asked for previews).
    public var partial: String?

    public init(level: Int, partial: String? = nil) {
        self.level = level
        self.partial = partial
    }
}

public struct CommandAckMessage: Codable, Equatable {
    public var sub: Int
    public var ok: Bool
    public var code: String?
    public var detail: String?
    /// Echoes the uint32 counter from CMD. Optional for legacy Macs.
    public var counter: Int?
}

public struct StateMessage: Codable, Equatable {
    public var app: String
    public var bundleId: String
    public var backend: String
    public var model: String
    public var connected: Bool
    public var port: Int
    public var focus: String?
    public var editable: Bool?
    /// no_accessibility / secure_input / no_app / no_focus / not_editable.
    public var focusReason: String?
    /// Present once a field probe completes; cached values are reused until focus/window changes or expiry.
    public var fieldCount: Int?
    /// 1-based position of the current focus within fieldCount, when known.
    public var focusedIndex: Int?
}

public struct ErrorMessage: Codable, Equatable {
    public var code: Int
    public var message: String
}

public enum ErrorCode {
    public static let authFailed = 0x10
    public static let protocolMismatch = 0x11
    public static let asrNotReady = 0x20
    public static let audioOverflow = 0x21
    /// An encoded message exceeded the frame payload limit and was dropped
    /// rather than sent as invalid (truncated) JSON.
    public static let messageTooLarge = 0x22
    public static let noFocus = 0x30
    public static let secureInput = 0x31
    public static let unsupportedTarget = 0x32
    public static let bluetoothUnavailable = 0x40
    public static let backendUnavailable = 0x50
}

public enum CommandSubtype: UInt8, CaseIterable {
    case switchApp = 0x01
    case focusNext = 0x02
    case focusPrevious = 0x03
    case returnKey = 0x04
    case backspace = 0x05
    case switchBackend = 0x06
    case cancel = 0x07
    case copyLast = 0x08
    // Extensions beyond docs/02 §5, used by the control panel.
    case selectAll = 0x09
    case undo = 0x0A
    case nextApp = 0x0B
    case previousApp = 0x0C
    case nextWindow = 0x0D
    case activateFocus = 0x0E
    case shiftReturn = 0x0F
    /// Inject an exact string (confirm mode: phone reviewed/edited before sending).
    case injectText = 0x10
    /// Cross-device clipboard: phone → Mac pasteboard.
    case clipboardSetText = 0x11
    /// Cross-device clipboard: Mac pasteboard → phone (returned in CMD_ACK.detail).
    case clipboardGetText = 0x12

    public var updatesFrontApp: Bool {
        switch self {
        case .switchApp, .nextApp, .previousApp, .nextWindow: return true
        default: return false
        }
    }

    public var showsFeedback: Bool {
        switch self {
        case .switchApp, .nextApp, .previousApp, .nextWindow, .activateFocus, .focusNext, .focusPrevious, .returnKey, .shiftReturn: return true
        default: return false
        }
    }

    /// Commands that can move the foreground app/window or the text focus.
    /// Screen sharing listens to this to keep the shared window in sync.
    public var changesFocus: Bool {
        switch self {
        case .switchApp, .nextApp, .previousApp, .nextWindow, .activateFocus, .focusNext, .focusPrevious:
            return true
        default:
            return false
        }
    }
}

public extension Notification.Name {
    static let voiceRelayFocusDidChange = Notification.Name("com.voicerelay.focusDidChange")
}
