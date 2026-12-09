import Foundation

extension Message {
    /// A metadata search of the local Mail index.
    ///
    /// Filters combine with AND.
    /// Results are ordered by received date and row identifier, newest first.
    public struct FetchRequest: Sendable, Hashable {
        /// The number of results that a request returns when it does not set a limit.
        public static let defaultLimit = 30
        /// The largest limit that a request can set.
        public static let maximumLimit = 100

        /// A substring of the sender address to match without regard to case.
        public var sender: String?
        /// A substring of the subject to match without regard to case.
        public var subject: String?
        /// The identifier of a mailbox that holds the message or applies it as a label.
        public var mailboxID: Mailbox.ID?
        /// The mailboxes whose messages the search can return, or `nil` for all mailboxes.
        ///
        /// A message matches when its home mailbox is in the set.
        /// Unlike ``mailboxID``, the set doesn't match label membership:
        /// a label belongs to the same account as the message's home mailbox,
        /// so the home mailbox is enough to keep a search within a set of accounts.
        /// An empty set matches no messages.
        /// Identifiers that aren't in the index match nothing and aren't an error.
        public var homeMailboxIDs: Set<Mailbox.ID>?
        /// The earliest received date to include.
        public var startDate: Date?
        /// The received date at which the range ends.
        ///
        /// The range excludes messages that Mail received at this date.
        public var endDate: Date?
        /// The read state to match, or `nil` to match both states.
        public var isRead: Bool?
        /// The flagged state to match, or `nil` to match both states.
        ///
        /// A store that records neither the `flagged` column nor the `flags`
        /// column matches no messages when this filter is set.
        public var isFlagged: Bool?
        /// The flag color code to match, or `nil` to match any code.
        ///
        /// The code is the stored `flag_color` value, not a color name.
        /// Combine it with ``isFlagged`` set to `true` to match flagged messages of one color.
        /// A store that does not record the column matches no messages when this filter is set.
        public var flagColorCode: Int64?
        /// The urgent state to match, or `nil` to match both states.
        ///
        /// A store that does not record the `is_urgent` column
        /// matches no messages when this filter is set.
        public var isUrgent: Bool?
        /// The deleted state to match, or `nil` to match both states.
        ///
        /// A store that does not record the `deleted` column
        /// matches no messages when this filter is set.
        public var isDeleted: Bool?
        /// The conversation identifier to match, or `nil` to match any conversation.
        ///
        /// A store that does not record the `conversation_id` column
        /// matches no messages when this filter is set.
        public var conversationID: Int64?
        /// The model category code to match, or `nil` to match any category.
        ///
        /// The code is the stored `model_category` value, not a category name.
        /// A store that does not record the column matches no messages when this filter is set.
        public var modelCategory: Int64?
        /// Whether Mail records a follow-up window for the message, or `nil` to match both.
        ///
        /// A follow-up window is a `follow_up_start_date` or `follow_up_end_date`
        /// that the index records and that is not 0.
        /// A store that records neither column matches no messages when this filter is set.
        public var hasFollowUp: Bool?
        /// Whether Mail records a generated summary for the message, or `nil` to match both.
        ///
        /// A store that does not record the `generated_summary` column
        /// matches no messages when this filter is set.
        public var hasGeneratedSummary: Bool?
        /// The maximum number of results, from 1 through ``maximumLimit``.
        public var limit: Int
        /// The position after which results start, or `nil` for the first page.
        ///
        /// Use ``Store/SearchResult/nextCursor`` from the previous page.
        public var cursor: Cursor?
        /// The row identifier of one message to match.
        var rowID: Int64?
        /// The global message identifier of one or more messages to match.
        var globalMessageID: Int64?
        /// The Message-ID header of one or more messages to match.
        var messageIDHeader: String?

