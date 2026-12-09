---
name: install-workbench
description: Build the Release configuration of Workbench and install it as /Applications/Workbench.app. Use when asked to install the app, update the copy in Applications, or move a build to Applications.
---

# Install Workbench

`/Applications/Workbench.app` is the copy used for real work. It is a Release build with the bundle ID `com.workbench.Workbench`, and it saves projects to `~/Library/Application Support/Workbench/projects.json`. Replacing it does not change that file.

## Steps

1. Check whether the installed copy is running:

   ```sh
   pgrep -f /Applications/Workbench.app/Contents/MacOS/Workbench
   ```

   If the command prints a process ID, stop and ask before continuing. Quitting the app closes the terminals in it.

2. From the repository root, build:

   ```sh
   xcodebuild -project Workbench.xcodeproj -scheme Workbench -configuration Release -derivedDataPath .build-xcode build 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)" | sort -u
   ```

   If the build fails, report the errors and stop. The installed copy stays as it was.

3. Replace the installed copy and register it with Launch Services:

   ```sh
   rm -rf /Applications/Workbench.app
   ditto .build-xcode/Build/Products/Release/Workbench.app /Applications/Workbench.app
   /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Workbench.app
   ```

   `rm -rf` comes first because `ditto` merges into an existing bundle and leaves files that the new build removed.

4. Report the commit that was installed (`git log -1 --oneline`), and whether the working tree had uncommitted changes (`git status -s`). Do not open the app.
