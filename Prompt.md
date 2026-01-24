# Smithers Terminal: Ghostty Fork Plan

Transform Ghostty into Smithers - a terminal that becomes a coding agent when you run `smithers`.

## Architecture Principles

1. **libghostty stays untouched** - No renaming of internal Zig code
2. **libsmithers is new** - Separate Zig library for agent functionality (port from `../smithers/tui/src/`)
3. **Minimal Swift UI** - Thin layer over both libs, just rendering + input
4. **Maximum Zig** - All business logic in Zig, Swift is just glue

```
┌─────────────────────────────────────────────────────────────┐
│                     Swift UI Layer (thin)                   │
│  SmithersApp │ TerminalView │ AgentOverlay │ ChatInput      │
└──────────────────────────┬──────────────────────────────────┘
                           │
         ┌─────────────────┴─────────────────┐
         ▼                                   ▼
┌─────────────────────┐           ┌─────────────────────┐
│    libghostty       │           │    libsmithers      │
│  (UNCHANGED)        │           │  (NEW - from tui/)  │
├─────────────────────┤           ├─────────────────────┤
│ Terminal emulation  │           │ Agent/AI provider   │
│ PTY handling        │           │ Tool registry       │
│ Rendering           │           │ Tool executor       │
│ Input processing    │           │ Session/DB          │
│ Config              │           │ Markdown parsing    │
└─────────────────────┘           └─────────────────────┘
```

---

## Phase 1: Rename UI Layer Only

**Goal:** Rename external-facing things only. libghostty internals stay the same.

### What to rename:
- [ ] `macos/` Swift code: `Ghostty` → `Smithers` (class names, module names)
- [ ] Xcode project: Bundle ID, app name, targets
- [ ] `build.zig`: Output binary names (`ghostty` → `smithers`)
- [ ] App icons, assets
- [ ] README, docs references

