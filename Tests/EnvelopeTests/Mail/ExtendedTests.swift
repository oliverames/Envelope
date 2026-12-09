@testable import Envelope
import Foundation
import Testing

extension MailTests {
    @Suite
    struct ExtendedTests {
        let store: MailStore

        init() throws {
            store = try MailStore()
        }

        /// Records the optional columns on the store's three fixture messages.
        ///
        /// Message 1 is flagged red, urgent, and in conversation 42, with global
        /// data that has a null summary reference and a zero follow-up start.
        /// Message 2 is deleted and shares the conversation.
        /// Message 3 has global data with a category, a follow-up window,
        /// and a generated summary blob.
        private func addExtendedValues() throws {
            try store.addExtendedColumns()
            try store.execute(
                """
                UPDATE messages SET flagged = 1, flag_color = 3, flags = 16, is_urgent = 1,
                    deleted = 0, conversation_id = 42, unsubscribe_type = 5, global_message_id = 11
                    WHERE ROWID = 1;
                UPDATE messages SET flagged = 0, flag_color = 0, flags = 0, is_urgent = 0,
                    deleted = 1, conversation_id = 42, unsubscribe_type = 0
                    WHERE ROWID = 2;
                UPDATE messages SET global_message_id = 10 WHERE ROWID = 3;
                INSERT INTO message_global_data VALUES
                    (10, '<three@example.com>', 0, 1, 0, 7, 1, 20, 1700000000.5, 1700003600.5),
                    (11, '<one@example.com>', 2, 5, 1, 7, 0, NULL, 0, NULL);
                INSERT INTO generated_summaries VALUES (20, X'010203');
                """
            )
        }

        @Test("Extended index columns read as message values")
        func extendedFields() throws {
            try addExtendedValues()
            let database = try Database(root: store.root)
            let records = try database.fetch(.init()).map { ($0.id.rowID, $0) }.reduce(into: [:]) { $0[$1.0] = $1.1 }

            let one = try #require(records[1])
            #expect(one.isFlagged == true && one.flagColorCode == 3)
            #expect(one.isUrgent == true && one.isDeleted == false)
            #expect(one.conversationID == 42 && one.unsubscribeTypeCode == 5)
            #expect(one.globalMessageID == 11 && one.messageIDHeader == "<one@example.com>")
            #expect(one.modelCategory == 2 && one.modelSubcategory == 5)
            #expect(one.categoryIsTemporary == true && one.categoryModelVersion == 7)
            #expect(one.modelHighImpact == false)
            #expect(one.followUpStartDate == nil && one.followUpEndDate == nil)
            #expect(one.generatedSummary == nil)

            let two = try #require(records[2])
            #expect(two.isFlagged == false && two.flagColorCode == 0)
            #expect(two.isUrgent == false && two.isDeleted == true)
            #expect(two.globalMessageID == nil && two.messageIDHeader == nil)
            #expect(two.modelCategory == nil && two.generatedSummary == nil)

            let three = try #require(records[3])
            #expect(three.isFlagged == nil && three.isUrgent == nil && three.isDeleted == nil)
            #expect(three.modelCategory == 0 && three.modelSubcategory == 1)
            #expect(three.categoryIsTemporary == false && three.categoryModelVersion == 7)
            #expect(three.modelHighImpact == true)
            #expect(three.followUpStartDate == Date(timeIntervalSince1970: 1700000000.5))
            #expect(three.followUpEndDate == Date(timeIntervalSince1970: 1700003600.5))
            #expect(three.generatedSummary == Data([1, 2, 3]))
        }

        @Test("Extended filters match the recorded columns")
        func extendedFilters() throws {
            try addExtendedValues()
            let database = try Database(root: store.root)
            func ids(_ request: Message.FetchRequest) throws -> [Int64] {
                try database.fetch(request).map(\.id.rowID)
            }
            #expect(try ids(.init(isFlagged: true)) == [1])
            #expect(try ids(.init(isFlagged: false)) == [2])
            #expect(try ids(.init(isFlagged: true, flagColorCode: 3)) == [1])
            #expect(try ids(.init(flagColorCode: 3)) == [1])
            #expect(try ids(.init(isUrgent: true)) == [1])
            #expect(try ids(.init(isDeleted: true)) == [2])
            #expect(try ids(.init(isDeleted: false)) == [3, 1])
            #expect(try ids(.init(conversationID: 42)) == [2, 1])
            #expect(try ids(.init(modelCategory: 0)) == [3])
            #expect(try ids(.init(modelCategory: 2)) == [1])
            #expect(try ids(.init(hasFollowUp: true)) == [3])
            #expect(try ids(.init(hasFollowUp: false)) == [2, 1])
            #expect(try ids(.init(hasGeneratedSummary: true)) == [3])
            #expect(try ids(.init(hasGeneratedSummary: false)) == [2, 1])
        }