        /// Creates a search request.
        /// - Parameters:
        ///   - sender: A substring of the sender address to match without regard to case.
        ///   - subject: A substring of the subject to match without regard to case.
        ///   - mailboxID: The identifier of a mailbox that holds the message or applies it as a label.
        ///   - homeMailboxIDs: The mailboxes whose messages the search can return, or `nil` for all mailboxes.
        ///   - startDate: The earliest received date to include.
        ///   - endDate: The received date at which the range ends.
        ///   - isRead: The read state to match, or `nil` to match both states.
        ///   - isFlagged: The flagged state to match, or `nil` to match both states.
        ///   - flagColorCode: The flag color code to match, or `nil` to match any code.
        ///   - isUrgent: The urgent state to match, or `nil` to match both states.
        ///   - isDeleted: The deleted state to match, or `nil` to match both states.
        ///   - conversationID: The conversation identifier to match, or `nil` to match any conversation.
        ///   - modelCategory: The model category code to match, or `nil` to match any category.
        ///   - hasFollowUp: Whether Mail records a follow-up window for the message, or `nil` to match both.
        ///   - hasGeneratedSummary: Whether Mail records a generated summary for the message, or `nil` to match both.
        ///   - limit: The maximum number of results, from 1 through ``maximumLimit``.
        ///   - cursor: The position after which results start, or `nil` for the first page.
        public init(
            sender: String? = nil,
            subject: String? = nil,
            mailboxID: Mailbox.ID? = nil,
            homeMailboxIDs: Set<Mailbox.ID>? = nil,
            startDate: Date? = nil,
            endDate: Date? = nil,
            isRead: Bool? = nil,
            isFlagged: Bool? = nil,
            flagColorCode: Int64? = nil,
            isUrgent: Bool? = nil,
            isDeleted: Bool? = nil,
            conversationID: Int64? = nil,
            modelCategory: Int64? = nil,
            hasFollowUp: Bool? = nil,
            hasGeneratedSummary: Bool? = nil,
            limit: Int = FetchRequest.defaultLimit,
            cursor: Cursor? = nil
        ) {
            self.sender = sender
            self.subject = subject
            self.mailboxID = mailboxID
            self.homeMailboxIDs = homeMailboxIDs
            self.startDate = startDate
            self.endDate = endDate
            self.isRead = isRead
            self.isFlagged = isFlagged
            self.flagColorCode = flagColorCode
            self.isUrgent = isUrgent
            self.isDeleted = isDeleted
            self.conversationID = conversationID
            self.modelCategory = modelCategory
            self.hasFollowUp = hasFollowUp
            self.hasGeneratedSummary = hasGeneratedSummary
            self.limit = limit
            self.cursor = cursor
        }

        /// Creates a request for the message with a row identifier.
        init(rowID: Int64) {
            self.init()
            self.rowID = rowID
        }

        /// Checks the limit and the date range.
        /// - Throws: A ``ValidationError`` that describes the first invalid value.
        func validate() throws {
            guard (1 ... Self.maximumLimit).contains(limit) else {
                throw ValidationError.limitOutOfRange
            }
            if let startDate, let endDate, startDate >= endDate {
                throw ValidationError.invalidDateRange
            }
        }

        /// Returns a condition that finds a term in a column without regard to case.
        ///
        /// An ASCII term uses SQLite's `lower()`, which is faster than the registered function.
        /// `instr`, unlike `LIKE`, has no wildcard characters to escape.
        static func contains(_ column: String, _ term: String) -> String {
            if term.allSatisfy(\.isASCII) {
                return "instr(lower(\(column)), lower(?)) > 0"
            }
            return "\(containsFunction)(\(column), ?)"
        }

