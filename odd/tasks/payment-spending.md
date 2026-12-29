Card and debt payments count in the month (Gastado and Pagado) and record the account they came from.
Branch: `yxd99/feat-register-card-payments` · Delivery: three app PRs (T2+T3, T4, T5) into a `release/X.Y.Z` branch created from `main`; one release PR to `main` when everything passes (a push to `main` releases the APK). One PR in `perfinance-supabase` · Tests: `flutter test`, `flutter analyze`; Supabase: `./supabase/tests/run.sh`, `./scripts/test-admin-db.sh`.
Status: APPROVED 2026-12-25, in progress. Design (approved): `docs/design/payment-spending/*.dc.html`; its copy is final.

## Specs

- S1 Two figures ("Con las 2 cifras"). **Gastado** = all expenses (card purchases included) + debt payments. **Pagado** ("Salió de tus cuentas") = expenses not made with a credit card + card payments + debt payments. Pagado = Gastado − card purchases + card payments. Ring, pace and comparison use Gastado. Example from the request: "pague 100000 a una tarjeta, son 100000 menos a mi deuda, pero son 100000 que gaste en el mes": a 100.000 card payment lowers the card debt by 100.000 and raises Pagado by 100.000; Gastado does not move, because the purchases already counted.
- S2 Source ("de que tarjeta salio ese egreo"). A payment stores the account it came from: cash, debit or other, never a credit card. Optional; the last account used for a payment is preselected. Payments without one show "Sin cuenta" and count in Pagado.
- S3 "lo mismo en "deudas"": "Pagar cuota" and custom payments open a prefilled sheet. "Pagar" records the remaining amount as a payment dated today and marks the debt paid, both or neither. Reactivating keeps the payments.
- S4 Payments (card and debt) can be edited (amount, date, account) and deleted; changes sync.
- S5 "Validar deuda actual" adjustments made from now on are marked, show "Ajuste de saldo, no cuenta en el mes" and stay out of Gastado and Pagado, but still change the card debt. Old ones cannot be told apart and count.
- S6 Egresos lists payments next to expenses with both totals. Filtering by card shows its purchases and the payments made to it; by account, what left it; "Sin cuenta" is a filter value.
- S7 "Nada de egresos o pagos se deben eliminar en cascada, ya que se debe mantener el historial, excepto si yo lo elimino directamente". Deleting a card, debt, debtor ("Me deben"), account or automatic payment never deletes expenses or payments, including payments received. They keep the name of the deleted card, debt or debtor, and card and debt payments keep counting in past months. Only two actions delete an expense or payment: deleting that expense or payment, and deleting the whole user account.
- S8 The month screen warns once that payments now count, so payments also logged as expenses can be deleted.
- S9 Mirrored debt payments never count in the debtor's month; the screen says so.
- S10 Data safety: existing rows survive the upgrade; two devices do not erase each other's source; everything works offline.

Out of scope: income, export email, advisor chat, other edge functions, handling fee, automatic payments.

## Tasks

- [x] T1 S2,S5,S7 Migration in `perfinance-supabase` · delegated `backend` · `7ceb6d2` on `yxd99/payment-spending` (local)
- [x] T2 S2,S4,S5,S7,S10 Local data and sync · delegated `mobile` · `54b8d16`
- [x] T3 S1,S5,S6,S9 Month calculation and payments provider · delegated `mobile` · `eaceafd`
- [x] T4 S2,S3,S4,S5,S7,S9 Payment screens · delegated `mobile` · `555b305`, see L13
- [x] T5 S1,S6,S8 Month and Egresos screens · delegated `mobile` · `6b8ee41` · see L15
- [x] T6 all · independent `reviewer` + `qa`, full suite and analyzer · done, S10 partial · see L16

Order: T1, T2, T3, then T4, then T5. Each task ends with its focused tests, `flutter analyze`, and one commit made by the lead.

### Rules for every builder

Follow `CLAUDE.md`. UI copy in neutral Colombian Spanish with "tú"; code comments in Spanish. Errors through `ErrorReporter.capture`. Write the failing test first. Do not commit, touch git, or contact any remote service. Read the named design files before building a screen. Report the `S#` covered, commands run and their results.

### T1 Migration

- Outcome: migration 030 (029 belongs to `yxd99/api-keys`, see L13) adds nullable columns, all additive:
  - `card_payments.payment_method_id UUID NULL`, `card_payments.is_adjustment BOOLEAN NOT NULL DEFAULT false`
  - `debt_payments.payment_method_id UUID NULL`
  - `deleted_at TIMESTAMPTZ NULL` on `credit_cards`, `debts` and `receivables`
