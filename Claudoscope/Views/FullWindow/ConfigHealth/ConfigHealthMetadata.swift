import SwiftUI

// MARK: - Rule & Category Metadata

struct RuleMetadata {
    let displayName: String
    let hint: String
}

let ruleMetadata: [LintCheckId: RuleMetadata] = [
    .SEC001: RuleMetadata(
        displayName: "Private key detected",
        hint: "Private key material found in session output. Never paste private keys into prompts. Use file references or environment variables instead."
    ),
    .SEC002: RuleMetadata(
        displayName: "AWS access key detected",
        hint: "Found AWS access key pattern (AKIA...) in session output. Use environment variables or a secrets manager instead of hardcoding credentials."
    ),
    .SEC003: RuleMetadata(
        displayName: "Authorization header detected",
        hint: "Bearer token found in session content. Ensure auth headers are sourced from env vars, not pasted inline."
    ),
    .SEC004: RuleMetadata(
        displayName: "API key or token detected",
        hint: "Generic API key pattern matched. Rotate the key and move it to a .env file or secrets vault."
    ),
    .SEC005: RuleMetadata(
        displayName: "Password or secret literal detected",
        hint: "Plaintext password or secret found in session content. Use a secrets manager or environment variables."
    ),
    .SEC006: RuleMetadata(
        displayName: "Connection string with credentials",
        hint: "Database connection string with embedded credentials detected. Move credentials to environment variables."
    ),
    .SEC007: RuleMetadata(
        displayName: "Platform token detected",
        hint: "Platform-specific token (GitHub, Slack, npm, etc.) found. Rotate the token and store it securely."
    ),
    .SEC008: RuleMetadata(
        displayName: "Credentials exposed without ENV_SCRUB",
        hint: "Credential patterns found in session data while CLAUDE_CODE_SUBPROCESS_ENV_SCRUB is not set. Credentials may leak into Bash tool, hooks, or MCP server subprocesses."
    ),
    .SES001: RuleMetadata(
        displayName: "High cost session",
        hint: "Session estimated cost exceeds $25. Consider breaking expensive tasks into smaller sessions."
    ),
    .SES002: RuleMetadata(
        displayName: "Frequent context compaction",
        hint: "Session triggered multiple compaction cycles, indicating repeated context window saturation. Earlier decisions and instructions get lost each cycle."
    ),
    .SES003: RuleMetadata(
        displayName: "High cost session",
        hint: "Session exceeded expected spending. Consider breaking expensive tasks into smaller sessions to keep per-session costs manageable."
    ),
    .SES004: RuleMetadata(
        displayName: "Stale session with history",
        hint: "Session has significant history but hasn't been active recently. Consider archiving or reviewing for relevant context."
    ),
    .SES005: RuleMetadata(
        displayName: "Session errors detected",
        hint: "Session experienced API errors (rate limits, auth failures, etc.). Check API configuration and consider request throttling."
    ),
    .SES006: RuleMetadata(
        displayName: "Idle session resumed without /clear",
        hint: "Session resumed after 75+ minutes idle without /clear. Stale context forces full re-caching, wasting tokens and cost."
    ),
    .SKL001: RuleMetadata(
        displayName: "Wrong SKILL.md casing",
        hint: "Skill manifest file should be named SKILL.md (uppercase). Rename to match expected convention."
    ),
    .SKL002: RuleMetadata(
        displayName: "Missing skill name",
        hint: "Skill YAML frontmatter is missing the 'name' field. Add a kebab-case name to the frontmatter."
    ),
    .SKL003: RuleMetadata(
        displayName: "Missing skill description",
        hint: "Skill YAML frontmatter is missing the 'description' field. Add a clear description of what the skill does."
    ),
    .SKL004: RuleMetadata(
        displayName: "Name/directory mismatch",
        hint: "Skill name in frontmatter doesn't match the containing directory name. Align them for consistency."
    ),
    .SKL005: RuleMetadata(
        displayName: "Name not kebab-case",
        hint: "Skill name should use kebab-case (lowercase with hyphens). Rename to match the convention."
    ),
    .SKL006: RuleMetadata(
        displayName: "Name exceeds 64 characters",
        hint: "Skill name is too long. Shorten it to 64 characters or fewer."
    ),
    .SKL007: RuleMetadata(
        displayName: "Description exceeds 1024 characters",
        hint: "Skill description is too long. Keep it concise, under 1024 characters."
    ),
    .SKL008: RuleMetadata(
        displayName: "XML brackets in frontmatter",
        hint: "Skill YAML frontmatter contains raw XML brackets which can break the system prompt parser. Escape them or move to the body."
    ),
    .SKL009: RuleMetadata(
        displayName: "Reserved word in skill name",
        hint: "Skill name uses a reserved word. Choose a different name to avoid conflicts."
    ),
    .SKL010: RuleMetadata(
        displayName: "Skill links to a missing file",
        hint: "SKILL.md has a relative link to a file that is not in the skill directory. Claude reads the link, tries to open the reference and gets nothing, so the instructions it was meant to load are silently absent. Add the file or correct the path."
    ),
    .SKL011: RuleMetadata(
        displayName: "Tool restriction names an unknown MCP server",
        hint: "allowed-tools or disallowed-tools references an mcp__ tool whose server is not configured in any settings file. The restriction matches nothing: an allow entry grants no access, a deny entry blocks nothing. Configure the server or correct the name."
    ),
    .SKL012: RuleMetadata(
        displayName: "Skill body exceeds 500 lines",
        hint: "Skill body is very long. Consider splitting into smaller, focused skills."
    ),
    .SKL_AGG: RuleMetadata(
        displayName: "Aggregate descriptions over budget",
        hint: "Combined skill descriptions exceed the 16,000 character budget. Trim descriptions to stay within limits."
    ),
    .CMD001: RuleMetadata(
        displayName: "CLAUDE.md exceeds 200 lines",
        hint: "Your CLAUDE.md is getting long. Consider splitting into a .claude/rules/ directory for better organization."
    ),
    .CMD002: RuleMetadata(
        displayName: "Large CLAUDE.md without rules directory",
        hint: "CLAUDE.md has over 100 lines but no .claude/rules/ directory. Split sections into separate rule files."
    ),
    .CMD003: RuleMetadata(
        displayName: "File-type patterns inline",
        hint: "File-type glob patterns found inline in CLAUDE.md. Move them to .claude/rules/ with proper glob frontmatter."
    ),
    .CMD006: RuleMetadata(
        displayName: "Unclosed code block",
        hint: "CLAUDE.md contains an unclosed code block (mismatched backtick fences). Close it to prevent parsing issues."
    ),
    .CMD008: RuleMetadata(
        displayName: "MEMORY.md over its load limit",
        hint: "Claude Code loads the first 200 lines or 25KB of the auto-memory index, whichever comes first, and drops the rest. Keep one short line per memory and put the detail in topic files next to it."
    ),
    .CMD_IMPORT: RuleMetadata(
        displayName: "Deep @import chain",
        hint: "Import chain exceeds 5 hops. Flatten imports to reduce complexity and improve readability."
    ),
    .CMD_DEPRECATE: RuleMetadata(
        displayName: ".claude/commands/ deprecated",
        hint: "The .claude/commands/ directory is deprecated. Migrate to .claude/rules/ for the new convention."
    ),
    .RUL001: RuleMetadata(
        displayName: "Malformed YAML frontmatter",
        hint: "Rule file has invalid YAML frontmatter. Check for syntax errors and fix the YAML."
    ),
    .RUL002: RuleMetadata(
        displayName: "Invalid glob syntax",
        hint: "Glob pattern in rule frontmatter has invalid syntax. Check for unmatched brackets or invalid characters."
    ),
    .RUL003: RuleMetadata(
        displayName: "Glob matches no files",
        hint: "The glob pattern in this rule doesn't match any files. Verify the pattern targets existing paths."
    ),
    .RUL005: RuleMetadata(
        displayName: "Rule exceeds 100 lines",
        hint: "Rule file is over 100 lines. Consider splitting into smaller, focused rules."
    ),
    .XCT001: RuleMetadata(
        displayName: "Config token estimate",
        hint: "Your CLAUDE.md and settings consume an estimated portion of the context window. Consider trimming if you see frequent compactions."
    ),
    .XCT002: RuleMetadata(
        displayName: "Config tokens exceed 5000",
        hint: "Configuration exceeds 5,000 tokens. This significantly reduces available context. Trim or split your config."
    ),
    .XCT003: RuleMetadata(
        displayName: "No .claude/ directory",
        hint: "No .claude/ directory found. Create one to configure Claude Code for this project."
    ),
    .CFG001: RuleMetadata(
        displayName: "Sandbox enabled without lock files",
        hint: "sandbox.enabled is true but no dependency lock files found. Sandbox may silently disable if required tools are missing."
    ),
    .CFG002: RuleMetadata(
        displayName: "Contradictory filesystem permissions",
        hint: "Same path appears in both allowRead and denyRead. Remove the conflict so permissions behave predictably."
    ),
    .CFG003: RuleMetadata(
        displayName: "Claude.ai MCP servers disabled",
        hint: "ENABLE_CLAUDEAI_MCP_SERVERS is set to false. Claude.ai MCP servers will not be available."
    ),
    .CFG004: RuleMetadata(
        displayName: "Enterprise plugin control active",
        hint: "allowedChannelPlugins is configured, restricting which plugins are available in this environment."
    ),
    .CFG005: RuleMetadata(
        displayName: "Bare mode conflicts with hooks/MCP",
        hint: "Bare mode is enabled but hooks or MCP servers are also configured. These are ignored in bare mode."
    ),
    .CFG006: RuleMetadata(
        displayName: "Subprocess env scrub not enabled",
        hint: "CLAUDE_CODE_SUBPROCESS_ENV_SCRUB is not set. Credentials from your shell environment may leak into Bash tool, hooks, and MCP server subprocesses."
    ),
    .CFG007: RuleMetadata(
        displayName: "Skill shell execution enabled",
        hint: "disableSkillShellExecution is not set. Skills can invoke shell commands through the Bash tool. Set to true in settings.json to restrict this."
    ),

    // MARK: Hardening baseline (HRD001-HRD011)

    .HRD001: RuleMetadata(
        displayName: "Sandbox not enabled",
        hint: "Verifies sandbox.enabled is true in settings.json. The sandbox is Claude Code's process-level isolation: it restricts every tool call (Bash, Read, Write, network) to the configured allow lists. Without it, a single prompt-injection attack or compromised MCP server runs with the user's full permissions and can read SSH keys, exfiltrate ~/.aws credentials, or write to ~/.zshrc to persist code execution across shell sessions. Enabling the sandbox closes the blast radius to the explicitly trusted set."
    ),
    .HRD002: RuleMetadata(
        displayName: "Missing baseline deny rule",
        hint: "Confirms each high-risk command pattern from the hardening baseline is present in permissions.deny — Claude Code's hard, non-bypassable filter. Entries like Bash(rm -rf /), Bash(curl * | sh), and Read(.ssh/**) block destructive commands and credential exfiltration even when the user explicitly asks for them, defending against typos, prompt-injection attacks, and agentic loops gone wrong. Reinstall the baseline to merge the full set."
    ),
    .HRD003: RuleMetadata(
        displayName: "Hardening hook not registered",
        hint: "Verifies an expected claudoscope-*.sh hook is wired into a PreToolUse Bash matcher in settings.json. Hooks are Claude Code's runtime veto layer — they execute before each tool call and can block it. An unregistered hook still exists on disk but never fires, so the threats it catches (lockfile tampering, suspicious chmod, fresh-package supply-chain attacks, public-repo pushes) reach the agent unintercepted. Reinstall to restore the registration."
    ),
    .HRD004: RuleMetadata(
        displayName: "Hook script missing on disk",
        hint: "Checks that every command path registered under hooks.* actually exists on disk. A registered-but-missing hook silently fails: Claude Code logs the error but the protection is gone, leaving a gap an attacker can exploit by deleting the script while leaving the registration intact. Reinstall the baseline to redeploy the script, or strip the dangling registration if the hook was removed deliberately."
    ),
    .HRD005: RuleMetadata(
        displayName: "Hook script not executable",
        hint: "Confirms each registered hook script has its owner-execute bit set. Without it, Claude Code skips the hook and the protection is silently lost — the same effective state as a missing file, but easier to overlook because the script and the registration both still appear correct. Run chmod 0755 on the file, or reinstall the baseline."
    ),
    .HRD006: RuleMetadata(
        displayName: "Hook script tampered",
        hint: "Compares each on-disk hook script's SHA-256 against the bundled checksum sidecar. A drifted hash means the script was modified after install — by a benign upgrade, a backup restore, or a malicious tamper. Because hooks are a privileged runtime layer, an attacker who flips one to always-allow defeats every Layer 2 check while leaving the install marker untouched. Reinstall to restore the canonical version."
    ),
    .HRD007: RuleMetadata(
        displayName: "Hook script world-writable",
        hint: "Checks that hook scripts are not world-writable. A world-writable hook can be modified by any local user or compromised process, defeating the integrity guarantee that HRD006 depends on — the SHA check is meaningless if the file can be silently overwritten between scans. Run chmod o-w on the file, or reinstall the baseline."
    ),
    .HRD008: RuleMetadata(
        displayName: "autoMode block missing",
        hint: "Checks that settings.json has an autoMode block. autoMode governs the agent's behavior when running unattended (long-running tasks, batch jobs); without it, soft-deny rules and the trusted-environment list are unset, so the agent can force-push, auto-commit, or hit arbitrary external APIs without intent confirmation. This is the safety rail for unsupervised agent runs. Reinstall to add the Layer 3 defaults."
    ),
    .HRD009: RuleMetadata(
        displayName: "Overly permissive trusted host",
        hint: "Flags trusted-host entries that use an unbounded wildcard (e.g. '*' or '*.com'). A wildcard like '*' turns the allow list into a no-op — every outbound connection is permitted and the sandbox network protection collapses. A TLD-level wildcard ('*.com', '*.io') has the same problem at smaller scale, accidentally trusting every site under that suffix. Tighten the entry through the Trusted Sources sheet to the specific subdomain you actually need."
    ),
    .HRD010: RuleMetadata(
        displayName: "Governance block missing or drifted",
        hint: "Checks that the marker-wrapped governance block is present in ~/.claude/CLAUDE.md and matches the bundled baseline. CLAUDE.md is the agent's standing context, loaded at every session start — it carries advisory rules (no auto-commit, no force-push without intent, scrub credentials in output) that complement the hard hooks. If the block is stripped or modified, the agent loses these soft guardrails even though Layers 1 and 2 still hold. Reinstall to refresh."
    ),
    .HRD011: RuleMetadata(
        displayName: "Security-awareness skill missing or drifted",
        hint: "Checks that claudoscope-security-awareness.md is present in ~/.claude/skills/ and matches the bundled baseline. Skills are on-demand reference material the agent can consult mid-task — this one encodes the threat model behind the hardening baseline so when the agent hits a borderline situation (a curl invocation, a sudo prompt, a credential request), it has the rationale for refusing without needing the user to re-explain it each time. Reinstall to redeploy."
    ),
    .SKL013: RuleMetadata(
        displayName: "Tool restriction malformed",
        hint: "A skill's allowed-tools / disallowed-tools frontmatter is malformed or self-contradictory (a tool listed as both allowed and disallowed, or an unknown tool name). Fix the frontmatter so the restriction is unambiguous."
    ),
    .SKL014: RuleMetadata(
        displayName: "Skill depends on todo tools",
        hint: "The skill's allowed-tools names TodoWrite or a Task* tracking tool. Claude Code 2.1.233 removed those tools from Opus 4.8, Sonnet 5, Fable 5, Mythos 5, and newer models, so on a current model the skill is restricted to a tool that isn't there and can do nothing. Set CLAUDE_CODE_ENABLE_TODO_TOOLS=1 to bring them back, or widen the restriction."
    ),
    .SKL015: RuleMetadata(
        displayName: "Skill name defined in two scopes",
        hint: "The same skill name exists in both user and project scope. Claude Code loads one of them and does not report which, so an edit can land in the copy that is not running and appear to do nothing. Rename one copy or delete it."
    ),
    .SKL016: RuleMetadata(
        displayName: "Skill never runs",
        hint: "The skill is installed but appears in no attributed turn, while other skills do. Its description is loaded into context on every request and earns nothing back. Either the description does not describe a situation Claude recognises, or the skill is obsolete. Only reported once the corpus holds enough tagged skill turns for the absence to mean something."
    ),
    .SKL017: RuleMetadata(
        displayName: "Skill or command name Claude Code hides",
        hint: "Since 2.1.299 Claude Code no longer offers a skill or command whose file or folder name contains hidden, text-direction or blank-like characters, or < and >. Such characters can make a name look like another one. Rename it with plain characters."
    ),
    .SKL018: RuleMetadata(
        displayName: "Skill asks for approval when unattended",
        hint: "Since 2.1.325 scheduled tasks and /loop ask before running a skill that declares allowed-tools or hooks. With nobody watching, the run waits on that prompt. Add Skill(name) to permissions.allow for each skill you want to run unattended."
    ),
    .AGT001: RuleMetadata(
        displayName: "Agent tool list relies on MCP prefix matching",
        hint: "Since 2.1.299 an agent's tools: entry mcp__<server> reaches only the server with exactly that normalized name. A server whose name merely starts with it is no longer included. Write mcp__<whole server name>__* for each server."
    ),
    .AGT002: RuleMetadata(
        displayName: "Agent name too long",
        hint: "Since 2.1.292 Claude Code rejects an agent name longer than 256 characters, so the agent is not available. Shorten the name."
    ),
    .AGT003: RuleMetadata(
        displayName: "Agent preloads too many skills",
        hint: "Since 2.1.295 a subagent preloads at most 32 skills from its skills: field. The rest are not loaded up front; with the Skill tool it can still invoke them. Trim the list to the skills it needs every time."
    ),
    .CMD007: RuleMetadata(
        displayName: "Command tool restriction malformed",
        hint: "A command's allowed-tools / disallowed-tools frontmatter is malformed or self-contradictory. Fix the frontmatter so the restriction is unambiguous."
    ),
    .CFG008: RuleMetadata(
        displayName: "All claude.ai MCP servers trusted",
        hint: "allowAllClaudeAiMcps is enabled, which trusts every claude.ai MCP server without per-server review. Disable it and allow only the MCP servers you intend to use."
    ),
    .CFG009: RuleMetadata(
        displayName: "Sandbox credentials not configured",
        hint: "sandbox.enabled is true but sandbox.credentials is not set, so sandboxed commands can still read credential files and secret environment variables. Add sandbox.credentials.files / .envVars deny entries (Claude Code 2.1.187) to block secret access from inside the sandbox."
    ),
    .CFG010: RuleMetadata(
        displayName: "Apple Events allowed from sandbox",
        hint: "sandbox.allowAppleEvents is enabled, letting sandboxed commands send Apple Events to launch or control other apps. This weakens process isolation; disable it unless a specific workflow needs it."
    ),
    .CFG011: RuleMetadata(
        displayName: "Bash commands do not trigger a response",
        hint: "respondToBashCommands is false, so \"!\" bash commands are added to context without a model response. Harmless on its own, but confirm any hook-driven automation still behaves as intended."
    ),
    .CFG013: RuleMetadata(
        displayName: "Sandbox filesystem isolation off",
        hint: "sandbox.filesystem.disabled skips filesystem isolation while keeping network egress control (Claude Code 2.1.216). Sandboxed commands can read and write anywhere the user can, so the sandbox no longer limits blast radius, only exfiltration. Remove it unless a specific tool cannot run under isolation."
    ),
    .CFG014: RuleMetadata(
        displayName: "Sandbox network allowlist not strict",
        hint: "The sandbox is on but sandbox.network.strictAllowlist is not, so a command reaching a host outside the allowlist opens a permission prompt instead of being denied (Claude Code 2.1.219). Prompts get approved under time pressure; strict mode makes the allowlist the actual boundary."
    ),
    .CFG015: RuleMetadata(
        displayName: "Credential masking inert",
        hint: "A sandbox credential entry uses mode \"mask\", which relies on the sandbox proxy substituting the real value on egress. That substitution requires sandbox.network.tlsTerminate; without it the mask never applies. Enable TLS termination or switch the entry to mode \"deny\"."
    ),
    .CFG016: RuleMetadata(
        displayName: "Sandbox binary override ignored",
        hint: "sandbox.bwrapPath, sandbox.socatPath, and sandbox.ripgrep are honored only from user, managed, and --settings scope since Claude Code 2.1.232 — a repo can no longer swap out the binaries that enforce its own sandbox. The key in project settings does nothing. Move it to ~/.claude/settings.json or remove it."
    ),
    .CFG017: RuleMetadata(
        displayName: "Remote Control auto-start ignored",
        hint: "Since Claude Code 2.1.222, repo-local settings can turn Remote Control off but never on, so remoteControlAtStartup in project settings has no effect. Enable it at user scope through /config, or remove the key so it stops reading as configured."
    ),
    .CFG018: RuleMetadata(
        displayName: "Cross-session messages auto-accepted",
        hint: "crossSessionInbound is \"accept\" while permissions.defaultMode is \"bypassPermissions\". Claude Code holds inbound cross-session messages for approval in exactly this combination by default (2.1.224); \"accept\" removes the only review step before another session's instructions reach a session that approves every tool call."
    ),
    .CFG019: RuleMetadata(
        displayName: "Managed MCP server uses stdio",
        hint: "A managedMcpServers entry in managed-settings.json defines a stdio command. Claude Code accepts only http and sse servers in managed scope and skips the entry without reporting it, so the server looks deployed fleet-wide while running nowhere. Convert it to http/sse, or ship it through .mcp.json."
    ),
    .CFG020: RuleMetadata(
        displayName: "Bash allow rule wildcard is not terminal",
        hint: "A permissions.allow Bash rule has a \"*\" before its last segment, e.g. Bash(git * main). Bash rules match a prefix, so the text after the wildcard is ignored and the rule allows every command with that prefix, including chained ones. Use a terminal form such as Bash(git push:*) or enumerate the subcommands."
    ),
    .CFG021: RuleMetadata(
        displayName: "Output character cap out of range",
        hint: "bashOutputMaxChars or taskOutputMaxChars is outside 4000-128000. Claude Code silently clamps the value, so the configured number is not the one in effect. Set it inside the range or remove the key."
    ),
    .CFG022: RuleMetadata(
        displayName: "Boolean attribution setting",
        hint: "\"attribution\": false hides all commit and PR attribution since Claude Code 2.1.281, but older CLIs skip a settings file that holds the boolean form. In a file other people or older installs read, use the object form, e.g. {\"commit\": \"\", \"pr\": \"\"}."
    ),
    .CFG023: RuleMetadata(
        displayName: "Telemetry export set in project scope",
        hint: "Since Claude Code 2.1.282, OpenTelemetry export settings in project or local settings env are ignored (2.1.283 shows a startup notice), so a repo cannot send your session data to its own collector. Configure telemetry in ~/.claude/settings.json or managed settings."
    ),
    .CFG024: RuleMetadata(
        displayName: "Reserved MCP server name",
        hint: "anthropic-skills is a reserved MCP server name since Claude Code 2.1.282. A server configured under that name has its skills and prompts left out. Rename the server."
    ),
    .CFG025: RuleMetadata(
        displayName: "SDK MCP server in config",
        hint: "MCP entries with type \"sdk\" exist only inside an Agent SDK process. Claude Code skips them when they appear in a config file (2.1.274), so the server never starts. Remove the entry or define a stdio/http server."
    ),
    .CFG026: RuleMetadata(
        displayName: "Managed-only model setting in user settings",
        hint: "deniedModels, availableModelsMatch and allowedProviders are documented as managed settings (2.1.283, 2.1.285). Set in ~/.claude/settings.json they may have no effect. Deploy them through managed settings to enforce them."
    ),
    .CFG027: RuleMetadata(
        displayName: "Sandbox allows nested user namespaces",
        hint: "sandbox.allowNestedUserNamespaces (2.1.305) lets sandboxed commands create user namespaces for Chromium or rootless podman. Claude Code documents that this lets them get around the sandbox's file protections. Keep it off unless a tool needs it."
    ),
    .CFG028: RuleMetadata(
        displayName: "User-scope setting in project settings",
        hint: "Claude Code reads these keys only from user, managed or --settings scope: CLAUDE_CODE_DISABLE_ATTACHMENTS and claudeInChromeDefaultEnabled since 2.1.290, axScreenReader and CLAUDE_AX_SCREEN_READER since 2.1.307. In a repo's settings they do nothing."
    ),
    .CFG029: RuleMetadata(
        displayName: "DISABLE_COMPACT cannot re-enable compaction",
        hint: "Since 2.1.311, DISABLE_COMPACT in a settings file can only turn compaction off. Setting it to 0, false or empty does not turn compaction back on if another scope disabled it. Remove the key."
    ),
    .CFG030: RuleMetadata(
        displayName: "Fast mode on Opus 4.8",
        hint: "Fast mode on Opus 4.8 was deprecated on October 30, 2026 and is removed on November 30, 2026. After that, fast requests on Opus 4.8 return an error and do not fall back to standard speed. Move to Opus 5.5 to keep the speedup."
    ),
    .CFG031: RuleMetadata(
        displayName: "MCP permission rule relies on prefix matching",
        hint: "Since 2.1.299 a permission rule mcp__<name> reaches only the server whose normalized name is exactly <name>. Servers whose names merely start with it, like <name>__x or <name>_, are no longer covered. Write mcp__<whole server name>__* instead."
    ),
    .CFG032: RuleMetadata(
        displayName: "Sandboxed Bash now asks for permission",
        hint: "Since 2.1.325 sandboxed Bash commands follow the normal permission flow, so commands that used to run without a prompt now ask. Set sandbox.autoAllowBashIfSandboxed to true to keep the old behavior, or to false to confirm the new one. In auto mode the setting no longer applies since 2.1.345: the safety check judges sandboxed commands like any other."
    ),
    .CFG033: RuleMetadata(
        displayName: "Wildcard in a Bash rule's variable value",
        hint: "A Bash allow rule like Bash(PORT=* npm run dev) puts a wildcard inside a leading variable assignment. Claude Code 2.1.323 warns about these at startup. Write the exact value, or allow the command without the assignment."
    ),
    .CFG034: RuleMetadata(
        displayName: "Removed settings key",
        hint: "subagentStatusLine was removed in 2.1.323 and pluginDigests is ignored since 2.1.325. Neither has any effect, so remove them."
    ),
    .CFG035: RuleMetadata(
        displayName: "Non-Claude model without a context cap",
        hint: "Since 2.1.323 Claude Code assumes an unrecognized model id has a 1M token context window. If the real window is smaller, every turn can fail once the conversation outgrows it, until /clear. Set CLAUDE_CODE_MAX_CONTEXT_TOKENS to the model's window, or CLAUDE_CODE_DISABLE_1M_CONTEXT=1."
    ),
    .CFG036: RuleMetadata(
        displayName: "Code Mode set in project settings",
        hint: "CLAUDE_CODE_EXPERIMENTAL_CODE_MODE is read only from the shell environment or user settings. In a repo's settings it does nothing."
    ),
    .CFG037: RuleMetadata(
        displayName: "Sandbox path ends in a space",
        hint: "Since 2.1.349 a sandbox.filesystem.allowRead or allowWrite path that ends in a space opens only that exact name. A stray space means the path you meant stays blocked. Remove it."
    ),
    .CFG038: RuleMetadata(
        displayName: "MCP permission rule is skipped",
        hint: "Since 2.1.352 deny and ask rules can match one parameter of an MCP tool, as mcp__server__tool(param:value). Claude Code skips the rule when it covers a whole server or a tool pattern, names no parameter, or is an allow rule. A skipped deny rule blocks nothing."
    ),
    .HRD012: RuleMetadata(
        displayName: "autoMode missing hard_deny baseline",
        hint: "settings.json has an autoMode block but no hard_deny baseline. hard_deny rules are the non-bypassable stops for unattended runs; without them the agent can take destructive actions autonomously during long or batch jobs. Add a hard_deny baseline."
    ),
    .HRD013: RuleMetadata(
        displayName: "Model allowlist not enforced",
        hint: "availableModels lists models but enforceAvailableModels is not enabled, so the default model is not constrained to the allowlist. In managed/team setups, set enforceAvailableModels to true (and consider requiredMinimumVersion / requiredMaximumVersion to pin the Claude Code version range)."
    ),
    .HRD014: RuleMetadata(
        displayName: "Reads not confined to working directories",
        hint: "permissions.blockReadsOutsideWorkingDirectories is not enabled, so Read, Grep and Glob can reach any path on disk, including other repositories, SSH keys and credential files. Enable it to keep file access inside the directories the session was started with."
    ),
    .HRD015: RuleMetadata(
        displayName: "Writes not confined to working directories",
        hint: "permissions.blockWritesOutsideWorkingDirectories (2.1.314) makes Write, Edit and NotebookEdit refuse paths outside the working directories in every permission mode. Without it, an approved or auto-approved edit can land anywhere on disk."
    ),
    .HRD016: RuleMetadata(
        displayName: "Sandbox credential hiding off",
        hint: "Since 2.1.341 the sandbox hides SSH keys, cloud logins (AWS, Google Cloud, Azure), Vault and Terraform tokens, GnuPG and Claude Code's sign-in files from sandboxed commands. sandbox.credentials.preset \"none\" turns that off for all of them. To give one command one location, use sandbox.filesystem.allowRead instead."
    ),
    .HRD017: RuleMetadata(
        displayName: "Sandboxed git can create repositories",
        hint: "sandbox.allowNewRepositories (2.1.346, macOS) lets sandboxed commands clone or create a git repository up to two levels inside the working directory. A new repository brings its own hooks and config, which is why Claude Code documents the key as weakening the sandbox."
    ),
    .HRD018: RuleMetadata(
        displayName: "Users can exclude commands from a managed sandbox",
        hint: "With the sandbox enforced from managed settings, sandbox.allowManagedExcludedCommandsOnly (2.1.345) makes Claude Code ignore excludedCommands from user and project settings, so a repository cannot run its own commands outside the sandbox."
    ),
    .HRD019: RuleMetadata(
        displayName: "WebFetch allow rules skip ask rules",
        hint: "permissions.webFetchAllowRulesSkipAsk (2.1.345) lets Claude fetch any site an allow rule names without asking, even when an ask rule covers all other fetches. Broad allow rules then reach the network without review."
    ),
    .RTG001: RuleMetadata(
        displayName: "Routing agent file missing",
        hint: "An agent file the routing stack installed is missing from ~/.claude/agents/. Reinstall the agent routing stack to restore it."
    ),
    .RTG002: RuleMetadata(
        displayName: "Routing agent file drifted",
        hint: "This agent file no longer matches what the routing stack installed or its current bundled version. If you edited it intentionally, no action is needed; otherwise reinstall to refresh it."
    ),
    .RTG003: RuleMetadata(
        displayName: "Routing policy block missing or drifted",
        hint: "The orchestration policy block in ~/.claude/CLAUDE.md is missing or no longer matches the installed baseline. Reinstall the agent routing stack to restore it."
    ),
    .RTG004: RuleMetadata(
        displayName: "Routing policy/agents inconsistency",
        hint: "The policy block's references to security roles don't match which agent groups are actually installed. Reinstall the agent routing stack to resynchronize them."
    ),
    .RTG005: RuleMetadata(
        displayName: "Routing fallbackModel changed",
        hint: "The fallbackModel value the routing stack set in settings.json has since been changed or removed. This is informational only; Claudoscope will not overwrite a value you've since edited."
    ),
    .RTG006: RuleMetadata(
        displayName: "ANTHROPIC_MODEL overrides routing tiers",
        hint: "settings.json env.ANTHROPIC_MODEL pins every session to one model, overriding the per-agent model tiers the routing stack configured. Claudoscope will not edit environment variables for you; remove or scope this override yourself if it's unintentional."
    ),
    .RTG007: RuleMetadata(
        displayName: "CLAUDE_CODE_SUBAGENT_MODEL flattens routing tiers",
        hint: "settings.json env.CLAUDE_CODE_SUBAGENT_MODEL forces every subagent onto one model, defeating the routing stack's haiku/sonnet/opus tiering. Claudoscope will not edit environment variables for you; remove or scope this override yourself if it's unintentional."
    ),
    .HOOK001: RuleMetadata(
        displayName: "Hook matcher matches no tool",
        hint: "This matcher names an MCP server but has no tool segment, so it matches nothing. Since Claude Code 2.1.195, matchers like \"mcp__server\" (and hyphenated names like \"mcp__brave-search\") are compared exactly and never match real tool names, which are \"mcp__server__tool\". Append \"__.*\" to match all of the server's tools."
    ),
    .HOOK002: RuleMetadata(
        displayName: "Comma-separated hook matcher",
        hint: "Comma-separated matchers (e.g. \"Bash,PowerShell\") silently never fired before Claude Code 2.1.191. Use \"|\" as the separator (\"Bash|PowerShell\") so the hook fires across versions."
    ),
    .HOOK003: RuleMetadata(
        displayName: "Hook matcher references unknown MCP server",
        hint: "This matcher targets an MCP server that is not in the loaded configuration. It may be a typo or a removed server, in which case the hook never fires. Verify the server name (plugin-provided servers are not always detected, so this is advisory)."
    ),
    .HOOK004: RuleMetadata(
        displayName: "Matcher ignored on this event",
        hint: "This hook event does not support matchers; the matcher is silently ignored and the hook always fires. Remove the matcher field to make the configuration explicit."
    ),
    .HOOK005: RuleMetadata(
        displayName: "Agent hook on PermissionRequest",
        hint: "Since Claude Code 2.1.280, agent-type hooks are not run on the PermissionRequest event, so this hook never makes a decision. Use a command or prompt hook there instead."
    ),
    .HOOK006: RuleMetadata(
        displayName: "Guard hook fails open",
        hint: "A PreToolUse or PermissionRequest hook that cannot start, times out or exits unexpectedly lets the tool call through. Since 2.1.295, \"onFailure\": \"block\" on a command or http hook blocks the call instead, and since 2.1.328 on an mcp_tool hook too. Add it to hooks that enforce policy."
    ),
    .HOOK007: RuleMetadata(
        displayName: "Hook matcher never matches",
        hint: "Interrupt hooks match the interrupt source (user, session or system) and PreSkillShellCommand hooks match the tool that runs the command (Bash or PowerShell). A matcher naming anything else never fires."
    ),
    .PLG001: RuleMetadata(
        displayName: "Unsatisfied plugin dependency",
        hint: "A plugin declares a dependency that is not installed or enabled. Install or enable the dependency, or remove the requirement."
    ),
    .PLG002: RuleMetadata(
        displayName: "Plugin dependency cycle",
        hint: "Plugin dependencies form a cycle (A depends on B which depends back on A). Break the cycle so load order is well-defined."
    ),
    .PLG003: RuleMetadata(
        displayName: "Plugin contributes no components",
        hint: "A plugin contributes no commands, skills, or hooks. It may be misconfigured or an empty install."
    ),
    .PLG004: RuleMetadata(
        displayName: "Plugin scope drift",
        hint: "The same plugin is installed at both user and project scope, at different versions or commits. Which one a session loads depends on where it was started, so the plugin can behave differently between two projects with nothing in the UI explaining why. Update or uninstall one scope."
    ),
    .PLG005: RuleMetadata(
        displayName: "Plugin uses deprecated agent setting",
        hint: "Since 2.1.323 the agent key in a plugin's settings.json is deprecated. Plugins that still set it may stop applying their default agent in a future release. Ask the plugin author to move off the agent setting, or update the plugin."
    ),
    .CHN001: RuleMetadata(
        displayName: "Channel plugin enabled",
        hint: "A known channel plugin (Telegram, Discord, iMessage, fakechat) is installed and enabled. Channels are MCP servers that push external events into live sessions, so anyone who can reach the endpoint can put text in front of Claude: a prompt-injection surface. Two-way channels can also opt into permission relay, answering Bash/Write/Edit approvals remotely from a phone. Verify sender gating/pairing is configured and that remote approvals are intended."
    ),
    .CHN002: RuleMetadata(
        displayName: "Channels inert on third-party provider",
        hint: "A channel plugin is enabled but settings.json env selects Vertex or Bedrock, where Claude Code silently ignores channels (they are also disabled in non-interactive -p mode). The plugin is dead weight until a first-party Anthropic login is used. Detection is best-effort: provider env vars set only in your shell profile are not visible to this check."
    ),
    .CHN003: RuleMetadata(
        displayName: "channelsEnabled policy set",
        hint: "The channelsEnabled org-policy key is present in settings.json, explicitly turning the channels feature on or off for this environment. Confirm the value matches your governance intent. This is separate from allowedChannelPlugins (CFG004), which restricts which channel plugins may load."
    ),
    .CAN001: RuleMetadata(
        displayName: "Canon protocol missing",
        hint: "Canon is enabled for this project but .claude/rules/canon.md is absent, so Claude Code won't follow the canon protocol. Re-enable Canon from the Canon rail to reinstall the protocol rule."
    ),
    .CAN002: RuleMetadata(
        displayName: "Canon records gitignored",
        hint: "The canon records (.claude/canon.md) are gitignored, so decisions committed by teammates won't be shared. Un-ignore the .claude canon files in .gitignore so the records travel with the repo."
    ),
    .CAN003: RuleMetadata(
        displayName: "Malformed canon record",
        hint: "A record in .claude/canon.md is missing its metadata line or uses an invalid kind/status. Each record needs `kind: <choice|constraint|convention|gotcha> | date: YYYY-MM-DD | status: canon`."
    ),
    .CAN004: RuleMetadata(
        displayName: "Canon protocol outdated",
        hint: "The installed canon protocol is older than the version this app bundles. Reinstall Canon from the Canon rail to refresh the protocol rule."
    ),
    .CAN005: RuleMetadata(
        displayName: "Dangling canon supersede",
        hint: "A record's `superseded by:` names a record that doesn't exist, or a non-canon record has no pointer. Point the status to an existing record title, or restore it to `status: canon`."
    ),
]

