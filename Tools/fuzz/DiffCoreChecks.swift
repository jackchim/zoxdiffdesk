// Checks run on every fuzz input (M2-20). This file is compiled together with DiffCore's
// sources by ci/fuzz.sh, so it uses DiffCore's types without an import. A broken check calls
// fatalError, which libFuzzer records as a crash with the input that caused it.

/// Splits `bytes` at points chosen from the input itself, so a crash reproduces exactly.
func chunks(of bytes: [UInt8]) -> [ArraySlice<UInt8>] {
    var seed = UInt64(bytes.count) &* 0x9E37_79B9_7F4A_7C15
    for b in bytes.prefix(16) { seed = (seed ^ UInt64(b)) &* 0x100_0000_01B3 }
    var out: [ArraySlice<UInt8>] = []
    var i = 0
    while i < bytes.count {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let n = 1 + Int((seed >> 33) % 97)
        let end = min(bytes.count, i + n)
        out.append(bytes[i..<end])
        i = end
    }
    return out
}

/// What a parse came to: the result, or the parse error.
enum Outcome: Equatable {
    case parsed(DiffResult)
    case failed(DiffParseError)
    case otherError(String)
}

func parseWhole(_ bytes: [UInt8]) -> Outcome {
    do { return .parsed(try DiffStreamParser.parse(bytes)) }
    catch let e as DiffParseError { return .failed(e) }
    catch { return .otherError("\(error)") }
}

func parseInChunks(_ bytes: [UInt8], deferringBodiesOver limit: LargeFileLimit? = nil) -> Outcome {
    var p = DiffStreamParser(deferringBodiesOver: limit)
    var files: [FileDiff] = []
    do {
        for c in chunks(of: bytes) { files += try p.feed(c) }
        files += try p.finish()
        return .parsed(DiffResult(rawEntries: p.rawEntries, files: files))
    } catch let e as DiffParseError { return .failed(e) }
    catch { return .otherError("\(error)") }
}

/// Every check for one input.
func checkDiffCore(_ bytes: [UInt8]) {
    let whole = parseWhole(bytes)
    // 1. The parser gives the same answer however the input is split into chunks.
    guard parseInChunks(bytes) == whole else { fatalError("chunked parse differs from whole parse") }

    if case .parsed(let result) = whole {
        // 2. What the parser accepts serialises to bytes that parse back to the same bytes.
        let once = DiffSerializer.serialize(result)
        guard case .parsed(let again) = parseWhole(once) else { fatalError("serialised output does not parse") }
        guard DiffSerializer.serialize(again) == once else { fatalError("serialisation is not stable") }
        // 3. The views built on a parsed file do not crash.
        for file in result.files {
            for hunk in file.hunks {
                _ = SplitAligner.rows(hunk)
                _ = WordDiff.emphasis(for: hunk, in: file)
            }
        }
    }

    // 4. With a tiny limit for deferring lines (M2-06), the parser agrees with a full parse:
    // the same errors, the same counts, and each deferred file loads to the full file.
    switch (whole, parseInChunks(bytes, deferringBodiesOver: LargeFileLimit(changedLines: 2, patchBytes: 300))) {
    case (.failed(let a), .failed(let b)):
        guard a == b else { fatalError("deferred parse fails differently") }
    case (.parsed(let full), .parsed(let lazy)):
        guard full.rawEntries == lazy.rawEntries, full.files.count == lazy.files.count else {
            fatalError("deferred parse returns different files")
        }
        for (f, l) in zip(full.files, lazy.files) {
            guard l.additions == f.additions, l.deletions == f.deletions, l.lineCount == f.lineCount else {
                fatalError("deferred counts differ")
            }
            guard let loaded = try? l.loadingDeferredLines(), loaded == f else { fatalError("deferred file loads differently") }
        }
    default:
        fatalError("deferred parse disagrees with full parse")
    }

    // 5. Encoding detection and line splitting accept any bytes.
    let decoding = TextDecoding(preferredLanguage: "zh-Hans")
    _ = TextDecoding.decode(bytes, as: decoding.detect(bytes))
    let lines = ContextExpansion.lines(of: bytes)

    // 6. A comment anchored on an unchanged file stays where it was.
    if !lines.isEmpty {
        let line = 1 + bytes.count % lines.count
        let hash = AnchorFingerprint.hash(lines: lines, line: line)
        guard AnchorFingerprint.relocate(hash: hash, line: line, in: lines) == .unchanged(line) else {
            fatalError("anchor moved in an unchanged file")
        }
    }
}