- Decisions: no foreign key on `payment_method_id`, like `expenses.payment_ref`, so deleting an account neither blocks nor rewrites payments. A dedicated column, instead of the `payment_type`/`payment_ref` pair, leaves no way to declare a credit card as the source. RLS stays as it is.
- No cascade (S7): a `BEFORE DELETE` trigger on the three parent tables turns every delete into a soft delete (`deleted_at`, `updated_at = now()`, plus `is_active = false` for a card or `status = 'hidden'` for a debt or debtor) and returns NULL. This also protects against app versions already installed, which send a real delete. It lets the delete through only when the owner no longer exists in `auth.users`, the check `fn_record_tombstone` already uses, so deleting the user account still works; the `ON DELETE CASCADE` keys stay only for that case.
- Trigger order matters: a converted delete must leave no row in `deleted_records`. Soft-deleting a debtor must still revoke the mirrored debt, whether it arrives as a delete or as an update of `deleted_at`.
- Files: `supabase/migrations/`, `supabase/tests/`, `docs/db-contract.md`, in a fresh worktree based on that repository's `main`.
- Checks: both suites; tests prove that deleting each parent keeps its payments and records no tombstone, that a direct payment delete still works, that deleting the user account still removes everything, and that the mirror is revoked. A test also proves an insert without the new columns still works (older app versions and `financial-advisor` do that) and an upsert without them keeps stored values.
- Not included: applying it to the remote database. That needs the user's explicit authorization.

### T2 Local data and sync

- Files: `app_database.dart`, models `card_payment`, `debt_payment`, `credit_card`, `debt`, `receivable` and their repositories, `sync_service.dart`, `test/fixtures/schema.json` (regenerated with `scripts/export-app-schema.sh`).
- Schema 16 to 17 in both `createAppSchema` and `upgradeAppSchema`. As v16 does, delete the `sync_cursors` rows of the five changed tables so the next pull is complete.
- Payments: `insert`, `update`, `upsertFromRemote`, row mapping and pull mapping carry the new fields. `DebtPaymentRepository` gains `update` (allowed on a paid debt); a `pending_insert` row stays `pending_insert` when edited, in both repositories.
- `sync_service.dart`: push debt payments with `pending_update`, ignored today. Move the insert/update/delete choice to a pure tested function.
- `DebtRepository.payRemaining`: inserts the remaining payment (if above zero) and marks the debt paid in one transaction.
- Deletion of a card, debt or debtor is always a soft delete, with or without payments, because another device may hold payments this one has not seen: `deleted_at` and `pending_update` (keeping `pending_insert` when never uploaded), plus `is_active = 0` for a card or `status = hidden` for a debt or debtor. Remove every child delete from `delete` and `deleteLocal` in the three repositories; `deleteLocal`, used for old tombstones, also becomes a soft delete.
- Guard in SQLite: a `BEFORE DELETE` trigger on the three parent tables aborts when the row still has payments, so the local cascade can never run. No table rebuild.
- The upgrade turns parents waiting as `pending_delete` into soft deletes, so their payments are not lost on the next push.
- `getAll` and `getById` exclude deleted rows; the push, the parent ids used by the pull, and a new names query include them.
- `getAllForUser(userId)` on both payment repositories, joined to the parent, including deleted parents and excluding `pending_delete` rows.
- Checks: real migration from version 16 with data; repository tests, including a new card payment one; schema contract test; deleting each parent (synced and never uploaded) keeps every payment and expense; an upgrade with a parent in `pending_delete` keeps its payments; deleting one payment or expense removes only that one; edit then push state.

### T3 Month calculation

- Files: `month_pace.dart`, `dashboard_provider.dart`, a payments provider, invalidations in `sync_service.dart` and `home_screen.dart`.
- `computeMonthSpend` also receives payments and returns Gastado, Pagado, card purchases, card payments, debt payments, and per-account rows for "Salió de tus cuentas" and "Con tarjeta de crédito". It stays a pure function; adjustments and future dates are ignored.
- One movement type merges expenses and payments for T5: date, amount, label, account, counts in Gastado, counts in Pagado.
- Checks: the design's sample gives Gastado 1.710.000 and Pagado 1.630.000; filter Débito 875.000 / 1.225.000; filter Visa 430.000 / 350.000. A month without payments keeps today's total as Gastado. The identity in S1 holds in every unfiltered case.

### T4 Payment screens