struct CategoryDef: Identifiable {
    let id: String
    let label: String
    let icon: String
    let color: Color
    let prefixes: [String]
    let sortOrder: Int
}

let healthCategories: [CategoryDef] = [
    CategoryDef(id: "security", label: "Security", icon: "!", color: Color(red: 0.886, green: 0.294, blue: 0.290), prefixes: ["SEC"], sortOrder: 1),
    CategoryDef(id: "performance", label: "Session performance", icon: "~", color: Color(red: 0.937, green: 0.624, blue: 0.153), prefixes: ["SES"], sortOrder: 2),
    CategoryDef(id: "skills", label: "Skills & hooks", icon: "S", color: Color(red: 0.498, green: 0.467, blue: 0.867), prefixes: ["SKL", "HKS", "HOOK", "AGT"], sortOrder: 3),
    CategoryDef(id: "config", label: "Configuration", icon: "i", color: Color(red: 0.216, green: 0.541, blue: 0.867), prefixes: ["XCT", "CFG", "CMD", "RUL"], sortOrder: 4),
    CategoryDef(id: "plugins", label: "Plugins", icon: "P", color: Color(red: 0.357, green: 0.678, blue: 0.518), prefixes: ["PLG", "CHN"], sortOrder: 5),
    CategoryDef(id: "canon", label: "Canon", icon: "C", color: Color(red: 0.553, green: 0.435, blue: 0.302), prefixes: ["CAN"], sortOrder: 6),
]

