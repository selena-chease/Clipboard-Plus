import Foundation
import SQLite3

public struct DatabaseError: Error, CustomStringConvertible {
    public let description: String
}

/// A thin wrapper around the system SQLite.
final class Database {
    enum Value {
        case null, int(Int), real(Double), text(String), blob(Data)

        init(_ value: String?) { self = value.map(Value.text) ?? .null }
        init(_ value: UUID?) { self = value.map { .text($0.uuidString) } ?? .null }
    }

    struct Row {
        let statement: OpaquePointer

        func string(_ i: Int32) -> String? {
            // By length: copied text may contain null characters.
            sqlite3_column_text(statement, i).map {
                String(decoding: UnsafeBufferPointer(start: $0, count: Int(sqlite3_column_bytes(statement, i))), as: UTF8.self)
            }
        }
        func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(statement, i)) }
        func double(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }
        func uuid(_ i: Int32) -> UUID? { string(i).flatMap(UUID.init) }
        func data(_ i: Int32) -> Data {
            let count = Int(sqlite3_column_bytes(statement, i))
            guard count > 0, let bytes = sqlite3_column_blob(statement, i) else { return Data() }
            return Data(bytes: bytes, count: count)
        }
    }

    private var handle: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else { throw failure() }
        sqlite3_busy_timeout(handle, 3000)
    }

    deinit { sqlite3_close_v2(handle) }

    private func failure() -> DatabaseError {
        DatabaseError(description: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open database")
    }

    func script(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    func run(_ sql: String, _ values: [Value] = []) throws {
        _ = try rows(sql, values) { _ in 0 }
    }

    func rows<T>(_ sql: String, _ values: [Value] = [], _ map: (Row) throws -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let i = Int32(offset + 1)
            switch value {
            case .null: sqlite3_bind_null(statement, i)
            case .int(let v): sqlite3_bind_int64(statement, i, Int64(v))
            case .real(let v): sqlite3_bind_double(statement, i, v)
            case .text(let v): sqlite3_bind_text(statement, i, v, Int32(v.utf8.count), Self.transient)
            case .blob(let v):
                _ = v.withUnsafeBytes { sqlite3_bind_blob64(statement, i, $0.baseAddress, UInt64(v.count), Self.transient) }
            }
        }
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(try map(Row(statement: statement)))
            case SQLITE_DONE: return result
            default: throw failure()
            }
        }
    }

    func transaction(_ body: () throws -> Void) throws {
        try script("BEGIN IMMEDIATE")
        do {
            try body()
            try script("COMMIT")
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }
}