        /// Returns the SQL for the request and its bound values, in placeholder order.
        ///
        /// A filter that needs a column the store lacks matches no messages,
        /// so the statement adds a false condition instead of naming the column.
        /// - Parameters:
        ///   - matchesLabels: Whether the mailbox filter also matches label membership.
        ///   - countOnly: Whether the statement counts the matches without pagination.
        ///   - schema: The optional columns that the store's index records.
        func statement(matchesLabels: Bool, countOnly: Bool = false, schema: Database.Schema) -> (
            sql: String, bindings: [Database.Binding]
        ) {
            var conditions: [String] = []
            var bindings: [Database.Binding] = []

            func hasColumn(_ table: String, _ column: String) -> Bool {
                schema.hasColumn(table, column)
            }
            let hasGlobalData = hasColumn("messages", "global_message_id")

            if let sender {
                conditions.append(Self.contains("a.address", sender))
                bindings.append(.text(sender))
            }
            if let subject {
                conditions.append(Self.contains("s.subject", subject))
                bindings.append(.text(subject))
            }
            if let mailboxID {
                if matchesLabels {
                    conditions.append(
                        """
                        (m.mailbox = ? OR EXISTS \
                        (SELECT 1 FROM labels l WHERE l.message_id = m.ROWID AND l.mailbox_id = ?))
                        """
                    )
                    bindings += [.integer(mailboxID.rowID), .integer(mailboxID.rowID)]
                } else {
                    conditions.append("m.mailbox = ?")
                    bindings.append(.integer(mailboxID.rowID))
                }
            }
            if let homeMailboxIDs {
                if homeMailboxIDs.isEmpty {
                    conditions.append("0")
                } else {
                    let rowIDs = homeMailboxIDs.map(\.rowID).sorted()
                    let placeholders = Array(repeating: "?", count: rowIDs.count).joined(separator: ", ")
                    conditions.append("m.mailbox IN (\(placeholders))")
                    bindings += rowIDs.map { .integer($0) }
                }
            }
            if let startDate {
                conditions.append("m.date_received >= ?")
                bindings.append(.double(startDate.timeIntervalSince1970))
            }
            if let endDate {
                conditions.append("m.date_received < ?")
                bindings.append(.double(endDate.timeIntervalSince1970))
            }
            if let isRead {
                conditions.append("m.read = ?")
                bindings.append(.integer(isRead ? 1 : 0))
            }
            if let rowID {
                conditions.append("m.ROWID = ?")
                bindings.append(.integer(rowID))
            }
            if let globalMessageID {
                if hasGlobalData {
                    conditions.append("m.global_message_id = ?")
                    bindings.append(.integer(globalMessageID))
                } else {
                    conditions.append("0")
                }
            }
            if let messageIDHeader {
                if hasGlobalData, hasColumn("message_global_data", "message_id_header") {
                    // Mail records a header with or without angle brackets.
                    let bracketed =
                        messageIDHeader.hasPrefix("<") && messageIDHeader.hasSuffix(">")
                        ? messageIDHeader : "<\(messageIDHeader)>"
                    conditions.append("mgd.message_id_header IN (?, ?)")
                    bindings += [.text(messageIDHeader), .text(bracketed)]
                } else {
                    conditions.append("0")
                }
            }
            if let isFlagged {
                if hasColumn("messages", "flagged") {
                    conditions.append("m.flagged = ?")
                    bindings.append(.integer(isFlagged ? 1 : 0))
                } else if hasColumn("messages", "flags") {
                    // Bit 4 of the flags bitfield is the flagged state.
                    conditions.append(isFlagged ? "(COALESCE(m.flags, 0) & 16) != 0" : "(COALESCE(m.flags, 0) & 16) = 0")
                } else {
                    conditions.append("0")
                }
            }
            if let flagColorCode {
                if hasColumn("messages", "flag_color") {
                    conditions.append("m.flag_color = ?")
                    bindings.append(.integer(flagColorCode))
                } else {
                    conditions.append("0")
                }
            }
            if let isUrgent {
                if hasColumn("messages", "is_urgent") {
                    conditions.append("m.is_urgent = ?")
                    bindings.append(.integer(isUrgent ? 1 : 0))
                } else {
                    conditions.append("0")
                }
            }
            if let isDeleted {
                if hasColumn("messages", "deleted") {
                    conditions.append("COALESCE(m.deleted, 0) = ?")
                    bindings.append(.integer(isDeleted ? 1 : 0))
                } else {
                    conditions.append("0")
                }
            }
            if let conversationID {
                if hasColumn("messages", "conversation_id") {
                    conditions.append("m.conversation_id = ?")
                    bindings.append(.integer(conversationID))
                } else {
                    conditions.append("0")
                }
            }
            if let modelCategory {
                if hasGlobalData, hasColumn("message_global_data", "model_category") {
                    conditions.append("mgd.model_category = ?")
                    bindings.append(.integer(modelCategory))
                } else {
                    conditions.append("0")
                }
            }
            if let hasFollowUp {
                let columns = ["follow_up_start_date", "follow_up_end_date"].filter {
                    hasGlobalData && hasColumn("message_global_data", $0)
                }
                if columns.isEmpty {
                    conditions.append("0")
                } else if hasFollowUp {
                    conditions.append(
                        "(" + columns.map { "(mgd.\($0) IS NOT NULL AND mgd.\($0) != 0)" }.joined(separator: " OR ") + ")"
                    )
                } else {
                    conditions.append(
                        "(" + columns.map { "(mgd.\($0) IS NULL OR mgd.\($0) = 0)" }.joined(separator: " AND ") + ")"
                    )
                }
            }
            if let hasGeneratedSummary {
                if hasGlobalData, hasColumn("message_global_data", "generated_summary") {
                    conditions.append(
                        hasGeneratedSummary ? "mgd.generated_summary IS NOT NULL" : "mgd.generated_summary IS NULL"
                    )
                } else {
                    conditions.append("0")
                }
            }
            if let cursor, !countOnly {
                // Results are newest first, so the next page starts below the cursor.
                conditions.append("(m.date_received < ? OR (m.date_received = ? AND m.ROWID < ?))")
                bindings += [.double(cursor.receivedTimestamp), .double(cursor.receivedTimestamp), .integer(cursor.rowID)]
            }
            if !countOnly {
                // One extra row shows whether another page follows.
                bindings.append(.integer(Int64(limit) + 1))
            }

            let whereClause =
                conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
            let columns: String
            if countOnly {
                columns = "COUNT(*)"
            } else {
                // Optional columns select NULL when the store lacks them,
                // so ``Message`` reads the same column positions for every store.
                func selected(_ expression: String, when present: Bool) -> String {
                    present ? expression : "NULL"
                }
                func globalColumn(_ column: String) -> String {
                    selected("mgd.\(column)", when: hasGlobalData && hasColumn("message_global_data", column))
                }
                columns = [
                    "m.ROWID", "m.mailbox", "b.url", "s.subject", "a.address", "m.date_received", "m.read",
                    "m.message_id",
                    selected("m.flagged", when: hasColumn("messages", "flagged")),
                    selected("m.flag_color", when: hasColumn("messages", "flag_color")),
                    selected("m.flags", when: hasColumn("messages", "flags")),
                    selected("m.is_urgent", when: hasColumn("messages", "is_urgent")),
                    selected("m.deleted", when: hasColumn("messages", "deleted")),
                    selected("m.conversation_id", when: hasColumn("messages", "conversation_id")),
                    selected("m.unsubscribe_type", when: hasColumn("messages", "unsubscribe_type")),
                    selected("m.global_message_id", when: hasGlobalData),
                    globalColumn("model_category"),
                    globalColumn("model_subcategory"),
                    globalColumn("category_is_temporary"),
                    globalColumn("category_model_version"),
                    globalColumn("model_high_impact"),
                    globalColumn("follow_up_start_date"),
                    globalColumn("follow_up_end_date"),
                    globalColumn("message_id_header"),
                    selected(
                        "gs.summary",
                        when: hasGlobalData
                            && hasColumn("message_global_data", "generated_summary")
                            && hasColumn("generated_summaries", "summary")
                    ),
                ].joined(separator: ", ")
            }
            let pagination = countOnly ? "" : "ORDER BY m.date_received DESC, m.ROWID DESC LIMIT ?"
            // Both pages and counts exclude messages whose home mailbox is missing.
            var joins = ["JOIN mailboxes b ON b.ROWID = m.mailbox"]
            if !countOnly || subject != nil {
                joins.append("LEFT JOIN subjects s ON s.ROWID = m.subject")
            }
            if !countOnly || sender != nil {
                joins.append("LEFT JOIN addresses a ON a.ROWID = m.sender")
            }
            let needsGlobalData =
                hasGlobalData && schema.hasTable("message_global_data")
                && (modelCategory != nil || hasFollowUp != nil || hasGeneratedSummary != nil || messageIDHeader != nil
                    || !countOnly)
            if needsGlobalData {
                joins.append("LEFT JOIN message_global_data mgd ON mgd.ROWID = m.global_message_id")
                if !countOnly, hasColumn("message_global_data", "generated_summary"),
                    hasColumn("generated_summaries", "summary")
                {
                    joins.append("LEFT JOIN generated_summaries gs ON gs.ROWID = mgd.generated_summary")
                }
            }
            let sql = """
                SELECT \(columns)
                FROM messages m
                \(joins.joined(separator: "\n"))
                \(whereClause)
                \(pagination)
                """
            return (sql, bindings)
        }
    }
}