- Design: `Tarjeta*`, `Deuda*`, `Historial*`, `Oscuro{Tarjeta,Historial}`.
- Files: `credit_card_detail_screen.dart`, `credit_card_delete.dart`, `debt_detail_screen.dart`, `receivable_actions.dart`, `account_picker.dart`, one shared payment sheet, a last payment account store separate from the expense one.
- `account_picker.dart` takes title, note, "Sin cuenta" and hidden cards as parameters; the expense form keeps its current behaviour, covered by its tests.
- The sheet keeps its data when saving fails. New adjustments set `is_adjustment`. Delete dialogs for cards, debts and debtors say the payments are kept; the debtor one says today "y todo su historial de cobros".
- Checks: widget tests for save, failure and retry, no accounts, edit, delete, pay the remaining amount, mirrored debt.

### T5 Month and Egresos screens

- Design: `Main`, `Mes*`, `Egresos*`, `Oscuro{Mes,Egresos}`.
- Files: `dashboard_screen.dart`, `dashboard_account_expenses_screen.dart` (reuses the Egresos rows), `expenses_screen.dart`, `expenses_provider.dart`, `expense_list_formatting.dart`.
- Tapping a payment opens its edit sheet from T4.
- Notice (S8, not drawn): a dismissible card on the month screen, shown once per user when a payment that is not an adjustment has no account. State in SharedPreferences. Copy: "Tus pagos de tarjetas y deudas ahora cuentan en el mes. Si también los registraste como egreso, elimina ese egreso para no contarlos dos veces." Actions "Ver egresos" and "Entendido".
- Checks: widget tests for equal and different figures, empty month, large text, each filter, the notice shown once.

### T6 Verification

- `reviewer` on the whole diff (stored data, sync, money); `qa` walks both flows on a simulator with local data only. One round of fixes, one recheck. Then full `flutter test` and `flutter analyze`.

## Log

