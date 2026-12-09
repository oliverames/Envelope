extension Content {
    /// Selects the body text and its media type.
    static func select(_ part: Part) -> (body: String, mediaType: String)? {
        guard !part.isAttachment, part.failure == nil else { return nil }
        if let text = part.text, ["text/plain", "text/html"].contains(part.mediaType) {
            return (text, part.mediaType)
        }
        if part.mediaType == "multipart/related" {
            let root: Part?
            if let start = part.parameters["start"] {
                root = part.children.first { $0.header("content-id") == start }
            } else {
                root = part.children.first
            }
            return root.flatMap(select)
        }
        if part.mediaType == "multipart/alternative" {
            let candidates = part.children.compactMap(select)
            return candidates.last { $0.mediaType == "text/plain" } ?? candidates.last { $0.mediaType == "text/html" }
        }
        if part.mediaType == "multipart/signed" {
            return part.children.first.flatMap(select)
        }
        for child in part.children {
            if let body = select(child) { return body }
        }
        return nil
    }

    /// Returns the attachments of a part and the parts that it contains.
    ///
    /// A part's identifier is its path in the part tree: multipart children
    /// are numbered from 1, and a nested part joins its ancestors' numbers
    /// with dots. The root's own identifier is `1` when the root is a leaf.
    static func attachments(_ part: Part) -> [Attachment] {
        attachments(part, partID: "")
    }

    private static func attachments(_ part: Part, partID: String) -> [Attachment] {
        var attachments: [Attachment] = []
        if part.filename != nil || part.isStoredSeparately {
            let downloaded = !part.isStoredSeparately && !(part.data?.isEmpty ?? true)
            attachments.append(
                Attachment(
                    partID: partID.isEmpty ? "1" : partID,
                    mediaType: part.mediaType,
                    filename: part.filename,
                    size: part.isStoredSeparately ? part.storedSize : part.data?.count,
                    isDownloaded: downloaded,
                    isStoredSeparately: part.isStoredSeparately,
                    data: downloaded ? part.data : nil,
                    storedFileURL: nil
                )
            )
        }
        // An attached message is one attachment, not a container of exposed files.
        if !part.isAttachment {
            for (index, child) in part.children.enumerated() {
                let childID = partID.isEmpty ? "\(index + 1)" : "\(partID).\(index + 1)"
                attachments += Self.attachments(child, partID: childID)
            }
        }
        return attachments
    }

    /// Returns the failure that best explains a missing body.
    ///
    /// Encrypted and partial content take precedence over other failures.
    /// Failures inside attachments do not explain a missing body.
    static func failure(in part: Part) -> Failure? {
        var failures: [Failure] = []
        func collect(_ part: Part) {
            guard !part.isAttachment else { return }
            if let failure = part.failure { failures.append(failure) }
            part.children.forEach(collect)
        }
        collect(part)
        return failures.first { $0 == .encrypted } ?? failures.first { $0 == .partial } ?? failures.first
    }
}