extension Message.FetchRequest {
    /// A position in search results, after which the next page starts.
    ///
    /// A cursor names the last message of a page by its received date and row identifier,
    /// so messages that arrive between requests do not shift later pages, as an offset would.
    /// The string form round-trips through ``init(_:)``; treat it as opaque.
    public struct Cursor: Sendable, Hashable, LosslessStringConvertible {
        /// The name of the store directory, such as `V10`.
        let store: String
        /// The value of the index's `date_received` column for the message.
        let receivedTimestamp: Double
        /// The row identifier of the message.
        let rowID: Int64

        /// Creates a cursor that starts the next page after a message.
        /// - Parameter message: The last message of a page.
        public init(after message: Message) {
            store = message.id.store
            receivedTimestamp = message.receivedTimestamp
            rowID = message.id.rowID
        }

        /// Creates a cursor from its string form.
        ///
        /// The initializer returns `nil` if the string is not the form that ``description`` returns.
        /// - Parameter description: The string form of a cursor.
        public init?(_ description: String) {
            let parts = description.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3, !parts[0].isEmpty,
                let receivedTimestamp = Double(parts[1]), receivedTimestamp.isFinite,
                let rowID = Int64(parts[2]), rowID > 0
            else { return nil }
            store = String(parts[0])
            self.receivedTimestamp = receivedTimestamp
            self.rowID = rowID
        }

        /// The string form of the cursor, such as `V10:1704067200.0:345`.
        public var description: String {
            "\(store):\(receivedTimestamp):\(rowID)"
        }
    }
}
