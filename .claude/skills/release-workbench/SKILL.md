---
name: release-workbench
description: Release a new version of Workbench from the current branch. Sets the version, opens the pull request, waits for its checks, merges it, tags the version commit, builds the Release configuration, notarizes it, publishes the GitHub release with the DMG, and installs the build as /Applications/Workbench.app. Use when asked to release, publish a release, cut a version or ship a new version of Workbench.
---

# Release Workbench

A release turns the current branch into a tagged version, a GitHub release with the notarized DMG, and the copy in `/Applications`. The rules for version numbers, tags and release notes are in the "Versions" and "Releases" sections of `AGENTS.md`. This skill is the procedure that applies them.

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

5. Push the branch, open the pull request into `main`, wait for its checks, and merge it with a merge commit:

   ```sh
   git push -u origin <branch>
   gh pr create --base main --head <branch> --title "<title>" --body "<body>"
   gh pr checks <branch> --watch
   gh pr merge <branch> --merge
   ```

   If a check fails, report the failure and stop.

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

8. Notarize the app, make the signed DMG, and notarize the DMG: steps 6 to 9 of the "Releases" section of `AGENTS.md`. Write the DMG and the release notes to a temporary folder outside the repository. If a notarization status is not `Accepted`, or `spctl` does not report `accepted`, report it and stop.

   The release notes have two sections:
   - `## Changes`: a bulleted list of the changes since the previous release. Each item ends with its pull request number, such as `(#19)`.
   - `## Install`: the install note below, with the version in the file name.

   ```markdown
   Open `Workbench-X.Y.Z.dmg` and drag `Workbench.app` to `Applications`.
   ```

9. Create the release from the existing tag. Before 1.0.0, add `--prerelease`.

   ```sh
   gh release create vX.Y.Z <folder>/Workbench-X.Y.Z.dmg --verify-tag --prerelease --title "Workbench X.Y.Z" --notes-file <folder>/notes.md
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
