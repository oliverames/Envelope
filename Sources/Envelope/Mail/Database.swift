import Foundation
import SQLite3
import os

private let envelopeIndexPath = "MailData/Envelope Index"

/// The name of the SQL function that finds a substring without regard to case.
let containsFunction = "envelope_contains"

/// A read-only connection to the Envelope Index of the newest Mail store in a folder.
///
/// The connection reads the live index and its write-ahead log, without a copy.
/// Use a connection from one thread at a time, and close it when you finish.
final class Database {
    typealias Configuration = Store.Configuration
    typealias Location = Store.Location
    typealias SearchResult = Store.SearchResult

    // Overlapping readers can prevent WAL checkpoints from completing.
    // Only hold this lock to reserve/release a connection, never during SQLite work.
    private static let admission = OSAllocatedUnfairLock(initialState: [UUID: Int]())

    /// The store directory, such as `~/Library/Mail/V10`, with symbolic links resolved.
    let versionURL: URL
    /// The Envelope Index file, with symbolic links resolved.
    let indexURL: URL
    private var connection: OpaquePointer?
    private let admissionID = UUID()
    private var hasAdmission = false
    private let queryTimeLimit: Duration
    /// The time at which statements in the current snapshot stop, if a snapshot sets one.
    var snapshotDeadline: ContinuousClock.Instant?
    private let cancellation: Cancellation
    /// The optional tables and columns that the index records.
    ///
    /// Loading replaces this empty schema once the connection opens.
    var schema = Schema(columns: [:])

    /// Finds the newest store and its index without opening a connection.
    ///
    /// The newest store is the `V` directory with the largest number that contains an index.
    /// - Parameter root: The Mail folder, such as `~/Library/Mail`.
    /// - Returns: The locations of the store and its index.
    /// - Throws: ``MailError/indexNotReadable`` if the folder cannot be read,
    ///   ``MailError/indexNotFound`` if no store has an index,
    ///   or ``MailError/notContained(_:)`` if a symbolic link leads outside the folder.
    static func location(in root: URL) throws -> Location {
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        } catch {
            throw MailError.indexNotReadable
        }

        let versions: [(number: Int, url: URL)] = entries.compactMap { url in
            let digits = url.lastPathComponent.utf8.dropFirst()
            guard url.lastPathComponent.first == "V", !digits.isEmpty,
                digits.allSatisfy({ (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) }),
                let number = Int(url.lastPathComponent.dropFirst()),
                FileManager.default.fileExists(atPath: url.appendingPathComponent(envelopeIndexPath).path)
            else { return nil }
            return (number, url)
        }
        guard let version = versions.max(by: { $0.number < $1.number })?.url else {
            throw MailError.indexNotFound
        }

