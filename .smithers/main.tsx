#!/usr/bin/env bun
import {
  createSmithersRoot,
  createSmithersDB,
  SmithersProvider,
  Ralph,
  Amp,
  Phase,
} from "smithers-orchestrator";
import { readFileSync } from "fs";

const db = await createSmithersDB({ path: ".smithers/db" });
const executionId = await db.execution.start(
  "Smithers Terminal Fork",
  "main.tsx"
);

// Read the PRD and AGENTS.md
const PRD = readFileSync("Prompt.md", "utf-8");
const AGENTS_MD = readFileSync("AGENTS.md", "utf-8");

// Context prefix for all agents
const CONTEXT = `
# AGENTS.md (Project Guidelines)
${AGENTS_MD}

---

# PRD: Smithers Terminal Fork
${PRD}

---

# CRITICAL RULES
- libghostty and all ghostty_* C API names stay UNCHANGED
- include/ghostty.h stays UNCHANGED
- Only rename external-facing things (bundle ID, config paths, env vars, binary name)
- Port agent code from ../smithers/tui/src/ to src/smithers/
- Use \`zig build\` to build (NOT xcodebuild)
- Use \`zig build run\` to build and run macOS app
---

`;

// Mutable state for loop control
let iterationCount = 0;
const MAX_ITERATIONS = 35;

function SmithersTerminalFork() {
  return (
    <SmithersProvider db={db} executionId={executionId} globalTimeout={14400000}>
      <Ralph 
        id="smithers-main"
        condition={() => {
          iterationCount++;
          console.log(`[Ralph] Checking condition, iteration ${iterationCount}`);
          return iterationCount <= MAX_ITERATIONS;
        }}
        maxIterations={MAX_ITERATIONS}
        onIteration={(i) => console.log(`[Ralph] Starting iteration ${i}`)}
        onComplete={(i, reason) => console.log(`[Ralph] Complete after ${i} iterations, reason: ${reason}`)}
      >

        {/* PHASE 1: Conflict Prevention */}
        <Phase name="ConflictPrevention">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Phase 1: Conflict Prevention

Make Smithers use separate paths from Ghostty to prevent conflicts.

## Changes Required:

### 1. Bundle ID (src/build_config.zig:58)
Change: pub const bundle_id = "com.mitchellh.ghostty";
To:     pub const bundle_id = "com.smithers.terminal";

### 2. Config paths (src/config/file_load.zig)
- defaultXdgPath: "ghostty/config.ghostty" → "smithers/config.smithers"
- legacyDefaultXdgPath: "ghostty/config" → "smithers/config"
- defaultAppSupportPath: "config.ghostty" → "config.smithers"

### 3. Shell integration env vars (src/termio/shell_integration.zig)
Replace: GHOSTTY_* → SMITHERS_*

### 4. Shell integration scripts (pkg/shell-integration/)
Rename: ghostty.bash → smithers.bash, etc.

### 5. Binary name (build.zig)
Change exe output "ghostty" → "smithers"

DO NOT TOUCH: ghostty_* C API names, include/ghostty.h

After changes run: zig build`}
          </Amp>
        </Phase>

        <Phase name="ConflictPrevention-Review">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Review Phase 1: Conflict Prevention

Verify changes:
1. src/build_config.zig: bundle_id = "com.smithers.terminal"
2. src/config/file_load.zig: uses "smithers/config.smithers"
3. src/termio/shell_integration.zig: SMITHERS_* env vars
4. pkg/shell-integration/: files renamed to smithers.*
5. build.zig: outputs "smithers" binary
6. include/ghostty.h: UNCHANGED
7. Build succeeds: zig build

Fix any issues found. Report PASS or list issues.`}
          </Amp>
        </Phase>

        {/* PHASE 2a: libsmithers Agent Core */}
        <Phase name="CreateLibsmithers-Core">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Phase 2a: Create libsmithers - Agent Core

Port from ../smithers/tui/src/ to src/smithers/:

src/smithers/
├── agent/
│   ├── agent.zig     ← ../smithers/tui/src/agent/agent.zig
│   ├── types.zig     ← ../smithers/tui/src/agent/types.zig
│   ├── provider.zig  ← ../smithers/tui/src/agent/provider.zig
│   └── anthropic.zig ← ../smithers/tui/src/agent/anthropic_provider.zig
└── main.zig          ← library entry point

Read source files, copy to destination, adapt imports (remove vaxis/TUI).
Create main.zig exporting all modules.`}
          </Amp>
        </Phase>

        <Phase name="CreateLibsmithers-Core-Review">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Review Phase 2a: libsmithers Agent Core

Verify:
1. src/smithers/agent/agent.zig exists
2. src/smithers/agent/types.zig exists
3. src/smithers/agent/provider.zig exists
4. src/smithers/agent/anthropic.zig exists
5. src/smithers/main.zig exports all modules
6. No vaxis/TUI imports remain

Fix issues. Report PASS or list issues.`}
          </Amp>
        </Phase>

        {/* PHASE 2b: libsmithers Tools */}
        <Phase name="CreateLibsmithers-Tools">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Phase 2b: Create libsmithers - Tools