        @Test("The flags bitfield supplies the flagged state when flagged is not recorded")
        func flaggedFromFlagsBits() throws {
            try store.execute(
                """
                ALTER TABLE messages ADD COLUMN flags INTEGER;
                UPDATE messages SET flags = 16 WHERE ROWID = 1;
                UPDATE messages SET flags = 0 WHERE ROWID = 2;
                """
            )
            let database = try Database(root: store.root)
            let records = try database.fetch(.init()).map { ($0.id.rowID, $0) }.reduce(into: [:]) { $0[$1.0] = $1.1 }
            #expect(records[1]?.isFlagged == true)
            #expect(records[2]?.isFlagged == false)
            #expect(records[3]?.isFlagged == nil)
            #expect(try database.fetch(.init(isFlagged: true)).map(\.id.rowID) == [1])
        }

        @Test("A store without the extended columns reads nil fields and empty lookups")
        func missingColumnsDegrade() throws {
            let database = try Database(root: store.root)
            let records = try database.fetch(.init())
            #expect(records.allSatisfy { $0.isFlagged == nil && $0.flagColorCode == nil })
            #expect(records.allSatisfy { $0.isUrgent == nil && $0.isDeleted == nil })
            #expect(records.allSatisfy { $0.conversationID == nil && $0.unsubscribeTypeCode == nil })
            #expect(records.allSatisfy { $0.globalMessageID == nil && $0.messageIDHeader == nil })
            #expect(records.allSatisfy { $0.modelCategory == nil && $0.modelSubcategory == nil })
            #expect(records.allSatisfy { $0.categoryIsTemporary == nil && $0.categoryModelVersion == nil })
            #expect(records.allSatisfy { $0.modelHighImpact == nil && $0.generatedSummary == nil })
            #expect(records.allSatisfy { $0.followUpStartDate == nil && $0.followUpEndDate == nil })
            for request in [
                Message.FetchRequest(isFlagged: true), Message.FetchRequest(flagColorCode: 1),
                Message.FetchRequest(isUrgent: true), Message.FetchRequest(isDeleted: true),
                Message.FetchRequest(conversationID: 42), Message.FetchRequest(modelCategory: 0),
                Message.FetchRequest(hasFollowUp: true), Message.FetchRequest(hasGeneratedSummary: true),
            ] {
                #expect(try database.fetch(request).isEmpty)
            }
            #expect(try database.records(forMessageID: "one@example.com").isEmpty)
            #expect(try database.records(forGlobalMessageID: 10).isEmpty)
            #expect(try database.records(forConversationID: 42).isEmpty)
            #expect(try database.record(forRowID: 1).id.rowID == 1)
        }

        @Test("Lookups find messages by row, Message-ID, global identifier, and conversation")
        func lookups() throws {
            try addExtendedValues()
            let database = try Database(root: store.root)
            #expect(try database.record(forRowID: 2).id.rowID == 2)
            #expect(throws: MailError.messageNotFound) { try database.record(forRowID: 999) }
            #expect(try database.records(forMessageID: "three@example.com").map(\.id.rowID) == [3])
            #expect(try database.records(forMessageID: "<three@example.com>").map(\.id.rowID) == [3])
            #expect(try database.records(forMessageID: "nobody@example.com").isEmpty)
            #expect(try database.records(forGlobalMessageID: 10).map(\.id.rowID) == [3])
            #expect(try database.records(forGlobalMessageID: 999).isEmpty)
            #expect(try database.records(forConversationID: 42).map(\.id.rowID) == [2, 1])
            #expect(try database.records(forConversationID: 999).isEmpty)

            // A second message can record the same Message-ID header.
            try store.execute(
                """
                INSERT INTO message_global_data VALUES (12, '<three@example.com>', 1, 1, 0, 7, 0, NULL, NULL, NULL);
                UPDATE messages SET global_message_id = 12 WHERE ROWID = 2;
                """
            )
            #expect(try database.records(forMessageID: "three@example.com").map(\.id.rowID) == [3, 2])
        }

