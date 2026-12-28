import Foundation

extension ConfigLinterService {

    // MARK: - CLAUDE.md Discovery

    func discoverClaudeMdFiles(projectRoot: String?, globalDir: URL) -> [URL] {
        var files: [URL] = []

        // Global CLAUDE.md
        let globalClaudeMd = globalDir.appendingPathComponent("CLAUDE.md")
        if fm.fileExists(atPath: globalClaudeMd.path) {
            files.append(globalClaudeMd)
        }

        guard let root = projectRoot else { return files }

        let rootURL = URL(fileURLWithPath: root)

        // Project root CLAUDE.md
        let rootClaudeMd = rootURL.appendingPathComponent("CLAUDE.md")
        if fm.fileExists(atPath: rootClaudeMd.path) {
            files.append(rootClaudeMd)
        }

        // .claude/CLAUDE.md
        let dotClaudeMd = rootURL.appendingPathComponent(".claude/CLAUDE.md")
        if fm.fileExists(atPath: dotClaudeMd.path) {
            files.append(dotClaudeMd)
        }

        // AGENTS.md stands in for a missing project CLAUDE.md (root only). The
        // /config "Project instructions" toggle may change this; not modelled.
        if !fm.fileExists(atPath: rootClaudeMd.path), !fm.fileExists(atPath: dotClaudeMd.path) {
            let agentsMd = rootURL.appendingPathComponent("AGENTS.md")
            if fm.fileExists(atPath: agentsMd.path) {
                files.append(agentsMd)
            }
        }

        // Recursively find subdirectory CLAUDE.md files (depth limit 3, skip common dirs)
        files.append(contentsOf: findClaudeMdRecursive(in: rootURL, currentDepth: 0, maxDepth: 3, exclude: [rootClaudeMd.path, dotClaudeMd.path]))

        return files
    }

    func findClaudeMdRecursive(in directory: URL, currentDepth: Int, maxDepth: Int, exclude: [String]) -> [URL] {
        guard currentDepth < maxDepth else { return [] }
        var found: [URL] = []

        guard let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return found
        }

        for entry in entries {
            let name = entry.lastPathComponent
            if skipDirs.contains(name) { continue }

            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue else { continue }

            // Skip .claude directory since we already check .claude/CLAUDE.md explicitly
            if name == ".claude" { continue }

            let candidate = entry.appendingPathComponent("CLAUDE.md")
            if fm.fileExists(atPath: candidate.path) && !exclude.contains(candidate.path) {
                found.append(candidate)
            }

            found.append(contentsOf: findClaudeMdRecursive(in: entry, currentDepth: currentDepth + 1, maxDepth: maxDepth, exclude: exclude))
        }