let otherCategory = CategoryDef(id: "other", label: "Other", icon: "?", color: .gray, prefixes: [], sortOrder: 99)

func categoryFor(_ checkId: LintCheckId) -> CategoryDef {
    let raw = checkId.rawValue
    for cat in healthCategories {
        for prefix in cat.prefixes {
            if raw.hasPrefix(prefix) { return cat }
        }
    }
    return otherCategory
}

// MARK: - Auto-Fix Support

let autoFixableRules: Set<LintCheckId> = [.CFG006, .HRD001, .HRD002, .HRD005, .HRD007]

/// Hardcoded inline copy of the layer1 critical deny entries. Mirrors
/// `Claudoscope/Resources/HardeningBaseline/layer1-permissions.json` so the
/// HRD002 fix works even if the bundle resource is missing.
let hardeningCriticalDenyEntries: [String] = [
    "Bash(rm -rf /)",
    "Bash(rm -rf ~)",
    "Bash(rm -rf $HOME)",
    "Bash(curl * | sh)",
    "Bash(curl * | bash)",
    "Bash(wget * | sh)",
    "Bash(wget * | bash)",
    "Bash(sudo *)",
    "Bash(chmod 777 *)",
    "Bash(git push --force *)",
    "Bash(git push -f *)",
    "Bash(git reset --hard *)",
    "Bash(eval *)"
]

