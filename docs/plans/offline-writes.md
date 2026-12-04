# Offline-first writes in server mode

The outbox is built (`apps/ios/HowMuch/Models/OutboxStore.swift`, `OutboxPlannerTests`). What is left is the list of writes that must not be queued.

## Must stay blocking

- **Reconcile:** the server asserts the statement balance. Drain the queue first, and disable Reconcile while that account has queued commands.
- **Schedule materialize:** the server computes the occurrence.
- **Schedule save and delete:** these could be queued later, because they already send `Idempotency-Key`.
- **Account create:** needs a server-minted id.