        let versionURL = version.resolvingSymlinksInPath()
        guard versionURL.isContained(in: root) else {
            throw MailError.notContained(versionURL)
        }
        let indexURL = version.appendingPathComponent(envelopeIndexPath).resolvingSymlinksInPath()
        guard indexURL.isContained(in: versionURL) else {
            throw MailError.notContained(indexURL)
        }
        return Location(versionURL: versionURL, indexURL: indexURL)
    }

    /// Opens a read-only connection to the newest store in a Mail folder.
    ///
    /// The caller must have access to the folder.
    /// Keep any security scope active until ``close()`` returns.
    /// - Parameters:
    ///   - root: The Mail folder, such as `~/Library/Mail`.
    ///   - configuration: The time limit for statements and the connection limit.
    ///   - cancellation: A signal that stops the statements of this connection.
    /// - Throws: A ``MailError`` if the store cannot be found or read,
    ///   uses an unsupported schema or journal mode, or has too many connections;
    ///   or `CancellationError`.
    init(
        root: URL,
        configuration: Configuration = .default,
        cancellation: Cancellation = Cancellation()
    ) throws {
        try cancellation.check()
        let location = try Self.location(in: root)
        versionURL = location.versionURL
        indexURL = location.indexURL
        self.queryTimeLimit = configuration.queryTimeLimit
        self.cancellation = cancellation
        try cancellation.check()

        hasAdmission = Self.admission.withLock { [admissionID] occupied in
            let limit = min(configuration.maximumConnections, occupied.values.min() ?? configuration.maximumConnections)
            guard occupied.count < limit else { return false }
            occupied[admissionID] = configuration.maximumConnections
            return true
        }
        guard hasAdmission else { throw MailError.connectionLimitReached }

        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_PRIVATECACHE
        guard sqlite3_open_v2(location.indexURL.path, &connection, flags, nil) == SQLITE_OK else {
            close()
            throw MailError.indexNotReadable
        }
        // Yield immediately to Mail rather than waiting or retrying.
        sqlite3_busy_timeout(connection, 0)
        sqlite3_create_function_v2(
            connection,
            containsFunction,
            2,
            SQLITE_UTF8 | SQLITE_DETERMINISTIC,
            nil,
            { context, _, arguments in
                guard let arguments else { return sqlite3_result_null(context) }
                sqlite3_result_int(context, containsIgnoringCase(arguments[0], arguments[1]))
            },
            nil,
            nil,
            nil
        )

        do {
            // Rollback-journal readers can block commits. Refuse that mode;
            // never change the owner's journal settings or bypass its locks.
            // The first statement reads the file, so its failure means the index is not readable.
            let journalMode: String?
            do {
                journalMode = try query("PRAGMA journal_mode", transform: { $0.text(0) }).first ?? nil
            } catch MailError.queryFailed {
                throw MailError.indexNotReadable
            }
            guard journalMode == "wal" else {
                throw MailError.unsupportedJournalMode
            }
            do {
                for (table, columns) in [
                    "messages": ["ROWID", "mailbox", "subject", "sender", "date_received", "read", "message_id"],
                    "mailboxes": ["ROWID", "url"],
                    "subjects": ["ROWID", "subject"],
                    "addresses": ["ROWID", "address"],
                ] {
                    try query("SELECT \(columns.joined(separator: ", ")) FROM \(table) LIMIT 0") { _ in }
                }
            } catch MailError.queryFailed {
                throw MailError.unsupportedSchema
            }
            schema = try Self.loadSchema(using: self)
        } catch {
            close()
            throw error
        }
    }

    /// Loads the columns of the tables that optional reads probe.
    ///
    /// A table that the index does not have loads as no columns,
    /// so a schema check against it is false instead of an error.
    private static func loadSchema(using database: Database) throws -> Schema {
        var columns: [String: Set<String>] = [:]
        for table in ["messages", "message_global_data", "generated_summaries", "attachments", "properties"] {
            // The table names are constants, so the statement names one directly.
            columns[table] = Set(try database.query("PRAGMA table_info(\(table))") { $0.text(1) }.compactMap { $0 })
        }
        return Schema(columns: columns)
    }

    /// The optional tables and columns that one index records.
    struct Schema: Sendable {
        let columns: [String: Set<String>]

        /// Returns whether the index has a table. Tables outside the probed
        /// set are not recorded, so they read as absent.
        func hasTable(_ table: String) -> Bool {
            guard let columns = columns[table] else { return false }
            return !columns.isEmpty
        }

        /// Returns whether the index has a column in a table.
        func hasColumn(_ table: String, _ column: String) -> Bool {
            columns[table]?.contains(column) ?? false
        }
    }

    deinit {
        close()
    }

    /// Closes the connection.
    ///
    /// Call this method before the security scope of the Mail folder ends.
    /// Later calls do nothing.
    func close() {
        sqlite3_close(connection)
        connection = nil
        if hasAdmission {
            Self.admission.withLock { [admissionID] in _ = $0.removeValue(forKey: admissionID) }
            hasAdmission = false
        }
    }

    /// Returns the mailboxes in the local index.
    ///
    /// The accounts include email addresses when the store's account map has them.
    /// - Returns: The mailboxes, ordered by URL and row identifier.
    /// - Throws: A ``MailError`` or `CancellationError`.
    func mailboxes() throws -> [Mailbox] {
        let accounts = Account.Map(in: versionURL)
        let mailboxes = try query("SELECT ROWID, url FROM mailboxes ORDER BY url, ROWID") {
            try Mailbox($0, version: versionURL, accounts: accounts)
        }
        accounts.logUnlistedAccounts(of: mailboxes)
        return mailboxes
    }

    /// Returns the messages that match a request,
    /// and the number of indexed messages in the requested scope.
    ///
    /// Both values come from one snapshot of the index.
    /// The count is `nil` if it exceeds the statement or snapshot time limit.
    /// - Parameter request: The filters and pagination.
    /// - Returns: The messages, the count, and the request.
    /// - Throws: A ``Message/FetchRequest/ValidationError`` if the request is invalid,
    ///   a ``MailError`` if the index cannot be read, or `CancellationError`.
    func search(_ request: Message.FetchRequest) throws -> SearchResult {
        try readTransaction {
            let page = try fetchPage(request)
            // Count messages with an indexed home mailbox in the selected scope,
            // without other search filters or pagination.
            let count: Int?
            do {
                let scope = Message.FetchRequest(
                    mailboxID: request.mailboxID,
                    homeMailboxIDs: request.homeMailboxIDs
                )
                let matchesLabels = try request.mailboxID != nil && hasLabels
                let (sql, bindings) = scope.statement(matchesLabels: matchesLabels, countOnly: true, schema: schema)
                count = Int(try query(sql, bindings) { $0.integer(0) ?? 0 }.first ?? 0)
            } catch MailError.queryTimedOut {
                count = nil
            }
            return SearchResult(
                records: page.records,
                nextCursor: page.hasMore ? page.records.last.map(Message.FetchRequest.Cursor.init(after:)) : nil,
                indexedMessageCount: count,
                request: request
            )
        }
    }

    /// Returns the messages that match a request.
    /// - Parameter request: The filters and pagination.
    /// - Returns: The matching messages, newest first.
    /// - Throws: A ``Message/FetchRequest/ValidationError`` if the request is invalid,
    ///   ``MailError/storeChanged`` if the cursor or a mailbox identifier is from another store,
    ///   ``MailError/mailboxNotFound`` if the mailbox is not in the index,
    ///   another ``MailError`` if the index cannot be read, or `CancellationError`.
    func fetch(_ request: Message.FetchRequest) throws -> [Message] {
        try fetchPage(request).records
    }

    /// Returns one page of the messages that match a request,
    /// and whether more messages follow it.
    private func fetchPage(_ request: Message.FetchRequest) throws -> (records: [Message], hasMore: Bool) {
        try request.validate()
        // A row identifier names a different message in another store.
        if let cursor = request.cursor, cursor.store != versionURL.lastPathComponent {
            throw MailError.storeChanged
        }
        if let mailboxID = request.mailboxID {
            guard mailboxID.store == versionURL.lastPathComponent else {
                throw MailError.storeChanged
            }
            let exists = try query("SELECT 1 FROM mailboxes WHERE ROWID = ?", [.integer(mailboxID.rowID)]) { _ in true }
            guard !exists.isEmpty else {
                throw MailError.mailboxNotFound
            }
        }
        if let homeMailboxIDs = request.homeMailboxIDs,
            homeMailboxIDs.contains(where: { $0.store != versionURL.lastPathComponent })
        {
            throw MailError.storeChanged
        }
        let (sql, bindings) = request.statement(matchesLabels: try hasLabels, schema: schema)
        var records = try query(sql, bindings) { try Message($0, store: versionURL.lastPathComponent) }
        let hasMore = records.count > request.limit
        if hasMore { records.removeLast(records.count - request.limit) }
        return (records, hasMore)
    }

    /// Returns the current values of a message from an earlier search.
    /// - Parameter identifier: The identifier of the message.
    /// - Returns: The message.
    /// - Throws: ``MailError/storeChanged`` if the identifier is from another store,
    ///   ``MailError/messageNotFound`` if the message is no longer in its home mailbox,
    ///   another ``MailError`` if the index cannot be read, or `CancellationError`.
    func record(for identifier: Message.Identifier) throws -> Message {
        guard identifier.store == versionURL.lastPathComponent else {
            throw MailError.storeChanged
        }
        guard let record = try fetch(.init(rowID: identifier.rowID)).first,
            record.id.mailboxID == identifier.mailboxID
        else {
            throw MailError.messageNotFound
        }
        return record
    }

    /// Returns the current values of the message with a row identifier.
    /// - Parameter rowID: The row identifier of the message, in any mailbox.
    /// - Returns: The message.
    /// - Throws: ``MailError/messageNotFound`` if no message has the row identifier,
    ///   another ``MailError`` if the index cannot be read, or `CancellationError`.
    func record(forRowID rowID: Int64) throws -> Message {
        guard let record = try fetch(.init(rowID: rowID)).first else {
            throw MailError.messageNotFound
        }
        return record
    }

    /// Returns the messages that the index records for a Message-ID header.
    ///
    /// The header matches with or without angle brackets.
    /// A store that does not record the header column returns no messages.
    /// - Parameter messageID: The RFC 5322 Message-ID to match.
    /// - Returns: The matching messages, newest first.
    /// - Throws: A ``MailError`` if the index cannot be read, or `CancellationError`.
    func records(forMessageID messageID: String) throws -> [Message] {
        var request = Message.FetchRequest()
        request.messageIDHeader = messageID
        return try fetch(request)
    }

    /// Returns the messages that the index records for a global message identifier.
    ///
    /// A store that does not record the `global_message_id` column returns no messages.
    /// - Parameter globalMessageID: The value of the index's `global_message_id` column.
    /// - Returns: The matching messages, newest first.
    /// - Throws: A ``MailError`` if the index cannot be read, or `CancellationError`.
    func records(forGlobalMessageID globalMessageID: Int64) throws -> [Message] {
        var request = Message.FetchRequest()
        request.globalMessageID = globalMessageID
        return try fetch(request)
    }

    /// Returns the messages of one conversation.
    ///
    /// A store that does not record the `conversation_id` column returns no messages.
    /// - Parameter conversationID: The value of the index's `conversation_id` column.
    /// - Returns: The messages of the conversation, newest first.
    /// - Throws: A ``MailError`` if the index cannot be read, or `CancellationError`.
    func records(forConversationID conversationID: Int64) throws -> [Message] {
        try fetch(.init(conversationID: conversationID))
    }

    /// Returns the indexed message counts of every mailbox in the index.
    ///
    /// The counts describe the local index only.
    /// A mailbox without indexed messages counts zero.
    /// - Returns: The counts of each mailbox, by mailbox identifier.
    /// - Throws: A ``MailError`` if the index cannot be read, or `CancellationError`.
    func mailboxCounts() throws -> [Mailbox.ID: Mailbox.Counts] {
        let hasDeleted = schema.hasColumn("messages", "deleted")
        let unread =
            hasDeleted
            ? "SUM(CASE WHEN m.ROWID IS NOT NULL AND COALESCE(m.read, 0) = 0 AND COALESCE(m.deleted, 0) = 0 THEN 1 ELSE 0 END)"
            : "SUM(CASE WHEN m.ROWID IS NOT NULL AND m.read = 0 THEN 1 ELSE 0 END)"
        let deleted =
            hasDeleted ? "SUM(CASE WHEN m.ROWID IS NOT NULL AND COALESCE(m.deleted, 0) = 1 THEN 1 ELSE 0 END)" : "NULL"
        let rows = try query(
            """
            SELECT b.ROWID, COUNT(m.ROWID), \(unread), \(deleted)
            FROM mailboxes b LEFT JOIN messages m ON m.mailbox = b.ROWID
            GROUP BY b.ROWID ORDER BY b.ROWID
            """
        ) { rows in
            (
                Mailbox.ID(store: versionURL.lastPathComponent, rowID: rows.integer(0) ?? 0),
                Mailbox.Counts(total: Int(rows.integer(1) ?? 0), unread: Int(rows.integer(2) ?? 0), deleted: rows.integer(3).map(Int.init))
            )
        }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    /// Returns the attachment rows that the index records for a message.
    ///
    /// A store without an `attachments` table with `attachment_id` and `message`
    /// columns returns no rows.
    /// - Parameter messageRowID: The row identifier of the message.
    /// - Returns: The attachment identifiers and names, in index order.
    /// - Throws: A ``MailError`` if the index cannot be read, or `CancellationError`.
    func attachmentRows(messageRowID: Int64) throws -> [(partID: String, name: String?)] {
        guard schema.hasColumn("attachments", "attachment_id"), schema.hasColumn("attachments", "message") else {
            return []
        }
        let name = schema.hasColumn("attachments", "name") ? "name" : "NULL"
        return try query(
            "SELECT attachment_id, \(name) FROM attachments WHERE message = ? ORDER BY ROWID",
            [.integer(messageRowID)]
        ) { row in
            (
                partID: row.text(0) ?? row.integer(0).map { "\($0)" } ?? "",
                name: row.text(1)
            )
        }.filter { !$0.partID.isEmpty }
    }

    /// Returns the store identifier that the index records, if any.
    ///
    /// The value is the `UUID` entry of the `properties` table.
    /// Mail uses it to name the folder that holds separately stored attachments.
    /// - Returns: The store identifier, or `nil` when the index records none.
    /// - Throws: A ``MailError`` if the index cannot be read, or `CancellationError`.
    func storeUUID() throws -> String? {
        guard schema.hasColumn("properties", "key"), schema.hasColumn("properties", "value") else {
            return nil
        }
        let values = try query("SELECT value FROM properties WHERE key = ?", [.text("UUID")]) { row in
            row.text(0) ?? row.blob(0).map { String(decoding: $0, as: UTF8.self) }
        }
        let value = values.first ?? nil
        return value?.isEmpty == false ? value : nil
    }

    /// A Boolean value that indicates whether the store has a `labels` table.
    ///
    /// Stores with that table record label membership of a message there.
    /// The getter throws if the table does not have the expected columns.
    /// Unlike the schema loaded at open, this probe runs on each use,
    /// so a table dropped after the connection opened reads as no labels.
    private var hasLabels: Bool {
        get throws {
            let tables = try query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'labels'") {
                $0.text(0)
            }
            guard !tables.isEmpty else { return false }
            try query("SELECT message_id, mailbox_id FROM labels LIMIT 0") { _ in }
            return true
        }
    }

    /// Runs statements in one read transaction, so that they read the same snapshot.
    ///
    /// The transaction ends even if the time limit has passed or the work is canceled,
    /// because an open read transaction delays WAL checkpoints.
    func readTransaction<T>(_ body: () throws -> T) throws -> T {
        // A snapshot already holds a transaction; its statements share it.
        if let connection, sqlite3_get_autocommit(connection) == 0 {
            return try body()
        }
        try query("BEGIN") { _ in }
        defer {
            if let connection, sqlite3_get_autocommit(connection) == 0 {
                sqlite3_exec(connection, "ROLLBACK", nil, nil, nil)
            }
        }
        return try body()
    }

    /// Runs a statement and transforms each row of its result.
    @discardableResult
    func query<T>(
        _ sql: String,
        _ bindings: [Binding] = [],
        transform: (Row) throws -> T
    ) throws -> [T] {
        guard let connection else { throw MailError.connectionClosed }
        let budget = QueryBudget(timeLimit: queryTimeLimit, deadline: snapshotDeadline, cancellation: cancellation)
        try budget.check()
        sqlite3_progress_handler(
            connection,
            1000,
            { context in
                guard let context else { return 1 }
                let budget = Unmanaged<QueryBudget>.fromOpaque(context).takeUnretainedValue()
                return budget.shouldStop ? 1 : 0
            },
            Unmanaged.passUnretained(budget).toOpaque()
        )
        defer {
            sqlite3_progress_handler(connection, 0, nil, nil)
            withExtendedLifetime(budget) {}
        }

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try checkResult(sqlite3_prepare_v2(connection, sql, -1, &statement, nil), budget: budget)

        for (offset, binding) in bindings.enumerated() {
            try checkResult(binding.bind(to: statement, at: Int32(offset + 1)), budget: budget)
        }

        var results: [T] = []
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            try budget.check()
            results.append(try transform(Row(statement: statement)))
            try budget.check()
            result = sqlite3_step(statement)
        }
        try checkResult(result, budget: budget)
        return results
    }

    /// Converts a SQLite result code to an error.
    private func checkResult(_ result: Int32, budget: QueryBudget) throws {
        try budget.check()
        switch result & 0xff {
        case SQLITE_OK, SQLITE_DONE:
            return
        case SQLITE_BUSY, SQLITE_LOCKED:
            throw MailError.databaseBusy
        default:
            throw MailError.queryFailed(String(cString: sqlite3_errmsg(connection)))
        }
    }

    /// The time limit and cancellation signal for one statement.
    ///
    /// SQLite cannot call the progress handler while it waits for file I/O.
    private final class QueryBudget {
        let deadline: ContinuousClock.Instant
        let cancellation: Cancellation

        /// Creates a budget that ends at the statement's time limit or at `deadline`, whichever comes first.
        init(timeLimit: Duration, deadline: ContinuousClock.Instant?, cancellation: Cancellation) {
            let statementDeadline = ContinuousClock.now.advanced(by: timeLimit)
            self.deadline = deadline.map { min($0, statementDeadline) } ?? statementDeadline
            self.cancellation = cancellation
        }

        var shouldStop: Bool {
            cancellation.isCancelled || ContinuousClock.now >= deadline
        }

        func check() throws {
            try cancellation.check()
            guard ContinuousClock.now < deadline else { throw MailError.queryTimedOut }
        }
    }
}