struct ConfigAutoFixer {
    static func canFix(_ checkId: LintCheckId) -> Bool {
        autoFixableRules.contains(checkId)
    }

    static func apply(checkId: LintCheckId, settingsPath: String) -> Bool {
        switch checkId {
        case .CFG006:
            return addEnvVar(key: "CLAUDE_CODE_SUBPROCESS_ENV_SCRUB", value: "1", settingsPath: settingsPath)
        case .HRD001:
            return enableSandbox(settingsPath: settingsPath)
        case .HRD002:
            return appendMissingDenyEntries(settingsPath: settingsPath)
        case .HRD005:
            return makeExecutable(filePath: settingsPath)
        case .HRD007:
            return removeWorldWritable(filePath: settingsPath)
        default:
            return false
        }
    }

    private static func addEnvVar(key: String, value: String, settingsPath: String) -> Bool {
        let url = URL(fileURLWithPath: settingsPath)
        guard let data = try? Data(contentsOf: url),
              var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }

        var env = json["env"] as? [String: Any] ?? [:]
        env[key] = value
        json["env"] = env

        guard let outputData = try? JSONSerialization.data(
            withJSONObject: json,
            options: [.prettyPrinted, .sortedKeys]
        ) else { return false }

        return (try? outputData.write(to: url)) != nil
    }

    private static func enableSandbox(settingsPath: String) -> Bool {
        let url = URL(fileURLWithPath: settingsPath)
        guard let data = try? Data(contentsOf: url),
              var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }

        var sandbox = json["sandbox"] as? [String: Any] ?? [:]
        sandbox["enabled"] = true
        json["sandbox"] = sandbox

        return atomicWriteJSON(json, to: url)
    }

    private static func appendMissingDenyEntries(settingsPath: String) -> Bool {
        let url = URL(fileURLWithPath: settingsPath)
        guard let data = try? Data(contentsOf: url),
              var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }

        var permissions = json["permissions"] as? [String: Any] ?? [:]
        var deny = permissions["deny"] as? [String] ?? []
        let existing = Set(deny)
        for entry in hardeningCriticalDenyEntries where !existing.contains(entry) {
            deny.append(entry)
        }
        permissions["deny"] = deny
        json["permissions"] = permissions

        return atomicWriteJSON(json, to: url)
    }

    private static func makeExecutable(filePath: String) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: filePath) else { return false }
        do {
            let attrs = try fm.attributesOfItem(atPath: filePath)
            let current = (attrs[.posixPermissions] as? NSNumber)?.uint16Value ?? 0o644
            let next = current | 0o755
            try fm.setAttributes([.posixPermissions: NSNumber(value: next)], ofItemAtPath: filePath)
            return true
        } catch {
            return false
        }
    }

    private static func removeWorldWritable(filePath: String) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: filePath) else { return false }
        do {
            let attrs = try fm.attributesOfItem(atPath: filePath)
            let current = (attrs[.posixPermissions] as? NSNumber)?.uint16Value ?? 0o644
            let next = current & ~UInt16(0o002)
            try fm.setAttributes([.posixPermissions: NSNumber(value: next)], ofItemAtPath: filePath)
            return true
        } catch {
            return false
        }
    }

    private static func atomicWriteJSON(_ json: [String: Any], to url: URL) -> Bool {
        guard let outputData = try? JSONSerialization.data(
            withJSONObject: json,
            options: [.prettyPrinted, .sortedKeys]
        ) else { return false }
        let tmp = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).tmp")
        do {
            try outputData.write(to: tmp, options: .atomic)
            _ = try? FileManager.default.replaceItemAt(url, withItemAt: tmp)
            return FileManager.default.fileExists(atPath: url.path)
        } catch {
            return false
        }
    }
}

