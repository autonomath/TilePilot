import Foundation

/// TilePilot's own part of a config file, between two marker lines. The rest belongs to the user.
struct ManagedSection: Sendable {
    let beginMarker: String
    let endMarker: String

    /// What stands between the markers, or nil when the file has no such part.
    func body(in content: String) throws -> String? {
        try find(in: content)?.body
    }

    /// The file with a new body between the markers. A file without them gets them at its end.
    func setting(_ body: String, in content: String) throws -> String {
        guard !body.contains(beginMarker), !body.contains(endMarker) else {
            throw ConfigFileStore.Failure("Managed section body cannot contain TilePilot marker lines.")
        }
        let block = "\(beginMarker)\n\(body.trimmingCharacters(in: .newlines))\n\(endMarker)\n"
        if let range = try find(in: content)?.range { return content.replacingCharacters(in: range, with: block) }
        if content.isEmpty { return block }
        return content + (content.hasSuffix("\n") ? "\n" : "\n\n") + block
    }

    private func find(in content: String) throws -> (body: String, range: Range<String.Index>)? {
        let begin = content.range(of: beginMarker)
        let end = content.range(of: endMarker)
        if begin == nil, end == nil { return nil }
        guard let begin, let end, begin.lowerBound < end.lowerBound else {
            throw ConfigFileStore.Failure("Found only one TilePilot marker, or the markers are out of order.")
        }
        let start = content[..<begin.lowerBound].lastIndex(where: \.isNewline).map(content.index(after:)) ?? content.startIndex
        let stop = content[end.upperBound...].firstIndex(where: \.isNewline).map(content.index(after:)) ?? content.endIndex
        var body = content[begin.upperBound..<end.lowerBound]
        if body.first?.isNewline == true { body.removeFirst() }
        if body.last?.isNewline == true { body.removeLast() }
        return (String(body), start..<stop)
    }

    static func diff(from original: String, to proposed: String) -> String {
        let oldLines = original.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let newLines = proposed.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard oldLines != newLines else { return "No changes." }
        let changes = newLines.difference(from: oldLines).map { change in
            switch change {
            case .remove(_, let line, _): "- \(line)"
            case .insert(_, let line, _): "+ \(line)"
            }
        }
        return (["--- current managed section", "+++ proposed managed section"] + changes).joined(separator: "\n")
    }
}