Port from ../smithers/tui/src/agent/tools/ to src/smithers/agent/tools/:

- registry.zig
- bash.zig
- read_file.zig
- write_file.zig
- edit_file.zig
- glob.zig
- grep.zig
- list_dir.zig

Update src/smithers/main.zig to export tools.`}
          </Amp>
        </Phase>

        <Phase name="CreateLibsmithers-Tools-Review">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Review Phase 2b: libsmithers Tools

Verify all tool files exist in src/smithers/agent/tools/.
Check ToolRegistry.initBuiltin() registers all tools.
No TUI dependencies.

Fix issues. Report PASS or list issues.`}
          </Amp>
        </Phase>

        {/* PHASE 2c: libsmithers Database */}
        <Phase name="CreateLibsmithers-Database">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Phase 2c: Create libsmithers - Database

Port ../smithers/tui/src/db.zig to src/smithers/db.zig
Update src/smithers/main.zig to export db.`}
          </Amp>
        </Phase>

        <Phase name="CreateLibsmithers-Database-Review">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Review Phase 2c: libsmithers Database

Verify src/smithers/db.zig exists with SQLite operations.
Exported in main.zig. No TUI dependencies.

Fix issues. Report PASS or list issues.`}
          </Amp>
        </Phase>

        {/* PHASE 3: C API */}
        <Phase name="CreateCAPI">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Phase 3: Create C API

Create include/smithers.h with session/agent/streaming API.
Create src/smithers/api.zig implementing C exports.
Add libsmithers target to build.zig.`}
          </Amp>
        </Phase>

        <Phase name="CreateCAPI-Review">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Review Phase 3: C API

Verify:
1. include/smithers.h exists
2. src/smithers/api.zig exports functions
3. build.zig has libsmithers target
4. zig build succeeds

Fix issues. Report PASS or list issues.`}
          </Amp>
        </Phase>

        {/* PHASE 4: OSC 7777 Handler */}
        <Phase name="OSCHandler">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Phase 4: OSC 7777 Handler

1. Add smithers_agent command to src/terminal/osc.zig
2. Parse OSC 7777 with smithers:start/stop
3. Add action in src/apprt/action.zig
4. Wire to Swift callback`}
          </Amp>
        </Phase>

        <Phase name="OSCHandler-Review">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Review Phase 4: OSC 7777

Verify smithers_agent in osc.zig, action exists, build succeeds.
Fix issues. Report PASS or list issues.`}
          </Amp>
        </Phase>

        {/* PHASE 5: Swift Agent UI */}
        <Phase name="SwiftAgentUI">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Phase 5: Swift Agent UI

Create macos/Sources/Features/Agent/:
- AgentBridge.swift (C API wrapper)
- AgentOverlay.swift (container)
- ChatHistoryView.swift
- ChatInputView.swift
- MessageView.swift

Minimal black/white design.`}
          </Amp>
        </Phase>

        <Phase name="SwiftAgentUI-Review">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Review Phase 5: Swift Agent UI

Verify all files in macos/Sources/Features/Agent/.
Fix issues. Report PASS or list issues.`}
          </Amp>
        </Phase>

        {/* PHASE 6: Wire Integration */}
        <Phase name="WireIntegration">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Phase 6: Wire Integration

1. Handle smithers_agent_mode in Swift
2. TerminalView shows AgentOverlay
3. Create src/smithers/cli.zig
4. Add CLI target to build.zig`}
          </Amp>
        </Phase>

        <Phase name="WireIntegration-Review">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Review Phase 6: Wire Integration

Verify: zig build succeeds, all wiring complete.
Fix issues. Report PASS or list issues.`}
          </Amp>
        </Phase>

        {/* PHASE 7: Final Verification */}
        <Phase name="FinalVerification">
          <Amp permissionMode="bypassPermissions">
{CONTEXT}
{`# Phase 7: Final Verification

Run zig build and zig build test.
Audit all changes match PRD.
Verify include/ghostty.h UNCHANGED.
Report complete status.`}
          </Amp>
        </Phase>

      </Ralph>
    </SmithersProvider>
  );
}

const root = createSmithersRoot();
console.log("=== SMITHERS TERMINAL FORK ===");
console.log("Starting orchestration...");
root.mount(() => <SmithersTerminalFork />);

await new Promise(() => {});
