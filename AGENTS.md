# Agent Development Guide

A file for [guiding coding agents](https://agents.md/).

## Commands

- **Build:** `zig build`
- **Test (Zig):** `zig build test`
- **Test filter (Zig)**: `zig build test -Dtest-filter=<test name>`
- **Formatting (Zig)**: `zig fmt .`
- **Formatting (other)**: `prettier -w .`

## Directory Structure

- Shared Zig core: `src/`
- C API: `include`
- macOS app: `macos/`
- GTK (Linux and FreeBSD) app: `src/apprt/gtk`

## libghostty-vt

- Build: `zig build lib-vt`
- Build Wasm Module: `zig build lib-vt -Dtarget=wasm32-freestanding`
- Test: `zig build test-lib-vt`
- Test filter: `zig build test-lib-vt -Dtest-filter=<test name>`
- When working on libghostty-vt, do not build the full app.
- For C only changes, don't run the Zig tests. Build all the examples.

## macOS App

- Do not use `xcodebuild`
- Use `zig build` to build the macOS app and any shared Zig code
- Use `zig build run` to build and run the macOS app
- Run Xcode tests using `zig build test`

## Zig Versions

- **Current (stable):** Zig 0.15.2 (`/opt/homebrew/Cellar/zig/0.15.2/bin/zig`)
- **Dev (0.16):** Zig 0.16.0-dev (`~/zig-0.16/zig`)

To use Zig 0.16 dev: `~/zig-0.16/zig build`

## Zig 0.16 Breaking Changes (from 0.15)

**Major: std.Io Interface Overhaul**

All file system and I/O operations now require a `std.Io` parameter. This is similar to how allocators work - functions that do I/O accept an Io object.

### File System API Changes

| 0.15 | 0.16 |
|------|------|
| `std.fs.File` | `std.Io.File` |
| `std.fs.Dir` | `std.Io.Dir` |
| `std.fs.cwd()` | `std.Io.Dir.cwd()` |
| `std.fs.openFileAbsolute` | `std.Io.Dir.openFileAbsolute` |
| `std.fs.createFileAbsolute` | `std.Io.Dir.createFileAbsolute` |
| `std.fs.deleteFileAbsolute` | `std.Io.Dir.deleteFileAbsolute` |
| `std.fs.makeDirAbsolute` | `std.Io.Dir.createDirAbsolute` |
| `std.fs.deleteDirAbsolute` | `std.Io.Dir.deleteDirAbsolute` |
| `std.fs.openDirAbsolute` | `std.Io.Dir.openDirAbsolute` |
| `std.fs.rename` | `std.Io.Dir.rename` |
| `std.fs.realpath` | `std.Io.Dir.realPathFileAbsolute` |
| `std.fs.realpathAlloc` | `std.Io.Dir.realPathFileAbsoluteAlloc` |
| `std.fs.openSelfExe` | `std.process.openExecutable` |
| `std.fs.selfExePathAlloc` | `std.process.executablePathAlloc` |

### Dir Method Changes

| 0.15 | 0.16 |
|------|------|
| `Dir.makeDir` | `Dir.createDir` |
| `Dir.makePath` | `Dir.createDirPath` |
| `Dir.makeOpenDir` | `Dir.createDirPathOpen` |
| `Dir.realpath` | `Dir.realPathFile` |
| `Dir.realpathAlloc` | `Dir.realPathFileAlloc` |
| `Dir.atomicSymLink` | `Dir.symLinkAtomic` |
| `Dir.chmod` | `Dir.setPermissions` |
| `Dir.chown` | `Dir.setOwner` |
| `Dir.setAsCwd` | `std.process.setCurrentDir` |

### File Method Changes

| 0.15 | 0.16 |
|------|------|
| `File.Mode` | `File.Permissions` |
| `File.default_mode` | `File.Permissions.default_file` |
| `File.setEndPos` | `File.setLength` |
| `File.getEndPos` | `File.length` |
| `File.seekTo/seekBy` | `File.Reader.seekTo/seekBy` |
| `File.getPos` | `File.Reader.logicalPos` |
| `File.chmod` | `File.setPermissions` |
| `File.chown` | `File.setOwner` |
| `File.updateTimes` | `File.setTimestamps` |
| `File.read` | `File.readStreaming` |
| `File.pread` | `File.readPositional` |
| `File.write` | `File.writeStreaming` |
| `File.pwrite` | `File.writePositional` |
| `File.writeAll` | `File.writeStreamingAll` |
| `File.pwriteAll` | `File.writePositionalAll` |

### Network API Changes

| 0.15 | 0.16 |
|------|------|
| `std.net` | `std.Io.net` |
| `std.net.Address` | `std.Io.net.Address` |
| DNS lookups | Now use `std.Io.net.HostName.lookup()` with queues |

### Reader/Writer Changes (already in 0.15.2)

- `File.reader()` now requires a buffer parameter: `file.reader(&buffer)`
- Old `DeprecatedWriter` removed in 0.16
- Use `std.Io.Reader` and `std.Io.Writer` interfaces

### ArrayList Changes

- `std.ArrayList(T).init(allocator)` → `std.ArrayListUnmanaged(T)` with `.empty` and explicit allocator
- Methods like `append`, `appendSlice`, `toOwnedSlice` now take allocator as first param

### Other Changes

- `usingnamespace` keyword removed in 0.15
- Many functions now require `std.Io` parameter
- async/await being reintroduced for concurrent I/O
- `io.concurrent()` for multi-threaded I/O
- `io.async()` for single-threaded async I/O

### Migration Strategy

1. Update namespace references (`std.fs.` → `std.Io.Dir.`)
2. Add `std.Io` parameter to functions doing I/O
3. Update method names (see tables above)
4. Use `std.ArrayListUnmanaged` with explicit allocator
5. Update Reader/Writer usage to new buffered API