- L1 (user, verbatim): "cuando se paga las tarjetas tambien son egresos, seria bueno que se registre esa parte, ver como configurar de que tarjeta salio ese egreo, ya que al ser un pago a una tarjeta, merma la deuda pero aumenta el coste mensual, o sea, pague 100000 a una tarjeta, son 100000 menos a mi deuda, pero son 100000 que gaste en el mes, lo mismo en "deudas""
- L2 (user, verbatim): "Con las 2 cifras". One total would count a purchase and its later card payment twice.
- L3 2026-12-25 (user, verbatim): "apruebo", to the mockup and its five proposals: prefilled sheet for "Pagar cuota", card filter with purchases and payments, adjustments excluded, one-time duplicate warning, payments kept after deleting a card or debt.
- L4 Plan decisions by the lead, pending the user's approval: single `payment_method_id` column; `deleted_at` instead of a new state, because `DebtStatus.fromWire` shows unknown values as active; the notice trigger and copy.
- L5 Risks: 028 was still pending in the remote database according to `docs/db-contract.md`. The new migration must be applied before the app reaches `main`, or uploads of the changed tables fail and stay pending. Past months will change: Gastado rises with old debt payments. A stale device that edits a deleted card can bring it back (last push wins, as today).
- L6 2026-12-25 (user, verbatim): "Nada de egresos o pagos se deben eliminar en cascada, ya que se debe mantener el historial, excepto si yo lo elimino directamente". Rewrote S7, T1, T2 and T4: adds debtors, always soft-deletes, and guards both databases. Found: cascades from `credit_cards`, `debts` and `receivables` to their payments, in SQLite and in Supabase, plus explicit child deletes in the repositories. Expenses have no cascade today.
- L7 Assumption pending approval: `mirrored_debt_payments` is a read-only copy. When the debtor deletes a debt the creditor already cancelled, that copy still goes; the creditor's original payments stay.
- L8 Delivery changed to the user's release flow (feature branch, PR to `release/X.Y.Z`, then PR to `main`).
- L9 2026-12-25 (user, verbatim): "si", to the plan including L7: build the six tasks locally, commits on `yxd99/feat-register-card-payments` and on a new `perfinance-supabase` branch, no push, no remote Supabase changes.
- L10 2026-12-25 T1 done: migration 029. `run.sh` and `test-admin-db.sh` pass; 61 function tests pass with `--no-check` (type checking already failed on `main`: unresolved `@supabase/supabase-js`). Scope addition by the lead, needed because deleted rows now stay in their tables: `receivable_lookup.ts` and three card queries in `financial-advisor` ignore rows with `deleted_at`. Release order: apply 029, deploy `send-receivable-notification`, `financial-advisor` and the functions that use `waiting_processor.ts`, then release the app. Each remote step needs the user's authorization. Installed app versions show a deleted card as inactive and a deleted debt as hidden.
- L11 2026-12-26 T2 done: schema 17, soft delete, account on payments, push and pull. RED reported by the builder (migration_v17 +1 -4; the other new files did not compile). Run by the lead: full suite 696 pass (652 before), analyzer keeps the same 9 infos. Untested: the push loops and pull mapping inside `SyncService`, an upgrade on a real device, sync against a server with 029. `pubspec.lock` changed locally from a run without `--no-pub`; left out of the commit.
- L12 2026-12-26 T3 done: `Movement`, `paymentsProvider`, Gastado and Pagado in `computeMonthSpend`. RED reported by the builder (did not compile). Run by the lead: full suite 721 pass, analyzer unchanged. The design sample adds up as drawn. Builder choices accepted: adjustments are not movements; fallback labels "Cuenta eliminada" and "Tarjeta eliminada" (accounts are really deleted, so their name is lost). Provider refreshes have no test. Until T5 a month with only debt payments still says there are no expenses.
- L13 2026-12-29 T4 done: one payment sheet for cards and debts (new, edit, delete), account in both histories, adjustments marked, delete copy says payments are kept. RED reported by the builder, mostly compile failures. Run by the lead: full suite 748 pass, analyzer 8 infos (9 before). Builder choices accepted: "Pagar" on a debt with nothing left keeps the old confirmation and records nothing; "Pagar cuota" prefills the smaller of installment and remaining. Migration renumbered from 029 to 030 because `yxd99/api-keys` uses 029; read 029 in L10 and L11 as 030. `run.sh` and `test-admin-db.sh` pass alone, and `run.sh` passes with both migrations together in a scratch copy. Merge conflicts expected with that branch in `docs/db-contract.md`, `stub.sql` and `fixtures_before.sql`. Not tested on a device.
- L14 (2026-12-29) User, verbatim: "Pero habla con la sesion perfinance-faq que es el supabase, tu no hagas nada de supabase, todo lo relacionado a supabase estara fuera de tu alcance, lo debes solicitar a la sesion o agente asignado". Supabase work (branch `yxd99/payment-spending`, `7ceb6d2` and `d9c787b`) handed over to session `perfinance-faq` by message. Its reply (2026-12-29): it owns the branch, 030 is final, `schema.json` needs no change, api-keys conflicts resolved locally; `assign_wallet_card` now rejects a deleted card with `Payment target not found`. Nothing pushed or applied remotely. This session and its agents make no change in `perfinance-supabase`; T6 reviews the app only and sends any server finding to that session.
- L15 2026-12-29 T5 done: Gastado and Pagado in the month and in Egresos, payments listed with their account, filters by account, card and "Sin cuenta", one-time notice. Run by the lead: full suite 772 pass, analyzer 8 infos, all already there. Builder choices: "Ver egresos" opens Egresos as a new screen instead of switching tab; the export still holds expenses only; the info button shows only when the two figures differ. Not tested: running app, dark mode, screen reader and back gesture on a device.
- L16 2026-12-29 T6. `reviewer`: one blocker, "Pagar cuota" stored a rounded amount (100.000 in 3 installments stored 33.333, counted 0 installments and left 1 peso owed). RED seen, then fixed; the reviewer's recheck (reading only) closed it. Same fix: editing a payment no longer rounds its cents. Also refreshed the card payments after a sync and the minimum payment summary after an adjustment (no test of their own). `qa` on `6b8ee41`: S1-S9 pass, S10 partial. Run by the lead after the fixes: 775 pass (371 + 404), analyzer 8 infos, all already there.
  - Open, S10: a device that has not pulled yet and edits a payment uploads its own source, even empty, over the one set on another device (last push wins, as for every field). Read in code, not tested against a server.
  - Older behaviour, not changed: a debt accepts a payment above what is owed; a paid debt stays paid after a payment is deleted or lowered.
  - Payment dates: by reading, a date without offset does not change day or month on a round trip; no real round trip was made.
  - Not tested: sync against a server with migration 030, upgrade on a real device, simulator, screen readers, dark mode look.
- L17 (2026-12-29) User, verbatim: "Abre PR al release 1.1.0". Merged `origin/release/1.1.0` (`c9a4d1c`, API keys) into the branch. Its expense row changes (API key alias marker, amount on its own line with large text) were carried to `movement_rows.dart`, where this branch had moved the row; `schema.json` keeps migration 030. Run by the lead on the merged code: full suite 886 pass, analyzer 8 infos, all already there.
- Risk: items 1 and 3 (stored data and sync contract). Independent verification required.
