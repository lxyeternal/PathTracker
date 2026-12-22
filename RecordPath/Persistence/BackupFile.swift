import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// The file a backup is kept in: one piece after another, each a kind, a few fields as JSON and
/// sometimes a blob (a stretch of track, a photo). The last piece is a digest of everything
/// before it, so a file cut short or damaged on its way is turned down before any of it is used.
/// Written and read piece by piece: years of tracks and photos never sit in memory at once.
enum BackupFile {
    static let magic = Data("WAYTRACE".utf8)
    /// Raised when an older app could no longer read the file rightly.
    static let version: UInt16 = 1
    static let fileExtension = "waytrace"

    enum Kind: UInt8 {
        case header = 1, trip, stay, photo, track, extras, memory
        case end = 255
    }

    /// What the file says about itself, shown before anything is restored.
    struct Header: Codable, Equatable {
        var created = Date()
        var app = ""
        var stays = 0
        var tracks = 0
        var trips = 0
        var photos = 0
    }

    enum Failure: LocalizedError {
        case notABackup, damaged, tooNew

        var errorDescription: String? {
            switch self {
            case .notABackup: String(localized: "这不是漫迹的备份文件。", bundle: .appLanguage)
            case .damaged: String(localized: "备份文件不完整或已损坏，没有恢复任何内容。请重新传一次这个文件，或换一份备份。", bundle: .appLanguage)
            case .tooNew: String(localized: "这份备份来自更新版本的漫迹。请先更新漫迹，再恢复。", bundle: .appLanguage)
            }
        }
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return decoder
    }()

    // MARK: Writing

    final class Writer {
        private let handle: FileHandle
        private var digest = SHA256()
        private var buffer = Data()

        init(url: URL) throws {
            try Data().write(to: url, options: .completeFileProtectionUnlessOpen)
            handle = try FileHandle(forWritingTo: url)
            buffer.append(BackupFile.magic)
            buffer.append(littleEndian: BackupFile.version)
        }

        func add(_ kind: Kind, _ fields: some Encodable, blob: Data? = nil) throws {
            try add(kind, json: BackupFile.encoder.encode(fields), blob: blob)
        }

        func add(_ kind: Kind, json: Data, blob: Data? = nil) throws {
            buffer.append(kind.rawValue)
            buffer.append(littleEndian: UInt32(json.count))
            buffer.append(littleEndian: UInt32(blob?.count ?? 0))
            buffer.append(json)
            if let blob { buffer.append(blob) }
            if buffer.count > 1 << 20 { try flush() }
        }

        func finish() throws {
            try flush()
            let sum = Data(digest.finalize())
            buffer.append(Kind.end.rawValue)
            buffer.append(littleEndian: UInt32(0))
            buffer.append(littleEndian: UInt32(sum.count))
            buffer.append(sum)
            try handle.write(contentsOf: buffer)
            try handle.close()
        }

        private func flush() throws {
            digest.update(data: buffer)
            try handle.write(contentsOf: buffer)
            buffer.removeAll(keepingCapacity: true)
        }
    }

    // MARK: Reading

    struct Piece {
        let kind: Kind
        fileprivate let json: Range<Int>
        fileprivate let blob: Range<Int>
    }

    /// A whole, undamaged backup. Opening one checks it from end to end.
    struct Reader {
        let header: Header
        let pieces: [Piece]
        private let data: Data

        init(url: URL) throws {
            // Mapped, not read in: only the pages being looked at take up memory.
            let data = try Data(contentsOf: url, options: .alwaysMapped)
            var at = BackupFile.magic.count
            guard data.count > at + 2, data.prefix(at) == BackupFile.magic else { throw Failure.notABackup }
            guard data.littleEndian(UInt16.self, at: at) <= BackupFile.version else { throw Failure.tooNew }
            at += 2
            var pieces: [Piece] = []
            var sum: Data?, summed = 0
            while sum == nil {
                guard at + 9 <= data.count else { throw Failure.damaged }
                let kind = Kind(rawValue: data[at])
                let json = Int(data.littleEndian(UInt32.self, at: at + 1)), blob = Int(data.littleEndian(UInt32.self, at: at + 5))
                let start = at + 9
                guard start + json + blob <= data.count else { throw Failure.damaged }
                if kind == .end {
                    sum = data.subdata(in: start + json..<start + json + blob)
                    summed = at
                } else if let kind {
                    pieces.append(Piece(kind: kind, json: start..<start + json, blob: start + json..<start + json + blob))
                }
                at = start + json + blob
            }
            var digest = SHA256()
            for from in stride(from: 0, to: summed, by: 1 << 20) {
                autoreleasepool { digest.update(data: data[from..<min(from + 1 << 20, summed)]) }
            }
            guard sum == Data(digest.finalize()) else { throw Failure.damaged }
            guard let first = pieces.first, first.kind == .header,
                  let header = try? BackupFile.decoder.decode(Header.self, from: data[first.json]) else { throw Failure.damaged }
            (self.data, self.pieces, self.header) = (data, pieces, header)
        }

        func fields<T: Decodable>(_ type: T.Type, of piece: Piece) throws -> T {
            try BackupFile.decoder.decode(type, from: data[piece.json])
        }

        /// A copy of its own, so nothing holds on to the file.
        func blob(of piece: Piece) -> Data? { piece.blob.isEmpty ? nil : data.subdata(in: piece.blob) }

        func pieces(_ kind: Kind) -> [Piece] { pieces.filter { $0.kind == kind } }
    }
}

private extension Data {
    mutating func append(littleEndian value: some FixedWidthInteger) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    func littleEndian<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T {
        self[offset..<offset + MemoryLayout<T>.size].reversed().reduce(0) { $0 << 8 | T($1) }
    }
}

extension UTType {
    static let waytraceBackup = UTType(exportedAs: "com.honywen.waytrace.backup", conformingTo: .data)

    /// What the file picker lets through. A backup that came through a chat or a drive can lose
    /// its type, so any file can be picked; one that isn't a backup is turned down when opened.
    static let backupFiles: [UTType] = [.waytraceBackup, .data]
}
