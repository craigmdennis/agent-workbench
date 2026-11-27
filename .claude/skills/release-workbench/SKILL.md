---
name: release-workbench
description: Release a new version of Workbench from the current branch. Sets the version, merges the pull request, tags the version commit, builds the Release configuration, publishes the GitHub release with the archive, and installs the build as /Applications/Workbench.app. Use when asked to release, publish a release, cut a version or ship a new version of Workbench.
---

# Release Workbench

A release turns the current branch into a tagged version, a GitHub release with the zipped app, and the copy in `/Applications`. The rules for version numbers, tags and release notes are in the "Versions" and "Releases" sections of `AGENTS.md`. This skill is the procedure that applies them.

Make a release only on request. Run every command from the repository root.

## Steps

1. Bring the branch up to date with main and check that the working tree is clean:

   ```sh
   git fetch origin --tags
   git rebase origin/main
   git status -s
   ```

   If `git status -s` prints anything, stop and ask what to do with the changes.

2. Choose the version. Find the latest release with `gh release list --limit 1`, and list the commits since its tag with `git log --oneline <tag>..HEAD`. Apply the rules in the "Versions" section of `AGENTS.md`:
   - A release that only fixes defects increases `PATCH`.
   - A release that adds a feature or changes behaviour increases `MINOR` and sets `PATCH` to 0.
   - The version moves to 1.0.0 only on an explicit request.

3. Run the tests. If a test fails, report the failure and stop.

   ```sh
   xcodebuild -project Workbench.xcodeproj -scheme Workbench -configuration Debug -derivedDataPath .build-xcode test 2>&1 | grep -E "error:|Executed .* tests|Test run with|TEST (SUCCEEDED|FAILED)"
   ```

   The XCTest line and the Swift Testing line ("Test run with N tests") report separately. Check both.

4. Set `MARKETING_VERSION` in the Debug and Release configurations of the `Workbench` target. The test target keeps its own value, so replace only the old version:

   ```sh
   sed -i '' 's/MARKETING_VERSION = <old>;/MARKETING_VERSION = <new>;/' Workbench.xcodeproj/project.pbxproj
   grep -n MARKETING_VERSION Workbench.xcodeproj/project.pbxproj
   ```

   Exactly two lines show the new version. Commit the change as the last commit of the branch, with the message `Version X.Y.Z`.

5. Push the branch, open the pull request into `main`, and merge it with a merge commit:

   ```sh
   git push -u origin <branch>
   gh pr create --base main --head <branch> --title "<title>" --body "<body>"
   gh pr merge <branch> --merge
   ```

6. Tag the `Version X.Y.Z` commit, which is the head of the pull request, and push the tag:

   ```sh
   git tag -a vX.Y.Z <commit> -m "Workbench X.Y.Z"
   git push origin vX.Y.Z
   ```

   A tag is never moved, deleted or reused. A defect in a release is fixed in a new `PATCH` release.

7. Build the Release configuration from the tagged commit, in a clean derived data folder. `git rev-parse HEAD` must print the tagged commit.

   ```sh
   rm -rf .build-release
   xcodebuild -project Workbench.xcodeproj -scheme Workbench -configuration Release -derivedDataPath .build-release build 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)" | sort -u
   /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" .build-release/Build/Products/Release/Workbench.app/Contents/Info.plist
   ```

   If the build fails, or the printed version differs from X.Y.Z, report it and stop.

8. Write the release notes and the archive to a temporary folder outside the repository. `ditto` keeps the bundle's symbolic links and extended attributes, which `zip` loses.

   ```sh
   ditto -c -k --keepParent .build-release/Build/Products/Release/Workbench.app <folder>/Workbench-X.Y.Z.zip
   ```

   The release notes have two sections:
   - `## Changes`: a bulleted list of the changes since the previous release. Each item ends with its pull request number, such as `(#19)`.
   - `## Install`: the install note below, with the version in the file name.

   ```markdown
   Unzip `Workbench-X.Y.Z.zip` and move `Workbench.app` to `/Applications`. The app is signed ad hoc and is not notarized, so macOS blocks the first launch. Control-click `Workbench.app`, choose Open, then choose Open again.
   ```

9. Create the release from the existing tag. Before 1.0.0, add `--prerelease`.

   ```sh
   gh release create vX.Y.Z <folder>/Workbench-X.Y.Z.zip --verify-tag --prerelease --title "Workbench X.Y.Z" --notes-file <folder>/notes.md
   ```

10. Install the build as `/Applications/Workbench.app`. First check whether the installed copy is running:

    ```sh
    pgrep -f /Applications/Workbench.app/Contents/MacOS/Workbench
    ```

    If the command prints a process ID, stop and ask before continuing. Quitting the app closes the terminals in it, which can include the session running this skill. Otherwise, replace the copy and register it with Launch Services:

    ```sh
    rm -rf /Applications/Workbench.app
    ditto .build-release/Build/Products/Release/Workbench.app /Applications/Workbench.app
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Workbench.app
    codesign --verify --deep /Applications/Workbench.app
    ```

    `rm -rf` comes first because `ditto` merges into an existing bundle and leaves files that the new build removed. Do not open the app.

11. Report the pull request, the merge commit, the tag, the release URL, the version and build number of the installed copy, and any step that was skipped.
