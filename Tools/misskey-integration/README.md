# Official Misskey note integration

From the project root, to check the API schema on official **Misskey 2026.11.0**:

```sh
runlinux --environment android --no-cache --source Tools/misskey-integration \
  --command 'bash run.sh'
```

The x86-64 Linux Builder checks the `crane` download checksum and fetches digest-pinned Misskey, PostgreSQL 18, and Redis 7 images. It starts them from temporary writable root filesystems inside rootless mount, PID, and network namespaces (no Docker daemon or `sudo`). Once started, only loopback is available: no port publishing, public site, or route to AirHost or any other external host. Exiting tears down processes and deletes the writable filesystems. No external credentials are needed.

`smoke.py` checks `/api/meta`, then `/api/notes/create` and its `createdNote` envelope for a plain note, a reply (`replyId`), a quote (`renoteId`, text and CW), and a specified note (`visibleUserIds`). It checks that `/api/notes/show` returns the specified text to the recipient and redacts it (and the recipient list) for a different user.

## Verify Kimis request bodies against the server

Export bodies from the current Swift sources on a disposable macOS Builder. The exporter injects a temporary XCTest **into the uploaded copy only**; it calls production `NMPost.converting` and `Network.prepareNoteCreateRequest`, checks the path, method and content type, and never sends a request.

```sh
swift_src=$(mktemp -d)
cp -R Foundation/Source "$swift_src/Source"
cp Kimis.xcworkspace/xcshareddata/swiftpm/Package.resolved "$swift_src/Source/Package.resolved"
cp Tools/misskey-integration/export-fixtures.sh "$swift_src/"
runmacos --no-cache --source "$swift_src" --output fixtures.json \
  --command 'bash export-fixtures.sh'
```

Copy the `Artifact:` archive path from that run into `archive`, then replay:

```sh
archive=/tmp/airbuild-result-REPLACE/command-output.tar.gz
replay_src=$(mktemp -d)
cp Tools/misskey-integration/run.sh Tools/misskey-integration/enter.py \
   Tools/misskey-integration/smoke.py "$replay_src/"
tar -xOf "$archive" command-output/fixtures.json > "$replay_src/fixtures.json"
runlinux --environment android --no-cache --source "$replay_src" \
  --command 'bash run.sh --swift-fixtures'
rm -rf -- "$swift_src" "$replay_src"
```

The runner asserts the exported JSON objects match the expected shapes and substitutes only the token, anchor-note ID and recipient ID, then sends those bodies. This verifies Kimis's request preparation and the official server together, but not Swift networking, response decoding, sign-in/MiAuth, or the UI.

The older `Resource/ApiTest/main.sh` uses an unpinned Misskey image, a bundled DB fixture, fixed note IDs, and a non-loopback-only Compose port mapping. Do not use it for this check. `NoteCreateRequestTests.swift` tests serialization without sending requests; upstream also has `packages/backend/test/e2e/note.ts` at the exact release tag.
