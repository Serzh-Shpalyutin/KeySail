# KeySail development workflow

- Keep runtime features and user's selected settings intact. Do not turn functions off to mask an unsuccessful edit.
- Use the existing native Swift/AppKit architecture and retain the independent KeySailCore.
- Continue the 0.9.x patch-version series until the owner requests a major or minor version change.
- Before a substantive change, inspect `git status` and preserve the existing working state. Never discard changes belonging to the owner.
- After implementing and testing each new build, commit the source, tests, version metadata and related documentation locally. Tag the release `v<version>` after verifying that build.
- Exclude build products, backup snapshots, caches, personal settings, signing keys and other secrets from Git. Keep the existing signing identity intact. Do not add a remote, push, publish or rewrite history without the owner's explicit request.
- Do not claim real macOS input behavior has been verified solely by synthetic fixture tests.

- Launch development builds only from `.artifacts/development/KeySail.app` with the same development bundle ID and signing identity. Close the running app and save open screenshots before rebuilding that bundle. Versioned staging and archived bundles must not be used as the regular launch path. Never reset TCC or promise that macOS will stop prompting.