        return found
    }

    // MARK: - CLAUDE.md Linting

    func lintClaudeMd(_ fileURL: URL, projectRoot: String?, homeDir: String) -> [LintResult] {
        var results: [LintResult] = []
        let path = fileURL.path
        let display = makeDisplayPath(for: path, projectRoot: projectRoot, homeDir: homeDir)

        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return results
        }

        let lines = content.components(separatedBy: "\n")
        let lineCount = lines.count

        // CMD001: >200 lines
        if lineCount > 200 {
            results.append(LintResult(
                severity: .warning,
                checkId: .CMD001,
                filePath: path,
                message: "CLAUDE.md has \(lineCount) lines, exceeding 200. Large files may dilute instruction priority.",
                fix: "Split into focused .claude/rules/ files with glob-scoped paths.",
                displayPath: display
            ))
        }

        // CMD002: >100 lines without rules directory
        if lineCount > 100 {
            let parentDir = fileURL.deletingLastPathComponent()
            // Check if there's a .claude/rules/ directory relative to where this CLAUDE.md lives
            let rulesDir: URL
            if parentDir.lastPathComponent == ".claude" {
                rulesDir = parentDir.appendingPathComponent("rules")
            } else {
                rulesDir = parentDir.appendingPathComponent(".claude/rules")
            }
            var isDir: ObjCBool = false
            let hasRules = fm.fileExists(atPath: rulesDir.path, isDirectory: &isDir) && isDir.boolValue
            if !hasRules {
                results.append(LintResult(
                    severity: .info,
                    checkId: .CMD002,
                    filePath: path,
                    message: "CLAUDE.md has \(lineCount) lines but no .claude/rules/ directory exists. Rules files let you scope instructions to specific file types.",
                    fix: "Create .claude/rules/ and move file-type-specific instructions into scoped rule files.",
                    displayPath: display
                ))
            }
        }

        // CMD003: file-type patterns mentioned 3+ times
        let fileTypePattern = "\\*\\.[a-zA-Z0-9]+"
        var extensionCounts: [String: Int] = [:]
        for line in lines {
            if let _ = line.range(of: fileTypePattern, options: .regularExpression) {
                var searchStart = line.startIndex
                while let matchRange = line.range(of: fileTypePattern, options: .regularExpression, range: searchStart..<line.endIndex) {
                    let ext = String(line[matchRange])
                    extensionCounts[ext, default: 0] += 1
                    searchStart = matchRange.upperBound
                }
            }
        }
        let frequentExtensions = extensionCounts.filter { $0.value >= 3 }.map(\.key).sorted()
        if !frequentExtensions.isEmpty {
            results.append(LintResult(
                severity: .warning,
                checkId: .CMD003,
                filePath: path,
                message: "File-type patterns appear frequently: \(frequentExtensions.joined(separator: ", ")). These instructions may work better as scoped rules.",
                fix: "Move file-type-specific instructions into .claude/rules/ files with 'paths' frontmatter targeting those extensions.",
                displayPath: display
            ))
        }

        // CMD006: unclosed code blocks (odd number of ``` fences)
        var fenceCount = 0
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                fenceCount += 1
            }
        }
        if fenceCount % 2 != 0 {
            results.append(LintResult(
                severity: .error,
                checkId: .CMD006,
                filePath: path,
                message: "Unclosed code block detected (\(fenceCount) fence markers found, expected even count). This can cause Claude to misparse instructions.",
                fix: "Add a closing ``` fence to balance all code blocks.",
                displayPath: display
            ))
        }

        return results
    }

    // MARK: - Commands Deprecation

    func checkCommandsDeprecation(projectRoot: String) -> [LintResult] {
        let commandsDir = URL(fileURLWithPath: projectRoot).appendingPathComponent(".claude/commands")
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: commandsDir.path, isDirectory: &isDir), isDir.boolValue {
            return [LintResult(
                severity: .warning,
                checkId: .CMD_DEPRECATE,
                filePath: commandsDir.path,
                message: ".claude/commands/ directory exists. Custom commands have been superseded by skills in recent Claude Code versions.",
                fix: "Migrate commands to .claude/skills/ directories with SKILL.md files.",
                displayPath: ".claude/commands/"
            )]
        }
        return []
    }

    // MARK: - CMD008: Auto-memory index size

    /// Claude Code loads only the first 200 lines or 25KB of MEMORY.md,
    /// whichever comes first, and drops the rest.
    static let memoryIndexMaxLines = 200
    static let memoryIndexMaxBytes = 25_000

    func lintMemoryIndex(projectRoot: String, globalClaudeDir: URL) -> [LintResult] {
        // Claude Code names the project folder after the path, with every
        // character other than ASCII letters and digits turned into "-".
        let dirName = String(projectRoot.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        let url = globalClaudeDir.appendingPathComponent("projects/\(dirName)/memory/MEMORY.md")
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = text.components(separatedBy: "\n").count
        let bytes = text.utf8.count

        var over: [String] = []
        if lines > Self.memoryIndexMaxLines { over.append("\(lines) lines") }
        if bytes > Self.memoryIndexMaxBytes { over.append(String(format: "%.1fKB", Double(bytes) / 1000)) }
        guard !over.isEmpty else { return [] }
        return [LintResult(
            severity: .warning,
            checkId: .CMD008,
            filePath: url.path,
            message: "Auto-memory MEMORY.md is \(over.joined(separator: " and ")). Claude Code loads only the first 200 lines or 25KB, so the rest is dropped.",
            fix: "Keep one short line per memory, move detail into topic files, and remove stale entries.",
            displayPath: "memory/MEMORY.md"
        )]
    }

    // MARK: - CMD007: Command tool-restriction validation

    /// Scan global and project command files for malformed allowed-tools / disallowed-tools frontmatter.
    func lintCommandToolRestrictions(globalClaudeDir: URL, projectRoot: String?) -> [LintResult] {
        var results: [LintResult] = []

        var commandsDirs: [URL] = [globalClaudeDir.appendingPathComponent("commands")]
        if let root = projectRoot {
            commandsDirs.append(URL(fileURLWithPath: root).appendingPathComponent(".claude/commands"))
        }

        for commandsDir in commandsDirs {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: commandsDir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            guard let files = try? fm.contentsOfDirectory(at: commandsDir, includingPropertiesForKeys: []) else { continue }

            for file in files where file.pathExtension == "md" {
                // SKL017: command names Claude Code 2.1.299+ refuses to offer
                let stem = file.deletingPathExtension().lastPathComponent
                if Self.hasUnsafeNameCharacters(stem, allowAngleBrackets: false) {
                    results.append(LintResult(
                        severity: .error,
                        checkId: .SKL017,
                        filePath: file.path,
                        message: "Command file name contains hidden, text-direction or blank-like characters or < >. Claude Code 2.1.299+ does not offer this command.",
                        fix: "Rename the file using plain characters.",
                        displayPath: Self.visibleName(file.lastPathComponent)
                    ))
                }
                guard let content = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let displayPath = file.lastPathComponent
                results.append(contentsOf: lintCommandFileToolRestrictions(
                    content: content, filePath: file.path, displayPath: displayPath
                ))
            }
        }

        return results
    }

    func lintCommandFileToolRestrictions(content: String, filePath: String, displayPath: String) -> [LintResult] {
        var results: [LintResult] = []
        let (allowed, disallowed) = parseToolRestrictions(from: content)

        guard allowed != nil || disallowed != nil else { return results }

        let allowedSet = Set(allowed ?? [])
        let disallowedSet = Set(disallowed ?? [])

        for tool in (allowed ?? []) + (disallowed ?? []) {
            if !tool.hasPrefix("mcp__") && !ConfigLinterService.knownTools.contains(tool) {
                results.append(LintResult(
                    severity: .warning,
                    checkId: .CMD007,
                    filePath: filePath,
                    message: "Unknown tool name \"\(tool)\" in command tool restrictions. Valid names: \(ConfigLinterService.knownTools.sorted().joined(separator: ", ")), or any mcp__* name.",
                    fix: "Correct the tool name or remove it from allowed-tools / disallowed-tools.",
                    displayPath: displayPath
                ))
            }
        }

        let contradictions = allowedSet.intersection(disallowedSet)
        for tool in contradictions.sorted() {
            results.append(LintResult(
                severity: .error,
                checkId: .CMD007,
                filePath: filePath,
                message: "Tool \"\(tool)\" appears in both allowed-tools and disallowed-tools, which is contradictory.",
                fix: "Remove \"\(tool)\" from either allowed-tools or disallowed-tools.",
                displayPath: displayPath
            ))
        }

        return results
    }

    // MARK: - @import Chain Depth

    func checkImportDepth(projectRoot: String, claudeMdFiles: [URL], homeDir: String) -> [LintResult] {
        var results: [LintResult] = []

        for file in claudeMdFiles {
            let depth = measureImportDepth(from: file, visited: [], maxHops: 6)
            if depth > 5 {
                let display = makeDisplayPath(for: file.path, projectRoot: projectRoot, homeDir: homeDir)
                results.append(LintResult(
                    severity: .warning,
                    checkId: .CMD_IMPORT,
                    filePath: file.path,
                    message: "@import chain from this file reaches \(depth) hops deep, exceeding the recommended limit of 5.",
                    fix: "Flatten the import chain by consolidating intermediate files or removing unnecessary imports.",
                    displayPath: display
                ))
            }
        }

        return results
    }

    func measureImportDepth(from fileURL: URL, visited: [String], maxHops: Int) -> Int {
        guard !visited.contains(fileURL.path) else { return 0 }
        guard visited.count < maxHops + 1 else { return visited.count }
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return 0 }

        let lines = content.components(separatedBy: "\n")
        var maxDepth = 0
        let parentDir = fileURL.deletingLastPathComponent()

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // Match lines like "@path/to/file" or "@./relative/path"
            guard trimmed.hasPrefix("@") else { continue }
            let importPath = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
            guard !importPath.isEmpty else { continue }
            // Skip lines that look like email addresses or decorators
            if importPath.contains(" ") || importPath.hasPrefix("(") { continue }

            let resolvedURL: URL
            if importPath.hasPrefix("/") {
                resolvedURL = URL(fileURLWithPath: importPath)
            } else {
                resolvedURL = parentDir.appendingPathComponent(importPath).standardized
            }

            guard fm.fileExists(atPath: resolvedURL.path) else { continue }

            var newVisited = visited
            newVisited.append(fileURL.path)
            let depth = measureImportDepth(from: resolvedURL, visited: newVisited, maxHops: maxHops)
            maxDepth = max(maxDepth, depth + 1)
        }

        return maxDepth
    }
}
