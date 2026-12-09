import Foundation

/// The largest `.emlx` file that ``Content`` parses.
let maximumInputSize = 32 * 1_024 * 1_024

/// The readable content of a local `.emlx` message file.
public struct Content: Sendable, Hashable {
    /// A header field of the message.
    public struct Header: Sendable, Hashable {
        /// The field name, as it appears in the message.
        public let name: String
        /// The unfolded value, with RFC 2047 encoded words decoded.
        public let value: String
    }

    /// A part of the message that has a filename or that Mail stores in a separate file.
    public struct Attachment: Sendable, Hashable {
        /// The identifier of the part in the MIME walk of the message file.
        ///
        /// Multipart children are numbered from 1 and nested parts join the
        /// numbers with dots, such as `1` or `2.1`.
        /// A lone leaf part is `1`.
        /// ``Store/attachments(for:)`` also uses it as the separate-file
        /// identifier that the index records for the part.
        public let partID: String
        /// The lowercased media type, such as `image/png`.
        public let mediaType: String
        /// The filename from the Content-Disposition, or the name from the Content-Type, if the part has one.
        public let filename: String?
        /// The byte count of the part's content, if the content length is known.
        ///
        /// For a part that the message file holds, this is the transfer-decoded
        /// byte count. For a part that Mail stores separately, it is the count
        /// in the part's `X-Apple-Content-Length` header, if that header holds one.
        /// ``Store/attachments(for:)`` reports a separately stored file's size instead
        /// when it locates the file.
        public let size: Int?
        /// A Boolean value that indicates whether the part's content is available.
        ///
        /// For a part that ``Content`` parses, the content is available when the
        /// message file holds non-empty decoded bytes for it.
        /// ``Store/attachments(for:)`` also reports content that it locates
        /// in a separate file as available.
        public let isDownloaded: Bool
        /// A Boolean value that indicates whether Mail stores the part's content outside the `.emlx` file.
        ///
        /// Mail stores a message in a `.partial.emlx` file
        /// when it keeps some parts, such as attachments and inline images, in separate files.
        /// The `.emlx` file keeps the headers of these parts, but not their content.
        /// ``Store/attachments(for:)`` also marks a part stored separately when it
        /// locates its content in a separate file, and a part that only the index
        /// records, whose content is not in the message file.
        public let isStoredSeparately: Bool
        /// The transfer-decoded content of the part, when the message file holds it.
        ///
        /// The value is `nil` when Mail stores the part separately,
        /// when the part decodes to no bytes, and when ``Store/attachments(for:)``
        /// records the part from the index alone.
        public let data: Data?
        /// The file that holds the part's content outside the message file, if the store located one.
        ///
        /// Only ``Store/attachments(for:)`` sets this value;
        /// parsing a message file with ``Content`` leaves it `nil`.
        /// The file is inside the Mail folder.
        public let storedFileURL: URL?
    }

    /// The header fields of the message, in source order.
    public let headers: [Header]
    /// The decoded plain-text or HTML body.
    public let body: String
    /// The media type of the body.
    ///
    /// The value is `text/plain`, or `text/html` for a message without a plain-text body.
    public let mediaType: String
    /// The parts that supply a filename, including inline parts such as images,
    /// and the parts whose content Mail stores outside the `.emlx` file, in source order.
    ///
    /// An attached message counts as one part; the parts inside it are not included.
    public let attachments: [Attachment]
    /// The filenames of ``attachments``, in source order.
    public var attachmentFilenames: [String] {
        attachments.compactMap(\.filename)
    }
    /// The MIME Message-ID without angle brackets, if the message has one.
    public let messageID: String?