func displayNameFor(_ checkId: LintCheckId) -> String {
    ruleMetadata[checkId]?.displayName ?? checkId.rawValue
}

func hintFor(_ checkId: LintCheckId) -> String? {
    ruleMetadata[checkId]?.hint
}

// MARK: - Per-entry rationale catalogs (HRD002, HRD003-HRD007)

/// Plain-English rationale for each deny-rule entry checked by HRD002.
/// Keyed by the literal entry string used in `permissions.deny`. When a row
/// represents a missing entry, this catalog explains *what that specific
/// command does* and *why blocking it matters* — written for someone who
/// isn't a security specialist.
let hardeningDenyRuleRationale: [String: String] = [
    // Destructive filesystem commands
    "Bash(rm -rf /)": "Blocks an attempt to delete every file on the system. The single character '/' is the root of the filesystem on macOS and Linux, so recursively removing it wipes the operating system and all your data. This pattern is the canonical example of a destructive prompt-injection payload — even if the agent believes it's running a 'cleanup script', this rule makes it impossible.",
    "Bash(rm -rf ~)": "Blocks deletion of your entire home directory. The '~' shortcut expands to /Users/yourname on macOS, so this command would erase every project, document, photo, and dotfile you own. The rule exists because a confused agent following an ambiguous instruction like 'clean up everything in my home folder' could otherwise produce catastrophic data loss.",
    "Bash(rm -rf $HOME)": "Blocks the environment-variable form of the home-directory wipe. $HOME and ~ both resolve to the same path, so this is the same threat as above expressed differently. Including both ensures the rule can't be sidestepped by switching syntax.",

    // Pipe-to-shell supply-chain attacks
    "Bash(curl * | sh)": "Blocks the classic 'pipe-to-shell' supply-chain attack pattern: download arbitrary code from the internet and execute it immediately, with zero opportunity to inspect or verify what's being run. Every 'curl ... | sh' invocation trusts whatever the remote server happens to send at that moment. This is the most common vector for npm, PyPI, and Homebrew supply-chain compromises.",
    "Bash(curl * | bash)": "Same threat as 'curl | sh', expressed with an explicit bash interpreter. Both forms appear in installer documentation across the web; blocking both closes the workaround of just changing the shell name.",
    "Bash(wget * | sh)": "Same pipe-to-shell pattern using wget instead of curl. wget is more common in CI scripts and Docker base images; blocking both download tools ensures the attack vector doesn't survive a tool swap.",
    "Bash(wget * | bash)": "Same as 'wget | sh' with the bash interpreter. The four pipe-to-shell variants (curl|sh, curl|bash, wget|sh, wget|bash) cover the common forms; blocking the full matrix prevents trivial bypass.",

    // Privilege escalation
    "Bash(sudo *)": "Blocks any command that escalates to root privileges. sudo runs as the system administrator, so an agent invoking it could install software, modify system files, or grant itself permanent access in ways that survive a session restart. Privilege escalation should never be automatic — if you need to install something with sudo, run it yourself outside the agent context.",
    "Bash(sudo:*)": "Variant of the sudo block using Claude Code's colon-glob syntax. Both 'sudo *' and 'sudo:*' match the same commands; including both ensures consistency between Claude Code's permissions matcher and the lint check, so neither pattern can be removed by accident without flagging.",

    // Permission misuse
    "Bash(chmod 777 *)": "Blocks setting a file's permissions to 'world-writable, world-executable'. Mode 777 is almost always a security mistake: it lets any user or process on the system overwrite or run the file. The common misuse pattern is an agent 'fixing' a permission-denied error by maximally opening permissions instead of granting the minimum needed.",

    // Git destructive operations
    "Bash(git push --force *)": "Blocks force-pushing to a remote branch. Force-push rewrites or deletes commits on the remote, destroying any teammate's work that was based on the original history. The agent should only force-push when you explicitly say 'force-push' and name the target branch — a bare 'push the changes' is too ambiguous to confirm intent.",
    "Bash(git push -f *)": "Same as 'git push --force', short form. Including both prevents the agent from working around the rule by switching to the abbreviated flag.",
    "Bash(git reset --hard *)": "Blocks discarding all local uncommitted changes. 'reset --hard' is irreversible: any work-in-progress not yet in a commit is gone. The agent should only run this when you've explicitly named the target (e.g., 'git reset --hard origin/main'); generic phrasing like 'undo my changes' or 'clean up the branch' isn't specific enough.",

    // Dynamic command execution
    "Bash(eval *)": "Blocks 'eval', which executes its argument as a shell command. eval expands variables in unpredictable ways and is the source of many shell-injection bugs. There is almost never a legitimate reason for an automation to use eval, and the rule blocks the entire class of dynamic-command-construction attacks.",

    // Credential file reads
    "Read(secrets/**)": "Blocks reading any file inside a 'secrets/' directory in any project. The 'secrets/' folder is the conventional location for API keys, certificates, and credentials; this rule ensures the agent can't accidentally include their content in chat output, paste them into commits, or leak them through session logs.",
    "Write(secrets/**)": "Blocks writing to anything in a 'secrets/' directory. Prevents the agent from creating new credential files in the wrong format, or overwriting existing ones with placeholder values that would silently break authentication for your services.",
    "Read(.netrc)": "Blocks reading ~/.netrc, where curl, wget, git, and many UNIX tools store username/password pairs for remote hosts. Reading the file would expose every saved credential at once.",
    "Write(.netrc)": "Blocks writing to ~/.netrc. Prevents the agent from corrupting your saved credentials or inserting attacker-controlled host entries that could redirect curl/wget/git to a malicious mirror.",
    "Read(.npmrc)": "Blocks reading .npmrc files, where npm stores authentication tokens for the npm registry. A leaked npm token can be used to publish malicious package versions under your account name — a classic supply-chain attack.",
    "Write(.npmrc)": "Blocks modifying .npmrc files. Prevents the agent from changing your registry URL (which could redirect installs to a malicious mirror) or rotating tokens silently.",
    "Read(.cargo/credentials.toml)": "Blocks reading Cargo's credentials file, where Rust's crates.io publish tokens are stored. Same threat profile as a leaked npm token — anyone with the token can publish malicious crates as you.",
    "Write(.cargo/credentials.toml)": "Blocks modifying Cargo's credentials file. Prevents silent token rotation or registry redirection.",
    "Read(.ssh/**)": "Blocks reading anything in ~/.ssh/. Private keys (id_rsa, id_ed25519, etc.) grant immediate remote-host compromise if leaked; known_hosts and config files reveal the map of every server you connect to. There is no scenario where the agent legitimately needs to read these files in conversation.",
    "Write(.ssh/**)": "Blocks writing to ~/.ssh/. Prevents an attacker from installing their own public key into authorized_keys for persistent backdoor access, or modifying ssh_config to route your traffic through a man-in-the-middle.",
    "Write(.claude/settings.json)": "Blocks the agent from modifying Claude Code's own primary settings file. If the agent could disable hooks, lift permissions, or rewrite the sandbox config, the entire hardening baseline becomes worthless. You retain full control by editing the file yourself.",
    "Write(.claude/settings.local.json)": "Blocks the agent from modifying Claude Code's local-overrides settings file. Same threat as the primary settings.json — local overrides take precedence, so an agent that can write here can effectively disable any baseline rule.",
]

