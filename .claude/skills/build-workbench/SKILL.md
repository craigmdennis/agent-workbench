---
name: build-workbench
description: Build the Debug configuration of Workbench into the project folder. Use when asked to build the app, rebuild it, or check that the code compiles. The Debug build runs beside the copy in /Applications without sharing its data.
---

# Build Workbench

The Debug build is Workbench Beta. It goes to `.build-xcode/Build/Products/Debug/Workbench Beta.app` in the repository, and `.gitignore` lists `.build-xcode/`.

The Debug build is separate from `/Applications/Workbench.app` in two ways:

- The bundle ID is `com.workbench.Workbench.beta`, so preferences are separate and macOS treats it as a different app.
- Projects are saved to `~/Library/Application Support/Workbench Beta/projects.json`. `ProjectPersistence.directory` selects this folder under `#if DEBUG`.

## Steps

1. From the repository root, build:

   ```sh
   xcodebuild -project Workbench.xcodeproj -scheme Workbench -configuration Debug -derivedDataPath .build-xcode build 2>&1 | grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" | grep -v appintents | sort -u
   ```

2. Report the result, and every error and warning with its `file:line`.
3. Give the command that opens the build. Do not run it.

   ```sh
   open .build-xcode/Build/Products/Debug/"Workbench Beta.app"
   ```

SourceKit diagnostics such as "Cannot find type 'ProjectStore' in scope" can appear in the editor after an edit. They come from the editor index. The `xcodebuild` result is the build result.