    /// Parses the readable content of an `.emlx` file without loading remote content.
    ///
    /// For alternative parts, the parser selects the last plain-text part,
    /// or the last HTML part if there is no plain-text part.
    /// A damaged part does not stop the parse when another part supplies the body.
    /// A part that Mail stores separately cannot supply the body.
    /// - Parameters:
    ///   - data: The complete `.emlx` file, which must not be larger than 32 MiB.
    ///   - expectedMessageID: The Message-ID from the index.
    ///     The parser compares it with the MIME Message-ID when it contains `@`.
    ///   - checkCancellation: A closure that throws to stop the parse.
    ///     The default checks the current task.
    /// - Throws: An ``EmlxError`` if the file does not contain a readable body
    ///   or does not match `expectedMessageID`, or the error from `checkCancellation`.
    public init(
        emlx data: Data,
        expectedMessageID: String? = nil,
        checkCancellation: () throws -> Void = { try Task.checkCancellation() }
    ) throws {
        let message = try Self.parsedMessage(in: data, checkCancellation: checkCancellation)
        guard let selected = Self.select(message) else {
            if let failure = Self.failure(in: message) {
                throw Self.error(for: failure)
            }
            throw EmlxError.unsupportedMessage("the local body is missing or not text")
        }
        headers = message.headers.map { Header(name: $0.name, value: $0.value) }
        body = selected.body
        mediaType = selected.mediaType
        attachments = Self.attachments(message)
        messageID = message.header("message-id").map(Self.unbracketed)
        try Self.checkMessageID(messageID, expectedMessageID: expectedMessageID)
        try checkCancellation()
    }

    /// Returns the attachments of an `.emlx` file, without requiring a readable body.
    ///
    /// The parse applies the same size, container, MIME, and Message-ID checks
    /// as ``init(emlx:expectedMessageID:checkCancellation:)``.
    /// - Parameters:
    ///   - data: The complete `.emlx` file, which must not be larger than 32 MiB.
    ///   - expectedMessageID: The Message-ID from the index.
    ///   - checkCancellation: A closure that throws to stop the parse.
    /// - Returns: The parts that have a filename or that Mail stores separately.
    /// - Throws: An ``EmlxError`` if the file cannot be parsed or does not match
    ///   `expectedMessageID`, or the error from `checkCancellation`.
    static func scanAttachments(
        in data: Data,
        expectedMessageID: String? = nil,
        checkCancellation: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> [Attachment] {
        let message = try parsedMessage(in: data, checkCancellation: checkCancellation)
        try checkMessageID(message.header("message-id").map(unbracketed), expectedMessageID: expectedMessageID)
        let attachments = Self.attachments(message)
        try checkCancellation()
        return attachments
    }

    /// Parses the root entity of an `.emlx` file.
    private static func parsedMessage(
        in data: Data,
        checkCancellation: () throws -> Void
    ) throws -> Part {
        try checkCancellation()
        guard data.count <= maximumInputSize else {
            throw EmlxError.unsupportedMessage("the complete .emlx input exceeds 32 MiB")
        }
        let payload = try Container(data: data).payload
        do {
            return try Parser.parse(payload, checkCancellation: checkCancellation)
        } catch let failure as Failure {
            throw Self.error(for: failure)
        }
    }

    /// Throws when a parsed Message-ID does not match an expected RFC 5322 Message-ID.
    private static func checkMessageID(_ messageID: String?, expectedMessageID: String?) throws {
        if let expectedMessageID, expectedMessageID.contains("@") {
            guard messageID == unbracketed(expectedMessageID) else {
                throw EmlxError.messageMismatch
            }
        }
    }

    /// Removes white space and angle brackets from the ends of a Message-ID.
    private static func unbracketed(_ messageID: String) -> String {
        messageID.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
    }

    /// Returns the public error for a parser failure.
    private static func error(for failure: Failure) -> EmlxError {
        switch failure {
        case .malformed(let reason): return .malformedMessage(reason)
        case .unsupported(let reason): return .unsupportedMessage(reason)
        case .limit: return .unsupportedMessage("MIME resource limit exceeded")
        case .partial: return .partialMessage
        case .encrypted: return .encryptedMessage
        }
    }
}