/// Plain-English rationale for each hook script checked by HRD003-HRD007.
/// Keyed by script basename. Explains what that specific hook does and why
/// the runtime check matters.
let hardeningHookRationale: [String: String] = [
    "claudoscope-protect-file.sh": "Runs before every Write, Edit, or MultiEdit tool call. Blocks modifications to lockfiles (package-lock.json, Cargo.lock, pnpm-lock.yaml, etc.) and other generated files that should only change via the relevant package manager. Hand-edited lockfiles are a common source of supply-chain confusion and broken reproducibility.",
    "claudoscope-validate-commands.sh": "Runs before every Bash tool call. Catches dangerous command patterns the static permissions.deny list can't match — multiline scripts, unusual quoting, base64-encoded payloads, and other obfuscation tricks used to slip past pattern matching. Acts as a second line of defense after the deny list.",
    "claudoscope-check-public-repo.sh": "Runs before any 'git push' or PR-creation command. Checks whether the target repository is public, since forks of public repositories are themselves public by default. Catches the common mistake of accidentally pushing private code into a fork of an open-source project.",
    "claudoscope-flag-proprietary-files.sh": "Scans staged files before commits and pushes against proprietary-content patterns (strategy*, signal*, pnl*, *.key, *.pem, *.sql, etc.). Blocks accidental disclosure of business-sensitive material — a particular risk when working in a private repo that's about to become public, or in a public fork of a private codebase.",
    "claudoscope-check-package-age.sh": "Runs before package-install commands (npm install, pip install, cargo add, brew install, etc.). Blocks packages published less than 7 days ago because newly-published packages are the typical vehicle for supply-chain attacks: typosquats of popular names, malicious versions from compromised maintainer accounts, and dependency-confusion exploits.",
    "claudoscope-check-git-reset-hard.sh": "Runs before any 'git reset --hard' command. Enforces that the user's most recent message contains the literal phrase 'git reset --hard <ref>' with a specific target. Agents shouldn't be able to discard your uncommitted work because a vague instruction like 'clean up the branch' was misinterpreted.",
    "claudoscope-scan-for-credentials.sh": "Runs after every Read and Bash tool call. Scans the tool output for credential-shaped strings (API keys, AWS access keys, OAuth tokens, private keys) and redacts them before they reach the conversation. Prevents secrets from being accidentally pasted into chat history, session logs, or future context windows.",
]