### What NOT to rename:
- [ ] `src/` Zig code (libghostty internals)
- [ ] `include/ghostty.h` (keep as-is, it's the C API)
- [ ] Internal function names like `ghostty_app_new`, `ghostty_surface_*`

### Subagent Tasks:
```
Task 1: Rename Swift layer
- All .swift files in macos/Sources/
- Replace "Ghostty" with "Smithers" in class/struct/enum names
- Keep GhosttyKit import name (that's the C bridge)

Task 2: Rename Xcode project  
- Bundle identifier: org.smithers.terminal
- Product name: Smithers
- Target names

Task 3: Rename build outputs
- build.zig: change exe name to "smithers"
- Keep libghostty library name unchanged

Task 4: Assets
- App icon (can do later)
- Info.plist app name
```

---

## Phase 2: Create libsmithers

**Goal:** Port `../smithers/tui/src/` agent logic to a new Zig library alongside libghostty.

### Directory Structure:
```
src/
├── ... (existing libghostty code - unchanged)
└── smithers/              # NEW
    ├── agent/
    │   ├── agent.zig
    │   ├── provider.zig
    │   ├── anthropic.zig
    │   └── tools/
    │       ├── registry.zig
    │       ├── executor.zig
    │       ├── read_file.zig
    │       ├── write_file.zig
    │       ├── bash.zig
    │       └── ... (other tools)
    ├── db.zig             # SQLite session storage
    ├── markdown.zig       # Markdown parsing
    ├── api.zig            # C API exports for Swift
    └── main.zig           # Library entry point

include/
├── ghostty.h              # Existing (unchanged)
└── smithers.h             # NEW - Agent C API
```

### C API (include/smithers.h):
```c
// Session management
smithers_session_t smithers_session_new(const char* db_path);
void smithers_session_free(smithers_session_t session);

// Messages
int64_t smithers_add_message(smithers_session_t, smithers_role_e, const char* content);
smithers_message_list_t smithers_get_messages(smithers_session_t);
void smithers_clear_messages(smithers_session_t);

// Agent streaming
smithers_stream_t smithers_send_message(
    smithers_session_t session,
    const char* message,
    const char* api_key
);
bool smithers_stream_poll(smithers_stream_t, smithers_chunk_t* out);
void smithers_stream_free(smithers_stream_t);

// Tool execution (async)
smithers_tool_exec_t smithers_execute_tool(const char* name, const char* input_json);
bool smithers_tool_poll(smithers_tool_exec_t, smithers_tool_result_t* out);
```

### Port from tui/:
| Source File | Destination |
|-------------|-------------|
| `tui/src/agent/agent.zig` | `src/smithers/agent/agent.zig` |
| `tui/src/agent/anthropic_provider.zig` | `src/smithers/agent/anthropic.zig` |
| `tui/src/agent/tool_executor.zig` | `src/smithers/agent/tools/executor.zig` |
| `tui/src/agent/tools/registry.zig` | `src/smithers/agent/tools/registry.zig` |
| `tui/src/agent/tools/*.zig` | `src/smithers/agent/tools/*.zig` |
| `tui/src/db.zig` | `src/smithers/db.zig` |
| `tui/src/markdown/parser.zig` | `src/smithers/markdown.zig` |

---

## Phase 3: Agent Mode Detection

**Goal:** Detect when `smithers` command runs and activate overlay.

### OSC Sequence:
```
ESC ] 7777 ; smithers:start ST   # Activate agent mode
ESC ] 7777 ; smithers:stop ST    # Deactivate
ESC ] 7777 ; smithers:chunk:... ST  # Stream chunk (optional)
```

### Implementation:
1. Add OSC 7777 handler in `src/terminal/osc.zig`
2. Propagate event to Swift via existing action callback
3. Swift shows/hides agent overlay

---

## Phase 4: Swift Agent Overlay

**Goal:** Minimal SwiftUI overlay for chat interface.

### New Files:
```
macos/Sources/Features/Agent/
├── AgentOverlay.swift       # Container, shows/hides
├── ChatHistoryView.swift    # Scrolling message list
├── ChatInputView.swift      # Bottom input box
├── MessageView.swift        # Single message display
└── AgentBridge.swift        # Swift ↔ libsmithers bridge
```

### Design (Black/White, Minimal):
```
┌────────────────────────────────────────┐
│              [Terminal dimmed]         │
├────────────────────────────────────────┤
│                                        │
│  You    What's in src/?                │
│                                        │
│  Agent  I'll list the directory...     │
│         ┌────────────────────────────┐ │
│         │ ✓ bash: ls src/            │ │
│         │ main.zig                   │ │
│         │ terminal/                  │ │
│         └────────────────────────────┘ │
│         Found 2 items in src/          │
│                                        │
├────────────────────────────────────────┤
│ ┌────────────────────────────────────┐ │
│ │ > Type message...              ⌘↵  │ │
│ └────────────────────────────────────┘ │
└────────────────────────────────────────┘
```

### Styling:
- Light mode: Black text, white background
- Dark mode: White text, black background  
- Monospace font for code blocks
- Simple 1px borders
- No colors except semantic (red for errors, green for success)

---

## Phase 5: Wire Everything Together

### Terminal + Agent Integration:
```swift
struct SmithersTerminalView: View {
    @State private var agentActive = false
    @StateObject private var agentBridge = AgentBridge()
    
    var body: some View {
        ZStack {
            // Ghostty terminal (always running)
            TerminalView(...)
                .opacity(agentActive ? 0.3 : 1.0)
            
            // Agent overlay
            if agentActive {
                AgentOverlay(bridge: agentBridge)
            }
        }
        .onReceive(terminalOSCPublisher) { osc in
            if osc == "smithers:start" { agentActive = true }
            if osc == "smithers:stop" { agentActive = false }
        }
    }
}
```

### smithers CLI:
```zig
// bin/smithers.zig - simple CLI that activates agent mode
pub fn main() !void {
    // Emit OSC to activate agent mode in terminal
    const stdout = std.io.getStdOut().writer();
    try stdout.print("\x1b]7777;smithers:start\x07", .{});
    
    // The terminal handles everything now
    // This process can exit or wait for signal
}
```

---

## Execution Order

### Week 1: Rename (Phase 1)
- [x] Run subagents to rename Swift layer
- [x] Update Xcode project (bundle ID, product name)
- [x] Verify app builds and runs as "Smithers"
- [x] bundle_id changed to com.smithers.terminal
- [x] Config paths: smithers/config.smithers
- [x] Env vars: SMITHERS_* instead of GHOSTTY_*
- [x] Shell integration scripts renamed

### Week 2: libsmithers Core (Phase 2)
- [x] Create `src/smithers/` directory structure
- [x] Port db.zig (SQLite session storage)
- [x] Port tool registry and executor
- [x] Create C API header

### Week 3: libsmithers Agent (Phase 2 cont.)
- [x] Port AI provider (Anthropic streaming)
- [x] Port individual tools (bash, read_file, write_file, glob, grep)
- [x] Implement actual tool execution (bash, read_file, write_file, glob, grep)
- [x] Wire tools into C API for Swift integration
- [x] Test from command line with real API key (use `zig build test-smithers-api`)

### Week 4: OSC Detection (Phase 3)
- [x] Add OSC 7777 handler
- [x] Wire to Swift action callback
- [x] Test with simple echo (smithers CLI works)

### Week 5: Swift Overlay (Phase 4)
- [x] Create AgentOverlay view
- [x] Create ChatInputView
- [x] Create MessageView
- [x] Style minimal black/white

### Week 6: Integration (Phase 5)
- [x] Connect Swift to libsmithers via C API
- [x] Streaming responses
- [x] Tool execution display
- [x] smithers CLI command

---

## Commands

```bash
# Build everything
zig build

# Build and run macOS app
zig build run

# Build libsmithers only
zig build lib-smithers

# Test libsmithers
zig build test-lib-smithers

# Run smithers CLI (activates agent in terminal)
./zig-out/bin/smithers
```

---

## Conflict Prevention: Ghostty vs Smithers

**Critical file paths that must be changed to avoid conflicts with real Ghostty:**

### 1. Bundle ID (`src/build_config.zig:58`)
```zig
// CHANGE FROM:
pub const bundle_id = "com.mitchellh.ghostty";
// CHANGE TO:
pub const bundle_id = "com.smithers.terminal";
```

This affects:
- macOS Application Support: `~/Library/Application Support/com.smithers.terminal/`
- macOS Cache: `~/Library/Caches/com.smithers.terminal/`
- Config file: `~/Library/Application Support/com.smithers.terminal/config.smithers`

### 2. Config file names (`src/config/file_load.zig`)
```zig
// CHANGE: config.ghostty → config.smithers
return try internal_os.macos.appSupportDir(alloc, "config.smithers");
```

### 3. XDG paths (Linux)
- `~/.config/ghostty/` → `~/.config/smithers/`
- Config file: `config.ghostty` → `config.smithers`

### 4. Environment variables (`src/termio/shell_integration.zig`)
```
GHOSTTY_RESOURCES_DIR → SMITHERS_RESOURCES_DIR
GHOSTTY_SHELL_FEATURES → SMITHERS_SHELL_FEATURES  
GHOSTTY_BASH_* → SMITHERS_BASH_*
GHOSTTY_ZSH_* → SMITHERS_ZSH_*
```

### 5. Shell integration files
```
shell-integration/bash/ghostty.bash → smithers.bash
shell-integration/zsh/ghostty-integration → smithers-integration
shell-integration/fish/ghostty-*.fish → smithers-*.fish
```

### 6. TERM/terminfo
```
TERM=ghostty → TERM=smithers (or keep xterm-256color)
terminfo entries need separate registration
```

### 7. CLI binary name
```
ghostty +help → smithers +help
```

---

## What Can Be Copied Wholesale from tui/

These files have NO TUI dependencies and can be copied directly:

### Agent Core (copy as-is)
- `agent/agent.zig` - Agent state machine
- `agent/types.zig` - Message, Role, ToolCallInfo, AgentConfig
- `agent/provider.zig` - Provider abstraction
- `agent/anthropic_provider.zig` - Anthropic API client (uses curl)
- `agent/tool_executor.zig` - Async executor with threading

### Tools (copy as-is)
- `agent/tools/registry.zig` - ToolRegistry, ToolContext
- `agent/tools/truncate.zig` - Output truncation
- `agent/tools/bash.zig` - Shell execution
- `agent/tools/read_file.zig`
- `agent/tools/write_file.zig`
- `agent/tools/edit_file.zig`
- `agent/tools/glob.zig`
- `agent/tools/grep.zig`
- `agent/tools/list_dir.zig`

### Database (copy as-is)
- `db.zig` - SQLite message/session storage
- `session/session.zig` - NDJSON persistence

### Editor (copy as-is, but won't be used in Swift UI)
- `editor/editor.zig`
- `editor/kill_ring.zig`
- `editor/undo.zig`
- `editor/history.zig`

### Commands (copy as-is)
- `commands/slash_command.zig` - Command parsing

### Markdown (copy as-is, adapt output for Swift)
- `markdown/parser.zig` - Parse to StyledSpans

### What CANNOT be copied (TUI-specific)
- `main.zig` - Event loop tied to vaxis
- `event_loop.zig` - vaxis event loop
- `event.zig` - vaxis events
- `components/*.zig` - vaxis rendering
- `ui/*.zig` - vaxis UI widgets
- `rendering/*.zig` - vaxis rendering
- `renderer/` - vaxis fork

---

## Phase 6: Upgrade to Zig 0.16

**Goal:** Upgrade the entire codebase from Zig 0.15 to Zig 0.16.

This is a large task due to breaking changes in Zig 0.16:
- [ ] Update `build.zig.zon` to require Zig 0.16
- [ ] Fix `std.ArrayList` API changes (allocator parameter changes)
- [ ] Fix `std.http.Client` API changes (request/response handling)
- [ ] Fix `@call` and calling convention changes (`.c` vs `.C`)
- [ ] Update `std.mem` and `std.meta` API usage
- [ ] Fix any `comptime` evaluation changes
- [ ] Update `std.json` parsing API if used
- [ ] Fix `std.fs` and `std.os` API changes
- [ ] Update build system APIs (`std.Build` changes)
- [ ] Run full test suite and fix failures
- [ ] Verify macOS, Linux, and FreeBSD builds

**Subagent Tasks:**
```
Task 1: Core library updates (src/)
Task 2: Build system updates (build.zig, src/build/)
Task 3: libsmithers updates (src/smithers/)
Task 4: Test fixes
Task 5: Platform-specific fixes (macos/, GTK)
```

---

## Questions to Resolve

1. **Session persistence**: Keep SQLite from tui? → **YES, copy wholesale**
2. **API key storage**: Keychain? Environment variable? → **Env var for now (ANTHROPIC_API_KEY)**
3. **Tool permissions**: How to handle file access, bash commands? → **Same as tui, run in user context**
4. **Streaming protocol**: OSC for chunks or separate IPC? → **libsmithers handles internally, Swift polls C API**
5. **Multiple sessions**: Tabs with different agent contexts? → **Yes, SQLite multi-session already supports this**

---

## Start Command

To begin Phase 1 (renaming), run:

```
Start Phase 1: Rename the Swift UI layer from Ghostty to Smithers. 
Keep libghostty/GhosttyKit unchanged. Update:
- All Swift files in macos/Sources/ (class/struct/enum names)
- Xcode project settings (bundle ID, product name)
- build.zig output names
- Info.plist, entitlements
- src/build_config.zig: bundle_id to "com.smithers.terminal"
- src/config/file_load.zig: config.ghostty to config.smithers
- Shell integration env vars: GHOSTTY_* to SMITHERS_*
```