extension Database {
    /// A value bound to a `?` placeholder in a prepared statement.
    enum Binding {
        case text(String)
        case double(Double)
        case integer(Int64)

        func bind(to statement: OpaquePointer?, at index: Int32) -> Int32 {
            switch self {
            case .text(let string):
                return sqlite3_bind_text(statement, index, string, -1, SQLITE_TRANSIENT)
            case .double(let double):
                return sqlite3_bind_double(statement, index, double)
            case .integer(let integer):
                return sqlite3_bind_int64(statement, index, integer)
            }
        }
    }

    /// The current row of a prepared statement.
    ///
    /// The accessors return `nil` for `NULL` values.
    struct Row {
        let statement: OpaquePointer?

        func text(_ column: Int32) -> String? {
            sqlite3_column_text(statement, column).map { String(cString: $0) }
        }

        func integer(_ column: Int32) -> Int64? {
            isNull(column) ? nil : sqlite3_column_int64(statement, column)
        }

        func double(_ column: Int32) -> Double? {
            isNull(column) ? nil : sqlite3_column_double(statement, column)
        }

        /// Returns the column as bytes, whether the value is stored as a blob or as text.
        func blob(_ column: Int32) -> Data? {
            guard !isNull(column), let pointer = sqlite3_column_blob(statement, column) else { return nil }
            return Data(bytes: pointer, count: Int(sqlite3_column_bytes(statement, column)))
        }

