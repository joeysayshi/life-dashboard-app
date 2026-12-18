import Foundation

/// Just enough MQTT 3.1.1 to talk to a Bambu Lab printer: connect with a user name and
/// password, subscribe to one topic, publish at QoS 0, and keep the line alive.
/// No networking here, only bytes in and bytes out, so it can be tested on its own.
enum MQTTPacket {
    static let connect: UInt8 = 0x10
    static let connack: UInt8 = 0x20
    static let publish: UInt8 = 0x30
    static let subscribe: UInt8 = 0x82
    static let suback: UInt8 = 0x90
    static let pingreq: UInt8 = 0xC0
    static let pingresp: UInt8 = 0xD0
    static let disconnect: UInt8 = 0xE0

    struct DecodeError: Error, Equatable {
        let reason: String
    }

    /// One packet as read off the wire: its first byte and everything after the length.
    struct Raw: Equatable {
        let header: UInt8
        let body: Data
        var type: UInt8 { header & 0xF0 }
    }

    // MARK: Encoding

    static func remainingLength(_ value: Int) -> Data {
        var data = Data()
        var x = value
        repeat {
            var byte = UInt8(x % 128)
            x /= 128
            if x > 0 { byte |= 0x80 }
            data.append(byte)
        } while x > 0
        return data
    }

    static func string(_ text: String) -> Data {
        let bytes = Data(text.utf8)
        return UInt16(bytes.count).bigEndianData + bytes
    }

    static func packet(_ header: UInt8, _ body: Data) -> Data {
        Data([header]) + remainingLength(body.count) + body
    }

    static func connectPacket(clientID: String, username: String, password: String, keepAlive: UInt16) -> Data {
        var body = Data()
        body += string("MQTT")
        body.append(4)            // protocol level 3.1.1
        body.append(0xC2)         // user name, password, clean session
        body += keepAlive.bigEndianData
        body += string(clientID)
        body += string(username)
        body += string(password)
        return packet(connect, body)
    }

    static func subscribePacket(id: UInt16, topic: String) -> Data {
        packet(subscribe, id.bigEndianData + string(topic) + Data([0]))
    }

    static func publishPacket(topic: String, payload: Data) -> Data {
        packet(publish, string(topic) + payload)
    }

    static let pingPacket = Data([pingreq, 0])
    static let disconnectPacket = Data([disconnect, 0])

    // MARK: Decoding

    /// Takes whole packets off the front of `buffer`, leaving any partial one behind.
    static func take(from buffer: inout Data) throws -> [Raw] {
        var packets: [Raw] = []
        while true {
            guard buffer.count >= 2 else { break }
            let start = buffer.startIndex
            var multiplier = 1
            var length = 0
            var index = start + 1
            var complete = false
            for _ in 0..<4 {
                guard index < buffer.endIndex else { break }
                let byte = buffer[index]
                length += Int(byte & 0x7F) * multiplier
                multiplier *= 128
                index += 1
                if byte & 0x80 == 0 { complete = true; break }
            }
            if !complete {
                if index - start > 4 { throw DecodeError(reason: "length too long") }
                break
            }
            guard buffer.endIndex - index >= length else { break }
            let header = buffer[start]
            let body = Data(buffer[index..<(index + length)])
            packets.append(Raw(header: header, body: body))
            buffer = Data(buffer[(index + length)...])
        }
        return packets
    }

    /// The topic and payload of a PUBLISH packet (any QoS).
    static func readPublish(_ raw: Raw) throws -> (topic: String, payload: Data) {
        let body = raw.body
        guard body.count >= 2 else { throw DecodeError(reason: "short publish") }
        let b = body.startIndex
        let topicLength = Int(body[b]) << 8 | Int(body[b + 1])
        guard body.count >= 2 + topicLength else { throw DecodeError(reason: "short topic") }
        let topic = String(decoding: body[(b + 2)..<(b + 2 + topicLength)], as: UTF8.self)
        var payloadStart = b + 2 + topicLength
        let qos = (raw.header >> 1) & 0x03
        if qos > 0 { payloadStart += 2 }   // packet identifier
        guard payloadStart <= body.endIndex else { throw DecodeError(reason: "short publish") }
        return (topic, Data(body[payloadStart...]))
    }
}

/// The conversation with the broker, without the socket: feed it what arrives, send what it
/// returns.
struct MQTTSession {
    enum Event: Equatable {
        case connected
        case refused(code: UInt8)
        case subscribed
        case message(topic: String, payload: Data)
        case pong
    }

    private var buffer = Data()
    private var nextID: UInt16 = 1
    private(set) var isConnected = false

    mutating func open(clientID: String, username: String, password: String, keepAlive: UInt16 = 60) -> Data {
        buffer = Data()
        isConnected = false
        return MQTTPacket.connectPacket(clientID: clientID, username: username, password: password, keepAlive: keepAlive)
    }

    mutating func subscribe(_ topic: String) -> Data {
        let id = nextID
        nextID = nextID == UInt16.max ? 1 : nextID + 1
        return MQTTPacket.subscribePacket(id: id, topic: topic)
    }

    func publish(_ topic: String, json: [String: Any]) -> Data? {
        guard let payload = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return MQTTPacket.publishPacket(topic: topic, payload: payload)
    }

    mutating func receive(_ data: Data) throws -> [Event] {
        buffer += data
        var events: [Event] = []
        for raw in try MQTTPacket.take(from: &buffer) {
            switch raw.type {
            case MQTTPacket.connack:
                let code = raw.body.count >= 2 ? raw.body[raw.body.startIndex + 1] : 0xFF
                if code == 0 {
                    isConnected = true
                    events.append(.connected)
                } else {
                    events.append(.refused(code: code))
                }
            case MQTTPacket.suback:
                events.append(.subscribed)
            case MQTTPacket.publish:
                let message = try MQTTPacket.readPublish(raw)
                events.append(.message(topic: message.topic, payload: message.payload))
            case MQTTPacket.pingresp:
                events.append(.pong)
            default:
                continue
            }
        }
        return events
    }
}

extension UInt16 {
    var bigEndianData: Data { Data([UInt8(self >> 8), UInt8(self & 0xFF)]) }
}
