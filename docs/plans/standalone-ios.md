# Standalone iOS (local-first) plan

Phase 1 is built. What is left: the phases still to do and the known limits.

## Phases

1. **Phase 1:** embedded engine and local mode; first-run choice between "Start on this iPhone" and "Connect to a server"; category management; snapshot export/import and the first-connect flow; schedules materialised on launch and on returning to the foreground in local mode.
2. **Phase 2:** make server mode local-first as well, so reads come from the device and writes queue for batched sync. This needs delta and tombstone reads for more than transactions, plus a command replay log. That is where the real user's data is at risk, so it is deliberately separate.
3. **Before App Store submission:**
   - move the associated domain from `webcredentials:howmuch.soon.sg` to `howmuch.tk.sg`
   - privacy policy URL and privacy manifest
   - profile on a device with a production-sized snapshot (JavaScriptCore without JIT)
   - review AI-provider key handling

## Known limits

- The D1 `write_state` is a global singleton, which serialises every plan on a shared server. That is fine for a handful of self-hosted users.
- The local engine runs one request at a time.
