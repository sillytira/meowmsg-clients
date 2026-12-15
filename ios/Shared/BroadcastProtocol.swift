import Foundation

public enum BroadcastPacketType: UInt32 {
    case videoNV12 = 1
    case audioAppPCM16 = 2
    case audioMicPCM16 = 3
    case broadcastStopped = 4
}

/// Compact binary header (28 bytes, little-endian) over the App Group Unix domain socket.
/// Layout:
/// [0..<4]   magic ("MEOW" = 0x574F454D)
/// [4..<8]   packetType (BroadcastPacketType.rawValue)
/// [8..<12]  widthOrSampleRate (UInt32)
/// [12..<16] heightOrChannels (UInt32)
/// [16..<24] timestampNs (Int64)
/// [24..<28] payloadLength (UInt32)
public enum BroadcastPacketCodec {
    public static let magic: UInt32 = 0x574F_454D
    public static let headerSize = 28
    public static let maxPayloadBytes = 8 * 1024 * 1024

    public struct Header {
        public let type: BroadcastPacketType
        public let widthOrSampleRate: UInt32
        public let heightOrChannels: UInt32
        public let timestampNs: Int64
        public let payloadLength: UInt32
    }

    public static func encodeHeader(
        type: BroadcastPacketType,
        widthOrSampleRate: UInt32,
        heightOrChannels: UInt32,
        timestampNs: Int64,
        payloadLength: UInt32
    ) -> Data {
        var data = Data(capacity: headerSize)
        appendLE(magic, to: &data)
        appendLE(type.rawValue, to: &data)
        appendLE(widthOrSampleRate, to: &data)
        appendLE(heightOrChannels, to: &data)
        appendLE(timestampNs, to: &data)
        appendLE(payloadLength, to: &data)
        return data
    }

    public static func decodeHeader(from buffer: Data) -> Header? {
        guard buffer.count >= headerSize else { return nil }
        let magicVal: UInt32 = readLE(buffer, offset: 0)
        guard magicVal == magic else { return nil }
        let rawType: UInt32 = readLE(buffer, offset: 4)
        guard let packetType = BroadcastPacketType(rawValue: rawType) else { return nil }
        let w: UInt32 = readLE(buffer, offset: 8)
        let h: UInt32 = readLE(buffer, offset: 12)
        let ts: Int64 = readLE(buffer, offset: 16)
        let len: UInt32 = readLE(buffer, offset: 24)
        guard len <= maxPayloadBytes else { return nil }
        return Header(
            type: packetType,
            widthOrSampleRate: w,
            heightOrChannels: h,
            timestampNs: ts,
            payloadLength: len
        )
    }

    private static func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func readLE<T: FixedWidthInteger>(_ data: Data, offset: Int) -> T {
        data.withUnsafeBytes { raw in
            var val: T = 0
            withUnsafeMutableBytes(of: &val) { dst in
                let slice = UnsafeRawBufferPointer(rebasing: raw[offset..<(offset + MemoryLayout<T>.size)])
                dst.copyMemory(from: slice)
            }
            return T(littleEndian: val)
        }
    }
}