        @Test("The live WAL carries extended values written after a connection opens")
        func extendedValuesInLiveWAL() throws {
            try store.addExtendedColumns()
            let database = try Database(root: store.root)
            try store.execute(
                """
                INSERT INTO messages (ROWID, mailbox, subject, sender, date_received, read, message_id, flagged, conversation_id)
                VALUES (4, 1, 1, 1, 400, 0, 'four@example.com', 1, 9);
                """
            )
            #expect(try database.fetch(.init(isFlagged: true)).map(\.id.rowID) == [4])
            #expect(try database.record(forRowID: 4).conversationID == 9)
        }

        @Test("Home mailbox identifiers filter by home mailbox, not label membership")
        func homeMailboxFilter() throws {
            let database = try Database(root: store.root)
            // Message 2's home mailbox is 2; a label gives it membership in mailbox 1.
            #expect(try database.fetch(.init(mailboxID: .v10(1))).map(\.id.rowID) == [3, 2, 1])
            #expect(try database.fetch(.init(homeMailboxIDs: [.v10(1)])).map(\.id.rowID) == [3, 1])
            #expect(try database.fetch(.init(homeMailboxIDs: [.v10(2)])).map(\.id.rowID) == [2])
            #expect(try database.fetch(.init(homeMailboxIDs: [])).isEmpty)
            #expect(try database.fetch(.init(homeMailboxIDs: [.v10(999)])).isEmpty)
            #expect(try database.search(.init(homeMailboxIDs: [])).indexedMessageCount == 0)
            #expect(try database.search(.init(homeMailboxIDs: [.v10(2)])).indexedMessageCount == 1)
            let stale = try #require(Mailbox.ID("V9:1"))
            #expect(throws: MailError.storeChanged) { try database.fetch(.init(homeMailboxIDs: [stale])) }
            #expect(throws: MailError.storeChanged) { try database.search(.init(homeMailboxIDs: [stale])) }

            let record = try #require(database.fetch(.init()).first)
            #expect(record.id.homeMailboxID == .v10(1))
            #expect(record.id.homeMailboxID.description == "V10:1")
        }

        @Test("Mailbox counts report unread and deleted per mailbox")
        func mailboxCounts() throws {
            try addExtendedValues()
            try store.execute("INSERT INTO mailboxes VALUES (3, 'imap://account/Empty')")
            let database = try Database(root: store.root)
            let counts = try database.mailboxCounts()
            #expect(counts[.v10(1)] == Mailbox.Counts(total: 2, unread: 2, deleted: 0))
            #expect(counts[.v10(2)] == Mailbox.Counts(total: 1, unread: 0, deleted: 1))
            #expect(counts[.v10(3)] == Mailbox.Counts(total: 0, unread: 0, deleted: 0))
        }

        @Test("Mailbox counts report no deleted count without the deleted column")
        func mailboxCountsWithoutDeletedColumn() throws {
            let database = try Database(root: store.root)
            let counts = try database.mailboxCounts()
            #expect(counts[.v10(1)] == Mailbox.Counts(total: 2, unread: 2, deleted: nil))
            #expect(counts[.v10(2)] == Mailbox.Counts(total: 1, unread: 0, deleted: nil))
        }

        @Test("Store lookups and counts run through the store and a snapshot")
        func storeLevelLookups() async throws {
            try addExtendedValues()
            let mailStore = Store(root: store.root)
            #expect(try await mailStore.record(forRowID: 3).messageIDHeader == "<three@example.com>")
            #expect(try await mailStore.records(forMessageID: "one@example.com").map(\.id.rowID) == [1])
            #expect(try await mailStore.records(forGlobalMessageID: 10).map(\.id.rowID) == [3])
            #expect(try await mailStore.records(forConversationID: 42).map(\.id.rowID) == [2, 1])
            #expect(try await mailStore.mailboxCounts()[.v10(2)] == Mailbox.Counts(total: 1, unread: 0, deleted: 1))
            let snapshotCounts = try await mailStore.withSnapshot { try $0.mailboxCounts() }
            #expect(snapshotCounts[.v10(1)]?.total == 2)
            let thread = try await mailStore.withSnapshot { try $0.records(forConversationID: 42) }
            #expect(thread.map(\.id.rowID) == [2, 1])
        }

        @Test("An inline attachment part carries its decoded bytes")
        func inlineAttachmentBytes() throws {
            let content = try Content(
                emlx: store.emlx(
                    """
                    Message-ID: <one@example.com>
                    Content-Type: multipart/mixed; boundary=x

                    --x
                    Content-Type: text/plain

                    Body
                    --x
                    Content-Type: text/plain; name=hello.txt
                    Content-Disposition: attachment; filename=hello.txt
                    Content-Transfer-Encoding: base64

                    aGVsbG8=
                    --x--
                    """
                )
            )
            #expect(content.body == "Body")
            #expect(
                content.attachments == [
                    .init(
                        partID: "2",
                        mediaType: "text/plain",
                        filename: "hello.txt",
                        size: 5,
                        isDownloaded: true,
                        isStoredSeparately: false,
                        data: Data("hello".utf8),
                        storedFileURL: nil
                    )
                ]
            )
        }

