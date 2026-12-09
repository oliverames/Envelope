import Foundation

extension Store {
    /// Reads the readable content of a message and checks that the file holds the message.
    ///
    /// The store looks up the current record, closes its connection,
    /// and then reads and parses the message file.
    /// When the mailbox has no complete `.emlx` file for the message,
    /// the store reads its `.partial.emlx` file,
    /// and ``Content/attachments`` reports the parts that Mail stores separately.
    /// When the index records an RFC 5322 Message-ID,
    /// the parser compares it with the Message-ID in the file.
    /// - Parameter identifier: The identifier of a message from an earlier search.
    /// - Returns: The decoded headers, body, and attachments of the message.
    /// - Throws: A ``MailError`` if the message or its file cannot be found or read,
    ///   an ``EmlxError`` if the file does not contain a readable body or holds another message,
    ///   or `CancellationError`.
    public func content(for identifier: Message.Identifier) throws -> Content {
        try readMessage(identifier) { file in
            try Content(emlx: file.data, expectedMessageID: file.message.messageID)
        }
    }

    /// Returns the attachments of a message, merged from its file, the index, and separate files.
    ///
    /// The store looks up the current record and the attachment rows that the index
    /// records for it, closes its connection, and then reads the message file.
    /// Parts that the message file holds come first, in file order,
    /// followed by parts that only the index records.
    /// A part's content is available in ``Content/Attachment/data`` when the message
    /// file holds it, and in the file at ``Content/Attachment/storedFileURL`` when Mail
    /// saved the content beside the message; a part that neither holds reports
    /// ``Content/Attachment/isDownloaded`` as false.
    /// Listing the attachments does not require a readable body,
    /// but the file parse applies the same Message-ID check as ``content(for:)``.
    /// - Parameter identifier: The identifier of a message from an earlier search.
    /// - Returns: The attachments of the message.
    /// - Throws: A ``MailError`` if the message or its file cannot be found or read,
    ///   an ``EmlxError`` if the file cannot be parsed or holds another message,
    ///   or `CancellationError`.
    public func attachments(for identifier: Message.Identifier) throws -> [Content.Attachment] {
        let (record, indexed, uuid, version) = try withDatabase { database in
            (
                try database.record(for: identifier),
                try database.attachmentRows(messageRowID: identifier.rowID),
                try database.storeUUID(),
                database.versionURL
            )
        }
        return try files.read(record, version: version) { data in
            let parts = try Content.scanAttachments(in: data, expectedMessageID: record.messageID)
            guard let mailboxURL = record.mailboxURL else {
                throw MailError.unsupportedMailbox
            }
            let mailbox = try MessageFileReader.mailboxDirectory(for: mailboxURL, in: version)
            return Self.mergedAttachments(parts, indexed: indexed) { partID, filename in
                MessageFileReader.storedAttachmentFile(
                    in: mailbox,
                    storeUUID: uuid,
                    rowID: record.id.rowID,
                    partID: partID,
                    filename: filename
                )
            }
        }
    }

    /// Merges message-file parts with the attachment rows that only the index records.
    ///
    /// A separately stored file that the locator finds supplies the byte count
    /// and marks the part downloaded and stored separately.
    private static func mergedAttachments(
        _ parts: [Content.Attachment],
        indexed: [(partID: String, name: String?)],
        locate: (String, String?) -> URL?
    ) -> [Content.Attachment] {
        let names = Dictionary(indexed.map { ($0.partID, $0.name) }, uniquingKeysWith: { first, _ in first })
        var merged: [Content.Attachment] = []
        var seen = Set<String>()
        for part in parts {
            let filename = part.filename ?? names[part.partID] ?? nil
            let stored = locate(part.partID, filename)
            merged.append(
                Content.Attachment(
                    partID: part.partID,
                    mediaType: part.mediaType,
                    filename: filename,
                    size: stored.flatMap(fileSize) ?? part.size,
                    isDownloaded: stored != nil || part.isDownloaded,
                    isStoredSeparately: part.isStoredSeparately || stored != nil,
                    data: part.data,
                    storedFileURL: stored
                )
            )
            seen.insert(part.partID)
        }
        for row in indexed where !seen.contains(row.partID) {
            let stored = locate(row.partID, row.name)
            merged.append(
                Content.Attachment(
                    partID: row.partID,
                    mediaType: "application/octet-stream",
                    filename: row.name,
                    size: stored.flatMap(fileSize),
                    isDownloaded: stored != nil,
                    // Only the index records this part, so its content is not in the message file.
                    isStoredSeparately: true,
                    data: nil,
                    storedFileURL: stored
                )
            )
        }
        return merged
    }

    /// Returns the byte count of a file, if the file system reports one.
    private static func fileSize(_ url: URL) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            let size = attributes[.size] as? NSNumber
        else { return nil }
        return size.intValue
    }
}
