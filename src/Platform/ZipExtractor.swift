import Foundation

// 从 ZIP 数据里取出一个文本文件。
//
// 用于 `usage/export`：它返回 ZIP，内含若干 CSV，文件名包含 `amount` 的那份才是用量明细。
//
// ⚠️ Foundation **没有**原生 ZIP 解压 API（`FileManager.unzipItem` 不存在，
// 已实测确认；`AppleArchive` 处理的是 .aar 而非 ZIP）。所以这里调用系统自带的
// `/usr/bin/ditto -x -k`——它是 macOS 常驻组件，不引入任何外部依赖。

enum ZipError: LocalizedError {
    case toolMissing(String)
    case failed(String)
    case entryNotFound(String)
    case decodedFailed

    var errorDescription: String? {
        switch self {
        case .toolMissing(let p):   return "找不到系统解压工具 \(p)"
        case .failed(let m):        return "解压失败：\(m)"
        case .entryNotFound(let n): return "ZIP 里没有文件名包含「\(n)」的条目"
        case .decodedFailed:        return "条目内容不是 UTF-8 文本"
        }
    }
}

enum ZipExtractor {
    private static let ditto = "/usr/bin/ditto"
    /// 防止异常响应把磁盘写满
    private static let maxBytes = 64 * 1024 * 1024

    /// 取出文件名包含 `nameContains` 的第一个文件，按 UTF-8 返回。
    static func extractText(from data: Data, nameContains: String) throws -> String {
        guard data.count <= maxBytes else {
            throw ZipError.failed("压缩包过大（\(data.count) 字节）")
        }
        guard FileManager.default.isExecutableFile(atPath: ditto) else {
            throw ZipError.toolMissing(ditto)
        }

        let work = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("dsm-zip-\(UUID().uuidString)", isDirectory: true)
        let archive = work.appendingPathComponent("archive.zip")
        let output = work.appendingPathComponent("out", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }

        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try data.write(to: archive)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ditto)
        process.arguments = ["-x", "-k", archive.path, output.path]
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = Pipe()

        do {
            try process.run()
        } catch {
            throw ZipError.failed(error.localizedDescription)
        }
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let message = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(),
                                 encoding: .utf8) ?? ""
            throw ZipError.failed("ditto 退出码 \(process.terminationStatus)：\(message.prefix(160))")
        }

        // 在解压结果里找目标条目
        guard let match = try findFile(in: output, nameContains: nameContains) else {
            throw ZipError.entryNotFound(nameContains)
        }
        let raw = try Data(contentsOf: match)
        guard let text = String(data: raw, encoding: .utf8) else {
            throw ZipError.decodedFailed
        }
        return text
    }

    private static func findFile(in directory: URL, nameContains: String) throws -> URL? {
        let enumerator = FileManager.default.enumerator(at: directory,
                                                        includingPropertiesForKeys: [.isRegularFileKey])
        while let item = enumerator?.nextObject() as? URL {
            guard item.lastPathComponent.localizedCaseInsensitiveContains(nameContains) else { continue }
            let values = try? item.resourceValues(forKeys: [.isRegularFileKey])
            if values?.isRegularFile == true { return item }
        }
        return nil
    }
}