        @Test("Attachments scan a file without a readable body")
        func scanWithoutBody() throws {
            let parts = try Content.scanAttachments(in: store.emlx(PartialFixtures.separateBody))
            #expect(parts.map(\.partID) == ["1", "2"])
            #expect(parts.map(\.size) == [924, 43526])
            #expect(parts.allSatisfy { $0.isStoredSeparately && !$0.isDownloaded && $0.data == nil })
        }

        @Test("Store attachments merge file parts, index rows, and separately stored files")
        func mergedStoreAttachments() async throws {
            try store.addExtendedColumns()
            try store.execute(
                """
                INSERT INTO properties VALUES ('UUID', 'STORE-UUID');
                INSERT INTO attachments VALUES (1, '2', 1, 'report.pdf'), (2, '7', 1, 'notes.txt');
                """
            )
            let stored = try store.writeStoredAttachment(
                messageRowID: 1,
                partID: "2",
                filename: "report.pdf",
                contents: Data("PDF!".utf8)
            )
            let indexedOnly = try store.writeStoredAttachment(
                messageRowID: 1,
                partID: "7",
                filename: "notes.txt",
                contents: Data("notes".utf8)
            )
            try store.emlx(PartialFixtures.attachment).write(
                to: store.mailbox.appendingPathComponent("1.partial.emlx")
            )

            let mailStore = Store(root: store.root)
            let identifier = try #require(Message.Identifier("V10:1:1"))
            let parts = try await mailStore.attachments(for: identifier)
            #expect(parts.count == 2)

            #expect(parts[0].partID == "2" && parts[0].filename == "report.pdf")
            #expect(parts[0].mediaType == "application/pdf")
            #expect(parts[0].size == 4 && parts[0].isDownloaded && parts[0].isStoredSeparately)
            #expect(parts[0].data == nil)
            #expect(parts[0].storedFileURL?.resolvingSymlinksInPath() == stored.resolvingSymlinksInPath())

            #expect(parts[1].partID == "7" && parts[1].filename == "notes.txt")
            #expect(parts[1].mediaType == "application/octet-stream")
            #expect(parts[1].size == 5 && parts[1].isDownloaded && parts[1].isStoredSeparately)
            #expect(parts[1].storedFileURL?.resolvingSymlinksInPath() == indexedOnly.resolvingSymlinksInPath())
        }

        @Test("An indexed attachment without a stored file reports no content")
        func indexedAttachmentWithoutFile() async throws {
            try store.addExtendedColumns()
            try store.execute("INSERT INTO attachments VALUES (1, '9', 1, 'gone.txt')")
            try store.emlx(PartialFixtures.attachment).write(
                to: store.mailbox.appendingPathComponent("1.partial.emlx")
            )
            let mailStore = Store(root: store.root)
            let identifier = try #require(Message.Identifier("V10:1:1"))
            let parts = try await mailStore.attachments(for: identifier)
            #expect(parts.map(\.partID) == ["2", "9"])
            #expect(parts[1].size == nil && !parts[1].isDownloaded && parts[1].storedFileURL == nil)
            #expect(parts[1].isStoredSeparately && parts[1].data == nil)
        }

        @Test("Store attachments need no attachments table")
        func storeAttachmentsWithoutTable() async throws {
            try store.emlx(
                """
                Message-ID: <one@example.com>
                Content-Type: multipart/mixed; boundary=x

                --x
                Content-Type: text/plain

                Body
                --x
                Content-Type: text/plain; name=hello.txt
                Content-Disposition: attachment; filename=hello.txt
                Content-Transfer-Encoding: base64

                aGVsbG8=
                --x--
                """
            ).write(to: store.mailbox.appendingPathComponent("1.emlx"))
            let mailStore = Store(root: store.root)
            let identifier = try #require(Message.Identifier("V10:1:1"))
            let parts = try await mailStore.attachments(for: identifier)
            #expect(parts.count == 1)
            #expect(parts[0].partID == "2" && parts[0].data == Data("hello".utf8))
            #expect(parts[0].storedFileURL == nil && parts[0].isDownloaded)
        }
    }
}
