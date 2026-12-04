# iOS validation

Build and test with `scripts/ios-xcodebuild.sh` from the repository root. Its `--help` covers destinations, caches, stale products and the device-architecture build. It needs no signing secrets and no clean or pushed HEAD.

- Pick the tests and recipes the change touches, not every one.
- A quiet console is not a hang. Watch the heartbeat and allow 15 minutes for a cold build before stopping it. Do not clear DerivedData, erase shared caches or stop another owner's build as a first response.
- Signed archives and uploads are publication, not validation: see the root guidance and [docs/speedflight.md](../../docs/speedflight.md).
