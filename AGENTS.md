# Agent guide

## Field notes

This project keeps field notes for a future writeup (blog post, case study, or retro). Throughout sessions, maintain `.field-notes/notes.md`: a **Framing** block (the bookends) plus a dated decision log.

Keep the Framing block current — it's the writeup's opening and ending, and the part commit history can never reconstruct:
- **Problem / who feels it** and the **goal** (the outcome the user wants in the world) — capture these the moment they surface, usually early. A decision log with no why has no opening.
- **Current workaround** — what the user does today, before this exists.
- **Outcome** — fill in once it ships: whether it works end to end, and what it's like now versus before. Don't leave it blank at the finish; if the user hasn't said, ask.

Log the user's thinking — not the assistant's process. Dated entries are about the user's decisions, questions, changes, and their experience of the tools, written from their perspective:
- The user's key decisions and the reasoning behind them (especially where they rejected the obvious approach)
- Questions the user asked, and what was at stake in them
- Moments the user changed direction mid-build, and why
- Trade-offs and constraints the user weighed; anything that changed how they think about the problem
- The user's experience of the tools — what they asked for and what actually happened, especially where the result surprised them, and moments they realised they could solve it themselves

Capture the user's side of the tooling, not the assistant's. "I asked for X and it did Y I didn't expect" is the user's story and belongs. Your own tool errors, debugging detours, and bugs you fixed do not — if one mattered, capture the user's decision or question it triggered, not your struggle with it.

Capture the thinking live — don't just reconstruct it afterwards. When the user makes a non-obvious decision, rejects an approach, changes direction, asks a sharp question, or reacts to what a tool did, treat it as a logworthy moment in the same turn. If they already explained their reasoning in the conversation, record it in their own words. If the reasoning is unstated, ask one short question to draw it out (what tipped the decision, what they were weighing, what worried them) and log their answer. Keep it low-friction: prompt only at genuine decision points, never mid-flow for trivia, and drop it the moment they'd rather not.

Format each entry as:

```
**YYYY-MM-DD — Short title**
One to three sentences. Raw observations only — a later writing pass turns them into prose.
```

Draft writeups and images go in `.field-notes/`. This folder is gitignored — nothing in it is committed to the repo.

## Checks

`.github/workflows/checks.yml` runs on every pull request. It checks that Debug and Release have the same `MARKETING_VERSION`, lints with swift-format, builds and tests, and fails on a compiler warning in `Workbench` or `WorkbenchTests` sources. A ruleset on `main` requires the `checks` job to pass before a pull request merges.

`.swift-format` holds the lint rules. Its settings are the majority setting of the `.swift-format` files in eleven established Swift repositories, which the commit that added it lists. swift-format ships with Xcode.

Before every push:

1. Format: `xcrun swift-format format --in-place --recursive Workbench WorkbenchTests`.
2. Build and test: `xcodebuild test -project Workbench.xcodeproj -scheme Workbench -configuration Debug`. The build has no compiler warnings in Workbench sources.
3. Push. The `pre-push` hook in `.githooks` runs the lint and stops the push when the lint fails. Each clone turns the hook on once with `git config core.hooksPath .githooks`.

Commit `a86fd59` reformatted every Swift file, so a branch made before it conflicts with `main`. On that branch, run the format command and commit the result before merging `main` into it. `.git-blame-ignore-revs` hides the reformat from `git blame` on GitHub.

## Versions

Workbench follows semantic versioning, `MAJOR.MINOR.PATCH`.

- `MARKETING_VERSION` in both configurations of the `Workbench` target (Debug and Release) holds the version. The two values are always the same. The test target keeps its own value.
- `CFBundleVersion` is the build number. A build phase sets it to the build's date and time on every build. Do not edit it.
- Before 1.0.0, a release that adds a feature or changes behaviour increases `MINOR` and sets `PATCH` to 0. A release that only fixes defects increases `PATCH`. A breaking change also increases `MINOR`.
- The version moves to 1.0.0 only on an explicit request.
- After 1.0.0, a breaking change increases `MAJOR`, a feature increases `MINOR`, and a fix increases `PATCH`.

## Releases

Make a release only on request.

1. On the branch of the pull request to be released, change `MARKETING_VERSION` in both configurations. Commit it as the last commit of the branch, with the message `Version X.Y.Z`.
2. Push the branch, open the pull request, and merge it with a merge commit.
3. Tag the head commit of the pull request, which is the `Version X.Y.Z` commit, with an annotated tag: `git tag -a vX.Y.Z <commit> -m "Workbench X.Y.Z"`. Push the tag with `git push origin vX.Y.Z`.
4. Build the Release configuration from that commit, in a clean derived data folder:

   ```sh
   xcodebuild -project Workbench.xcodeproj -scheme Workbench -configuration Release -derivedDataPath .build-release build
   ```

5. Check that the built app reports the version: `/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" .build-release/Build/Products/Release/Workbench.app/Contents/Info.plist`.
6. Notarize the app, then staple the notarization ticket to it:

   ```sh
   ditto -c -k --keepParent .build-release/Build/Products/Release/Workbench.app Workbench-notarize.zip
   xcrun notarytool submit Workbench-notarize.zip --keychain-profile workbench-notary --wait
   xcrun stapler staple .build-release/Build/Products/Release/Workbench.app
   ```

   If the status is `Invalid`, read the reasons with `xcrun notarytool log <submission ID> --keychain-profile workbench-notary`. Delete `Workbench-notarize.zip` after stapling.
7. Check that Gatekeeper accepts the app: `spctl -a -vvv -t exec .build-release/Build/Products/Release/Workbench.app` reports `accepted` and `source=Notarized Developer ID`.
8. Make the signed DMG from the stapled app: `sh Packaging/make-dmg.sh .build-release/Build/Products/Release/Workbench.app Workbench-X.Y.Z.dmg`. The script renders the window background, installs `dmgbuild` and its dependencies at the versions and hashes in `Packaging/dmgbuild-requirements.txt`, builds the DMG, and signs it. Open the DMG and check the window in light and dark mode.
9. Notarize the DMG, then staple the ticket to it:

   ```sh
   xcrun notarytool submit Workbench-X.Y.Z.dmg --keychain-profile workbench-notary --wait
   xcrun stapler staple Workbench-X.Y.Z.dmg
   ```

10. Create the release from the existing tag and upload the DMG: `gh release create vX.Y.Z Workbench-X.Y.Z.dmg --verify-tag --title "Workbench X.Y.Z" --notes-file <notes>`.

Release notes list the changes since the previous release as a bulleted list and link each pull request. A version before 1.0.0 is marked with `--prerelease`.

The Release configuration signs with the Developer ID Application certificate of Tungsten Design AB (team `C56P94M635`), with hardened runtime and a secure timestamp. The certificate and its private key are in the login keychain of the Mac that makes the release. The keychain profile `workbench-notary` holds the notarization credentials of the team's Account Holder. Only the Account Holder can create a Developer ID certificate, on developer.apple.com: Xcode 27.2 shows the Account Holder as Admin and refuses.

A tag is never moved, deleted or reused. A defect in a release is fixed in a new `PATCH` release.