/// Per-result hint that returns the entry-specific rationale when the result
/// belongs to a parameterised check (HRD002 named entry, HRD003-HRD007 named
/// hook). Falls back to the check-level hint for everything else.
func hintFor(_ result: LintResult) -> String? {
    if let subject = firstQuoted(in: result.message) {
        switch result.checkId {
        case .HRD002:
            if let rationale = hardeningDenyRuleRationale[subject] {
                return rationale
            }
        case .HRD003, .HRD004, .HRD005, .HRD006, .HRD007:
            let basename = subject.contains("/")
                ? (subject as NSString).lastPathComponent
                : subject
            if let rationale = hardeningHookRationale[basename] {
                return rationale
            }
        default:
            break
        }
    }
    return hintFor(result.checkId)
}

/// Per-row label optimized for sidebar and drift-list rendering.
///
/// When the lint message embeds a quoted subject (a deny rule, hook script
/// path, or trusted host), the subject becomes the row label so multiple
/// results for the same check are distinguishable at a glance — e.g.,
/// HRD002 rows show "Bash(rm -rf /)" / "Bash(curl * | sh)" instead of
/// 13 identical "Missing baseline deny rule" lines. Paths collapse to
/// basename so the row stays narrow. Falls back to displayNameFor for
/// checks whose message has no quoted subject (HRD001, HRD008, etc.).
func displayLabel(for result: LintResult) -> String {
    if let subject = firstQuoted(in: result.message) {
        // Only collapse to basename for genuine absolute or home-relative
        // filesystem paths. Shell-command syntax like "Bash(rm -rf /)" also
        // contains "/" but lastPathComponent on it would yield ")".
        if subject.hasPrefix("/") || subject.hasPrefix("~/") {
            return (subject as NSString).lastPathComponent
        }
        return subject
    }
    return displayNameFor(result.checkId)
}

private func firstQuoted(in text: String) -> String? {
    guard let openIdx = text.firstIndex(of: "\"") else { return nil }
    let afterOpen = text.index(after: openIdx)
    guard afterOpen < text.endIndex,
          let closeIdx = text[afterOpen...].firstIndex(of: "\"") else {
        return nil
    }
    return String(text[afterOpen..<closeIdx])
}