        private func isNull(_ column: Int32) -> Bool {
            sqlite3_column_type(statement, column) == SQLITE_NULL
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Returns 1 if a text value contains a term without regard to case, and 0 otherwise.
///
/// SQLite's `lower()` folds only ASCII letters.
/// The search uses this function only for a term that has non-ASCII characters.
private func containsIgnoringCase(_ text: OpaquePointer?, _ term: OpaquePointer?) -> Int32 {
    guard let textBytes = sqlite3_value_text(text), let termBytes = sqlite3_value_text(term) else { return 0 }
    let textCount = Int(sqlite3_value_bytes(text))
    let termCount = Int(sqlite3_value_bytes(term))
    // A term with non-ASCII letters cannot match text that has only ASCII bytes,
    // except through rare folds such as the Kelvin sign.
    // Most indexed subjects and addresses are ASCII, so this check avoids most conversions.
    guard UnsafeBufferPointer(start: textBytes, count: textCount).contains(where: { $0 >= 0x80 }) else { return 0 }
    guard
        let haystack = CFStringCreateWithBytesNoCopy(nil, textBytes, textCount, CFStringBuiltInEncodings.UTF8.rawValue, false, kCFAllocatorNull),
        let needle = CFStringCreateWithBytesNoCopy(nil, termBytes, termCount, CFStringBuiltInEncodings.UTF8.rawValue, false, kCFAllocatorNull)
    else { return 0 }
    return CFStringFind(haystack, needle, .compareCaseInsensitive).location == kCFNotFound ? 0 : 1
}
